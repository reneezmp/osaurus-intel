import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

/// Intel: tab rows that fit the window without `ViewThatFits`
/// (docs/ROSY_BUILD_114_RESULTS.md).
@MainActor
@Suite("Sideways scrolling rows")
struct SidewaysScrollTests {
    private func size(_ view: some View) -> CGSize {
        NSHostingView(rootView: view.fixedSize()).fittingSize
    }

    private final class Measured { var width: CGFloat = 0 }

    /// The width a tab row of 300 takes of what it is offered.
    private func scrollWidth(offered: CGFloat) -> CGFloat {
        let measured = Measured()
        let host = NSHostingView(
            rootView: SidewaysScroll { Color.clear.frame(width: 300, height: 30) }
                .background(
                    GeometryReader { proxy -> Color in
                        measured.width = proxy.size.width
                        return Color.clear
                    }
                )
                .frame(width: offered, height: 30))
        host.frame = NSRect(x: 0, y: 0, width: offered, height: 30)
        host.layoutSubtreeIfNeeded()
        return measured.width
    }

    @Test func aRowIsNoWiderThanItsContent() {
        #expect(scrollWidth(offered: 600) == 300)
        #expect(scrollWidth(offered: 200) == 200)
        #expect(size(SidewaysScroll { Color.clear.frame(width: 300, height: 30) }) == CGSize(width: 300, height: 30))
    }

    private func height(at width: CGFloat, hasSearch: Bool = true) -> CGFloat {
        size(
            BesideOrBelow {
                SidewaysScroll { Color.clear.frame(width: 300, height: 30) }
                if hasSearch { Color.clear.frame(width: 200, height: 28) }
            }
            .frame(width: width)
        ).height
    }

    @Test func theSecondViewGoesBelowWhenTight() {
        #expect(height(at: 512) == 30)
        #expect(height(at: 511) == 68)
        #expect(height(at: 200, hasSearch: false) == 30)
    }

    /// One copy of every tab, whatever the width.
    @Test func tabsAreBuiltOnce() {
        func scrollViews(in view: NSView) -> Int {
            (view is NSScrollView ? 1 : 0) + view.subviews.reduce(0) { $0 + scrollViews(in: $1) }
        }
        for width: CGFloat in [200, 900] {
            let host = NSHostingView(
                rootView: AnimatedTabSelector(selection: .constant(ServerTab.overview)).frame(width: width))
            host.frame = NSRect(x: 0, y: 0, width: width, height: 60)
            host.layoutSubtreeIfNeeded()
            #expect(scrollViews(in: host) == 1)
        }
    }
}
