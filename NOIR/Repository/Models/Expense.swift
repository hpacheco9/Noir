//
//  Expense.swift
//  NOIR
//

import Foundation
import SwiftData

@Model
final class Expense {
    // `date`: Home and Dashboard reads are range scans on it, Search sorts by it. No query needs the `createdAt` index
    // any more; it stays because dropping it would migrate every store for no gain.
    #Index<Expense>([\.date], [\.createdAt])

    @Attribute(.unique) var id: UUID
    var amount: Double
    var name: String
    var date: Date
    var categoryRawValue: String
    var expenseDescription: String
    /// When the row was inserted (never edited). The default is what rows from before this property get on migration.
    var createdAt: Date = Date.distantPast
    /// Name of the card that paid; empty = no card.
    var card: String = ""

    // Decimal(Double) traps on infinity; the cap is far above any real expense and keeps cents exact in a Double.
    nonisolated static let maxAmount = 1_000_000_000_000.0

    nonisolated static func isValidAmount(_ amount: Double) -> Bool {
        amount.isFinite && amount > 0 && amount <= maxAmount
    }

    var category: ExpenseCategory {
        get { ExpenseCategory(rawValue: categoryRawValue) ?? .food }
        set { categoryRawValue = newValue.rawValue }
    }

    init(
        id: UUID = UUID(),
        amount: Double,
        name: String,
        date: Date,
        category: ExpenseCategory,
        expenseDescription: String = "",
        card: String = "",
        createdAt: Date = .now,
        latitude: Double? = nil,
        longitude: Double? = nil,
        locationName: String? = nil
    ) {
        self.id = id
        self.amount = amount
        self.name = name
        self.date = date
        self.categoryRawValue = category.rawValue
        self.expenseDescription = expenseDescription
        self.card = card
        self.createdAt = createdAt
    }
}
