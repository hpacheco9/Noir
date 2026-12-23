//
//  MainViewModelTests.swift
//  NOIRTests
//

import Testing
import Foundation
import SwiftData
import os
@testable import NOIR

// Drives the view model with injected loaders, so timing and failures are under the test's control and nothing
// touches the store. The chosen period goes to a throwaway `UserDefaults` suite.
final class MainViewModelTests {
    private struct LoadFailure: Error {}

    private let suite = "NOIRTests.main.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    private func makeViewModel(
        period: SpendingPeriod? = nil, _ loader: @escaping MainViewModel.Loader
    ) throws -> MainViewModel {
        if let period { defaults.set(period.rawValue, forKey: MainViewModel.periodStorageKey) }
        let container = try ModelContainer(
            for: Expense.self, CustomCategory.self, BuiltInCategoryOverride.self, RecurringExpense.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return MainViewModel(model: container, loader: loader, defaults: defaults)
    }

    private static func snapshot(_ period: SpendingPeriod, total: Decimal, hasAnyExpenses: Bool = true) -> OverviewSnapshot {
        OverviewSnapshot(
            period: period, points: [], total: total, latest: [], hasAnyExpenses: hasAnyExpenses, monthTotal: 0
        )
    }

    private func loaded(_ viewModel: MainViewModel) -> OverviewSnapshot? {
        if case .loaded(let snapshot) = viewModel.state { snapshot } else { nil }
    }

    private func isLoading(_ viewModel: MainViewModel) -> Bool {
        if case .loading = viewModel.state { true } else { false }
    }

    private func isEmpty(_ viewModel: MainViewModel) -> Bool {
        if case .empty = viewModel.state { true } else { false }
    }

    private func isFailed(_ viewModel: MainViewModel) -> Bool {
        if case .failed = viewModel.state { true } else { false }
    }

    // Runs on a detached task, so a cancelled load really does finish late and has to be dropped by the request id
    // or the cancellation check, not by waking up early.
    private static func uncancellableSleep(_ milliseconds: Int) async {
        await Task.detached { try? await Task.sleep(for: .milliseconds(milliseconds)) }.value
    }

    private func waitUntil(_ condition: () -> Bool) async {
        var attempts = 0
        while !condition(), attempts < 500 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
        if !condition() { Issue.record("Timed out waiting for the loader to be called") }
    }

    // MARK: Failures

    @Test func aFailedFirstLoadShowsTheFailedState() async throws {
        let viewModel = try makeViewModel { _, _ in throw LoadFailure() }
        #expect(isLoading(viewModel))

        await viewModel.fetchData()

        #expect(isFailed(viewModel))
    }

    @Test func aFailedRetryStaysFailed() async throws {
        let viewModel = try makeViewModel { _, _ in throw LoadFailure() }
        await viewModel.fetchData()
        await viewModel.fetchData()
        #expect(isFailed(viewModel))
    }

    @Test func retryShowsLoadingWhileItRunsThenTheData() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let viewModel = try makeViewModel { period, _ in
            let call = calls.withLock { count -> Int in count += 1; return count }
            if call == 1 { throw LoadFailure() }
            await Self.uncancellableSleep(100)
            return Self.snapshot(period, total: 6)
        }
        await viewModel.fetchData()
        #expect(isFailed(viewModel))

        let retry = Task { await viewModel.fetchData() }
        await waitUntil { calls.withLock { $0 } == 2 }
        #expect(isLoading(viewModel))

        await retry.value
        #expect(loaded(viewModel)?.total == 6)
    }

    @Test func aReloadFailureAfterSuccessKeepsTheData() async throws {
        let shouldFail = OSAllocatedUnfairLock(initialState: false)
        let viewModel = try makeViewModel { period, _ in
            if shouldFail.withLock({ $0 }) { throw LoadFailure() }
            return Self.snapshot(period, total: 5)
        }
        await viewModel.fetchData()
        let before = try #require(loaded(viewModel))

        shouldFail.withLock { $0 = true }
        await viewModel.fetchData()

        #expect(loaded(viewModel) == before)
        #expect(!isFailed(viewModel))
    }

    @Test func aReloadFailureAfterAnEmptyResultStaysEmpty() async throws {
        let shouldFail = OSAllocatedUnfairLock(initialState: false)
        let viewModel = try makeViewModel { period, _ in
            if shouldFail.withLock({ $0 }) { throw LoadFailure() }
            return Self.snapshot(period, total: 0, hasAnyExpenses: false)
        }
        await viewModel.fetchData()
        #expect(isEmpty(viewModel))

        shouldFail.withLock { $0 = true }
        await viewModel.fetchData()

        #expect(isEmpty(viewModel))
    }

    // The total on screen must never sit under another period's title.
    @Test func aFailedPeriodSwitchGoesBackToThePeriodOnScreen() async throws {
        let viewModel = try makeViewModel(period: .week) { period, _ in
            if period == .month { throw LoadFailure() }
            return Self.snapshot(period, total: 8)
        }
        await viewModel.fetchData()

        viewModel.selectPeriod(.month)
        #expect(viewModel.period == .month)
        await waitUntil { viewModel.period == .week }

        #expect(loaded(viewModel)?.period == .week)
        #expect(loaded(viewModel)?.total == 8)
        #expect(defaults.string(forKey: MainViewModel.periodStorageKey) == "week")
    }

    // MARK: Chosen period

    @Test func theChosenPeriodIsKeptAndJunkFallsBackToToday() throws {
        let loader: MainViewModel.Loader = { period, _ in Self.snapshot(period, total: 1) }
        let first = try makeViewModel(loader)
        #expect(first.period == .day)

        first.selectPeriod(.allTime)
        #expect(defaults.string(forKey: MainViewModel.periodStorageKey) == "allTime")
        #expect(try makeViewModel(loader).period == .allTime)

        defaults.set("decade", forKey: MainViewModel.periodStorageKey)
        #expect(try makeViewModel(loader).period == .day)
    }

    // MARK: Stale requests

    @Test func aStaleFailureDoesNotOverwriteANewerSuccess() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let viewModel = try makeViewModel(period: .week) { period, _ in
            calls.withLock { $0 += 1 }
            if period == .week {
                await Self.uncancellableSleep(100)
                throw LoadFailure()
            }
            return Self.snapshot(period, total: 2)
        }
        let stale = Task { await viewModel.fetchData() }    // week: slow failure
        await waitUntil { calls.withLock { $0 } == 1 }
        viewModel.selectPeriod(.month)                      // month: fast success
        await waitUntil { loaded(viewModel)?.period == .month }

        await stale.value                                   // the stale failure has landed
        #expect(loaded(viewModel)?.period == .month)
        #expect(loaded(viewModel)?.total == 2)
    }

    @Test func aStaleFailureDoesNotFailAPendingLoad() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let viewModel = try makeViewModel(period: .week) { period, _ in
            calls.withLock { $0 += 1 }
            if period == .week {
                await Self.uncancellableSleep(50)
                throw LoadFailure()
            }
            await Self.uncancellableSleep(400)
            return Self.snapshot(period, total: 3)
        }
        let stale = Task { await viewModel.fetchData() }    // week: failure after 50 ms
        await waitUntil { calls.withLock { $0 } == 1 }
        viewModel.selectPeriod(.month)                      // month: success after 400 ms
        await waitUntil { calls.withLock { $0 } == 2 }

        await stale.value
        #expect(isLoading(viewModel))                       // still waiting for the newer request

        await waitUntil { loaded(viewModel) != nil }
        #expect(loaded(viewModel)?.total == 3)
    }
}
