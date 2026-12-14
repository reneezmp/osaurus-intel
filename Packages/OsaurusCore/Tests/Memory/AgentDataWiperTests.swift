import Foundation
import Testing

@testable import OsaurusCore

/// Upstream #3717 (`b244000c5`): "Delete Data" must report a failed delete
/// instead of showing success. Intel has no vector index to clean up, so only
/// the failure bookkeeping is ported.
struct AgentDataWiperTests {
    private enum FakeDBError: LocalizedError {
        case locked
        var errorDescription: String? { "database is locked" }
    }

    @Test func openFailureFailsEveryRequestedCategory() {
        let outcome = AgentDataWiper.wipeMemory(
            agentScope: "agent-1", wipeFacts: true, wipeEpisodes: true, wipeChats: true,
            isOpen: { false }, open: { throw FakeDBError.locked },
            deletePinnedFacts: { _ in }, deleteEpisodes: { _ in }, deleteConversationMemory: { _ in })
        #expect(!outcome.allSucceeded)
        #expect(outcome.failures.count == 3)
        #expect(!outcome.deletedPinnedFacts && !outcome.deletedEpisodes && !outcome.deletedConversationMemory)
        #expect(outcome.failureSummary.contains("database is locked"))
    }

    @Test func oneFailingCategoryDoesNotHideTheOthers() {
        let outcome = AgentDataWiper.wipeMemory(
            agentScope: "agent-1", wipeFacts: true, wipeEpisodes: true, wipeChats: true,
            isOpen: { true }, open: {},
            deletePinnedFacts: { _ in throw FakeDBError.locked },
            deleteEpisodes: { _ in }, deleteConversationMemory: { _ in })
        #expect(!outcome.allSucceeded)
        #expect(outcome.failures[.pinnedFacts] == "database is locked")
        #expect(outcome.deletedEpisodes)
        #expect(outcome.deletedConversationMemory)
        #expect(outcome.failureSummary == "pinned facts: database is locked")
    }

    @Test func onlyRequestedCategoriesRunAndSuccessIsReported() {
        var ran: [String] = []
        let outcome = AgentDataWiper.wipeMemory(
            agentScope: "agent-1", wipeFacts: false, wipeEpisodes: true, wipeChats: false,
            isOpen: { true }, open: {},
            deletePinnedFacts: { _ in ran.append("facts") },
            deleteEpisodes: { _ in ran.append("episodes") },
            deleteConversationMemory: { _ in ran.append("chats") })
        #expect(outcome.allSucceeded)
        #expect(ran == ["episodes"])
        let nothing = AgentDataWiper.wipeMemory(
            agentScope: "agent-1", wipeFacts: false, wipeEpisodes: false, wipeChats: false,
            isOpen: { false }, open: { throw FakeDBError.locked },
            deletePinnedFacts: { _ in }, deleteEpisodes: { _ in }, deleteConversationMemory: { _ in })
        #expect(nothing.allSucceeded)
    }

    @Test func realDatabaseWipeRemovesFactsAndTheirKeyRows() throws {
        let db = MemoryDatabase()
        try db.openInMemory()
        let fact = PinnedFact(agentId: "agent-1", content: "The user's gym is Basalt Athletic Club.")
        try db.insertPinnedFact(fact)
        try db.recordPinnedFactKey(factId: fact.id, agentId: "agent-1", key: "user.gym", validFrom: "2026-06-02")
        let outcome = AgentDataWiper.wipeMemory(
            agentScope: "agent-1", wipeFacts: true, wipeEpisodes: true, wipeChats: true, database: db)
        #expect(outcome.allSucceeded)
        let r1 = try db.loadPinnedFacts(agentId: "agent-1").isEmpty
        #expect(r1)
        let r2 = try db.pinnedFactKeyInfo(factIds: [fact.id]).isEmpty
        #expect(r2)
    }
}
