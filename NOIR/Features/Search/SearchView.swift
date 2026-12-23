import SwiftUI
import SwiftData

struct SearchView: View {
    @EnvironmentObject private var coordinator: Coordinator
    @State private var viewModel: SearchViewModel

    init(viewModel: SearchViewModel) {
        self.viewModel = viewModel
    }

    @State private var expensePendingDeletion: ExpenseDTO?
    
    var body: some View {
        List {
            content
        }
        .listStyle(.insetGrouped)
        .animation(
            .spring(response: 0.35, dampingFraction: 0.86),
            value: resultIDs
        )
        .searchable(
            text: $viewModel.query,
            prompt: Text(L10n.SearchView.prompt)
        )
        .task(id: viewModel.query) {
            // Waits for a pause in the typing; the next letter cancels this task.
            if !viewModel.query.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            await viewModel.search(viewModel.query)
        }
        .onReceive(NotificationCenter.default.publisher(for: .expensesDidChange)) { _ in
            Task { await viewModel.search(viewModel.query) }
        }
        .alert(Text(L10n.SearchView.errorTitle), isPresented: .init(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button(String(localized: L10n.Shared.ok), role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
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
                Task { await viewModel.delete(id: expense.id) }
            }
        } message: { _ in
            Text(L10n.ExpenseDeletion.message)
        }
    }

    // MARK: - Content
    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        } else if viewModel.sections.isEmpty {
            Section {
                UnavailableView(
                    viewModel.query.isEmpty
                        ? String(localized: L10n.SearchView.emptyTitle)
                        : String(localized: L10n.SearchView.noResultsTitle(viewModel.query)),
                    systemImage: AssetName.System.search,
                    description: viewModel.query.isEmpty
                        ? String(localized: L10n.SearchView.emptyDescription)
                        : String(localized: L10n.SearchView.noResultsDescription)
                )
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .padding(.top, 50)
            }
        } else {
            ForEach(viewModel.sections) { section in
                Section(Self.sectionTitle(for: section.date)) {
                    ForEach(section.expenses) { expense in
                        row(for: expense)
                    }
                }
            }
        }
    }

    private func row(for expense: ExpenseDTO) -> some View {
        ExpenseRow(expense: expense) {
            coordinator.present(MainRoutes.editExpense(expense), mode: .percentage(0.90))
            Haptics.play(.tap)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                expensePendingDeletion = expense
            } label: {
                Image(systemName: AssetName.System.delete)
            }
            .accessibilityLabel(Text(L10n.Shared.delete))
            .tint(.red)
        }
        .transition(
            .asymmetric(
                insertion: .opacity.combined(with: .offset(y: 12)),
                removal: .opacity.combined(with: .scale(scale: 0.96))
            )
        )
        .onAppear {
            Task {
                await viewModel.loadMoreIfNeeded(after: expense)
            }
        }
    }

    private var resultIDs: [PersistentIdentifier] {
        viewModel.sections.flatMap { $0.expenses.map(\.id) }
    }

    // Search covers every year, so a day outside the current one shows its year too.
    static func sectionTitle(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: L10n.SearchView.today) }
        if calendar.isDateInYesterday(date) { return String(localized: L10n.SearchView.yesterday) }
        let style = Date.FormatStyle.dateTime.day().month(.wide)
        return date.formatted(calendar.isDate(date, equalTo: .now, toGranularity: .year) ? style : style.year())
    }
}

#Preview {
    NavigationStack {
        SearchView(
            viewModel: SearchViewModel(model: NOIRApp.sharedModelContainer)
        )
    }
    .environmentObject(Coordinator())
}
