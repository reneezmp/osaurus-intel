//
//  ChatWindowSessionOwnershipTests.swift
//  osaurusTests
//
//  Upstream 979d53b40, Intel adaptation: a saved conversation has one
//  mutable window owner. Opening it from another window must reveal the
//  owner instead of hydrating a competing copy that could overwrite saves.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct ChatWindowSessionOwnershipTests {

    @Test
    func openSessionRoutesToItsOwningWindow() {
        let sessionId = UUID()
        let owner = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
        owner.session.sessionId = sessionId

        ChatWindowManager.shared.withRegisteredWindowStateForTesting(owner) {
            #expect(
                ChatWindowManager.shared.revealOpenSession(sessionId, showImmediately: false)
                    == owner.windowId
            )
            // The owner itself is never treated as a competing copy.
            #expect(
                ChatWindowManager.shared.revealOpenSession(
                    sessionId, excludingWindowId: owner.windowId, showImmediately: false
                ) == nil
            )
            #expect(ChatWindowManager.shared.revealOpenSession(UUID(), showImmediately: false) == nil)
        }
    }

    @Test
    func secondWindowDoesNotLoadACopyOfAnOwnedSession() {
        let sessionId = UUID()
        let owner = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
        owner.session.sessionId = sessionId
        let other = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
        let otherBefore = other.session.sessionId

        var data = ChatSessionData(id: sessionId, selectedModel: nil, agentId: Agent.defaultId)
        data.title = "Owned"
        ChatWindowManager.shared.withRegisteredWindowStateForTesting(owner) {
            other.loadSession(data)
        }
        #expect(other.session.sessionId == otherBefore)
        #expect(owner.session.sessionId == sessionId)
    }

    /// "Open in New Window" on a chat this window already shows must hand it
    /// over, not just refocus the tab here (upstream #3440).
    @Test(arguments: [false, true])
    func releaseTabHandsTheConversationOver(hasSibling: Bool) async throws {
        try await ChatHistoryTestStorage.run {
            let stored = ChatSessionData(
                id: UUID(), title: "Move me",
                turns: [
                    ChatTurnData(from: ChatTurn(role: .user, content: "Question")),
                    ChatTurnData(from: ChatTurn(role: .assistant, content: "Answer")),
                ], agentId: Agent.defaultId
            )
            ChatSessionsManager.shared.save(stored)
            let owner = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId, sessionData: stored)
            if hasSibling {
                owner.newTab()
                owner.focusTab(forSessionId: stored.id)
            }

            ChatWindowManager.shared.withRegisteredWindowStateForTesting(owner) {
                #expect(owner.releaseTab(forSessionId: stored.id))
                #expect(!owner.tabSessions.contains { $0.sessionId == stored.id })
                #expect(owner.tabs.count == 1, "the last tab is replaced by a blank chat, a sibling takes over")
                #expect(ChatWindowManager.shared.revealOpenSession(stored.id, showImmediately: false) == nil)
                let persisted = ChatSessionsManager.shared.session(for: stored.id)
                #expect(persisted?.turns.map(\.content) == ["Question", "Answer"])
                owner.cleanup()
            }
            ChatSessionsManager.shared.delete(id: stored.id)
        }
    }

    @Test func releaseTabKeepsABlankChat() async throws {
        try await ChatHistoryTestStorage.run {
            let owner = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
            let id = UUID()
            owner.session.sessionId = id
            #expect(!owner.releaseTab(forSessionId: id))
            #expect(owner.session.sessionId == id)
            owner.cleanup()
        }
    }

    /// A delete from any surface moves every window off the chat (#3467), so a
    /// later save from another window can't recreate the row.
    @Test func deleteSessionDetachesEveryWindow() async throws {
        try await ChatHistoryTestStorage.run {
            let stored = ChatSessionData(
                id: UUID(), title: "Delete me",
                turns: [ChatTurnData(from: ChatTurn(role: .user, content: "gone"))],
                agentId: Agent.defaultId
            )
            ChatSessionsManager.shared.save(stored)
            let first = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
            first.session.sessionId = stored.id
            let second = ChatWindowState(windowId: UUID(), agentId: Agent.defaultId)
            second.session.sessionId = stored.id

            ChatWindowManager.shared.withRegisteredWindowStateForTesting(first) {
                ChatWindowManager.shared.withRegisteredWindowStateForTesting(second) {
                    ChatWindowManager.shared.deleteSession(id: stored.id)
                    #expect(!first.tabSessions.contains { $0.sessionId == stored.id })
                    #expect(!second.tabSessions.contains { $0.sessionId == stored.id })
                    #expect(ChatSessionsManager.shared.session(for: stored.id) == nil)
                    second.cleanup()
                }
                first.cleanup()
            }
        }
    }
}
