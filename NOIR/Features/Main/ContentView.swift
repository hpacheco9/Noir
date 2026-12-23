//
//  ContentView.swift
//  NOIR
//

import StoreKit
import SwiftData
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var router: Coordinator
    @AppStorage(CurrencyPreference.storageKey) private var currencyCode = CurrencyPreference.defaultCode
    @Environment(MainViewModel.self) private var viewModel

    @State private var expensePendingDeletion: ExpenseDTO?
    @State private var isErrorPresented = false

    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @State private var reviewTask: Task<Void, Never>?
    @State private var hasCheckedReviewOnLaunch = false

    var body: some View {
        List {
            expenseListContent
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await viewModel.fetchData()
        }
        .listStyle(.insetGrouped)
        .onChange(of: router.sheet == nil) { _, isClosed in
            if isClosed {
                scheduleReviewRequestIfEligible(after: .seconds(2))
            } else {
                cancelReviewRequest()
            }
        }
        .onAppear {
            guard !hasCheckedReviewOnLaunch else { return }
            hasCheckedReviewOnLaunch = true
            scheduleReviewRequestIfEligible(after: .seconds(3))
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                scheduleReviewRequestIfEligible(after: .seconds(3))
            } else {
                cancelReviewRequest()
            }
        }
        .onDisappear { cancelReviewRequest() }
        .onReceive(NotificationCenter.default.publisher(for: .expensesDidChange)) { _ in
            Task { await viewModel.fetchData() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { await viewModel.fetchData() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .recurringDidChange)) { _ in
            Task { await viewModel.loadDue() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .categoriesDidChange)) { _ in
            Task { await viewModel.loadDue() }
        }
        .alert(
            Text(L10n.ExpenseDeletion.title),
            isPresented: Binding(
                get: { expensePendingDeletion != nil },
                set: { if !$0 { expensePendingDeletion = nil } }
            ),
            presenting: expensePendingDeletion
        ) { expense in
            Button(String(localized: L10n.Shared.cancel), role: .cancel) {
                expensePendingDeletion = nil
            }
            Button(String(localized: L10n.Shared.delete), role: .destructive) {
                expensePendingDeletion = nil
                delete(expense)
            }
        } message: { _ in
            Text(L10n.ExpenseDeletion.message)
        }
        .alert(Text(L10n.Categories.errorTitle), isPresented: $isErrorPresented) {
            Button(String(localized: L10n.Shared.ok), role: .cancel) {}
        } message: {
            Text(L10n.Shared.unexpectedError)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ProfileAvatarButton()
            }

            ToolbarItem(placement: .confirmationAction) {
                periodFilterMenu
            }
        }
        .safeAreaInset(edge: .bottom, alignment: .trailing) {
            addExpenseButton
        }
    }

    // MARK: - List content
    @ViewBuilder
    private var expenseListContent: some View {
        switch viewModel.state {
        case .empty:
            dueSection
            emptyStateSection
        case .loaded(let snapshot):
            loadedSections(for: snapshot)
        case .loading:
            loadingSection
        case .failed:
            failedSection
        }
    }

    private var emptyStateSection: some View {
        Section {
            UnavailableView(
                L10n.MainView.emptyTitle,
                systemImage: AssetName.System.transactions,
                description: L10n.MainView.emptyDescription
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .padding(.top, 50)
        }
    }

    @ViewBuilder
    private func loadedSections(for snapshot: OverviewSnapshot) -> some View {
        Section {
            SpendingOverviewView(
                snapshot: snapshot,
                currencyCode: currencyCode,
                selectedPeriod: viewModel.period
            )
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())

        dueSection

        let latestExpenses = snapshot.latest
        if !latestExpenses.isEmpty {
            Section {
                ForEach(latestExpenses) { expense in
                    ExpenseRow(
                        expense: expense,
                        action: {
                            router.present(MainRoutes.editExpense(expense), mode: .percentage(0.90))
                            Haptics.play(.tap)
                        }
                    )
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            expensePendingDeletion = expense
                        } label: {
                            Image(systemName: AssetName.System.delete)
                        }
                        .tint(.red)
                    }
                }
            } header: {
                Text(L10n.MainView.latestTransactions)
            }
        }
    }

    @ViewBuilder
    private var dueSection: some View {
        if !viewModel.dueRecurring.isEmpty {
            Section {
                ForEach(viewModel.dueRecurring) { recurring in
                    DueRecurringRow(
                        recurring: recurring,
                        isBusy: viewModel.processingDue.contains(recurring.id),
                        onAdd: { advanceDue(.success) { try await viewModel.addDue(recurring.id) } },
                        onSkip: { advanceDue(.tap) { try await viewModel.skipDue(recurring.id) } }
                    )
                }
            } header: {
                Text(L10n.Recurring.dueHeader)
            }
        }
    }

    private func advanceDue(_ success: HapticFeedback, _ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                Haptics.play(success)
            } catch {
                Haptics.play(.error)
                isErrorPresented = true
            }
        }
    }

    private func delete(_ expense: ExpenseDTO) {
        Task {
            do {
                try await viewModel.delete(id: expense.id)
            } catch {
                Haptics.play(.error)
                isErrorPresented = true
            }
        }
    }

    private var loadingSection: some View {
        Section {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    private var failedSection: some View {
        Section {
            VStack(spacing: 12) {
                UnavailableView(
                    L10n.Dashboard.errorTitle,
                    systemImage: AssetName.System.warning,
                    description: L10n.Dashboard.errorDescription
                )

                Button(String(localized: L10n.Dashboard.retry)) {
                    Task { await viewModel.fetchData() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .padding(.top, 50)
        }
    }

    // MARK: - Review prompt
    private func scheduleReviewRequestIfEligible(after delay: Duration) {
        cancelReviewRequest()
        let store = ReviewPromptStore()
        let version = AppVersion.current()
        guard store.shouldRequestReview(currentVersion: version) else { return }

        reviewTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled,
                  router.sheet == nil, router.fullScreen == nil,
                  scenePhase == .active,
                  store.shouldRequestReview(currentVersion: version)
            else { return }
            store.markPrompted(version: version)
            requestReview()
        }
    }

    private func cancelReviewRequest() {
        reviewTask?.cancel()
        reviewTask = nil
    }

    // MARK: - Toolbar
    private var periodFilterMenu: some View {
        PeriodMenu(selection: Binding(
            get: { viewModel.period },
            set: { period in withAnimation { viewModel.selectPeriod(period) } }
        ))
    }

    // Black in light mode, white in dark mode.
    private var addExpenseButton: some View {
        Button {
            router.presentAddExpense()
            Haptics.play(.tap)
        } label: {
            Label {
                Text(L10n.AddExpenseView.createTitle)
            } icon: {
                Image(systemName: AssetName.System.add)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .systemBackground))
            }
            .labelStyle(.iconOnly)
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .tint(.primary)
        .padding(.trailing)
        .padding(.bottom, 8)
    }
}

#Preview {
    CoordinatorView {
        ContentView()
            .modelContainer(for: [Expense.self, CustomCategory.self, BuiltInCategoryOverride.self, RecurringExpense.self], inMemory: true)
    }
    .environmentObject(Coordinator())
    .environment(MainViewModel(model: NOIRApp.sharedModelContainer))
}
