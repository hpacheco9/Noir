//
//  SearchSectionTitleTests.swift
//  NOIRTests
//

import Testing
import Foundation
@testable import NOIR

struct SearchSectionTitleTests {
    private let calendar = Calendar.current

    // Six months away from now, so it is never today or yesterday.
    private func day(yearsAgo: Int) throws -> Date {
        let now = calendar.dateComponents([.year, .month], from: .now)
        let year = try #require(now.year) - yearsAgo
        let month = (try #require(now.month) + 5) % 12 + 1
        return try #require(calendar.date(from: DateComponents(year: year, month: month, day: 15)))
    }

    @Test func todayAndYesterdayAreNamed() throws {
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: .now))
        #expect(SearchView.sectionTitle(for: .now) == String(localized: L10n.SearchView.today))
        #expect(SearchView.sectionTitle(for: yesterday) == String(localized: L10n.SearchView.yesterday))
    }

    @Test func onlyADayInAnotherYearShowsItsYear() throws {
        let thisYear = try day(yearsAgo: 0), lastYear = try day(yearsAgo: 1)
        #expect(SearchView.sectionTitle(for: lastYear).contains(lastYear.formatted(.dateTime.year())))
        #expect(!SearchView.sectionTitle(for: thisYear).contains(thisYear.formatted(.dateTime.year())))
    }
}
