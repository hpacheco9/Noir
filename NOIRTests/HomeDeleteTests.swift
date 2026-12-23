//
//  HomeDeleteTests.swift
//  NOIRTests
//

import Testing
import Foundation
import SwiftData
@testable import NOIR

struct HomeDeleteTests {
    // Home shows an alert for it, so the error has to reach the view.
    @Test func deletingAnExpenseThatIsGoneThrows() async throws {
        let container = try ModelContainer(
            for: Expense.self, CustomCategory.self, BuiltInCategoryOverride.self, RecurringExpense.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let expense = Expense(amount: 10, name: "gone", date: .now, category: .food)
        context.insert(expense)
        try context.save()
        let id = expense.persistentModelID
        context.delete(expense)
        try context.save()

        let viewModel = MainViewModel(model: container)
        await #expect(throws: RepositoryError.notFound) { try await viewModel.delete(id: id) }
    }
}
