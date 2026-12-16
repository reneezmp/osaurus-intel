//
//  ChatSessionsManagerDeleteAllTests.swift
//  osaurusTests
//
//  Pins the ownership contract of `ChatSessionsManager.deleteAll(for:)`,
//  the bulk wipe behind the agent detail "Delete All Data" card and agent
//  deletion (upstream #2355). Unlike `sessions(for:)`, where the Default
//  agent means "show everything", the wipe matches strictly: a per-agent
//  wipe removes only that agent's sessions, and a Default-agent wipe removes
//  only its own and unowned (nil-agent) sessions, never another agent's
//  history. Runs entirely in `ChatHistoryTestStorage`'s temp root.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ChatSessionsManagerDeleteAllTests {

    private func make(agent: UUID?) -> ChatSessionData {
        ChatSessionData(id: UUID(), selectedModel: nil, agentId: agent)
    }

    @Test
    func deleteAll_removesOnlyTheAgentsOwnSessionsFromMemoryAndDisk() async throws {
        try await ChatHistoryTestStorage.run {
            let manager = ChatSessionsManager.shared
            let agentA = UUID()
            let agentB = UUID()
            let a1 = make(agent: agentA)
            let a2 = make(agent: agentA)
            let b1 = make(agent: agentB)
            let unowned = make(agent: nil)
            for s in [a1, a2, b1, unowned] { manager.save(s) }
            ChatSessionsManager.flushPendingWrites()

            await manager.deleteAll(for: agentA)

            #expect(manager.session(for: a1.id) == nil)
            #expect(manager.session(for: a2.id) == nil)
            #expect(manager.session(for: b1.id) != nil)
            #expect(manager.session(for: unowned.id) != nil)

            // Disk agrees: a full reload shows the same survivors.
            manager.refresh()
            #expect(manager.session(for: a1.id) == nil)
            #expect(manager.session(for: a2.id) == nil)
            #expect(manager.session(for: b1.id) != nil)
            #expect(manager.session(for: unowned.id) != nil)
            #expect(!FileManager.default.fileExists(atPath: OsaurusPaths.sessionFile(for: a1.id).path))
            #expect(FileManager.default.fileExists(atPath: OsaurusPaths.sessionFile(for: b1.id).path))

            manager.delete(id: b1.id)
            manager.delete(id: unowned.id)
        }
    }

    /// An agent's General tab offers one data-deletion card, upstream's
    /// "Delete All Data"; the older Intel "Delete chats and memory" card is
    /// gone. Its scoping is pinned here and in `MemoryTests`.
    @Test
    func agentGeneralTabHasOneDataDeletionCard() throws {
        let view = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Agent/AgentsView.swift")
        let source = try String(contentsOf: view, encoding: .utf8)
        // #3697: the Danger Zone moved from General to the Advanced tab, and the
        // header's ⋯ menu reaches the same confirmation. Both call the single
        // `presentDeleteAllData()`; there is no second data-deleting path.
        #expect(source.contains("dangerZoneSection"))
        #expect(!source.contains("deleteAllDataSection"))
        #expect(source.components(separatedBy: "func presentDeleteAllData(").count == 2)
        #expect(source.components(separatedBy: "presentDeleteAllData()").count == 4)  // def + menu + card
        #expect(source.contains("anchorId: \"agents.deleteData\""))
        #expect(!source.contains("agentDataSection"))
        #expect(!source.contains("deleteNamespaceData"))
        // The card still covers what the removed one deleted: chats, pinned
        // facts, episodes and transcripts.
        // Memory deletes go through `AgentDataWiper` since #3752, so a failed
        // delete is reported instead of shown as success.
        #expect(source.contains("deleteAll(for: agentId)"))
        #expect(source.contains("AgentDataWiper.wipeMemory("))
        let wiper = try String(
            contentsOf: view.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Services/Memory/AgentDataWiper.swift"),
            encoding: .utf8)
        for call in [
            "deletePinnedFacts(forAgent: $0)", "deleteEpisodes(forAgent: $0)",
            "deleteConversationMemory(forAgent: $0)",
        ] {
            #expect(wiper.contains(call))
        }
    }

    @Test
    func deleteAll_forDefaultAgent_leavesOtherAgentsSessions() async throws {
        try await ChatHistoryTestStorage.run {
            let manager = ChatSessionsManager.shared
            let agentB = UUID()
            let b1 = make(agent: agentB)
            let own = make(agent: Agent.defaultId)
            for s in [b1, own] { manager.save(s) }
            ChatSessionsManager.flushPendingWrites()

            // `sessions(for:)` returns EVERYTHING for the Default agent; the
            // wipe must not inherit that meaning.
            await manager.deleteAll(for: Agent.defaultId)

            #expect(manager.session(for: own.id) == nil)
            #expect(manager.session(for: b1.id) != nil)

            manager.refresh()
            #expect(manager.session(for: b1.id) != nil)
            manager.delete(id: b1.id)
        }
    }
}
