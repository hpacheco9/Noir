//
//  OverviewSnapshot.swift
//  NOIR
//

import Foundation

/// Everything the home screen shows for one selected period, computed off the main thread.
nonisolated struct OverviewSnapshot: Sendable, Equatable {
    let period: SpendingPeriod
    let points: [SpendingDataPoint]
    let total: Decimal
    let latest: [ExpenseDTO]
    let hasAnyExpenses: Bool
    let monthTotal: Decimal

    nonisolated init(period: SpendingPeriod, points: [SpendingDataPoint], total: Decimal,
                     latest: [ExpenseDTO], hasAnyExpenses: Bool, monthTotal: Decimal) {
        self.period = period
        self.points = points
        self.total = total
        self.latest = latest
        self.hasAnyExpenses = hasAnyExpenses
        self.monthTotal = monthTotal
    }
}
