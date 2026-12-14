import Foundation
import Testing

@testable import OsaurusCore

/// The `pinned_fact_keys` side table (upstream #3693).
struct PinnedFactKeyStoreTests {
    private func makeDB() throws -> MemoryDatabase {
        let db = MemoryDatabase()
        try db.openInMemory()
        return db
    }

    private func insert(_ content: String, agent: String = "a", key: String, from: String, into db: MemoryDatabase)
        throws -> String
    {
        let fact = PinnedFact(agentId: agent, content: content, salience: 0.8)
        try db.insertPinnedFact(fact)
        try db.recordPinnedFactKey(factId: fact.id, agentId: agent, key: key, validFrom: from)
        return fact.id
    }

    @Test func supersededFactLeavesActiveReadsAndKeepsItsLink() throws {
        let db = try makeDB()
        let old = try insert("The gym is Ironwood", key: "user.gym", from: "2026-01-02", into: db)
        let new = try insert("The gym is Basalt", key: "user.gym", from: "2026-06-02", into: db)
        try db.supersedePinnedFact(id: old, by: new)
        #expect(try db.loadPinnedFacts(agentId: "a").map(\.id) == [new])
        #expect(try db.activePinnedFactKeys(agentId: "a", key: "user.gym").map(\.factId) == [new])
        #expect(try db.pinnedFactKeyInfo(factIds: [old])[old]?.supersededBy == new)
    }

    @Test func keysStayInsideTheirAgentAndGoWithItsData() throws {
        let db = try makeDB()
        let mine = try insert("The gym is Ironwood", key: "user.gym", from: "2026-01-02", into: db)
        let other = try insert("The gym is Basalt", agent: "b", key: "user.gym", from: "2026-01-02", into: db)
        #expect(try db.activePinnedFactKeys(agentId: "a", key: "user.gym").map(\.factId) == [mine])
        try db.deleteNamespaceData(agentId: "a")
        #expect(try db.pinnedFactKeyInfo(factIds: [mine, other]).keys.sorted() == [other])
        try db.deletePinnedFact(id: other)
        #expect(try db.pinnedFactKeyInfo(factIds: [other]).isEmpty)
    }

    @Test func keysNormalizeAndJunkIsRefused() {
        #expect(PinnedFactKey.normalize(" User.Home City ") == "user.home_city")
        #expect(PinnedFactKey.normalize("...") == nil)
        #expect(PinnedFactKey.validFrom("2026-01-02T10:00:00Z") == "2026-01-02")
    }
}
