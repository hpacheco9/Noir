//
//  BudgetSummaryView.swift
//  NOIR
//

import SwiftUI

struct BudgetSummaryView: View {
    let monthTotal: Decimal
    let currencyCode: String

    @AppStorage(OnboardingStorage.monthlyBudgetKey) private var budget = 0.0

    var body: some View {
        if let progress = BudgetProgress(total: monthTotal, budget: budget) {
            Text(message(for: progress))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(progress.isOver ? Color.overBudget : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func message(for progress: BudgetProgress) -> LocalizedStringResource {
        if progress.isOver {
            return L10n.BudgetSummary.over(whole(progress.wholeOver.doubleValue))
        }
        return L10n.BudgetSummary.left(whole(progress.wholeLeft.doubleValue), of: whole(budget))
    }

    private func whole(_ amount: Double) -> String {
        CurrencyPreference.wholeString(for: amount, code: currencyCode)
    }
}
