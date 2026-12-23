//
//  SpendingDataPoint.swift
//  NOIR
//

import Foundation

nonisolated struct SpendingDataPoint: Identifiable, Equatable, Sendable {
    let label: String
    let date: Date
    let amount: Decimal

    var id: Date { date }
}
