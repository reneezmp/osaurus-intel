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
}
