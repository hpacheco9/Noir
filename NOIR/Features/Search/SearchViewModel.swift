import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class SearchViewModel {
    struct DaySection: Identifiable {
        let date: Date
        let expenses: [ExpenseDTO]

        var id: Date { date }
    }

    let repository: ExpenseRepositoryProvider
    let pageSize = 50

    var query = ""

    private(set) var sections: [DaySection] = []
    /// True only until the first search ends, so the list doesn't open on the empty state.
    private(set) var isLoading = true
    private(set) var hasMore = true
    var errorMessage: String?

    private var loadedExpenses: [ExpenseDTO] = []
    private var loadedQuery = ""
    private var isLoadingMore = false
    private var requestID = UUID()
    private let calendar: Calendar

    typealias Deleter = @Sendable (PersistentIdentifier) async throws -> Void
    private let deleteExpense: Deleter

    init(model: ModelContainer, calendar: Calendar = .current, deleter: Deleter? = nil) {
        let repository = ExpenseRepositoryProvider(container: model)
        self.repository = repository
        self.deleteExpense = deleter ?? { id in
            try await repository.perform { try await $0.delete(id: id) }
        }
        self.calendar = calendar
    }

    /// A new text starts from the first page. The same text (back on the tab, an expense changed) reloads as many
    /// rows as were loaded, so the list keeps its place.
    func search(_ text: String) async {
        let id = UUID()
        requestID = id
        isLoadingMore = false
        errorMessage = nil
        let limit = text == loadedQuery ? max(loadedExpenses.count, pageSize) : pageSize

        do {
            let expenses = try await repository.perform { try await $0.fetchPage(query: text, offset: 0, limit: limit) }
            guard requestID == id else { return }
            isLoading = false
            loadedQuery = text
            loadedExpenses = expenses
            hasMore = expenses.count == limit
            rebuildSections()
        } catch {
            guard requestID == id else { return }
            isLoading = false
            loadedExpenses = []
            sections = []
            errorMessage = error.localizedDescription
        }
    }

    func loadMoreIfNeeded(after expense: ExpenseDTO) async {
        guard loadedExpenses.last?.id == expense.id, hasMore, !isLoading, !isLoadingMore else { return }

        let id = requestID
        let query = loadedQuery
        let offset = loadedExpenses.count
        isLoadingMore = true
        defer { if requestID == id { isLoadingMore = false } }

        do {
            let expenses = try await repository.perform { [pageSize] in
                try await $0.fetchPage(query: query, offset: offset, limit: pageSize)
            }
            guard requestID == id else { return }
            let existingIDs = Set(loadedExpenses.map(\.id))
            loadedExpenses.append(contentsOf: expenses.filter { !existingIDs.contains($0.id) })
            hasMore = expenses.count == pageSize
            rebuildSections()
        } catch {
            guard requestID == id else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Removes the row at once (so the swipe animates), deletes it, then tells every screen (Home, Dashboard, and
    /// this search, which re-runs the query). On failure the query is re-run to bring the row back.
    func delete(id: PersistentIdentifier) async {
        loadedExpenses.removeAll { $0.id == id }
        rebuildSections()

        do {
            try await deleteExpense(id)
            // `object: self` still reaches every `object: nil` listener; it lets a test tell this post apart.
            NotificationCenter.default.post(name: .expensesDidChange, object: self)
        } catch {
            await search(loadedQuery)
            errorMessage = error.localizedDescription
        }
    }

    private func rebuildSections() {
        let grouped = Dictionary(grouping: loadedExpenses) { expense in
            calendar.startOfDay(for: expense.date)
        }

        sections = grouped.keys.sorted(by: >).map { date in
            // Rows arrive newest first and grouping keeps that order.
            DaySection(date: date, expenses: grouped[date] ?? [])
        }
    }
}
