import Foundation
import Testing

@testable import OsaurusCore

/// Fact supersession on the Intel write path (upstream #3693): a newer fact
/// with the same key replaces the older one, which stays in the database as
/// history and never comes back through recall. Drives
/// `MemoryService.storePinnedFact` and the real distillation path with a
/// scripted core-model reply; no network, no real model.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct PinnedFactSupersessionTests {
    /// In-memory memory DB with memory on, embeddings off, and the built-in
    /// agent opted in to distillation.
    private func withMemory(
        enabled: Bool = true,
        _ body: @MainActor @Sendable () async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = enabled
            config.embeddingProvider = "none"
            config.distillationEnabledAgents[Agent.defaultId.uuidString] = true
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            try await body()
        }
    }

    /// Distillation skips sessions with too little text ("low_novelty").
    private static let filler =
        "Please keep this in mind for later conversations: I like to plan my weekly training around "
        + "my work schedule, and I check in with my coach every Friday afternoon about progress."

    private func active(_ agent: String) throws -> [String] {
        try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).map(\.content)
    }

    private func store(
        _ content: String, agent: String, key: String?, at date: String?
    ) async -> MemoryService.PinnedStoreOutcome {
        await MemoryService.shared.storePinnedFact(
            content: content, agentId: agent, tags: [], statedAt: date, key: key)
    }

    @Test func newerFactReplacesTheOlderAndTheOldOneLeavesRecall() async throws {
        try await withMemory {
            let agent = UUID().uuidString
            guard case .stored(let oldId) = await store(
                "The user's gym is Ironwood Fitness.", agent: agent, key: "user.gym", at: "2026-01-02T09:00:00Z")
            else { Issue.record("first fact should be stored"); return }
            // Give the old row an embedding so the semantic read has something to skip.
            try MemoryDatabase.shared.setPinnedFactEmbedding(
                factId: oldId, embedding: [0.1, 0.2, 0.3], provider: "test")
            let r1 = try MemoryDatabase.shared.loadEmbeddedPinnedFacts(agentId: agent).count == 1
            #expect(r1)

            guard case .superseded(let newId, let replaced) = await store(
                "The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: "2026-06-02T09:00:00Z")
            else { Issue.record("second fact should supersede"); return }
            #expect(replaced == [oldId])

            let r2 = try active(agent) == ["The user's gym is Basalt Athletic Club."]
            #expect(r2)
            // Every recall read filters on status = 'active'.
            let r3 = try MemoryDatabase.shared.searchPinnedFactsText(query: "Ironwood", agentId: agent).isEmpty
            #expect(r3)
            let r4 = try MemoryDatabase.shared.searchPinnedFactsText(query: "gym", agentId: agent).map(\.id) == [newId]
            #expect(r4)
            let r5 = try MemoryDatabase.shared.loadEmbeddedPinnedFacts(agentId: agent).isEmpty
            #expect(r5)
            let r6 = try MemoryDatabase.shared.loadPinnedFactsByIds([oldId]).isEmpty
            #expect(r6)
            let r7 = try MemoryDatabase.shared.pinnedFactStats(agentId: agent) == 1
            #expect(r7)
            // The old row is kept as history, linked to its replacement.
            let info = try #require(try MemoryDatabase.shared.pinnedFactKeyInfo(factIds: [oldId])[oldId])
            #expect(info.supersededBy == newId)
        }
    }

    @Test func olderFactIngestedLaterIsFiledAsHistory() async throws {
        try await withMemory {
            let agent = UUID().uuidString
            guard case .stored(let newId) = await store(
                "The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: "2026-06-02")
            else { Issue.record("newer fact should be stored"); return }
            let outcome = await store(
                "The user's gym is Ironwood Fitness.", agent: agent, key: "user.gym", at: "2026-01-02")
            guard case .historical(let oldId, let by) = outcome else {
                Issue.record("older fact should be historical, got \(outcome)"); return
            }
            #expect(by == newId)
            let r8 = try active(agent) == ["The user's gym is Basalt Athletic Club."]
            #expect(r8)
            let r9 = try MemoryDatabase.shared.loadPinnedFactsByIds([oldId]).isEmpty
            #expect(r9)
            let r10 = try MemoryDatabase.shared.activePinnedFactKeys(agentId: agent, key: "user.gym").map(\.factId) == [newId]
            #expect(r10)
        }
    }

    @Test func sameValueRestatedIsADuplicateEvenWithTheSameKey() async throws {
        try await withMemory {
            let agent = UUID().uuidString
            _ = await store("The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: "2026-06-02")
            let again = await store(
                "The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: "2026-07-02")
            guard case .duplicate = again else { Issue.record("expected duplicate, got \(again)"); return }
            let r11 = try active(agent).count == 1
            #expect(r11)
        }
    }

    @Test func differentAgentsDoNotInteract() async throws {
        try await withMemory {
            let a = UUID().uuidString
            let b = UUID().uuidString
            _ = await store("The user's gym is Ironwood Fitness.", agent: a, key: "user.gym", at: "2026-01-02")
            let other = await store("The user's gym is Basalt Athletic Club.", agent: b, key: "user.gym", at: "2026-06-02")
            guard case .stored = other else { Issue.record("other agent's fact is its own, got \(other)"); return }
            let r12 = try active(a) == ["The user's gym is Ironwood Fitness."]
            #expect(r12)
            let r13 = try active(b) == ["The user's gym is Basalt Athletic Club."]
            #expect(r13)
        }
    }

    @Test func memoryOffRefusesAndWritesNothing() async throws {
        try await withMemory(enabled: false) {
            let agent = UUID().uuidString
            let outcome = await store("The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: nil)
            #expect(outcome == .rejected(reason: "memory_disabled"))
            let r14 = try active(agent).isEmpty
            #expect(r14)
        }
    }

    @Test func factsWithoutAKeyOrWithJunkKeysNeverSupersede() async throws {
        try await withMemory {
            let agent = UUID().uuidString
            _ = await store("The user lives in Lisbon, Portugal.", agent: agent, key: nil, at: "2026-01-02")
            _ = await store("The user's manager is Dana Whitfield.", agent: agent, key: "...", at: "2026-02-02")
            _ = await store("The user's cat is called Biscuit Marlow.", agent: agent, key: "!!!", at: "2026-03-02")
            let r15 = try active(agent).count == 3
            #expect(r15)
            // A key is normalized: case and spaces do not split a subject in two.
            _ = await store("The user's gym is Ironwood Fitness.", agent: agent, key: " User.Gym ", at: "2026-01-02")
            let second = await store(
                "The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: "2026-06-02")
            guard case .superseded = second else { Issue.record("expected supersession, got \(second)"); return }
            let r16 = try active(agent).count == 4
            #expect(r16)
        }
    }

    @Test func distillCandidatesParseKeysTolerantly() {
        let reply = """
            {"episode": {"summary": "x", "topics": [], "decisions": [], "action_items": [], "salience": 0.5},
             "entities": [],
             "pinned_candidates": [
               {"content": "The user's gym is Basalt Athletic Club.", "salience": 0.7, "tags": [], "key": "User.Gym"},
               {"content": "The user lives in Lisbon, Portugal.", "salience": 0.7, "tags": []},
               {"content": "The user's manager is Dana Whitfield.", "salience": 0.7, "tags": [], "key": 42},
               {"content": "The user's cat is called Biscuit Marlow.", "salience": 0.7, "tags": [], "key": "!!!"},
               {"content": "The user's sister is Ines Calder.", "salience": 0.7, "tags": [], "key": null}
             ], "identity_facts": []}
            """
        let parsed = MemoryService.shared.parseDistillResponse(reply)
        #expect(parsed.pinnedCandidates.count == 5)
        #expect(parsed.pinnedCandidates.map(\.key) == ["user.gym", nil, nil, nil, nil])
    }

    /// Two sessions distilled out of order, through the real pipeline: the
    /// later-ingested session is the older one, so its fact is history, for the
    /// agent and for the project mirror.
    @Test func distillationUsesTheSessionDateSoOlderSessionsCannotOverwriteNewer() async throws {
        try await withMemory {
            func reply(_ gym: String) -> String {
                """
                {"episode": {"summary": "The user talked about their gym \(gym).", "topics": ["gym"], \
                "decisions": [], "action_items": [], "salience": 0.5}, "entities": [], \
                "pinned_candidates": [{"content": "The user's gym is \(gym).", "salience": 0.7, \
                "tags": [], "key": "user.gym"}], "identity_facts": []}
                """
            }
            let agentKey = Agent.defaultId.uuidString
            let projectId = UUID()
            let projectKey = MemoryNamespace.project(projectId).key
            defer { Task { await MemoryService.shared.setDistillGenerateOverrideForTests(nil) } }

            func session(gym: String, date: String, message: String) async throws {
                let text = reply(gym)
                await MemoryService.shared.setDistillGenerateOverrideForTests { _, _ in text }
                let conversationId = UUID().uuidString
                await MemoryService.shared.bufferTurn(
                    userMessage: message + " " + Self.filler, assistantMessage: Self.filler,
                    agentId: agentKey, conversationId: conversationId, projectId: projectId)
                let outcome = await MemoryService.shared.flushSessionAndWait(
                    agentId: agentKey, conversationId: conversationId, sessionDate: date)
                try #require(outcome.episodeId != nil, "no episode: \(outcome)")
            }

            try await session(
                gym: "Basalt Athletic Club", date: "2026-06-02T09:00:00Z",
                message: "I switched gyms: I now train at Basalt Athletic Club.")
            try await session(
                gym: "Ironwood Fitness", date: "2026-01-02T09:00:00Z",
                message: "Back in January I trained at Ironwood Fitness every morning.")

            let r17 = try active(agentKey) == ["The user's gym is Basalt Athletic Club."]
            #expect(r17)
            let r18 = try active(projectKey) == ["The user's gym is Basalt Athletic Club."]
            #expect(r18)
        }
    }

    // MARK: - Eviction and the key table

    @Test func evictionDropsKeyRowsOfDeletedFactsButKeepsHistory() async throws {
        try await withMemory {
            let agent = UUID().uuidString
            let db = MemoryDatabase.shared
            // Superseded history (kept) and an active low-salience fact (evicted).
            guard case .stored(let oldId) = await store(
                "The user's gym is Ironwood Fitness.", agent: agent, key: "user.gym", at: "2026-01-02")
            else { Issue.record("expected stored"); return }
            guard case .superseded(let newId, _) = await store(
                "The user's gym is Basalt Athletic Club.", agent: agent, key: "user.gym", at: "2026-06-02")
            else { Issue.record("expected superseded"); return }
            let weak = PinnedFact(agentId: agent, content: "The user once mentioned a rowing machine.", salience: 0.05)
            try db.insertPinnedFact(weak)
            try db.recordPinnedFactKey(factId: weak.id, agentId: agent, key: "user.rowing", validFrom: "2026-02-02")

            // Decay never changes status; eviction only looks at active rows.
            try db.decayPinnedSalience(halfLifeDays: 1)
            let evicted = try db.evictPinnedFacts(belowSalience: 0.2, idleDays: 0)
            #expect(evicted >= 1)

            let info = try db.pinnedFactKeyInfo(factIds: [oldId, newId, weak.id])
            #expect(info[weak.id] == nil)
            #expect(info[oldId]?.supersededBy == newId)
            let r19 = try db.loadPinnedFactsByIds([oldId]).isEmpty
            #expect(r19)
        }
    }
}
