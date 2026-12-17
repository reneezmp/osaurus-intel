//
//  IntelMemoryRecallFix92Tests.swift
//  OsaurusCoreTests
//
//  Rosy build 92 findings on memory recall:
//  - D: an old episode or turn must not outvote the current fact after
//    "my gym is now Basalt".
//  - E: with no `remember` tool the model is told memory is off instead of
//    improvising a notes file through the folder picker.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Superseded values in other recall lanes")
struct SupersededRecallLanesTests {
    private let pair = MemoryDatabase.SupersededFactPair(
        oldContent: "The user's gym is Ironwood Fitness.",
        newContent: "The user's gym is Basalt Athletic Club.",
        validFrom: "2026-12-10")

    private func candidate(
        _ lane: MemoryRecallCandidate.Lane, _ line: String
    ) -> MemoryRecallCandidate {
        MemoryRecallCandidate(
            lane: lane, line: line, rank: 0, vectorScore: nil, lexicalScore: 1, fusedScore: 0.1,
            sourceId: nil, outcome: .injected, reason: .passedLexical)
    }

    private func run(
        _ lines: [(MemoryRecallCandidate.Lane, String)], signals: MemoryRelevanceGate.Signals = .init()
    ) -> [MemoryRecallCandidate.Outcome] {
        var candidates = lines.map { candidate($0.0, $0.1) }
        MemoryFusedRanker.suppressSuperseded(&candidates, pairs: [pair], signals: signals)
        return candidates.map(\.outcome)
    }

    @Test func anOlderEpisodeOrTurnWithTheOldValueIsDropped() {
        let out = run([
            (.episode, "- [2026-11-01] Talked about training at Ironwood Fitness."),
            (.transcript, "- [2026-11-02, You] I train at Ironwood on Tuesdays."),
        ])
        #expect(out == [.superseded, .superseded])
    }

    @Test func linesAfterTheUpdateOrNamingTheNewValueStay() {
        let out = run([
            (.episode, "- [2026-12-20] Mentioned Ironwood was too crowded."),
            (.episode, "- [2026-12-10] Switched from Ironwood Fitness to Basalt Athletic Club."),
            (.episode, "- [2026-11-01] Planned a trip to Tromsø."),
        ])
        #expect(out == [.injected, .injected, .injected])
    }

    @Test func historyQuestionsKeepTheOldLines() {
        var temporal = MemoryRelevanceGate.Signals()
        temporal.temporal = true
        var literal = MemoryRelevanceGate.Signals()
        literal.literalRecall = true
        let line = (MemoryRecallCandidate.Lane.episode, "- [2026-11-01] Talked about training at Ironwood Fitness.")
        #expect(run([line], signals: temporal) == [.injected])
        #expect(run([line], signals: literal) == [.injected])
    }

    @Test func linesWithoutADateAreLeftAlone() {
        #expect(run([(.episode, "- Talked about training at Ironwood Fitness.")]) == [.injected])
    }

    @Test func aSharedWordIsNotStale() {
        // Only words the old value has and the new one lacks count.
        let out = run([(.episode, "- [2026-11-01] The gym opens at six.")])
        #expect(out == [.injected])
    }
}

@Suite("Recall after a fact changed", .serialized)
struct SupersededRecallEndToEndTests {
    private func withMemory(_ body: @MainActor @Sendable (_ agent: String) async throws -> Void) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = true
            config.embeddingProvider = "none"
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            try await body(UUID().uuidString)
        }
    }

    private func replaceGymFact(_ agent: String) throws {
        let db = MemoryDatabase.shared
        try db.insertPinnedFact(
            PinnedFact(
                agentId: agent, content: "The user's gym is Ironwood Fitness.", salience: 0.9,
                lastUsed: "2026-11-01T10:00:00Z", createdAt: "2026-11-01T10:00:00Z"))
        try db.insertPinnedFact(
            PinnedFact(
                agentId: agent, content: "The user's gym is Basalt Athletic Club.", salience: 0.9,
                lastUsed: "2026-12-10T10:00:00Z", createdAt: "2026-12-10T10:00:00Z"))
        let facts = try db.loadPinnedFacts(agentId: agent)
        let old = try #require(facts.first { $0.content.contains("Ironwood") })
        let new = try #require(facts.first { $0.content.contains("Basalt") })
        try db.recordPinnedFactKey(factId: old.id, agentId: agent, key: "user.gym", validFrom: "2026-11-01")
        try db.recordPinnedFactKey(factId: new.id, agentId: agent, key: "user.gym", validFrom: "2026-12-10")
        try db.supersedePinnedFact(id: old.id, by: new.id)
    }

    @Test func theDatabaseListsSupersededPairs() async throws {
        try await withMemory { agent in
            try replaceGymFact(agent)
            let pairs = try MemoryDatabase.shared.supersededFactPairs(agentId: agent)
            #expect(pairs.count == 1)
            #expect(pairs.first?.oldContent.contains("Ironwood") == true)
            #expect(pairs.first?.newContent.contains("Basalt") == true)
            #expect(pairs.first?.validFrom == "2026-12-10")
            #expect(try MemoryDatabase.shared.supersededFactPairs(agentId: "someone-else").isEmpty)
        }
    }

    @Test func anOldEpisodeDoesNotBeatTheCurrentFact() async throws {
        try await withMemory { agent in
            try replaceGymFact(agent)
            _ = try MemoryDatabase.shared.insertEpisode(
                Episode(
                    agentId: agent, conversationId: UUID().uuidString,
                    summary: "The user told me their gym is Ironwood Fitness and trains there on Tuesdays.",
                    topicsCSV: "gym", salience: 0.9, conversationAt: "2026-11-02T09:00:00Z"))
            let text =
                await MemorySearchService.shared.recall(
                    query: "Which gym do I go to?", agentId: agent, days: 3650, budgetTokens: 800) ?? ""
            #expect(text.contains("Basalt"))
            #expect(!text.contains("Ironwood"))
        }
    }
}

@Suite("Saving to memory while it is off")
struct MemorySaveOffPromptTests {
    @Test func rendersWhenAFolderPickerCouldBeMisusedAndRememberIsAbsent() throws {
        let off = try #require(
            IntelPromptDiscipline.memorySaveOffSection(
                toolNames: ["prompt_working_folder", "todo"], toolsOff: false, memoryOff: false))
        #expect(off.text.contains("Memory Recall is turned off"))
        #expect(off.text.contains("Do not save it in a file"))
        let global = try #require(
            IntelPromptDiscipline.memorySaveOffSection(
                toolNames: ["file_write"], toolsOff: false, memoryOff: true))
        #expect(global.text.contains("Memory is turned off"))
    }

    @Test func staysOutWhenRememberIsOfferedToolsAreOffOrNothingCouldBeMisused() {
        #expect(
            IntelPromptDiscipline.memorySaveOffSection(
                toolNames: ["remember", "prompt_working_folder"], toolsOff: false, memoryOff: false) == nil)
        #expect(
            IntelPromptDiscipline.memorySaveOffSection(
                toolNames: ["prompt_working_folder"], toolsOff: true, memoryOff: false) == nil)
        #expect(
            IntelPromptDiscipline.memorySaveOffSection(
                toolNames: ["todo", "complete"], toolsOff: false, memoryOff: false) == nil)
    }

    @Test func theFolderToolSaysItIsNotForMemory() {
        #expect(PromptWorkingFolderTool().description.contains("Never use it to save something the user asked you"))
    }
}

// MARK: - B: rows without a vector

@Suite("Embedding backfill", .serialized)
struct EmbeddingBackfillTests {
    private func withMemory(
        provider: String, _ body: @MainActor @Sendable (_ agent: String) async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = true
            config.embeddingProvider = provider
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            try await body(UUID().uuidString)
        }
    }

    private func addFact(_ agent: String, _ content: String) throws -> String {
        try MemoryDatabase.shared.insertPinnedFact(
            PinnedFact(agentId: agent, content: content, salience: 0.8))
        return try #require(
            try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).first { $0.content == content }).id
    }

    @Test func selectionFindsRowsWithoutAVectorOrFromAnotherEmbedder() async throws {
        try await withMemory(provider: "staticLocal") { agent in
            let bare = try addFact(agent, "The user's sailboat is named Peregrine Dusk.")
            let current = try addFact(agent, "The user's gym is Basalt Athletic Club.")
            let other = try addFact(agent, "The user drinks black coffee every morning.")
            let db = MemoryDatabase.shared
            try db.setPinnedFactEmbedding(factId: current, embedding: [1, 0], provider: "static:x")
            try db.setPinnedFactEmbedding(factId: other, embedding: [1, 0], provider: "cloud:y")
            let ids = Set(try db.pinnedFactsNeedingEmbedding(provider: "static:x", limit: 10).map(\.id))
            #expect(ids == [bare, other])
            #expect(try db.pinnedFactsNeedingEmbedding(provider: "static:x", limit: 1).count == 1)
        }
    }

    @Test func backfillDoesNothingWithoutTheOnDeviceModelAndNeverDownloads() async throws {
        try await withMemory(provider: "staticLocal") { agent in
            _ = try addFact(agent, "The user's sailboat is named Peregrine Dusk.")
            #expect(!StaticEmbeddingModel.isAvailable)  // temp storage root: nothing cached
            #expect(await MemorySearchService.shared.backfillEmbeddings() == 0)
            #expect(!StaticEmbeddingModel.isAvailable)
        }
        try await withMemory(provider: "cloud") { agent in
            _ = try addFact(agent, "The user's sailboat is named Peregrine Dusk.")
            #expect(await MemorySearchService.shared.backfillEmbeddings() == 0)  // never bulk-uploads
        }
        try await withMemory(provider: "none") { agent in
            _ = try addFact(agent, "The user's sailboat is named Peregrine Dusk.")
            #expect(await MemorySearchService.shared.backfillEmbeddings() == 0)
        }
    }
}

/// Needs the converted potion-base-8M files in `OSAURUS_COSINE_PROBE_DIR`
/// (see scripts/memory/cosine_probe.sh); silently passes without them. The
/// files are copied into the test's temporary storage root, never into the
/// app's own folders.
@Suite("Recall with the real potion model", .serialized)
struct RealModelBoatRecallTests {
    private static var modelDirectory: URL? {
        guard let dir = ProcessInfo.processInfo.environment["OSAURUS_COSINE_PROBE_DIR"], !dir.isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        let needed = ["potion.f32", "vocab.txt", "meta.json"]
        return needed.allSatisfy { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
            ? url : nil
    }

    @Test func aBoatQuestionFindsTheSailboatFactOnceItHasAVector() async throws {
        guard let source = Self.modelDirectory else { return }
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = true
            config.embeddingProvider = "staticLocal"
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            let agent = UUID().uuidString
            for content in [
                "The user's sailboat is named Peregrine Dusk.",
                "The user's gym is Basalt Athletic Club.",
                "The user prefers meetings later in the afternoon.",
            ] {
                try MemoryDatabase.shared.insertPinnedFact(
                    PinnedFact(agentId: agent, content: content, salience: 0.8))
            }
            func recall() async -> String {
                await MemorySearchService.shared.recall(
                    query: "what's my boat called?", agentId: agent, days: 3650, budgetTokens: 800) ?? ""
            }

            // No model yet (it is never downloaded automatically): only words
            // can match, and "boat" is not "sailboat". This is Rosy's miss.
            #expect(!(await recall()).contains("Peregrine"))

            // The model arrives; what was saved before it gets a vector.
            let cache = StaticEmbeddingModel.cacheDirectory
            #expect(cache.path.hasPrefix(FileManager.default.temporaryDirectory.path))
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            for name in ["potion.f32", "vocab.txt", "meta.json"] {
                try FileManager.default.copyItem(
                    at: source.appendingPathComponent(name), to: cache.appendingPathComponent(name))
            }
            var text = ""
            var indexed = 0
            do {
                indexed = await MemorySearchService.shared.backfillEmbeddings()
                text = await recall()
            }
            // Drop the cached embedder before the temp root goes away
            // (no download: the files are present).
            _ = try? await EmbeddingClient.shared.downloadStaticModel()

            #expect(indexed == 3)
            #expect(text.contains("Peregrine Dusk"))
            #expect(!text.contains("Basalt"))
            #expect(!text.contains("afternoon"))
        }
    }
}
