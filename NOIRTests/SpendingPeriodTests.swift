//
//  SpendingPeriodTests.swift
//  NOIRTests
//

import Testing
import Foundation
@testable import NOIR

struct SpendingPeriodTests {
    @Test(arguments: SpendingPeriod.allCases)
    func rawValueRoundTrips(period: SpendingPeriod) {
        #expect(SpendingPeriod(rawValue: period.rawValue) == period)
    }

    @Test(arguments: SpendingPeriod.allCases)
    func rawValueIsTheCaseName(period: SpendingPeriod) {
        #expect(period.rawValue == "\(period)")
    }

    @Test func caseNameCheckFiresWhenRawValueDrifts() {
        enum Drifted: String { case day = "d" }
        #expect(Drifted.day.rawValue != "\(Drifted.day)")
    }

    @Test func unknownRawValueIsNotAPeriod() {
        #expect(SpendingPeriod(rawValue: "decade") == nil)
        #expect(SpendingPeriod(rawValue: "") == nil)
    }
}
