//
//  DueRecurringCarousel.swift
//  NOIR
//

import SwiftUI

/// The recurring expenses due now, one at a time: swipe sideways for the next one. The dots show how many there are.
struct DueRecurringCarousel: View {
    let items: [RecurringExpenseDTO]
    let busyIDs: Set<UUID>
    let onAdd: (UUID) -> Void
    let onSkip: (UUID) -> Void

    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(items) { recurring in
                        DueRecurringRow(
                            recurring: recurring,
                            isBusy: busyIDs.contains(recurring.id),
                            onAdd: { onAdd(recurring.id) },
                            onSkip: { onSkip(recurring.id) }
                        )
                        .padding()
                        .containerRelativeFrame(.horizontal)
                    }
                }
            }
            .scrollTargetBehavior(.paging)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicators(.hidden)
            // The buttons' shadow reaches past the scroll view; the row itself clips the other pages.
            .scrollClipDisabled()
            // No bounce: overshooting while the last page leaves would strand the scroll position off its page.
            .animation(.smooth, value: items)
            .onScrollGeometryChange(for: Int.self) { geometry in
                Int((geometry.contentOffset.x / max(geometry.containerSize.width, 1)).rounded())
            } action: { _, newPage in
                page = newPage
            }

            if items.count > 1 {
                PageDots(count: items.count, page: page)
                    .padding(.bottom, 14)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// One dot per page, up to ten. With more, ten follow the current page and the ones at an edge that hides pages are
/// smaller, to say that there is more on that side.
struct PageDots: View {
    let count: Int
    let page: Int

    nonisolated static let maxVisible = 10

    nonisolated static func visible(count: Int, page: Int) -> Range<Int> {
        let length = min(count, maxVisible)
        let start = min(max(page - length / 2, 0), count - length)
        return start..<(start + length)
    }

    nonisolated static func scale(of index: Int, in visible: Range<Int>, count: Int) -> CGFloat {
        var distance = Int.max
        if visible.lowerBound > 0 { distance = index - visible.lowerBound }
        if visible.upperBound < count { distance = min(distance, visible.upperBound - 1 - index) }
        return switch distance {
        case 0: 0.4
        case 1: 0.7
        default: 1
        }
    }

    var body: some View {
        let visible = Self.visible(count: count, page: page)

        HStack(spacing: 8) {
            ForEach(visible, id: \.self) { index in
                Circle()
                    .fill(index == page ? Color.primary : Color(.tertiaryLabel))
                    .frame(width: 7, height: 7)
                    .scaleEffect(Self.scale(of: index, in: visible, count: count))
            }
        }
        .animation(.snappy, value: page)
    }
}
