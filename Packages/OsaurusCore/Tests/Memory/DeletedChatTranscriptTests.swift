//
//  DeletedChatTranscriptTests.swift
//  osaurusTests
//
//  Upstream #3967: `search_memory` can't quote a deleted chat any more. What
//  memory learned from it stays.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized, .timeLimit(.minutes(1)))
struct DeletedChatTranscriptTests {
    private static func record(_ text: String, chat: UUID, agent: String) throws {
        try MemoryDatabase.shared.insertTranscriptTurn(
            agentId: agent, conversationId: chat.uuidString, chunkIndex: 0, role: "user",
            content: text, tokenCount: 4, title: nil)
    }

    private static func rows(_ chat: UUID) throws -> Int {
        try MemoryDatabase.shared.loadTranscriptForConversation(conversationId: chat.uuidString).count
    }

    @Test func aDeletedChatLeavesTheAgentsAndTheProjectsTranscript() async throws {
        try await Self.withMemoryDatabase {
            let (deleted, kept, agent) = (UUID(), UUID(), UUID().uuidString)
            try Self.record("The boat is Peregrine.", chat: deleted, agent: agent)
            try Self.record("The boat is Peregrine.", chat: deleted, agent: MemoryNamespace.project(UUID()).key)
            try Self.record("The dentist is Vale.", chat: kept, agent: agent)
            try MemoryDatabase.shared.insertPinnedFact(
                PinnedFact(agentId: agent, content: "The user's boat is Peregrine."))

            await MemoryService.shared.removeTranscripts(ofDeletedChats: [deleted.uuidString])
            #expect(try Self.rows(deleted) == 0)
            #expect(try Self.rows(kept) == 1)
            #expect(try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).count == 1)

            // A turn that was still being written when the chat was deleted.
            try Self.record("The boat is Peregrine.", chat: deleted, agent: agent)
            await MemoryService.shared.removeTranscriptIfDeleted(chat: deleted.uuidString)
            await MemoryService.shared.removeTranscriptIfDeleted(chat: kept.uuidString)
            #expect(try Self.rows(deleted) == 0)
            #expect(try Self.rows(kept) == 1)
        }
    }

    @Test func aChatDeletedWhileMemoryWasClosedGoesOnceItOpens() async throws {
        try await Self.withMemoryDatabase {
            let chat = UUID()
            MemoryDatabase.shared.close()
            await MemoryService.shared.removeTranscripts(ofDeletedChats: [chat.uuidString])
            try MemoryDatabase.shared.openInMemory()
            try Self.record("The boat is Peregrine.", chat: chat, agent: "a")
            await MemoryService.shared.removeTranscripts(ofDeletedChats: [])
            #expect(try Self.rows(chat) == 0)
        }
    }

    @Test func deletingAChatInTheAppReachesTheTranscript() async throws {
        try await Self.withMemoryDatabase {
            let chat = UUID()
            try Self.record("The boat is Peregrine.", chat: chat, agent: "a")
            await MainActor.run { ChatSessionsManager.shared.delete(id: chat) }
            for _ in 0..<100 where try Self.rows(chat) > 0 { try await Task.sleep(nanoseconds: 50_000_000) }
            #expect(try Self.rows(chat) == 0)
        }
    }

    private static func withMemoryDatabase(_ body: @MainActor @Sendable () async throws -> Void) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            defer { MemoryDatabase.shared.close() }
            try await body()
        }
    }
}
