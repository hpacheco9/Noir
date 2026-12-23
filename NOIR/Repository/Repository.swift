//
//  Repository.swift
//  NOIR
//
//  Created by Henrique Pacheco on 27/07/2026.
//

import Foundation
import SwiftData

/// Hand-written `ModelActor` conformance (equivalent to the `@ModelActor` macro). Where it runs is decided by the
/// caller's isolation, not the init: see `ExpenseRepositoryProvider.perform`.
actor ExpenseRepository: ModelActor {
    nonisolated let modelContainer: ModelContainer
    nonisolated let modelExecutor: any ModelExecutor

    init(modelContainer: ModelContainer) {
        let modelContext = ModelContext(modelContainer)
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: modelContext)
        self.modelContainer = modelContainer
    }

    // MARK: - Overview

    /// What the chart needs for one period: points and total. Reads only the date and amount of the period's rows.
    func overviewChart(
        period: SpendingPeriod,
        now: Date = .now,
        calendar: Calendar = .current
    ) throws -> ChartResult {
        // All Time spans the oldest to the newest expense's year.
        var earliest: Date?
        var latest: Date?
        if period == .allTime {
            var oldestDescriptor = FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date)])
            oldestDescriptor.fetchLimit = 1
            earliest = try modelContext.fetch(oldestDescriptor).first?.date
            var newestDescriptor = FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            newestDescriptor.fetchLimit = 1
            latest = try modelContext.fetch(newestDescriptor).first?.date
        }
        guard let layout = SpendingBuckets.layout(
            for: period, calendar: calendar, now: now, earliest: earliest, latest: latest
        ) else {
            return ChartResult(points: [], total: 0)
        }

        var descriptor = FetchDescriptor<Expense>(predicate: Self.datePredicate(layout.window))
        descriptor.propertiesToFetch = [\.date, \.amount]
        var sums = [Decimal](repeating: 0, count: layout.starts.count)
        try modelContext.enumerate(descriptor, batchSize: 1000) { expense in
            guard let index = layout.index(for: expense.date) else { return }
            sums[index] += Decimal(expense.amount)
        }
        return ChartResult(points: layout.points(from: sums), total: sums.reduce(0, +))
    }

    /// The rest of the Home screen: newest rows (no date filter), the empty-state check and this month's total (the budget).
    /// Meant for a second repository instance so it runs in parallel with `overviewChart`.
    func overviewSide(
        now: Date = .now,
        latestLimit: Int = 5,
        calendar: Calendar = .current
    ) throws -> SideResult {
        var latestDescriptor = FetchDescriptor<Expense>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        
        latestDescriptor.fetchLimit = max(latestLimit, 0)
        let categories = try categoryIndex()
        let latest = try modelContext.fetch(latestDescriptor).map { ExpenseDTO($0, categories: categories) }

        var anyDescriptor = FetchDescriptor<Expense>()
        anyDescriptor.fetchLimit = 1
        let hasAny = try !modelContext.fetchIdentifiers(anyDescriptor).isEmpty

        return SideResult(latest: latest, hasAnyExpenses: hasAny, monthTotal: try monthTotal(now: now, calendar: calendar))
    }

    func monthTotal(now: Date = .now, calendar: Calendar = .current) throws -> Decimal {
        guard let month = SpendingPeriod.month.dateInterval(calendar: calendar, now: now) else { return 0 }
        var descriptor = FetchDescriptor<Expense>(predicate: Self.datePredicate(month))
        descriptor.propertiesToFetch = [\.amount]
        var sum = Decimal(0)
        try modelContext.enumerate(descriptor, batchSize: 1000) { sum += Decimal($0.amount) }
        return sum
    }

    func cumulativeDays(in month: DateInterval, calendar: Calendar = .current) throws -> [Double] {
        var descriptor = FetchDescriptor<Expense>(predicate: Self.datePredicate(month))
        descriptor.propertiesToFetch = [\.date, \.amount]
        let rows = try modelContext.fetch(descriptor).map { (date: $0.date, amount: $0.amount) }
        return MonthTotalSnapshot.cumulativeDays(rows, in: month, calendar: calendar)
    }

    nonisolated private static func datePredicate(_ interval: DateInterval) -> Predicate<Expense> {
        let start = interval.start
        let end = interval.end
        return #Predicate<Expense> { $0.date >= start && $0.date < end }
    }

    /// Spending per category for `period` (unbounded for `.allTime`).
    func categoryBreakdown(period: SpendingPeriod, now: Date = .now, calendar: Calendar = .current) throws -> CategoryBreakdown {
        let predicate = period.dateInterval(calendar: calendar, now: now).map(Self.datePredicate)
        var descriptor = FetchDescriptor<Expense>(predicate: predicate)
        descriptor.propertiesToFetch = [\.amount, \.categoryRawValue]
        // Streams the rows in batches, so a large all-time read never holds them all at once.
        var accumulator = CategoryBreakdown.Accumulator()
        try modelContext.enumerate(descriptor, batchSize: 1000) { expense in
            accumulator.add(key: expense.categoryRawValue, amount: expense.amount)
        }
        return accumulator.finish(categories: try categoryIndex())
    }

    func fetchPage(query: String, offset: Int, limit: Int) async throws -> [ExpenseDTO] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let categories = try categoryIndex()
        let predicate: Predicate<Expense>?

        if normalizedQuery.isEmpty {
            predicate = nil
        } else {
            // Categories are stored by key: match their shown titles (main actor, localized) and search by key.
            let infos = Array(categories.values)
            let categoryKeys = await MainActor.run {
                infos.filter { $0.title.localizedStandardContains(normalizedQuery) }.map(\.key)
            }
            predicate = #Predicate<Expense> { expense in
                expense.name.localizedStandardContains(normalizedQuery)
                    || expense.card.localizedStandardContains(normalizedQuery)
                    || categoryKeys.contains(expense.categoryRawValue)
            }
        }

        var descriptor = FetchDescriptor<Expense>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return try modelContext.fetch(descriptor).map { ExpenseDTO($0, categories: categories) }
    }

    func fetchAll() throws -> [ExpenseDTO] {
        let categories = try categoryIndex()
        let descriptor = FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.createdAt)])
        return try modelContext.fetch(descriptor).map { ExpenseDTO($0, categories: categories) }
    }

    // MARK: - Import

    // Indices of the rows that already exist: same day, amount at the currency's minor units, and name. Each
    // existing expense accounts for one row, so two identical rows against one expense leave one new.
    func duplicateIndices(in rows: [ImportRow], fractionDigits: Int, calendar: Calendar = .current) throws -> Set<Int> {
        guard let first = rows.first else { return [] }
        let dates = rows.reduce((first.date, first.date)) { (min($0.0, $1.date), max($0.1, $1.date)) }
        let start = calendar.startOfDay(for: dates.0)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dates.1)) ?? dates.1

        var descriptor = FetchDescriptor<Expense>(predicate: Self.datePredicate(DateInterval(start: start, end: end)))
        descriptor.propertiesToFetch = [\.date, \.amount, \.name]
        var available: [ImportDuplicateKey: Int] = [:]
        for expense in try modelContext.fetch(descriptor) {
            let key = ImportDuplicateKey(
                date: expense.date, amount: expense.amount, name: expense.name, fractionDigits: fractionDigits, calendar: calendar
            )
            available[key, default: 0] += 1
        }

        var found = Set<Int>()
        for (index, row) in rows.enumerated() {
            let key = ImportDuplicateKey(
                date: row.date, amount: row.amount, name: row.name, fractionDigits: fractionDigits, calendar: calendar
            )
            if let left = available[key], left > 0 {
                available[key] = left - 1
                found.insert(index)
            }
        }
        return found
    }

    // Skips the duplicates, creates the categories the rest need and inserts the rest in one save: all or nothing.
    // A new name that matches a category shown now (case and accents ignored) reuses it; without `createCategories`
    // the others go to Food.
    func importExpenses(
        _ rows: [ImportRow],
        createCategories: Bool,
        skipDuplicates: Bool,
        fractionDigits: Int,
        calendar: Calendar = .current
    ) throws -> ImportResult {
        guard rows.allSatisfy({ Expense.isValidAmount($0.amount) }) else { throw RepositoryError.invalidAmount }
        let skipped = skipDuplicates ? try duplicateIndices(in: rows, fractionDigits: fractionDigits, calendar: calendar) : []
        let importing = rows.indices.filter { !skipped.contains($0) }.map { rows[$0] }
        guard !importing.isEmpty else { return ImportResult(imported: 0, duplicates: skipped.count, categoriesCreated: 0) }

        var keysByName: [String: String] = [:]
        for info in try fetchCategories() {
            if let name = info.customName { keysByName[name.searchKey] = info.key }
        }
        var created: [CustomCategory] = []
        var newKeys: [String: String] = [:]
        var existingKeys: [String: String] = [:]
        var keys: [String] = []
        for row in importing {
            switch row.category {
            case .existing(let requested):
                if existingKeys[requested] == nil { existingKeys[requested] = try resolvedCategoryKey(requested) }
                keys.append(existingKeys[requested]!)
            case .new(let name):
                if let known = newKeys[name.searchKey] {
                    keys.append(known)
                    continue
                }
                let shown = ImportCategory.categoryName(for: name)
                var key = keysByName[shown.searchKey]
                if key == nil, createCategories, !shown.isEmpty {
                    let color = CategoryColor.allCases[created.count % CategoryColor.allCases.count]
                    let category = CustomCategory(name: shown, symbol: AssetName.CategorySymbols.generic, colorRawValue: color.rawValue)
                    created.append(category)
                    key = CategoryInfo.key(forCustomID: category.id)
                    keysByName[shown.searchKey] = key
                }
                newKeys[name.searchKey] = key ?? ExpenseCategory.food.rawValue
                keys.append(newKeys[name.searchKey]!)
            }
        }

        do {
            for category in created { modelContext.insert(category) }
            let now = Date.now
            for (row, key) in zip(importing, keys) {
                let expense = Expense(
                    amount: row.amount,
                    name: row.name,
                    date: row.date,
                    category: .food,
                    expenseDescription: row.note,
                    card: row.card,
                    createdAt: now
                )
                expense.categoryRawValue = key
                modelContext.insert(expense)
            }
            try commit()
        } catch {
            modelContext.rollback()
            throw error
        }
        Set(importing.map(\.card)).forEach(SavedCards.remember)
        return ImportResult(imported: importing.count, duplicates: skipped.count, categoriesCreated: created.count)
    }

    // MARK: - Categories

    /// Built-in categories first, then custom ones by creation date.
    func fetchCategories() throws -> [CategoryInfo] {
        try CategoryInfo.all(in: modelContext)
    }

    /// Key -> info, used to resolve each expense's category in one pass.
    private func categoryIndex() throws -> [String: CategoryInfo] {
        Dictionary(try fetchCategories().map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Titles every other category currently shows: built-ins (override name, else the localized default from
    /// `defaultTitles`, keyed by built-in raw value) and custom names. `excludingKey` leaves one category out.
    private func takenTitles(defaultTitles: [String: String], excludingKey: String?) throws -> [String] {
        let overrides = try modelContext.fetch(FetchDescriptor<BuiltInCategoryOverride>())
        let overrideNames = Dictionary(overrides.compactMap { o in o.name.map { (o.key, $0) } }, uniquingKeysWith: { first, _ in first })
        var titles = defaultTitles.compactMap { key, title in
            key == excludingKey ? nil : (overrideNames[key] ?? title)
        }
        for custom in try modelContext.fetch(FetchDescriptor<CustomCategory>()) {
            if CategoryInfo.key(forCustomID: custom.id) != excludingKey { titles.append(custom.name) }
        }
        return titles
    }

    // Noon, not midnight: a date stored at noon stays on the same day when the time zone changes.
    nonisolated private static func noon(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }

    nonisolated private static func sameTitle(_ a: String, _ b: String) -> Bool {
        a.searchKey == b.searchKey
    }

    /// Creates a custom category. Throws `CategoryError.emptyName` for a blank name and `.duplicateName` when
    /// another category already shows that name (case- and diacritic-insensitive). `reservedNames` maps each
    /// built-in raw value to its localized default title (owned by the main actor); renamed built-ins use their
    /// override instead.
    func createCategory(name: String, symbol: String, color: CategoryColor, reservedNames: [String: String]) throws -> CategoryInfo {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CategoryError.emptyName }
        guard !(try takenTitles(defaultTitles: reservedNames, excludingKey: nil)).contains(where: { Self.sameTitle($0, trimmed) }) else {
            throw CategoryError.duplicateName
        }

        let category = CustomCategory(name: trimmed, symbol: symbol, colorRawValue: color.rawValue)
        modelContext.insert(category)
        try commit()
        return CategoryInfo(custom: category)
    }

    /// Updates a custom category's name, symbol and colour (`nil` keeps the current colour).
    /// The key (`custom:<id>`) stays, so expenses are untouched. The name is checked like `createCategory`,
    /// ignoring this category's own current name.
    func updateCategory(id: UUID, name: String, symbol: String, color: CategoryColor?, reservedNames: [String: String]) throws -> CategoryInfo {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CategoryError.emptyName }

        guard let category = try modelContext.fetch(FetchDescriptor<CustomCategory>()).first(where: { $0.id == id }) else {
            throw RepositoryError.notFound
        }

        // Keeping the stored name (even only changing its case) always passes, e.g. when a built-in's title
        // now happens to match it after a language change.
        if !Self.sameTitle(category.name, trimmed) {
            let taken = try takenTitles(defaultTitles: reservedNames, excludingKey: CategoryInfo.key(forCustomID: id))
            guard !taken.contains(where: { Self.sameTitle($0, trimmed) }) else { throw CategoryError.duplicateName }
        }

        category.name = trimmed
        category.symbol = symbol
        // `nil`: the stored colour isn't one of the palette, and the user didn't pick another one.
        if let color { category.colorRawValue = color.rawValue }
        try commit()
        return CategoryInfo(custom: category)
    }

    /// Saves the user's changes to a built-in as a `BuiltInCategoryOverride`. Values equal to the defaults are
    /// stored as `nil` (a name equal to the localized default keeps following the app language), and when
    /// nothing differs the override is removed. The key never changes.
    func updateBuiltInCategory(key: String, name: String, symbol: String, color: CategoryColor, reservedNames: [String: String]) throws -> CategoryInfo {
        guard let builtIn = ExpenseCategory(rawValue: key) else { throw RepositoryError.notFound }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CategoryError.emptyName }

        let existing = try modelContext.fetch(FetchDescriptor<BuiltInCategoryOverride>()).first { $0.key == key }
        let defaultTitle = reservedNames[key]
        let currentTitle = existing?.name ?? defaultTitle ?? trimmed
        if !Self.sameTitle(currentTitle, trimmed) {
            let taken = try takenTitles(defaultTitles: reservedNames, excludingKey: key)
            guard !taken.contains(where: { Self.sameTitle($0, trimmed) }) else { throw CategoryError.duplicateName }
        }

        // Same title up to case/accents counts as the default, so it keeps following the app language.
        let storedName = defaultTitle.map { Self.sameTitle($0, trimmed) } == true ? nil : trimmed
        let storedSymbol = symbol == builtIn.icon ? nil : symbol
        let storedColor = color == builtIn.colorKey ? nil : color.rawValue

        if storedName == nil, storedSymbol == nil, storedColor == nil {
            if let existing { modelContext.delete(existing) }
            try commit()
            return CategoryInfo(builtIn: builtIn)
        }
        let override = existing ?? BuiltInCategoryOverride(key: key)
        override.name = storedName
        override.symbol = storedSymbol
        override.colorRawValue = storedColor
        if existing == nil { modelContext.insert(override) }
        try commit()
        return CategoryInfo(builtIn: builtIn, override: override)
    }

    /// Removes a built-in's override, back to its default name, symbol and colour. Throws `.duplicateName` when
    /// another category now uses the default title (e.g. Food renamed, then a custom "Food" created).
    @discardableResult
    func restoreBuiltInCategory(key: String, reservedNames: [String: String]) throws -> CategoryInfo {
        guard let builtIn = ExpenseCategory(rawValue: key) else { throw RepositoryError.notFound }
        if let existing = try modelContext.fetch(FetchDescriptor<BuiltInCategoryOverride>()).first(where: { $0.key == key }) {
            if existing.name != nil, let defaultTitle = reservedNames[key] {
                let taken = try takenTitles(defaultTitles: reservedNames, excludingKey: key)
                guard !taken.contains(where: { Self.sameTitle($0, defaultTitle) }) else { throw CategoryError.duplicateName }
            }
            modelContext.delete(existing)
            try commit()
        }
        return CategoryInfo(builtIn: builtIn)
    }

    /// Deletes a custom category and moves its expenses to `food` in the same save.
    /// Returns how many expenses were reassigned.
    @discardableResult
    func deleteCategory(id: UUID) throws -> Int {
        let categories = try modelContext.fetch(FetchDescriptor<CustomCategory>(predicate: #Predicate { $0.id == id }))
        guard let category = categories.first else { throw RepositoryError.notFound }

        let key = CategoryInfo.key(forCustomID: id)
        let affected = try modelContext.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.categoryRawValue == key }))
        for expense in affected {
            expense.category = .food
        }
        let recurring = try modelContext.fetch(FetchDescriptor<RecurringExpense>(predicate: #Predicate { $0.categoryRawValue == key }))
        for template in recurring {
            template.categoryRawValue = ExpenseCategory.food.rawValue
        }
        modelContext.delete(category)
        try commit()
        return affected.count
    }

    // "Other" was removed: its rows become Food and its override goes.
    @discardableResult
    func retireOtherCategory() throws -> Int {
        let key = "other"
        let rows = try modelContext.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.categoryRawValue == key }))
        for row in rows {
            row.categoryRawValue = ExpenseCategory.food.rawValue
        }
        for override in try modelContext.fetch(FetchDescriptor<BuiltInCategoryOverride>(predicate: #Predicate { $0.key == key })) {
            modelContext.delete(override)
        }
        try commit()
        return rows.count
    }

    /// The key to store: the given one if it is a built-in or an existing custom category, otherwise `food`.
    private func resolvedCategoryKey(_ key: String) throws -> String {
        if ExpenseCategory(rawValue: key) != nil { return key }
        guard let id = CategoryInfo.customID(fromKey: key) else { return ExpenseCategory.food.rawValue }
        let count = try modelContext.fetchCount(FetchDescriptor<CustomCategory>(predicate: #Predicate { $0.id == id }))
        return count > 0 ? CategoryInfo.key(forCustomID: id) : ExpenseCategory.food.rawValue
    }

    @discardableResult
    func save(
        id: PersistentIdentifier?,
        amount: Double,
        name: String,
        date: Date,
        categoryKey: String,
        description: String,
        card: String,
        repeating: RecurrenceFrequency? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) throws -> RecurringExpenseDTO? {
        guard Expense.isValidAmount(amount) else { throw RepositoryError.invalidAmount }
        let categoryKey = try resolvedCategoryKey(categoryKey)
        let existing = try id.map(existingExpense)
        let categories = try (id == nil && repeating != nil) ? categoryIndex() : [:]

        if let expense = existing {
            expense.amount = amount
            expense.name = name
            expense.date = date
            expense.categoryRawValue = categoryKey
            expense.expenseDescription = description
            expense.card = card
            try commit()
            SavedCards.remember(card)
            return nil
        } else {
            let expense = Expense(
                amount: amount,
                name: name,
                date: date,
                category: .food,
                expenseDescription: description,
                card: card,
            )
            expense.categoryRawValue = categoryKey
            expense.createdAt = .now
            modelContext.insert(expense)
            let template = repeating.map { frequency in
                let anchor = Self.noon(date, calendar)
                return RecurringExpense(
                    name: name,
                    amount: amount,
                    categoryRawValue: categoryKey,
                    card: card,
                    note: description,
                    frequency: frequency,
                    startDate: anchor,
                    nextDueDate: frequency.firstOccurrence(after: max(date, now), anchor: anchor, calendar: calendar)
                )
            }
            if let template { modelContext.insert(template) }
            try commit()
            SavedCards.remember(card)
            return template.map { RecurringExpenseDTO($0, categories: categories) }
        }
    }

    func fetchCards() throws -> [String] {
        try SavedCards.fetch(in: modelContext)
    }

    // MARK: - Recurring

    func fetchRecurring() throws -> [RecurringExpenseDTO] {
        let categories = try categoryIndex()
        let descriptor = FetchDescriptor<RecurringExpense>(sortBy: [SortDescriptor(\.nextDueDate), SortDescriptor(\.name)])
        return try modelContext.fetch(descriptor).map { RecurringExpenseDTO($0, categories: categories) }
    }

    // `nextDueDate` nil keeps the stored one. A new frequency or day restarts the schedule from it; any other
    // edit keeps the anchor, so renaming a monthly expense on the 31st doesn't settle it on the 28th.
    @discardableResult
    func saveRecurring(
        id: UUID?,
        amount: Double,
        name: String,
        categoryKey: String,
        card: String,
        note: String,
        frequency: RecurrenceFrequency,
        nextDueDate: Date?,
        calendar: Calendar = .current
    ) throws -> RecurringExpenseDTO {
        guard Expense.isValidAmount(amount) else { throw RepositoryError.invalidAmount }
        let categoryKey = try resolvedCategoryKey(categoryKey)
        let categories = try categoryIndex()
        let existing = try id.map(existingRecurring)
        let day = Self.noon(nextDueDate ?? existing?.nextDueDate ?? .now, calendar)

        let recurring: RecurringExpense
        if let existing {
            recurring = existing
            if recurring.frequency != frequency || !calendar.isDate(recurring.nextDueDate, inSameDayAs: day) {
                recurring.frequency = frequency
                recurring.startDate = day
                recurring.nextDueDate = day
            }
        } else {
            recurring = RecurringExpense(
                name: name, amount: amount, categoryRawValue: categoryKey,
                frequency: frequency, startDate: day, nextDueDate: day
            )
            modelContext.insert(recurring)
        }
        recurring.name = name
        recurring.amount = amount
        recurring.categoryRawValue = categoryKey
        recurring.card = card
        recurring.note = note
        try commit()
        return RecurringExpenseDTO(recurring, categories: categories)
    }

    func deleteRecurring(id: UUID) throws {
        modelContext.delete(try existingRecurring(id))
        try commit()
    }

    @discardableResult
    func addDueOccurrence(id: UUID, now: Date = .now, calendar: Calendar = .current) throws -> RecurringExpenseDTO {
        let recurring = try existingRecurring(id)
        guard RecurringExpense.isDue(recurring.nextDueDate, now: now, calendar: calendar) else { throw RepositoryError.notDue }
        guard Expense.isValidAmount(recurring.amount) else { throw RepositoryError.invalidAmount }
        let categoryKey = try resolvedCategoryKey(recurring.categoryRawValue)
        let categories = try categoryIndex()

        let expense = Expense(
            amount: recurring.amount,
            name: recurring.name,
            date: recurring.nextDueDate,
            category: .food,
            expenseDescription: recurring.note,
            card: recurring.card
        )
        expense.categoryRawValue = categoryKey
        expense.createdAt = .now
        modelContext.insert(expense)
        recurring.categoryRawValue = categoryKey
        recurring.nextDueDate = recurring.frequency.firstOccurrence(
            after: recurring.nextDueDate, anchor: recurring.startDate, calendar: calendar
        )
        try commit()
        SavedCards.remember(recurring.card)
        return RecurringExpenseDTO(recurring, categories: categories)
    }

    @discardableResult
    func skipDueOccurrence(id: UUID, now: Date = .now, calendar: Calendar = .current) throws -> RecurringExpenseDTO {
        let recurring = try existingRecurring(id)
        guard RecurringExpense.isDue(recurring.nextDueDate, now: now, calendar: calendar) else { throw RepositoryError.notDue }
        let categories = try categoryIndex()
        recurring.nextDueDate = recurring.frequency.firstOccurrence(
            after: recurring.nextDueDate, anchor: recurring.startDate, calendar: calendar
        )
        try commit()
        return RecurringExpenseDTO(recurring, categories: categories)
    }

    private func existingRecurring(_ id: UUID) throws -> RecurringExpense {
        var descriptor = FetchDescriptor<RecurringExpense>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let recurring = try modelContext.fetch(descriptor).first else { throw RepositoryError.notFound }
        return recurring
    }

    func delete(id: PersistentIdentifier) throws {
        modelContext.delete(try existingExpense(id))
        try commit()
    }

    // Not model(for:): for a row deleted elsewhere it returns a fault that traps when read.
    private func existingExpense(_ id: PersistentIdentifier) throws -> Expense {
        var descriptor = FetchDescriptor<Expense>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        guard let expense = try modelContext.fetch(descriptor).first else { throw RepositoryError.notFound }
        return expense
    }

    /// `save()` that leaves the context clean on failure, so a failed write can't leak into the next one.
    private func commit() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}

nonisolated private struct ImportDuplicateKey: Hashable {
    let day: Date
    let amount: String
    let name: String

    init(date: Date, amount: Double, name: String, fractionDigits: Int, calendar: Calendar) {
        self.day = calendar.startOfDay(for: date)
        self.amount = ExpenseCSV.amountString(amount, fractionDigits: fractionDigits)
        self.name = name.searchKey
    }
}
