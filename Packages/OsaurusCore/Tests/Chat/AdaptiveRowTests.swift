import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

/// Intel: rows whose controls move below the text in a narrow window
/// (docs/INTEL_NARROW_WINDOW.md).
@MainActor
@Suite("Adaptive rows")
struct AdaptiveRowTests {
    private func height(at width: CGFloat, controls: Int = 1) -> CGFloat {
        let row = AdaptiveRow(controlSpacing: 8) {
            Color.clear.frame(height: 20)
        } trailing: {
            ForEach(0 ..< controls, id: \.self) { _ in Color.clear.frame(width: 100, height: 30) }
        }
        let host = NSHostingView(rootView: row.frame(width: width).fixedSize())
        return host.fittingSize.height
    }

    @Test func controlsStayBesideTheTextWhenThereIsRoom() {
        #expect(height(at: 600) == 30)
    }

    @Test func controlsGoBelowTheTextWhenTight() {
        // 20 of text, a gap of 10, 30 of controls.
        #expect(height(at: 250) == 60)
    }

    @Test func controlsBelowTheTextWrap() {
        // 250 holds two of the three: 20 + 10 + 30 + 8 + 30.
        #expect(height(at: 250, controls: 3) == 98)
    }

    private func size(_ view: some View) -> CGSize {
        NSHostingView(rootView: view.fixedSize()).fittingSize
    }

    private var tagged: some View {
        NameWithTags {
            Color.clear.frame(width: 100, height: 20)
        } tags: {
            Color.clear.frame(width: 50, height: 10)
            Color.clear.frame(width: 50, height: 10)
        }
    }

    @Test func tagsFollowTheNameAndWrapBelowIt() {
        // 100 + 6 + 50 + 6 + 50, no wider than that.
        #expect(size(tagged) == CGSize(width: 212, height: 20))
        #expect(size(tagged.frame(width: 212)).height == 20)
        // Name, a gap of 4, then both tags on one line or on two.
        #expect(size(tagged.frame(width: 150)).height == 34)
        #expect(size(tagged.frame(width: 100)).height == 50)
    }

    @Test func aRowWithoutControlsIsItsText() {
        let row = BesideOrBelow(leadingWidth: 200) { Color.clear.frame(height: 20) }
        #expect(size(row.frame(width: 100)) == CGSize(width: 100, height: 20))
    }

    @Test func tilesGoTwoToALineWhenTight() {
        let tiles = EvenTiles {
            ForEach(0 ..< 4, id: \.self) { Color.clear.frame(width: $0 == 1 ? 120 : 80, height: 50) }
        }
        // Four of the widest and three gaps.
        #expect(size(tiles) == CGSize(width: 510, height: 50))
        #expect(size(tiles.frame(width: 510)).height == 50)
        #expect(size(tiles.frame(width: 500)).height == 110)
    }

    private final class Builds { var count = 0 }

    private struct Counted: View {
        let builds: Builds
        var body: some View {
            builds.count += 1
            return Color.clear.frame(width: 40, height: 10)
        }
    }

    /// Nested `ViewThatFits` built and measured every version of a row.
    @Test func everyViewIsBuiltOnce() {
        for width: CGFloat in [200, 600] {
            let builds = Builds()
            let row = AdaptiveRow(controlSpacing: 8) {
                NameWithTags { Color.clear.frame(width: 100, height: 20) } tags: { Counted(builds: builds) }
            } trailing: {
                Color.clear.frame(width: 100, height: 30)
            }
            let host = NSHostingView(rootView: row.frame(width: width))
            host.frame = NSRect(x: 0, y: 0, width: width, height: 200)
            host.layoutSubtreeIfNeeded()
            #expect(builds.count == 1)
        }
    }
}
