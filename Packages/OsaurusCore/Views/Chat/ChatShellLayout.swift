//
//  ChatShellLayout.swift
//  osaurus
//
//  The chat window's column model, computed once per window width: which
//  breakpoint the window is in, whether the sidebar and the context panel
//  are docked beside the content column or float over it, and how wide
//  every column is. Pure so the whole matrix is unit-testable;
//  `ChatContentView` reads it instead of deriving widths inline. Upstream
//  1.x, without the workflow split and the floating File Changes card
//  (Intel keeps its inspector). See docs/INTERFACE_REVAMP_INTEL.md.
//
//  Shell anatomy (left to right): navigation rail, sidebar, content column,
//  context panel. The thread, composer, notices and prompt cards all share
//  the content column's one readable width and one horizontal inset.
//
//  Breakpoints are measured on the space beside the rail:
//
//  - compact (< 760): sidebar and context panel float over the content as
//    dismissible overlays; the content keeps the full width.
//  - regular (760..<1200): sidebar docked (clamped so the content keeps
//    its minimum); the context panel docks too, and the sidebar steps
//    aside when all three cannot fit.
//  - wide (>= 1200): everything docked.
//
//  The widths here are layout geometry, not spacing: the design library's
//  layout assignments resolve to spacing tokens (0...64pt), so column
//  widths and breakpoints live in this one place instead.
//

import SwiftUI

enum ChatShellBreakpoint: String, Sendable, CaseIterable {
    case compact
    case regular
    case wide
}

struct ChatShellLayout: Equatable, Sendable {
    enum PaneMode: Equatable, Sendable {
        case hidden
        case docked
        case overlay
    }

    // MARK: Geometry

    /// Width of the main navigation rail (Chat, Settings).
    static let railWidth: CGFloat = 44
    /// Below this much room beside the rail, side panes stop docking.
    static let compactUpperBound: CGFloat = 760
    /// From this much room beside the rail, every pane docks.
    static let wideLowerBound: CGFloat = 1200
    /// Outer width of the readable column (thread, composer, notices,
    /// prompt cards), side insets included: its content is as wide as the
    /// main window's pages.
    static let readableColumnWidth: CGFloat = readableTextWidth + 2 * columnInset
    /// The content at its widest, insets excluded. Upstream
    /// `MainPageLayout.contentWidth`.
    static let readableTextWidth: CGFloat = 952
    /// Horizontal inset inside the readable column. The thread's bubbles,
    /// the composer card and every notice share these left and right edges.
    /// Intel: 16, the inset the message cells already draw (upstream 20).
    static let columnInset: CGFloat = 16
    /// The content column never docks narrower than this beside the sidebar.
    static let minimumContentWidth: CGFloat = 480
    /// Content column kept readable beside the docked context panel.
    static let minimumContentWidthWithPanel: CGFloat = 440
    /// Content an overlay pane leaves uncovered, so the window still reads
    /// as the chat and a click there dismisses the overlay.
    static let overlayEdgeClearance: CGFloat = 56
    /// Smallest chat window content area the shell is designed for.
    static let minimumWindowSize = CGSize(width: 560, height: 480)
    static let sidebarWidthRange: ClosedRange<CGFloat> = 240...460
    static let contextWidthRange: ClosedRange<CGFloat> = 300...520
    static let defaultContextWidth: CGFloat = 380

    // MARK: Result

    let breakpoint: ChatShellBreakpoint
    let sidebarMode: PaneMode
    /// On-screen sidebar width (docked or overlay); 0 while hidden.
    let sidebarWidth: CGFloat
    let contextMode: PaneMode
    /// On-screen context panel width (docked or overlay); 0 while hidden.
    let contextWidth: CGFloat
    /// The content column: the window less the rail and any docked pane.
    let contentWidth: CGFloat
    /// True when the sidebar was asked for but gave way to the context
    /// panel because all three columns could not fit.
    let sidebarStepsAside: Bool

    init(
        windowWidth: CGFloat,
        sidebarRequested: Bool,
        preferredSidebarWidth: CGFloat,
        contextRequested: Bool,
        preferredContextWidth: CGFloat = ChatShellLayout.defaultContextWidth,
        railWidth: CGFloat = ChatShellLayout.railWidth
    ) {
        let available = max(0, windowWidth - railWidth)
        let breakpoint = Self.breakpoint(forAvailableWidth: available)
        self.breakpoint = breakpoint

        let sidebar = Self.clampSidebarWidth(preferredSidebarWidth)
        let context = Self.clampContextWidth(preferredContextWidth)

        switch breakpoint {
        case .compact:
            let overlayLimit = max(0, available - Self.overlayEdgeClearance)
            sidebarMode = sidebarRequested ? .overlay : .hidden
            sidebarWidth = sidebarRequested ? min(sidebar, overlayLimit) : 0
            contextMode = contextRequested ? .overlay : .hidden
            contextWidth = contextRequested ? min(context, overlayLimit) : 0
            contentWidth = available
            sidebarStepsAside = false
        case .regular, .wide:
            let dockedSidebar = max(
                Self.sidebarWidthRange.lowerBound,
                min(sidebar, available - Self.minimumContentWidth))
            let stepsAside =
                sidebarRequested && contextRequested
                && available < dockedSidebar + Self.minimumContentWidthWithPanel + Self.contextWidthRange.lowerBound
            let showsSidebar = sidebarRequested && !stepsAside
            sidebarMode = showsSidebar ? .docked : .hidden
            sidebarWidth = showsSidebar ? dockedSidebar : 0
            contextMode = contextRequested ? .docked : .hidden
            contextWidth =
                contextRequested
                ? Self.dockedContextWidth(available: available, sidebarWidth: sidebarWidth, preferred: context) : 0
            contentWidth = max(0, available - sidebarWidth - contextWidth)
            sidebarStepsAside = stepsAside
        }
    }

    static func breakpoint(forAvailableWidth available: CGFloat) -> ChatShellBreakpoint {
        if available < compactUpperBound { return .compact }
        if available < wideLowerBound { return .regular }
        return .wide
    }

    static func clampSidebarWidth(_ raw: CGFloat) -> CGFloat {
        min(max(raw, sidebarWidthRange.lowerBound), sidebarWidthRange.upperBound)
    }

    static func clampContextWidth(_ raw: CGFloat) -> CGFloat {
        min(max(raw, contextWidthRange.lowerBound), contextWidthRange.upperBound)
    }

    /// The user's context panel width when it fits, otherwise squeezed to
    /// its floor before the content column gives.
    static func dockedContextWidth(available: CGFloat, sidebarWidth: CGFloat, preferred: CGFloat) -> CGFloat {
        let room = available - sidebarWidth - minimumContentWidthWithPanel
        return min(clampContextWidth(preferred), max(contextWidthRange.lowerBound, room))
    }

    // MARK: Content column

    /// Outer width of the readable column inside the content column.
    var readableWidth: CGFloat { Self.readableWidth(in: contentWidth) }

    /// Composer chips collapse to icons only when the window is compact.
    var usesCompactComposer: Bool { breakpoint == .compact }

    static func readableWidth(in contentWidth: CGFloat) -> CGFloat {
        max(0, min(contentWidth, readableColumnWidth))
    }
}

extension View {
    /// Places a full-width row (a notice, a banner, a prompt card) in the
    /// readable column: the shared inset inside the shared cap, centered,
    /// so it lines up with the thread's bubbles and the composer card.
    func readableColumnRow() -> some View {
        padding(.horizontal, ChatShellLayout.columnInset)
            .frame(maxWidth: ChatShellLayout.readableColumnWidth)
            .frame(maxWidth: .infinity)
    }
}
