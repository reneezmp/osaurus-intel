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

    @Test("In a small window the Settings sidebar floats, and Esc or a click beside it folds it")
    func settingsSidebarFloatsInASmallWindow() {
        let state = makeState()
        state.updateShellBreakpoint(.compact)
        state.showMainSurface(.settings)
        #expect(state.isSettingsSidebarCollapsed)
        #expect(!state.dismissShellOverlay(), "nothing to fold")
        state.toggleSidebar()
        #expect(!state.isSettingsSidebarCollapsed)
        #expect(state.dismissShellOverlay())
        #expect(state.isSettingsSidebarCollapsed)
        state.updateShellBreakpoint(.regular)
        #expect(!state.isSettingsSidebarCollapsed, "the docked choice comes back")
        state.updateShellBreakpoint(.compact)
        state.toggleSidebar()
        state.updateShellBreakpoint(.regular)
        #expect(!state.dismissShellOverlay(), "a docked sidebar is no overlay")

        let icons = SidebarLayout.collapsedWidth
        #expect(SidebarLayout.reservedWidth(sidebarWidth: 240, floats: true, isSearching: false) == icons)
        #expect(SidebarLayout.reservedWidth(sidebarWidth: 240, floats: true, isSearching: true) == 240)
        #expect(SidebarLayout.reservedWidth(sidebarWidth: 240, floats: false, isSearching: false) == 240)
        #expect(SidebarLayout.reservedWidth(sidebarWidth: icons, floats: true, isSearching: false) == icons)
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

    @Test("Clicking through agents reuses one blank tab, and a conversation keeps its own")
    func agentRowsReuseBlankTabs() {
        let state = makeState()
        let other = UUID()
        state.showNewChat(with: other)
        #expect(state.tabs.count == 1)
        #expect(state.agentId == other)
        #expect(state.isShowingNewChat)
        // Typed text is the person's: the tab is kept, and found again.
        state.session.input = "draft"
        let draftTab = state.activeTabId
        state.showNewChat(with: Agent.defaultId)
        #expect(state.tabs.count == 2)
        state.showNewChat(with: other)
        #expect(state.activeTabId == draftTab)
        #expect(state.tabs.count == 2)
        #expect(state.session.input == "draft")
        AgentManager.shared.setActiveAgent(Agent.defaultId)
    }

    @Test("All chats opens History for everyone and outlives a change of agent; one agent's list does not")
    func historyScopes() {
        let state = makeState()
        state.openProjectId = UUID()
        state.showHistory(.everyone, query: "tax")
        #expect(state.openProjectId == nil)
        #expect(state.inspectorPane == .history)
        #expect(state.pendingHistoryQuery == "tax")
        state.showNewChat(with: UUID())
        #expect(state.historyScope == .everyone)
        let picked = UUID()
        state.showHistory(.agent(picked))
        state.showNewChat(with: picked)
        #expect(state.historyScope == .agent(picked))
        state.showNewChat(with: Agent.defaultId)
        #expect(state.historyScope == .tabAgent)
        AgentManager.shared.setActiveAgent(Agent.defaultId)
    }
}
