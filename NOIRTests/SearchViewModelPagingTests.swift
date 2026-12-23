//
//  SearchViewModelPagingTests.swift
//  NOIRTests
//

import Testing
import Foundation
import SwiftData
@testable import NOIR

@MainActor
struct SearchViewModelPagingTests {
    /// One expense a day, "Coffee" and "Taxi" in turn.
    private func makeViewModel(rows: Int) throws -> SearchViewModel {
        let container = try ModelContainer(
            for: Expense.self, CustomCategory.self, BuiltInCategoryOverride.self, RecurringExpense.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        for index in 0..<rows {
            let date = Calendar.current.date(byAdding: .day, value: -index, to: .now)!
            context.insert(Expense(amount: 1, name: index.isMultiple(of: 2) ? "Coffee" : "Taxi", date: date, category: .food))
        }
        try context.save()
        return SearchViewModel(model: container)
    }

    private func count(_ viewModel: SearchViewModel) -> Int {
        viewModel.sections.reduce(0) { $0 + $1.expenses.count }
    }

    private func loadMore(_ viewModel: SearchViewModel) async throws {
        await viewModel.loadMoreIfNeeded(after: try #require(viewModel.sections.last?.expenses.last))
    }

    @Test func searchingTheSameTextAgainKeepsTheLoadedRows() async throws {
        let viewModel = try makeViewModel(rows: 130)
        await viewModel.search("")
        #expect(count(viewModel) == 50)
        try await loadMore(viewModel)
        try await loadMore(viewModel)
        #expect(count(viewModel) == 130)

        await viewModel.search("")
        #expect(count(viewModel) == 130)
    }

    @Test func aNewTextStartsFromTheFirstPage() async throws {
        let viewModel = try makeViewModel(rows: 130)
        await viewModel.search("")
        try await loadMore(viewModel)
        #expect(count(viewModel) == 100)

        await viewModel.search("Coffee")
        #expect(count(viewModel) == 50)
        #expect(viewModel.hasMore)

        try await loadMore(viewModel)
        #expect(count(viewModel) == 65)
        #expect(!viewModel.hasMore)
    }

    @Test func loadingEndsWithTheFirstSearch() async throws {
        let viewModel = try makeViewModel(rows: 0)
        #expect(viewModel.isLoading)
        await viewModel.search("")
        #expect(!viewModel.isLoading)
        #expect(viewModel.sections.isEmpty)
    }
}
