//
//  SettingsMainDestination.swift
//  osaurus
//
//  Settings as a destination of the main window, beside Chat: its sidebar
//  takes the column the chat sidebar uses (same width and resize handle).
//  Upstream 1.x `SettingsMainDestination`.
//

import SwiftUI

struct SettingsMainDestination: View {
    @ObservedObject var windowState: ChatWindowState

    /// The chat sidebar's own width, so switching destinations never moves
    /// the column's edge.
    @AppStorage("chatSidebarWidth") private var storedSidebarWidth: Double = 240
    @State private var liveSidebarWidth: Double?

    var body: some View {
        let range = ChatContentView.sidebarWidthRange
        let width = min(max(liveSidebarWidth ?? storedSidebarWidth, range.lowerBound), range.upperBound)
        ManagementView(
            column: SidebarNavigationColumn(
                topInset: windowState.titlebarInset,
                expandedWidth: CGFloat(width),
                isCollapsed: windowState.isSettingsSidebarCollapsed,
                floats: windowState.shellBreakpoint == .compact,
                onDismiss: { [weak windowState] in
                    guard let windowState else { return }
                    withAnimation(windowState.theme.animationQuick()) { _ = windowState.dismissShellOverlay() }
                },
                resizeHandle: AnyView(
                    ColumnResizeHandle(
                        edge: .trailing, range: range,
                        storedWidth: $storedSidebarWidth, liveWidth: $liveSidebarWidth)
                ),
                searchFocusRequest: windowState.settingsSearchFocusRequestID
            )
        )
        .environmentObject(AppDelegate.shared?.updater ?? Self.fallbackUpdater)
        // ServerView and IdentityView read the shared server.
        .environmentObject(ServerController.shared)
        .withoutWindowSizeDemands()
    }

    /// Only for a view tree without an app delegate (tests).
    private static let fallbackUpdater = UpdaterViewModel()
}

extension View {
    /// Fills the space it is given and asks the window for nothing.
    ///
    /// The main window takes its minimum size from its SwiftUI content, which
    /// AppKit measures at zero width. Wrapping text with a vertical
    /// `fixedSize` then answers one letter per line, and the window grew to
    /// 2,759 points, off the screen (2026-12-27). The chat's own frame
    /// states the window's real minimum.
    func withoutWindowSizeDemands() -> some View {
        frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }
}
