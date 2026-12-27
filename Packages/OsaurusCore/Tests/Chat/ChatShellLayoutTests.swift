//
//  ChatShellLayoutTests.swift
//  osaurusTests
//
//  The chat shell's column model across a width matrix: the breakpoint,
//  whether each side pane docks or floats, that docked columns add up to
//  the window, that the content column never drops below its floor, and
//  that the thread, composer card and prompt cards share one width.
//

import CoreGraphics
import Foundation
import Testing

@testable import OsaurusCore

struct ChatShellLayoutTests {
    private static let widths: [CGFloat] = [560, 640, 760, 1024, 1199, 1200, 1600, 2400]
    private static let rail = ChatShellLayout.railWidth

    private func layout(
        _ width: CGFloat, sidebar: Bool = true, sidebarWidth: CGFloat = 260, context: Bool = false,
        contextWidth: CGFloat = ChatShellLayout.defaultContextWidth
    ) -> ChatShellLayout {
        ChatShellLayout(
            windowWidth: width, sidebarRequested: sidebar, preferredSidebarWidth: sidebarWidth,
            contextRequested: context, preferredContextWidth: contextWidth)
    }

    @Test("breakpoints are measured on the room beside the rail")
    func breakpoints() {
        #expect(layout(560).breakpoint == .compact)
        #expect(layout(640).breakpoint == .compact)
        #expect(layout(760).breakpoint == .compact, "760 window leaves 716 beside the rail")
        #expect(layout(760 + Self.rail).breakpoint == .regular)
        #expect(layout(1024).breakpoint == .regular)
        #expect(layout(1199 + Self.rail).breakpoint == .regular)
        #expect(layout(1200 + Self.rail).breakpoint == .wide)
        #expect(layout(1600).breakpoint == .wide)
        #expect(layout(2400).breakpoint == .wide)
    }

    @Test("compact: side panes float over the content, which keeps the full width")
    func compactPanesOverlay() {
        for width: CGFloat in [560, 640, 760] {
            let both = layout(width, context: true)
            #expect(both.sidebarMode == .overlay)
            #expect(both.contextMode == .overlay)
            #expect(both.contentWidth == width - Self.rail)
            #expect(both.sidebarWidth <= width - Self.rail - ChatShellLayout.overlayEdgeClearance)
            #expect(both.contextWidth <= width - Self.rail - ChatShellLayout.overlayEdgeClearance)
            #expect(both.sidebarStepsAside == false)

            let closed = layout(width, sidebar: false)
            #expect(closed.sidebarMode == .hidden)
            #expect(closed.sidebarWidth == 0)
            #expect(closed.contextMode == .hidden)
        }
    }

    @Test("docked columns always add up to the window")
    func dockedWidthsSum() {
        for width in Self.widths {
            for sidebar in [false, true] {
                for context in [false, true] {
                    let l = layout(width, sidebar: sidebar, sidebarWidth: 460, context: context, contextWidth: 520)
                    let docked =
                        (l.sidebarMode == .docked ? l.sidebarWidth : 0)
                        + (l.contextMode == .docked ? l.contextWidth : 0)
                    #expect(Self.rail + docked + l.contentWidth == width, "width \(width) sidebar \(sidebar) context \(context)")
                }
            }
        }
    }

    @Test("the content column never docks below its floor")
    func contentFloor() {
        for width in Self.widths where width - Self.rail >= ChatShellLayout.compactUpperBound {
            let sidebarOnly = layout(width, sidebarWidth: 460)
            #expect(sidebarOnly.contentWidth >= ChatShellLayout.minimumContentWidth)
            let withContext = layout(width, sidebarWidth: 460, context: true, contextWidth: 520)
            #expect(withContext.contentWidth >= ChatShellLayout.minimumContentWidthWithPanel)
        }
    }

    @Test("regular: the sidebar steps aside for the context panel only when all three cannot fit")
    func regularStepAside() {
        let tight = layout(760 + Self.rail, sidebarWidth: 260, context: true)
        #expect(tight.sidebarStepsAside)
        #expect(tight.sidebarMode == .hidden)
        #expect(tight.contextMode == .docked)

        let roomy = layout(1100, sidebarWidth: 240, context: true)
        #expect(roomy.sidebarStepsAside == false)
        #expect(roomy.sidebarMode == .docked)
        #expect(roomy.contextMode == .docked)

        let noContext = layout(800 + Self.rail, sidebarWidth: 460)
        #expect(noContext.sidebarMode == .docked)
        #expect(noContext.sidebarWidth == 800 - ChatShellLayout.minimumContentWidth, "clamped to keep the content floor")
    }

    @Test("wide: both panes dock at any stored width")
    func wideDocksEverything() {
        for width: CGFloat in [1200 + Self.rail, 1600, 2400] {
            let l = layout(width, sidebarWidth: 460, context: true, contextWidth: 520)
            #expect(l.sidebarMode == .docked)
            #expect(l.contextMode == .docked)
            #expect(l.sidebarStepsAside == false)
        }
    }

    @Test("thread, composer card and prompt cards share one readable width")
    func sharedReadableColumn() {
        for width in Self.widths {
            for sidebar in [false, true] {
                let l = layout(width, sidebar: sidebar)
                #expect(l.readableWidth <= ChatShellLayout.readableColumnWidth)
                #expect(l.readableWidth <= l.contentWidth)
            }
        }
        #expect(layout(2400).readableWidth == ChatShellLayout.readableColumnWidth)
    }

    @Test("stored widths outside the allowed ranges are clamped")
    func clamping() {
        #expect(ChatShellLayout.clampSidebarWidth(100) == 240)
        #expect(ChatShellLayout.clampSidebarWidth(900) == 460)
        #expect(ChatShellLayout.clampContextWidth(100) == 300)
        #expect(ChatShellLayout.clampContextWidth(900) == 520)
        #expect(layout(2400, sidebarWidth: 900).sidebarWidth == 460)
    }

    @Test("the composer collapses its chips only at the compact breakpoint")
    func compactComposer() {
        #expect(layout(640).usesCompactComposer)
        #expect(layout(1024).usesCompactComposer == false)
        #expect(layout(1600).usesCompactComposer == false)
    }
}
