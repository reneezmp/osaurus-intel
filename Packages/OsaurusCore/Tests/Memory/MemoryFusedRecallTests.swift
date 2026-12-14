//
//  MemoryFusedRecallTests.swift
//  OsaurusCoreTests
//
//  Intel's fused recall (upstream #3693 adapted): lexical relevance, lane
//  policies and floors, rank fusion, one budget, dated lines, the
//  2026-11-01 Rosy trap (no signal => nothing but the identity overrides),
//  project dedup, lexical-only degradation and the old `llm` gate mode.
//  Database tests run on an in-memory memory database with no embedder.
//

import Foundation
import Testing

@testable import OsaurusCore

// MARK: - Pure pieces

@Suite("Memory lexical relevance")
struct MemoryLexicalRelevanceTests {
    @Test func queryTermsDropFunctionAndConversationalWords() {
        #expect(
            MemoryLexicalRelevance.queryTerms("What's my car's license plate? If you don't know, say you don't know.")
                == ["car", "license", "plate"]
        )
        #expect(
            MemoryLexicalRelevance.queryTerms("¿En qué ciudad vive Margarethe?") == [
                "que", "ciudad", "vive", "margarethe",
            ]
        )
    }

    @Test func scoreSaturatesForLongQueries() {
        let terms = MemoryLexicalRelevance.weightedQueryTerms(
            "Draft an invitation to dinner at my favorite restaurant on the day my book club meets"
        )
        let fact = "The user's favorite restaurant is Saffron Lantern on 5th Street."
        #expect(MemoryLexicalRelevance.score(queryTerms: terms, text: fact) == 0.5)
    }

    @Test func prefixMatchesInflectionsButNotFragments() {
        #expect(MemoryLexicalRelevance.matches("name", "named"))
        #expect(MemoryLexicalRelevance.matches("meetings", "meeting"))
        #expect(!MemoryLexicalRelevance.matches("boat", "sailboat"))
        #expect(!MemoryLexicalRelevance.matches("car", "cardigan"))
    }

    @Test func namesInTheQueryCarryExtraWeight() {
        let terms = MemoryLexicalRelevance.weightedQueryTerms("¿En qué ciudad vive mi hermana Margarethe?")
        let fact = "The user's sister Margarethe lives in Tromsø and works as a marine biologist."
        #expect(terms.first { $0.text == "margarethe" }?.weight == 2)
        #expect(MemoryLexicalRelevance.score(queryTerms: terms, text: fact) == 0.5)
    }
}

@Suite("Memory lane policy")
struct MemoryLanePolicyTests {
    private let local = MemoryVectorFloors.provisional(for: .staticLocal)
    private let cloud = MemoryVectorFloors.provisional(for: .cloud)

    private func policy(
        _ lane: MemoryRecallCandidate.Lane, _ signals: MemoryRelevanceGate.Signals = .init(),
        mode: MemoryRelevanceGateMode = .heuristic, floors: MemoryVectorFloors? = nil
    ) -> MemoryFusedRanker.LanePolicy {
        MemoryFusedRanker.policy(for: lane, signals: signals, mode: mode, floors: floors ?? local)
    }

    @Test func boostDoublesWeightAndLowersTheLexicalFloor() {
        var signals = MemoryRelevanceGate.Signals()
        signals.possessive = true
        let plain = policy(.pinned)
        let boosted = policy(.pinned, signals)
        #expect(boosted.weight == plain.weight * 2)
        #expect(boosted.lexicalFloor < plain.lexicalFloor)
        // Same floor for both on the local embedder: the boost only matters
        // for a cloud embedder (below).
        #expect(boosted.vectorFloor == plain.vectorFloor)
    }

    @Test func transcriptIsStricterThanDistilledLanes() {
        let pinned = policy(.pinned)
        let transcript = policy(.transcript)
        #expect(transcript.weight < pinned.weight)
        #expect(transcript.lexicalFloor > pinned.lexicalFloor)
        #expect(transcript.vectorFloor > pinned.vectorFloor)
    }

    @Test func onlyALiteralSignalBoostsTheTranscriptLane() {
        var temporal = MemoryRelevanceGate.Signals()
        temporal.temporal = true
        var literal = MemoryRelevanceGate.Signals()
        literal.literalRecall = true
        #expect(policy(.transcript, temporal) == policy(.transcript))
        #expect(policy(.transcript, literal).weight == policy(.transcript).weight * 2)
    }

    @Test func gateOffHasNoFloors() {
        let policy = policy(.episode, mode: .off)
        #expect(policy.lexicalFloor == 0 && policy.vectorFloor == 0)
    }

    @Test func uncalibratedCloudEmbedderNeedsLexicalSupportUnlessASignalFires() {
        #expect(policy(.pinned, floors: cloud).vectorFloor == .infinity)
        var signals = MemoryRelevanceGate.Signals()
        signals.recallVerb = true
        #expect(policy(.pinned, signals, floors: cloud).vectorFloor.isFinite)
    }

    @Test func embedderKindFollowsTheProviderSetting() {
        #expect(MemoryEmbedderKind(provider: "staticLocal") == .staticLocal)
        #expect(MemoryEmbedderKind(provider: "none") == .none)
        #expect(MemoryEmbedderKind(provider: "cloud") == .cloud)
        // Unknown means the conservative set.
        #expect(MemoryEmbedderKind(provider: "something-new") == .cloud)
    }

    @Test func noVectorWorkWhenNoVectorHitCouldBeAdmitted() {
        // Cloud with no signal: the query need not be embedded at all.
        #expect(!MemoryFusedRanker.vectorCanAdmit(signals: .init(), mode: .heuristic, floors: cloud))
        #expect(MemoryFusedRanker.vectorCanAdmit(signals: .init(), mode: .heuristic, floors: local))
        #expect(MemoryFusedRanker.vectorCanAdmit(signals: .init(), mode: .off, floors: cloud))
        #expect(
            !MemoryFusedRanker.vectorCanAdmit(
                signals: .init(), mode: .heuristic, floors: .provisional(for: .none)))
    }
}

@Suite("Memory fused ranking")
struct MemoryFusedRankingTests {
    private let local = MemoryVectorFloors.provisional(for: .staticLocal)
    private let cloud = MemoryVectorFloors.provisional(for: .cloud)

    private func hit(
        _ lane: MemoryRecallCandidate.Lane, rank: Int = 0, text: String = "unrelated words only",
        vector: Double? = nil, line: String? = nil
    ) -> MemoryFusedRanker.Hit {
        .init(lane: lane, rank: rank, line: line ?? "- \(text)", text: text, vectorScore: vector, sourceId: nil)
    }

    private func evaluate(
        _ hits: [MemoryFusedRanker.Hit], query: String = "sailboat harbour",
        signals: MemoryRelevanceGate.Signals = .init(), mode: MemoryRelevanceGateMode = .heuristic,
        floors: MemoryVectorFloors? = nil
    ) -> [MemoryRecallCandidate] {
        MemoryFusedRanker.evaluate(hits: hits, query: query, signals: signals, mode: mode, floors: floors ?? local)
    }

    @Test func fusionScoreIsWeightOverKPlusRankPlusOne() {
        let out = evaluate([hit(.pinned, rank: 0), hit(.pinned, rank: 4), hit(.transcript, rank: 0)])
        #expect(out[0].fusedScore == 1.0 / 11.0)
        #expect(out[1].fusedScore == 1.0 / 15.0)
        #expect(out[2].fusedScore == 0.5 / 11.0)
    }

    @Test func aHitWithNoSupportStaysOut() {
        let out = evaluate([hit(.pinned)])
        #expect(out[0].outcome == .belowThreshold && out[0].reason == .belowFloors)
    }

    @Test func lexicalSupportAloneAdmitsAHit() {
        let out = evaluate([hit(.pinned, text: "The sailboat sits in the harbour")])
        #expect(out[0].outcome == .injected && out[0].reason == .passedLexical)
    }

    @Test func aStrongVectorScoreAdmitsAHitOnTheLocalEmbedder() {
        let out = evaluate([hit(.pinned, vector: 0.9), hit(.pinned, vector: 0.05)])
        #expect(out[0].outcome == .injected && out[0].reason == .passedVector)
        #expect(out[1].outcome == .belowThreshold)
    }

    @Test func aVectorScoreAloneNeverAdmitsOnACloudEmbedderWithoutASignal() {
        let strong = hit(.pinned, vector: 0.99)
        #expect(evaluate([strong], floors: cloud)[0].outcome == .belowThreshold)
        var signals = MemoryRelevanceGate.Signals()
        signals.possessive = true
        #expect(evaluate([strong], signals: signals, floors: cloud)[0].outcome == .injected)
        // With lexical support the cloud embedder needs no signal.
        let supported = hit(.pinned, text: "sailboat harbour", vector: 0.1)
        #expect(evaluate([supported], floors: cloud)[0].reason == .passedLexical)
    }

    @Test func textFallbackHitsHaveNoVectorScoreAndNeedLexicalSupport() {
        let out = evaluate([hit(.episode, vector: nil)], floors: local)
        #expect(out[0].vectorScore == nil && out[0].outcome == .belowThreshold)
    }

    @Test func gateOffAdmitsEveryHit() {
        let out = evaluate([hit(.pinned), hit(.transcript)], mode: .off)
        #expect(out.allSatisfy { $0.outcome == .injected && $0.reason == .ungated })
    }

    @Test func boostedTranscriptNeedsLessLexicalOverlap() {
        // 1 of 3 content terms = 0.33: under the plain floor (0.5), over the boosted one.
        let text = "harbour"
        let query = "sailboat harbour marina"
        #expect(evaluate([hit(.transcript, text: text)], query: query)[0].outcome == .belowThreshold)
        var literal = MemoryRelevanceGate.Signals()
        literal.literalRecall = true
        #expect(evaluate([hit(.transcript, text: text)], query: query, signals: literal)[0].outcome == .injected)
    }

    @Test func transcriptIsOnlySearchedWhenTheQueryPointsBack() {
        func includes(_ s: MemoryRelevanceGate.Signals, _ mode: MemoryRelevanceGateMode = .heuristic) -> Bool {
            MemoryFusedRanker.includesTranscript(signals: s, mode: mode)
        }
        #expect(!includes(.init()))
        var possessive = MemoryRelevanceGate.Signals()
        possessive.possessive = true
        var entity = MemoryRelevanceGate.Signals()
        entity.entityHit = true
        var identity = MemoryRelevanceGate.Signals()
        identity.identityCurious = true
        #expect(!includes(possessive) && !includes(entity) && !includes(identity))
        for keyPath in [\MemoryRelevanceGate.Signals.literalRecall, \.temporal, \.priorContext] {
            var s = MemoryRelevanceGate.Signals()
            s[keyPath: keyPath] = true
            #expect(includes(s))
        }
        #expect(includes(.init(), .off))
    }

    @Test func packingKeepsBestFusedFirstAndMarksTheRestOverBudget() {
        var candidates = evaluate(
            [
                hit(.pinned, rank: 0, text: "sailboat harbour one", line: String(repeating: "a", count: 40)),
                hit(.pinned, rank: 1, text: "sailboat harbour two", line: String(repeating: "b", count: 40)),
                hit(.pinned, rank: 2, text: "sailboat harbour three", line: String(repeating: "c", count: 40)),
            ])
        let headers: [MemoryRecallCandidate.Lane: String] = [.pinned: "### Things to remember"]
        // header (22 + 3) + two lines (41 each) = 107; the third does not fit.
        let used = MemoryFusedRanker.pack(&candidates, budgetChars: 110, headers: headers)
        #expect(used == 107)
        #expect(candidates.map(\.outcome) == [.injected, .injected, .overBudget])
        #expect(candidates[2].reason == .overBudget)
        #expect(MemoryFusedRanker.injectedLines(candidates, lane: .pinned).count == 2)
    }

    @Test func nearDuplicatesOfShownLinesCostNoBudget() {
        var candidates = evaluate([
            hit(.pinned, rank: 0, text: "sailboat harbour", line: "- The user's sailboat is named Peregrine Dusk."),
            hit(.pinned, rank: 1, text: "sailboat harbour", line: "- Winter storage for the club sailboat is booked."),
        ])
        let shown = [TextSimilarity.tokenize("- The user's sailboat is named Peregrine Dusk.")]
        MemoryFusedRanker.dropDuplicates(&candidates, against: shown)
        #expect(candidates[0].outcome == .duplicate && candidates[0].reason == .duplicate)
        #expect(candidates[1].outcome == .injected)
    }

    @Test func linesCarryTheirDate() {
        #expect(
            MemoryFusedRanker.pinnedLine(content: "Gym is Basalt.", date: "2026-06-02")
                == "- [2026-06-02] Gym is Basalt.")
        #expect(MemoryFusedRanker.pinnedLine(content: "Gym is Basalt.", date: "") == "- Gym is Basalt.")
        #expect(
            MemoryFusedRanker.episodeLine(
                summary: "Planned the move.", decisions: "Use Proxmox\nBuy a switch",
                conversationAt: "2026-04-01T09:00:00Z") == "- [2026-04-01] Planned the move. (decision: Use Proxmox)")
        #expect(
            MemoryFusedRanker.transcriptLine(role: "user", content: "hi", createdAt: "2026-04-02 10:00:00")
                == "- [2026-04-02, You] hi")
    }
}

// MARK: - Gate signals

@Suite("Memory gate signals")
struct MemoryGateSignalsTests {
    @Test func signalsListEveryHeuristicThatFired() {
        let s = MemoryRelevanceGate.signals(query: "what did we talk about last week for my boat?", knownEntities: [])
        #expect(s.temporal && s.possessive)
        #expect(s.pointsAtEpisodes && s.pointsAtPinned && s.pointsAtTranscript)
        #expect(MemoryRelevanceGate.signals(query: "Hello, dearie!", knownEntities: []).anyFired == false)
        #expect(MemoryRelevanceGate.signals(query: "ok", knownEntities: []).anyFired == false)
    }

    @Test func decideStaysAReductionOfTheSignals() {
        func decide(_ q: String) -> MemoryRecallSection {
            MemoryRelevanceGate.decide(query: q, identity: nil, knownEntities: [], mode: .heuristic)
        }
        #expect(decide("what's my name?") == .identity)
        #expect(decide("what were my exact words about the deploy?") == .transcript)
        #expect(decide("what did we discuss yesterday?") == .episode)
        #expect(decide("do you remember my preference?") == .pinned)
        #expect(decide("Hello, dearie!") == .none)
    }

    @Test func orderingConstraintsAreNotARecallSignal() {
        // Intel's older gate treated "exactly" and "verbatim" as recall, which
        // pulled old transcript into ordinary exact-output requests.
        for q in [
            "Give me exactly three bullet points about sourdough",
            "Reply verbatim with the word OK",
            "Translate this word for word into German: good morning",
        ] {
            #expect(!MemoryRelevanceGate.signals(query: q, knownEntities: []).literalRecall, "\(q)")
        }
        for q in [
            "What exactly did I say about the deploy?",
            "exact words ultramarine prism-441",
            "repeat back what I typed",
            "what were my exact words?",
        ] {
            #expect(MemoryRelevanceGate.signals(query: q, knownEntities: []).literalRecall, "\(q)")
        }
    }
}

// MARK: - Configuration

@Suite("Memory gate mode migration")
struct MemoryGateModeMigrationTests {
    @Test func theRetiredLlmModeDecodesAsHeuristic() throws {
        let data = Data(#"{"enabled": true, "relevanceGateMode": "llm"}"#.utf8)
        let config = try JSONDecoder().decode(MemoryConfiguration.self, from: data)
        #expect(config.relevanceGateMode == .heuristic)
    }

    @Test func unknownAndKnownModesDecode() throws {
        func mode(_ raw: String) throws -> MemoryRelevanceGateMode {
            try JSONDecoder().decode(MemoryConfiguration.self, from: Data(#"{"relevanceGateMode": "\#(raw)"}"#.utf8))
                .relevanceGateMode
        }
        #expect(try mode("off") == .off)
        #expect(try mode("heuristic") == .heuristic)
        #expect(try mode("something-else") == .heuristic)
    }

    @Test func aMigratedConfigWritesBackAsHeuristic() throws {
        let old = try JSONDecoder().decode(
            MemoryConfiguration.self, from: Data(#"{"relevanceGateMode": "llm"}"#.utf8))
        let text = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        #expect(text.contains(#""relevanceGateMode":"heuristic""#))
        #expect(!text.contains("llm"))
    }
}

final class CandidateBox: @unchecked Sendable { var value: [MemoryRecallCandidate] = [] }

// MARK: - Recall on a real (in-memory) database, no embedder

@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct IntelFusedRecallTests {
    private static let overrides = "User's name is Renée"
    private static let onlyOverrides = "### About you\n- \(overrides)"

    private func withMemory(
        provider: String = "none", mode: MemoryRelevanceGateMode = .heuristic,
        _ body: @MainActor @Sendable (_ agent: String) async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = true
            config.embeddingProvider = provider
            config.relevanceGateMode = mode
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            try MemoryDatabase.shared.saveIdentity(
                Identity(content: "Renée lives in São Paulo.", overrides: [Self.overrides]))
            try await body(UUID().uuidString)
        }
    }

    private func fact(_ agent: String, _ content: String, createdAt: String = "2026-03-04T10:00:00Z") throws {
        try MemoryDatabase.shared.insertPinnedFact(
            PinnedFact(agentId: agent, content: content, salience: 0.9, lastUsed: createdAt, createdAt: createdAt))
    }

    private func episode(_ agent: String, _ summary: String, topics: String = "", at: String = "2026-04-01T09:00:00Z")
        throws
    {
        _ = try MemoryDatabase.shared.insertEpisode(
            Episode(
                agentId: agent, conversationId: UUID().uuidString, summary: summary, topicsCSV: topics,
                salience: 0.9, conversationAt: at))
    }

    private func turn(_ agent: String, _ content: String, conversation: String = "c1") throws {
        try MemoryDatabase.shared.insertTranscriptTurn(
            agentId: agent, conversationId: conversation, chunkIndex: 0, role: "user", content: content,
            tokenCount: 16)
    }

    private func recall(
        _ agent: String, _ query: String, projectId: UUID? = nil, budgetTokens: Int = 800
    ) async -> (text: String, candidates: [MemoryRecallCandidate]) {
        let box = CandidateBox()
        let text =
            await MemorySearchService.shared.recall(
                query: query, agentId: agent, projectId: projectId, days: 3650, budgetTokens: budgetTokens,
                diagnostics: { box.value = $0 }) ?? ""
        return (text, box.value)
    }

    // MARK: The trap

    @Test func greetingAndUnrelatedQuestionGetOnlyTheIdentityOverrides() async throws {
        try await withMemory { agent in
            try fact(agent, "The user prefers meetings later in the afternoon, never before lunch time.")
            try fact(agent, "The user's sailboat is named Peregrine Dusk.")
            try episode(agent, "Planned moving the home lab to a three-node Proxmox cluster.", topics: "home lab")
            try turn(agent, "Which sites list Switch game files for download?")
            for query in [
                "Hello, dearie!",
                "Hi there",
                "Write a Swift function that parses ISO time strings into dates",
                "How can I season ground beef?",
                "What's the capital of Australia?",
            ] {
                let (text, _) = await recall(agent, query)
                #expect(text == Self.onlyOverrides, "\(query)")
            }
        }
    }

    @Test func noSignalNeverBringsTheTranscriptEvenWithPerfectOverlap() async throws {
        try await withMemory { agent in
            try turn(agent, "Let's call the greenhouse controller Marigold and run it on an ESP32.")
            let (text, candidates) = await recall(agent, "Greenhouse controller Marigold ESP32 wiring")
            #expect(!text.contains("Marigold"))
            #expect(!candidates.contains { $0.lane == .transcript })
        }
    }

    @Test func transcriptJoinsOnlyOnALiteralTemporalOrPriorContextSignal() async throws {
        try await withMemory { agent in
            try turn(agent, "Let's call the greenhouse controller Marigold and run it on an ESP32.")
            for query in [
                "What exactly did I say about the greenhouse controller?",
                "What did we say last week about the greenhouse controller Marigold?",
                "Remember the greenhouse controller Marigold we talked about?",
            ] {
                let (text, _) = await recall(agent, query)
                #expect(text.contains("### Earlier conversation detail"), "\(query)")
                #expect(text.contains("Marigold"), "\(query)")
            }
            // A possessive or recall verb alone is not enough for raw turns.
            let (possessive, _) = await recall(agent, "How is my greenhouse controller Marigold wiring going?")
            #expect(!possessive.contains("Earlier conversation detail"))
        }
    }

    @Test func aWeakTranscriptMatchStaysOutEvenWhenTheQueryPointsBack() async throws {
        try await withMemory { agent in
            try turn(agent, "Which sites list Switch game files for download?")
            let (text, _) = await recall(agent, "What did we talk about yesterday regarding sourdough starters?")
            #expect(!text.contains("Switch game files"))
        }
    }

    @Test func recallQuestionGetsTheFullIdentityToo() async throws {
        try await withMemory { agent in
            try turn(agent, "Which sites list Switch game files for download?")
            let (text, _) = await recall(agent, "Do you remember the Switch game files sites I asked about?")
            #expect(text.hasPrefix("## Relevant memory\n### About you"))
            #expect(text.contains("São Paulo"))
            #expect(text.contains("Earlier conversation detail"))
        }
    }

    // MARK: Fused recall

    @Test func relevantFactIsInjectedAndDistractorIsNot() async throws {
        try await withMemory { agent in
            try fact(agent, "The user's sailboat is named Peregrine Dusk.")
            try fact(agent, "The user has a dermatology appointment on the 14th with Dr. Quillfeather.")
            let (text, _) = await recall(agent, "What is the name of my boat?")
            #expect(text.contains("Peregrine Dusk"))
            #expect(!text.contains("Quillfeather"))
        }
    }

    @Test func factAndEpisodeAreRecalledTogetherWithoutARecallPhrase() async throws {
        try await withMemory { agent in
            try fact(agent, "The user's home lab runs on a ZimaBoard named Tidewater.")
            try episode(
                agent, "Planned moving the home lab to a three-node Proxmox cluster.", topics: "home lab,proxmox")
            let query = "Suggest the next upgrade for the home lab"
            #expect(
                MemoryRelevanceGate.decide(query: query, identity: nil, knownEntities: [], mode: .heuristic) == .none)
            let (text, _) = await recall(agent, query)
            #expect(text.contains("### Things to remember"))
            #expect(text.contains("Tidewater"))
            #expect(text.contains("### Past sessions"))
            #expect(text.contains("Proxmox cluster"))
            // No signal: the auto-derived profile stays out, the overrides stay in.
            #expect(!text.contains("São Paulo"))
            #expect(text.contains(Self.overrides))
        }
    }

    @Test func singleIncidentalWordInALongQueryStaysOut() async throws {
        try await withMemory { agent in
            try fact(agent, "The user prefers meetings later in the afternoon, never before lunch time.")
            let (text, candidates) = await recall(
                agent, "Write a Swift function that parses ISO time strings into dates")
            #expect(!text.contains("meetings"))
            #expect(candidates.allSatisfy { $0.outcome != .injected })
        }
    }

    @Test func gateOffInjectsEveryRetrievedHit() async throws {
        try await withMemory(mode: .off) { agent in
            try fact(agent, "The user prefers meetings later in the afternoon, never before lunch time.")
            try turn(agent, "Which sites list Switch game files for download?")
            let (text, _) = await recall(agent, "Write a Swift function that parses ISO time strings, Switch game files")
            #expect(text.contains("meetings"))
            #expect(text.contains("Earlier conversation detail"))
        }
    }

    @Test func pinnedFactsRenderWithTheirDate() async throws {
        try await withMemory { agent in
            try fact(agent, "The user's gym is Basalt Athletic Club.", createdAt: "2026-01-09T08:00:00Z")
            let gym = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).first { $0.content.contains("Basalt") }
            let id = try #require(gym?.id)
            try MemoryDatabase.shared.recordPinnedFactKey(
                factId: id, agentId: agent, key: "user.gym", validFrom: "2026-06-02")
            try fact(agent, "The user's sailboat is named Peregrine Dusk.", createdAt: "2025-11-20T08:00:00Z")
            let (gymText, _) = await recall(agent, "Which gym do I go to?")
            #expect(gymText.contains("- [2026-06-02] The user's gym is Basalt Athletic Club."))
            let (boat, _) = await recall(agent, "What is my sailboat called?")
            #expect(boat.contains("- [2025-11-20] The user's sailboat is named Peregrine Dusk."))
        }
    }

    @Test func aSupersededFactIsNeverRecalled() async throws {
        try await withMemory { agent in
            try fact(agent, "The user's gym is Ironwood Fitness.")
            try fact(agent, "The user's gym is Basalt Athletic Club.")
            let old = try #require(
                try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).first { $0.content.contains("Ironwood") })
            let new = try #require(
                try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).first { $0.content.contains("Basalt") })
            try MemoryDatabase.shared.supersedePinnedFact(id: old.id, by: new.id)
            let (text, _) = await recall(agent, "Which gym do I go to?")
            #expect(text.contains("Basalt"))
            #expect(!text.contains("Ironwood"))
        }
    }

    @Test func lanesShareOneBudget() async throws {
        try await withMemory { agent in
            let filler =
                "they handle the jib sheets, the night watch rotation and the galley inventory whenever "
                + "the sailboat leaves Greywater Marina for a long coastal passage with the whole crew aboard."
            for i in 0 ..< 12 {
                try fact(agent, "The user's sailboat crew member number \(i) is called Deckhand-\(i); \(filler)")
                try episode(agent, "Crew review \(i) for the sailboat: \(filler)", topics: "sailboat crew")
            }
            let budgetTokens = 200  // the smallest budget recall accepts: 800 characters
            let (text, candidates) = await recall(agent, "What did the sailboat crew do last week?", budgetTokens: budgetTokens)
            let injected = candidates.filter { $0.outcome == .injected }
            #expect(!injected.isEmpty)
            #expect(candidates.contains { $0.outcome == .overBudget })
            let total = budgetTokens * MemoryConfiguration.charsPerToken
            #expect(injected.reduce(0) { $0 + $1.line.count + 1 } <= total)
            #expect(text.contains("### Things to remember"))
        }
    }

    // MARK: Project lane

    @Test func projectLaneIsAdditiveAndDeduplicated() async throws {
        try await withMemory { agent in
            let project = UUID()
            let ns = MemoryNamespace.project(project).key
            try fact(agent, "The user's sailboat is named Peregrine Dusk.")
            try fact(ns, "The user's sailboat is named Peregrine Dusk.")
            try fact(ns, "The project sailboat race calendar starts in May with a regatta.")
            let (text, _) = await recall(agent, "What is the name of my sailboat?", projectId: project)
            #expect(text.components(separatedBy: "Peregrine Dusk").count - 1 == 1)
            #expect(text.contains("### Project memory"))
            #expect(text.contains("race calendar"))
            // Without a project nothing from its namespace leaks in.
            let (plain, _) = await recall(agent, "What is the name of my sailboat?")
            #expect(!plain.contains("race calendar") && !plain.contains("### Project memory"))
        }
    }

    @Test func projectLaneKeepsTheSameFloors() async throws {
        try await withMemory { agent in
            let project = UUID()
            try fact(MemoryNamespace.project(project).key, "The project prefers meetings on Thursday afternoons.")
            let (text, _) = await recall(
                agent, "Write a Swift function that parses ISO time strings", projectId: project)
            #expect(text == Self.onlyOverrides)
        }
    }

    // MARK: Degradation

    @Test func unavailableEmbedderDegradesToLexicalRecall() async throws {
        // `staticLocal` with no model on disk (the test root is empty): the
        // query cannot be embedded, recall still works on words.
        try await withMemory(provider: "staticLocal") { agent in
            try fact(agent, "The user's sailboat is named Peregrine Dusk.")
            try fact(agent, "The user has a dermatology appointment on the 14th with Dr. Quillfeather.")
            let (text, candidates) = await recall(agent, "What is the name of my sailboat?")
            #expect(text.contains("Peregrine Dusk"))
            #expect(!text.contains("Quillfeather"))
            #expect(candidates.allSatisfy { $0.vectorScore == nil })
            let (greeting, _) = await recall(agent, "Hello, dearie!")
            #expect(greeting == Self.onlyOverrides)
        }
    }

    @Test func cloudEmbedderWithoutEndpointDegradesToLexicalRecall() async throws {
        try await withMemory(provider: "cloud") { agent in
            try fact(agent, "The user's sailboat is named Peregrine Dusk.")
            let (text, _) = await recall(agent, "What is the name of my sailboat?")
            #expect(text.contains("Peregrine Dusk"))
        }
    }

    @Test func scoredSearchesReturnCosineAndRankByIt() async throws {
        try await withMemory { agent in
            try fact(agent, "alpha fact")
            try fact(agent, "beta fact")
            let facts = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent)
            let alpha = try #require(facts.first { $0.content == "alpha fact" })
            let beta = try #require(facts.first { $0.content == "beta fact" })
            try MemoryDatabase.shared.setPinnedFactEmbedding(factId: alpha.id, embedding: [1, 0, 0], provider: "t")
            try MemoryDatabase.shared.setPinnedFactEmbedding(factId: beta.id, embedding: [0, 1, 0], provider: "t")
            let hits = await MemorySearchService.shared.searchPinnedFactsScored(
                query: "anything", agentId: agent, topK: 5, embedding: .vector([0.9, 0.1, 0]))
            #expect(hits.map(\.item.content) == ["alpha fact", "beta fact"])
            #expect((hits[0].vectorScore ?? 0) > 0.9)
            #expect((hits[1].vectorScore ?? 1) < 0.2)
            // The unscored API still returns plain facts.
            let plain = await MemorySearchService.shared.searchPinnedFacts(query: "alpha", agentId: agent, topK: 5)
            #expect(plain.contains { $0.content == "alpha fact" })
            // topK 0 stays empty.
            let none = await MemorySearchService.shared.searchPinnedFactsScored(
                query: "alpha", agentId: agent, topK: 0, embedding: .unavailable)
            #expect(none.isEmpty)
        }
    }

    // MARK: Union of cosine top-k and text hits

    final class CallCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func bump() { lock.lock(); n += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    }

    /// Fix the query vector (and count embeds) for the body of `body`.
    private func withQueryVector(
        _ vector: [Float], counter: CallCounter, _ body: () async throws -> Void
    ) async throws {
        MemorySearchService.shared.embedQueryHook = { _, _ in
            counter.bump()
            return .vector(vector)
        }
        defer { MemorySearchService.shared.embedQueryHook = nil }
        try await body()
    }

    private func embedFact(_ agent: String, _ content: String, _ vector: [Float]?) throws {
        try fact(agent, content)
        guard let vector else { return }
        let stored = try #require(
            try MemoryDatabase.shared.loadPinnedFacts(agentId: agent).first { $0.content == content })
        try MemoryDatabase.shared.setPinnedFactEmbedding(factId: stored.id, embedding: vector, provider: "t")
    }

    @Test func aWordMatchingFactWithoutAVectorIsRecalledAlthoughOthersHaveVectors() async throws {
        try await withMemory(provider: "staticLocal") { agent in
            try embedFact(agent, "The user's gym is Basalt Athletic Club.", [1, 0, 0])
            try embedFact(agent, "The user's sailboat is named Peregrine Dusk.", nil)  // written while the model was missing
            let counter = CallCounter()
            try await withQueryVector([1, 0, 0], counter: counter) {
                let (text, _) = await recall(agent, "What is the name of my sailboat?")
                #expect(text.contains("Peregrine Dusk"))
            }
        }
    }

    @Test func aWordMatchingFactBelowTheCosineTopKIsRecalled() async throws {
        try await withMemory(provider: "staticLocal") { agent in
            // 800 tokens => 13 pinned results. Fill them with perfect-cosine fillers.
            for i in 0 ..< 14 {
                try embedFact(agent, "Filler note \(i) about tide tables and ropes.", [1, 0, 0])
            }
            try embedFact(agent, "The user's sailboat is named Peregrine Dusk.", [0, 1, 0])
            let counter = CallCounter()
            try await withQueryVector([1, 0, 0], counter: counter) {
                let (text, candidates) = await recall(agent, "What is the name of my sailboat?")
                #expect(text.contains("Peregrine Dusk"))
                // The strong word match outranks weak cosine hits? It is rank 0 by max(lexical, cosine)
                // only when lexical beats the 1.0 cosine, so it just has to be present and unique.
                #expect(candidates.filter { $0.line.contains("Peregrine Dusk") }.count == 1)
            }
        }
    }

    @Test func unionHasNoDuplicatesAndKeepsTheRealCosine() async throws {
        try await withMemory { agent in
            try embedFact(agent, "The user's sailboat is named Peregrine Dusk.", [1, 0, 0])
            try embedFact(agent, "The user's gym is Basalt Athletic Club.", [0, 1, 0])
            let hits = await MemorySearchService.shared.searchPinnedFactsScored(
                query: "sailboat", agentId: agent, topK: 5, embedding: .vector([1, 0, 0]), unionText: true)
            #expect(hits.count == 2)
            #expect(Set(hits.map(\.item.id)).count == 2)
            let boat = try #require(hits.first { $0.item.content.contains("sailboat") })
            #expect((boat.vectorScore ?? 0) > 0.99)
            // Without the union the plain search still returns at most topK.
            let capped = await MemorySearchService.shared.searchPinnedFacts(query: "sailboat", agentId: agent, topK: 1)
            #expect(capped.count == 1)
        }
    }

    @Test func aTextHitWithoutAVectorHasNoCosine() async throws {
        try await withMemory { agent in
            try embedFact(agent, "The user's gym is Basalt Athletic Club.", [0, 1, 0])
            try embedFact(agent, "The user's sailboat is named Peregrine Dusk.", nil)
            let hits = await MemorySearchService.shared.searchPinnedFactsScored(
                query: "sailboat", agentId: agent, topK: 5, embedding: .vector([1, 0, 0]), unionText: true)
            let boat = try #require(hits.first { $0.item.content.contains("sailboat") })
            #expect(boat.vectorScore == nil)
        }
    }

    @Test func aStrongWordMatchIsNotBuriedBehindWeakCosineHits() {
        let weak = (0 ..< 3).map {
            MemoryScoredHit(item: "weak \($0)", vectorScore: 0.3)
        }
        let strong = MemoryScoredHit(item: "The sailboat Peregrine", vectorScore: nil as Double?)
        let terms = MemoryLexicalRelevance.weightedQueryTerms("sailboat Peregrine")
        let ranked = MemorySearchService.rankedByRelevance(weak + [strong], terms: terms, text: { $0 })
        #expect(ranked.first?.item == "The sailboat Peregrine")
        // Stable among equals.
        #expect(ranked.dropFirst().map(\.item) == ["weak 0", "weak 1", "weak 2"])
    }

    // MARK: Embed once, project budget floor

    @Test func theQueryIsEmbeddedOnceForAllLanesAndBothNamespaces() async throws {
        try await withMemory(provider: "staticLocal") { agent in
            let project = UUID()
            try embedFact(agent, "The user's sailboat is named Peregrine Dusk.", [1, 0, 0])
            try embedFact(MemoryNamespace.project(project).key, "The project sailboat race starts in May.", [1, 0, 0])
            let counter = CallCounter()
            try await withQueryVector([1, 0, 0], counter: counter) {
                // A literal signal so the transcript lane runs too.
                _ = await recall(
                    agent, "What exactly did I say about my sailboat?", projectId: project)
            }
            #expect(counter.count == 1)
        }
    }

    @Test func projectLaneKeepsItsQuarterBudgetWhenTheAgentLaneIsFull() async throws {
        try await withMemory { agent in
            let project = UUID()
            let filler = String(repeating: "and the whole crew checks the lines before every passage ", count: 5)
            for i in 0 ..< 5 {
                try fact(agent, "Sailboat crew note \(i): \(filler)")
            }
            try fact(MemoryNamespace.project(project).key, "The sailboat charts live in the blue locker.")
            // Smallest budget: 800 characters. The agent lane's three long lines leave almost nothing.
            let (text, candidates) = await recall(
                agent, "What do I know about my sailboat crew?", projectId: project, budgetTokens: 200)
            #expect(text.contains("### Project memory"))
            #expect(text.contains("blue locker"))
            let agentChars = candidates.filter { $0.outcome == .injected && !$0.line.contains("blue locker") }
                .reduce(0) { $0 + $1.line.count + 1 }
            #expect(agentChars > 800 - 200)  // the agent lane really used the budget
        }
    }
}
