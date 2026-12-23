//
//  PageDotsTests.swift
//  NOIRTests
//

import Testing
import Foundation
@testable import NOIR

struct PageDotsTests {
    private func scales(count: Int, page: Int) -> [CGFloat] {
        let visible = PageDots.visible(count: count, page: page)
        return visible.map { PageDots.scale(of: $0, in: visible, count: count) }
    }

    @Test(arguments: [2, 10])
    func upToTenPagesShowEveryDotAtFullSize(count: Int) {
        for page in 0..<count {
            #expect(PageDots.visible(count: count, page: page) == 0..<count)
            #expect(scales(count: count, page: page).allSatisfy { $0 == 1 })
        }
    }

    @Test func onlyTheSideWithMorePagesShrinks() {
        let first = scales(count: 24, page: 0)
        #expect(first == [1, 1, 1, 1, 1, 1, 1, 1, 0.7, 0.4])
        #expect(scales(count: 24, page: 23) == first.reversed())
        #expect(scales(count: 24, page: 12) == [0.4, 0.7, 1, 1, 1, 1, 1, 1, 0.7, 0.4])
    }

    // The current page must never be one of the small dots, whichever way the user is going.
    @Test func theCurrentPageIsAlwaysVisibleAtFullSize() {
        for count in 11...30 {
            for page in 0..<count {
                let visible = PageDots.visible(count: count, page: page)
                #expect(visible.count == PageDots.maxVisible)
                #expect(visible.contains(page))
                #expect(PageDots.scale(of: page, in: visible, count: count) == 1, "\\(page) of \\(count)")
            }
        }
    }
}
