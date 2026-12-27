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
    }

    /// Only for a view tree without an app delegate (tests).
    private static let fallbackUpdater = UpdaterViewModel()
}
