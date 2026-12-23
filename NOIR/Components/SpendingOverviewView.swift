//
//  SpendingChart.swift
//  NOIR
//
//  Created by Henrique Pacheco on 27/07/2026.
//

import SwiftUI
import Charts

struct SpendingOverviewView: View {
    let snapshot: OverviewSnapshot
    let currencyCode: String
    let selectedPeriod: SpendingPeriod

    @State private var selectedLabel: String?
    /// The period whose bars are up. Nil until the card first appears, when they are simply there.
    @State private var shownPeriod: SpendingPeriod?

    /// The snapshot is still the previous period's.
    private var isLoading: Bool { snapshot.period != selectedPeriod }
    private var barsVisible: Bool { !isLoading && (shownPeriod ?? snapshot.period) == snapshot.period }

    private var maxAmount: Double {
        let value = snapshot.points
            .map { NSDecimalNumber(decimal: abs($0.amount)).doubleValue }
            .max() ?? 0
        return Swift.max(value, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.SpendingOverview.totalSpent(for: selectedPeriod))
                    .font(.headline)
                    .foregroundStyle(.secondary)

                Text(verbatim: CurrencyPreference.string(for: abs(snapshot.total), code: currencyCode))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText(value: NSDecimalNumber(decimal: abs(snapshot.total)).doubleValue))
                    .opacity(isLoading ? 0.4 : 1)
                    .animation(.easeInOut(duration: 0.15), value: isLoading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Chart(snapshot.points) { point in
                let amount = NSDecimalNumber(decimal: abs(point.amount)).doubleValue

                BarMark(
                    x: .value(String(localized: L10n.SpendingOverview.chartPeriod), point.label),
                    y: .value(String(localized: L10n.SpendingOverview.chartAmount), barsVisible ? amount : 0),
                    // 30pt bars overlap past ~7 (Year's 12 months, busy days, many years): share the width instead.
                    width: snapshot.points.count > 7 ? .ratio(0.6) : .fixed(30)
                )
                .cornerRadius(6)
                .opacity(barsVisible ? 1 : 0)
                .annotation(position: .top) {
                    if selectedLabel == point.label {
                        Text(verbatim: CurrencyPreference.string(for: point.amount, code: currencyCode))
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.background)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .id(snapshot.period)
            .foregroundStyle(.primary)
            .chartYScale(domain: 0...maxAmount)
            .animation(barsVisible ? .spring(duration: 0.6, bounce: 0.15) : nil, value: barsVisible)
            .chartXSelection(value: $selectedLabel)
            .hapticFeedback(.selection, trigger: selectedLabel) { _, new in new != nil }
            .frame(height: 230)
            .chartXAxis {
                AxisMarks(preset: .aligned) { value in
                    AxisValueLabel {
                        // Initials only on the axis: as x values they repeat (J, J) and would merge bars.
                        if let label = value.as(String.self) {
                            Text(verbatim: snapshot.period == .year ? String(label.prefix(1)).uppercased() : label)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        // Same separators as the amounts: the currency's locale, not the environment's.
                        if let amount = value.as(Double.self) {
                            Text(verbatim: amount.formatted(.number.locale(CurrencyPreference.locale(for: currencyCode))))
                        }
                    }
                }
            }

            BudgetSummaryView(monthTotal: snapshot.monthTotal, currencyCode: currencyCode)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .task(id: snapshot.period) {
            // This also runs when the card scrolls back in or its tab returns: only a new period grows its bars.
            guard shownPeriod != nil else { return shownPeriod = snapshot.period }
            guard shownPeriod != snapshot.period else { return }
            selectedLabel = nil
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.6, bounce: 0.15)) { shownPeriod = snapshot.period }
        }
    }
}

#Preview {
    //SpendingOverviewView(snapshot: ..., currencyCode: "", selectedPeriod: .week)
}
