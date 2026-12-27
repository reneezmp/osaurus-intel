//
//  MainSurfaceTests.swift
//  osaurusTests
//
//  The main window's destinations (docs/INTERFACE_REVAMP_INTEL.md): Settings
//  covers the chat without touching it, and chat shortcuts stay with the chat.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Main window destinations", .serialized)
@MainActor
struct MainSurfaceTests {
    private func makeState() -> ChatWindowState {
        ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
    }

    @Test("A window opens on Chat, and Settings leaves its tabs alone")
    func settingsKeepsTheChat() {
        let state = makeState()
        #expect(state.mainSurface == .chat)
        let tab = state.activeTabId
        let session = ObjectIdentifier(state.session)
        state.showMainSurface(.settings)
        #expect(!state.isChatOnScreen)
        state.showMainSurface(.chat)
        #expect(state.isChatOnScreen)
        #expect(state.activeTabId == tab)
        #expect(ObjectIdentifier(state.session) == session)
    }

    @Test("Find and the message field belong to the visible chat")
    func chatShortcutsIgnoreSettings() {
        let state = makeState()
        state.showMainSurface(.settings)
        let composer = state.composerFocusRequestID
        state.showFindBar()
        state.focusComposer()
        #expect(!state.isFindBarVisible)
        #expect(state.composerFocusRequestID == composer)
        #expect(!state.stopActiveRun())
    }

    @Test("The sidebar button folds the sidebar on screen")
    func sidebarToggleFollowsTheDestination() {
        let state = makeState()
        let chatSidebar = state.showSidebar
        state.showMainSurface(.settings)
        state.toggleSidebar()
        #expect(state.isSettingsSidebarCollapsed)
        #expect(state.showSidebar == chatSidebar)
        let request = state.settingsSearchFocusRequestID
        state.focusSettingsSearch()
        #expect(!state.isSettingsSidebarCollapsed)
        #expect(state.settingsSearchFocusRequestID != request)
    }

    @Test("A new chat made behind Settings, such as after deleting data, stays behind it")
    func backgroundChatChangesKeepSettings() {
        let state = makeState()
        state.showMainSurface(.settings)
        state.newTab()
        #expect(state.mainSurface == .settings)
    }

    @Test("Only one window shows Settings")
    func oneSettingsAtATime() {
        let first = makeState()
        let second = makeState()
        ChatWindowManager.shared.withRegisteredWindowStateForTesting(first) {
            ChatWindowManager.shared.withRegisteredWindowStateForTesting(second) {
                first.showMainSurface(.settings)
                second.showMainSurface(.settings)
                #expect(first.mainSurface == .chat)
                #expect(second.mainSurface == .settings)
            }
        }
    }
}
