//
//  IntelMemoryConformers.swift
//  OsaurusCore (Intel fork)
//
//  Intel memory search/index service. Replaces the upstream VecturaKit-backed
//  `MemorySearchService` (VecturaKit is a no-op stub on Intel): transcript turns
//  are embedded with the pure-Swift/cloud `EmbeddingClient` and stored as float32
//  BLOBs in the (now-compiled, SQLCipher-encrypted) transcript table; recall is
//  brute-force cosine via Accelerate, with FTS5 text search as a fallback when no
//  embedder is configured or no vectors exist yet.
//

#if OSAURUS_INTEL
import Accelerate
import Foundation

final class MemorySearchService: @unchecked Sendable {
    static let shared = MemorySearchService()
    private init() {}

    /// Open the memory DB (if enabled) and prewarm the local embedder so the
    /// first recall isn't delayed by a model download.
    func initialize() async {
        let cfg = MemoryConfigurationStore.load()
        guard cfg.enabled else { return }
        do {
            try MemoryDatabase.shared.open()
        } catch {
            MemoryLogger.database.warning("Intel memory DB open failed: \(error)")
        }
        // Chats deleted while the database was still closed.
        await MemoryService.shared.removeTranscripts(ofDeletedChats: [])
        await EmbeddingClient.shared.prewarm(for: cfg)
        // Rows written before the model existed (it is never downloaded
        // automatically) or by another embedder have no usable vector, so
        // only their words could ever find them (Rosy build 92, item B).
        Task.detached(priority: .utility) { _ = await MemorySearchService.shared.backfillEmbeddings() }
    }

    private let backfillLock = NSLock()
    private var backfilling = false

    private func beginBackfill() -> Bool {
        backfillLock.lock()
        defer { backfillLock.unlock() }
        if backfilling { return false }
        backfilling = true
        return true
    }

    private func endBackfill() {
        backfillLock.lock()
        defer { backfillLock.unlock() }
        backfilling = false
    }

    /// Embed the rows that have no vector from the CURRENT embedder: active
    /// pinned facts and episodes (all, up to `limitPerKind`) and the newest
    /// transcript turns. Safe to call often: one run at a time, a no-op when
    /// memory is off, the provider is not the on-device model, or the model is
    /// not available (it never downloads one), bounded per call. Returns how many rows were indexed.
    /// Upstream rebuilds its index on a profile change
    /// (`EmbeddingIndexMaintenance`); Intel had no counterpart.
    @discardableResult
    func backfillEmbeddings(limitPerKind: Int = 300, transcriptLimit: Int = 200) async -> Int {
        let cfg = MemoryConfigurationStore.load()
        // On-device only: a bulk re-embed of old chats must never become a
        // surprise upload to a cloud embedding endpoint.
        guard cfg.enabled, cfg.embeddingProvider == "staticLocal", MemoryDatabase.shared.isOpen,
            let provider = EmbeddingClient.shared.activeIdentifier(for: cfg)
        else { return 0 }
        guard beginBackfill() else { return 0 }
        defer { endBackfill() }
        let db = MemoryDatabase.shared
        let facts = (try? db.pinnedFactsNeedingEmbedding(provider: provider, limit: limitPerKind)) ?? []
        let episodes = (try? db.episodesNeedingEmbedding(provider: provider, limit: limitPerKind)) ?? []
        let turns = (try? db.transcriptNeedingEmbedding(provider: provider, limit: transcriptLimit)) ?? []
        guard !(facts.isEmpty && episodes.isEmpty && turns.isEmpty) else { return 0 }
        // The embedder may be unavailable (model not downloaded, cloud
        // unreachable): one probe, and stop instead of failing per row.
        guard case .vector = await embedQuery("memory index check", config: cfg) else { return 0 }
        var indexed = 0
        for fact in facts {
            await indexPinnedFact(fact)
            indexed += 1
        }
        for episode in episodes {
            await indexEpisode(episode)
            indexed += 1
        }
        for turn in turns {
            await indexTranscriptTurn(turn)
            indexed += 1
        }
        MemoryLogger.database.info("Intel embedding backfill indexed \(indexed) row(s)")
        return indexed
    }

    /// Embed a freshly-inserted transcript turn and persist its vector (matched
    /// by composite key). No-op when memory or embeddings are disabled.
    func indexTranscriptTurn(_ turn: TranscriptTurn) async {
        let cfg = MemoryConfigurationStore.load()
        guard cfg.enabled, cfg.embeddingProvider != "none" else { return }
        let content = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        do {
            guard let vec = try await EmbeddingClient.shared.embedOne(content, config: cfg),
                !vec.isEmpty
            else { return }
            let provider = EmbeddingClient.shared.activeIdentifier(for: cfg) ?? "unknown"
            try MemoryDatabase.shared.setTranscriptEmbedding(
                agentId: turn.agentId, conversationId: turn.conversationId,
                chunkIndex: turn.chunkIndex, embedding: vec, provider: provider)
        } catch {
            MemoryLogger.database.warning("Intel indexTranscriptTurn failed: \(error)")
        }
    }

    /// How a search obtains its query vector. `recall` embeds the query ONCE
    /// and hands the result to all three lanes; standalone callers (the
    /// `search_memory` tool, the host API) let the search embed it itself.
    enum QueryEmbedding {
        /// Embed the query inside the search.
        case compute
        /// The caller already embedded it.
        case vector([Float])
        /// Embeddings are off or the embed failed: text search only.
        case unavailable
    }

    /// Test seam: replaces the embedder call (to count calls or supply a vector).
    var embedQueryHook: (@Sendable (String, MemoryConfiguration) async -> QueryEmbedding)?

    /// Embed `query` for the configured provider. `.unavailable` when
    /// embeddings are off or the embed fails (degrades to lexical recall).
    func embedQuery(_ query: String, config cfg: MemoryConfiguration) async -> QueryEmbedding {
        if let hook = embedQueryHook { return await hook(query, cfg) }
        guard cfg.embeddingProvider != "none" else { return .unavailable }
        guard let vec = try? await EmbeddingClient.shared.embedOne(query, config: cfg), !vec.isEmpty else {
            return .unavailable
        }
        return .vector(vec)
    }

    private func queryVector(
        _ query: String, config cfg: MemoryConfiguration, embedding: QueryEmbedding
    ) async -> [Float]? {
        switch embedding {
        case .vector(let v): return v.isEmpty ? nil : v
        case .unavailable: return nil
        case .compute:
            if case .vector(let v) = await embedQuery(query, config: cfg) { return v }
            return nil
        }
    }

    /// Cosine top-k, optionally unioned with the FTS5 text hits (same limit).
    /// `scored` is every comparable row, best cosine first. A row that matches
    /// the query's words but ranks below the cosine top-k, or has no stored
    /// vector yet (written while the model was missing), would otherwise
    /// never be recalled: Intel scores pure cosine, where upstream's hybrid
    /// score covers it. Text hits that have a vector keep their real cosine;
    /// the rest have none. No duplicates.
    private static func unionHits<T: Sendable>(
        scored: [(item: T, score: Float)], text: [T], topK: Int, key: (T) -> String
    ) -> [MemoryScoredHit<T>] {
        var out = scored.prefix(topK).map { MemoryScoredHit(item: $0.item, vectorScore: Double($0.score)) }
        var seen = Set(out.map { key($0.item) })
        let cosineByKey = Dictionary(
            scored.map { (key($0.item), $0.score) }, uniquingKeysWith: { first, _ in first })
        for item in text where seen.insert(key(item)).inserted {
            out.append(MemoryScoredHit(item: item, vectorScore: cosineByKey[key(item)].map(Double.init)))
        }
        return out
    }

    /// Order a lane's candidates by max(lexical, cosine), best first, with a
    /// stable tie-break (input order), so a strong word match is not buried
    /// behind k weak cosine hits. The simpler of the two options considered;
    /// it only changes which hit is rank 0, 1, ... for the fusion weights.
    static func rankedByRelevance<T: Sendable>(
        _ hits: [MemoryScoredHit<T>], terms: [MemoryLexicalRelevance.Term], text: (T) -> String
    ) -> [MemoryScoredHit<T>] {
        var keyed: [(index: Int, hit: MemoryScoredHit<T>, relevance: Double)] = []
        for (index, hit) in hits.enumerated() {
            let lexical = MemoryLexicalRelevance.score(queryTerms: terms, text: text(hit.item))
            keyed.append((index, hit, max(lexical, hit.vectorScore ?? 0)))
        }
        keyed.sort { lhs, rhs in
            lhs.relevance != rhs.relevance ? lhs.relevance > rhs.relevance : lhs.index < rhs.index
        }
        return keyed.map { $0.hit }
    }

    /// Semantic recall over stored transcript embeddings (cosine top-k), with an
    /// FTS5 text-search fallback when embeddings are unavailable.
    func searchTranscript(
        query: String, agentId: String? = nil, days: Int = 365, topK: Int = 10
    ) async -> [TranscriptTurn] {
        await searchTranscriptScored(query: query, agentId: agentId, days: days, topK: topK).map(\.item)
    }

    /// `searchTranscript` with each hit's cosine score (nil for text-fallback hits).
    func searchTranscriptScored(
        query: String, agentId: String? = nil, days: Int = 365, topK: Int = 10,
        embedding: QueryEmbedding = .compute, unionText: Bool = false
    ) async -> [MemoryScoredHit<TranscriptTurn>] {
        // "This agent only": re-check ownership of whatever the queries returned.
        let restricted = MemoryScopeResolver.restrictedAgentId(forNamespace: agentId)
        let hits = await searchTranscriptScoredUnchecked(
            query: query, agentId: agentId, days: days, topK: topK,
            embedding: embedding, unionText: unionText)
        guard restricted != nil else { return hits }
        return hits.filter { MemoryScopeResolver.owns(rowAgentId: $0.item.agentId, restrictedTo: restricted) }
    }

    private func searchTranscriptScoredUnchecked(
        query: String, agentId: String? = nil, days: Int = 365, topK: Int = 10,
        embedding: QueryEmbedding = .compute, unionText: Bool = false
    ) async -> [MemoryScoredHit<TranscriptTurn>] {
        let cfg = MemoryConfigurationStore.load()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, topK > 0 else { return [] }

        if let qvec = await queryVector(trimmed, config: cfg, embedding: embedding),
            let rows = try? MemoryDatabase.shared.loadEmbeddedTranscript(
                agentId: agentId, days: days, limit: 1000), !rows.isEmpty
        {
            let scored =
                rows
                .compactMap { row -> (TranscriptTurn, Float)? in
                    guard row.vector.count == qvec.count else { return nil }
                    return (row.turn, Self.cosine(qvec, row.vector))
                }
                .sorted { $0.1 > $1.1 }
            if !scored.isEmpty {
                let text =
                    unionText
                    ? ((try? MemoryDatabase.shared.searchTranscriptText(
                        query: trimmed, agentId: agentId, days: days, limit: topK)) ?? [])
                    : []
                return Self.unionHits(
                    scored: scored.map { ($0.0, $0.1) }, text: text, topK: topK,
                    key: { "\($0.agentId)|\($0.conversationId)|\($0.chunkIndex)" })
            }
        }

        return
            ((try? MemoryDatabase.shared.searchTranscriptText(
                query: trimmed, agentId: agentId, days: days, limit: topK)) ?? [])
            .map { MemoryScoredHit(item: $0, vectorScore: nil) }
    }

    /// Embed a freshly-distilled episode and persist its vector onto the v9
    /// `episodes` embedding columns. Called by the distillation orchestrator
    /// (`MemoryService.performDistillSession`) right after the episode is
    /// inserted. The searchable read side (cosine over episodes) lands in the
    /// layered-recall work; this is the write/index half. No-op when memory or
    /// embeddings are disabled.
    func indexEpisode(_ episode: Episode) async {
        let cfg = MemoryConfigurationStore.load()
        guard cfg.enabled, cfg.embeddingProvider != "none", episode.id > 0 else { return }
        // Embed the summary plus its topic/entity hints so recall can match on
        // either the gist or a named entity ("what did we decide about X").
        let parts = [episode.summary, episode.topicsCSV, episode.entitiesCSV]
            .filter { !$0.isEmpty }
        let content = parts.joined(separator: " — ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        do {
            guard let vec = try await EmbeddingClient.shared.embedOne(content, config: cfg),
                !vec.isEmpty
            else { return }
            let provider = EmbeddingClient.shared.activeIdentifier(for: cfg) ?? "unknown"
            try MemoryDatabase.shared.setEpisodeEmbedding(
                episodeId: episode.id, embedding: vec, provider: provider)
        } catch {
            MemoryLogger.database.warning("Intel indexEpisode failed: \(error)")
        }
    }

    /// Embed a freshly-promoted pinned fact and persist its vector onto the v9
    /// `pinned_facts` embedding columns. Counterpart of `indexEpisode`.
    func indexPinnedFact(_ fact: PinnedFact) async {
        let cfg = MemoryConfigurationStore.load()
        guard cfg.enabled, cfg.embeddingProvider != "none" else { return }
        let content = fact.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        do {
            guard let vec = try await EmbeddingClient.shared.embedOne(content, config: cfg),
                !vec.isEmpty
            else { return }
            let provider = EmbeddingClient.shared.activeIdentifier(for: cfg) ?? "unknown"
            try MemoryDatabase.shared.setPinnedFactEmbedding(
                factId: fact.id, embedding: vec, provider: provider)
        } catch {
            MemoryLogger.database.warning("Intel indexPinnedFact failed: \(error)")
        }
    }

    /// Semantic recall over distilled episodes (cosine top-k), with an FTS5
    /// text-search fallback. Counterpart of `searchTranscript`.
    func searchEpisodes(
        query: String, agentId: String? = nil, days: Int = 365, topK: Int = 4
    ) async -> [Episode] {
        await searchEpisodesScored(query: query, agentId: agentId, days: days, topK: topK).map(\.item)
    }

    func searchEpisodesScored(
        query: String, agentId: String? = nil, days: Int = 365, topK: Int = 4,
        embedding: QueryEmbedding = .compute, unionText: Bool = false
    ) async -> [MemoryScoredHit<Episode>] {
        // "This agent only": re-check ownership of whatever the queries returned.
        let restricted = MemoryScopeResolver.restrictedAgentId(forNamespace: agentId)
        let hits = await searchEpisodesScoredUnchecked(
            query: query, agentId: agentId, days: days, topK: topK,
            embedding: embedding, unionText: unionText)
        guard restricted != nil else { return hits }
        return hits.filter { MemoryScopeResolver.owns(rowAgentId: $0.item.agentId, restrictedTo: restricted) }
    }

    private func searchEpisodesScoredUnchecked(
        query: String, agentId: String? = nil, days: Int = 365, topK: Int = 4,
        embedding: QueryEmbedding = .compute, unionText: Bool = false
    ) async -> [MemoryScoredHit<Episode>] {
        let cfg = MemoryConfigurationStore.load()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, topK > 0 else { return [] }

        if let qvec = await queryVector(trimmed, config: cfg, embedding: embedding),
            let rows = try? MemoryDatabase.shared.loadEmbeddedEpisodes(
                agentId: agentId, days: days, limit: 1000), !rows.isEmpty
        {
            let scored =
                rows
                .compactMap { row -> (Episode, Float)? in
                    guard row.vector.count == qvec.count else { return nil }
                    return (row.episode, Self.cosine(qvec, row.vector))
                }
                .sorted { $0.1 > $1.1 }
            if !scored.isEmpty {
                let text =
                    unionText
                    ? ((try? MemoryDatabase.shared.searchEpisodesText(
                        query: trimmed, agentId: agentId, limit: topK)) ?? [])
                    : []
                return Self.unionHits(
                    scored: scored.map { ($0.0, $0.1) }, text: text, topK: topK, key: { "\($0.id)" })
            }
        }

        return
            ((try? MemoryDatabase.shared.searchEpisodesText(
                query: trimmed, agentId: agentId, limit: topK)) ?? [])
            .map { MemoryScoredHit(item: $0, vectorScore: nil) }
    }

    /// Semantic recall over pinned facts (cosine top-k), FTS5 fallback.
    func searchPinnedFacts(
        query: String, agentId: String? = nil, topK: Int = 6
    ) async -> [PinnedFact] {
        await searchPinnedFactsScored(query: query, agentId: agentId, topK: topK).map(\.item)
    }

    func searchPinnedFactsScored(
        query: String, agentId: String? = nil, topK: Int = 6,
        embedding: QueryEmbedding = .compute, unionText: Bool = false
    ) async -> [MemoryScoredHit<PinnedFact>] {
        // "This agent only": re-check ownership of whatever the queries returned.
        let restricted = MemoryScopeResolver.restrictedAgentId(forNamespace: agentId)
        let hits = await searchPinnedFactsScoredUnchecked(
            query: query, agentId: agentId, topK: topK,
            embedding: embedding, unionText: unionText)
        guard restricted != nil else { return hits }
        return hits.filter { MemoryScopeResolver.owns(rowAgentId: $0.item.agentId, restrictedTo: restricted) }
    }

    private func searchPinnedFactsScoredUnchecked(
        query: String, agentId: String? = nil, topK: Int = 6,
        embedding: QueryEmbedding = .compute, unionText: Bool = false
    ) async -> [MemoryScoredHit<PinnedFact>] {
        let cfg = MemoryConfigurationStore.load()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, topK > 0 else { return [] }

        if let qvec = await queryVector(trimmed, config: cfg, embedding: embedding),
            let rows = try? MemoryDatabase.shared.loadEmbeddedPinnedFacts(
                agentId: agentId, limit: 1000), !rows.isEmpty
        {
            let scored =
                rows
                .compactMap { row -> (PinnedFact, Float)? in
                    guard row.vector.count == qvec.count else { return nil }
                    return (row.fact, Self.cosine(qvec, row.vector))
                }
                .sorted { $0.1 > $1.1 }
            if !scored.isEmpty {
                let text =
                    unionText
                    ? ((try? MemoryDatabase.shared.searchPinnedFactsText(
                        query: trimmed, agentId: agentId, limit: topK)) ?? [])
                    : []
                return Self.unionHits(
                    scored: scored.map { ($0.0, $0.1) }, text: text, topK: topK, key: { $0.id })
            }
        }

        return
            ((try? MemoryDatabase.shared.searchPinnedFactsText(
                query: trimmed, agentId: agentId, limit: topK)) ?? [])
            .map { MemoryScoredHit(item: $0, vectorScore: nil) }
    }

    // MARK: - Recall

    /// Assemble the recalled memory block injected before the user's turn.
    ///
    /// Layers, within one shared character budget derived from `budgetTokens`:
    ///   1. **Identity**: user-authored overrides always; the auto-derived
    ///      profile only when a gate signal fired.
    ///   2. **Pinned facts, episodes, transcript**: fused (see
    ///      `IntelMemoryFusedRecall.swift`): floors, reciprocal-rank fusion,
    ///      dated lines, one budget. Transcript only on a signal.
    ///   3. **Project memory**: `projectId` adds a second additive lane over
    ///      the `project-<uuid>` namespace, mirroring upstream's
    ///      `appendProjectMemory`, floored at a quarter of the total budget.
    ///
    /// Returns nil when memory is off, the query is empty, or nothing matched.
    /// Defaulted `projectId`/`diagnostics` keep existing callers compiling.

    /// Names the relevance gate matches against: names from the agent's
    /// recent episodes and words of the identity overrides (four letters or
    /// more), as upstream's assembler feeds it.
    private static func knownEntities(agentId: String?, identity: Identity?) -> [String] {
        let recentEpisodes =
            agentId.flatMap { try? MemoryDatabase.shared.loadEpisodes(agentId: $0, days: 90, limit: 25) } ?? []
        let entities = Set(
            recentEpisodes.flatMap(\.entities)
                + (identity?.overrides ?? []).flatMap { $0.split(separator: " ").map(String.init) }
        ).filter { $0.count >= 4 }
        return Array(entities)
    }

    /// Upstream `MemoryRelevanceGate.decide`, fed as upstream's assembler feeds it.
    static func recallSection(
        for query: String, agentId: String?, identity: Identity?, mode: MemoryRelevanceGateMode
    ) -> MemoryRecallSection {
        MemoryRelevanceGate.decide(
            query: query, identity: identity,
            knownEntities: knownEntities(agentId: agentId, identity: identity), mode: mode)
    }

    /// Every heuristic that fired for `query` (upstream #3693's `signals`).
    static func recallSignals(
        for query: String, agentId: String?, identity: Identity?
    ) -> MemoryRelevanceGate.Signals {
        MemoryRelevanceGate.signals(
            query: query, knownEntities: knownEntities(agentId: agentId, identity: identity))
    }

    /// Section headers inside the recalled block, per lane.
    static let laneHeaders: [MemoryRecallCandidate.Lane: String] = [
        .pinned: "### Things to remember",
        .episode: "### Past sessions",
        .transcript: "### Earlier conversation detail",
    ]

    /// Search the three lanes of one namespace and score them against the
    /// floors. The transcript lane is searched only when the query points
    /// back at earlier words or time (or the gate is off).
    private func fusedCandidates(
        namespace: String?, query: String, days: Int, budgetTokens: Int,
        signals: MemoryRelevanceGate.Signals, mode: MemoryRelevanceGateMode,
        floors: MemoryVectorFloors, embedding: QueryEmbedding
    ) async -> [MemoryRecallCandidate] {
        let includeTranscript = MemoryFusedRanker.includesTranscript(signals: signals, mode: mode)
        async let pinnedHits = searchPinnedFactsScored(
            query: query, agentId: namespace,
            topK: MemoryFusedRanker.topK(for: .pinned, budgetTokens: budgetTokens), embedding: embedding,
            unionText: true)
        async let episodeHits = searchEpisodesScored(
            query: query, agentId: namespace, days: days,
            topK: MemoryFusedRanker.topK(for: .episode, budgetTokens: budgetTokens), embedding: embedding,
            unionText: true)
        async let transcriptHits: [MemoryScoredHit<TranscriptTurn>] =
            includeTranscript
            ? searchTranscriptScored(
                query: query, agentId: namespace, days: days,
                topK: MemoryFusedRanker.topK(for: .transcript, budgetTokens: budgetTokens), embedding: embedding,
                unionText: true)
            : []

        let terms = MemoryLexicalRelevance.weightedQueryTerms(query)
        let pinned = Self.rankedByRelevance(await pinnedHits, terms: terms, text: { $0.content })
        let keyInfo = (try? MemoryDatabase.shared.pinnedFactKeyInfo(factIds: pinned.map(\.item.id))) ?? [:]
        var hits: [MemoryFusedRanker.Hit] = []
        for (rank, hit) in pinned.enumerated() {
            let fact = hit.item
            let date = keyInfo[fact.id]?.validFrom ?? String(fact.createdAt.prefix(10))
            hits.append(
                .init(
                    lane: .pinned, rank: rank,
                    line: MemoryFusedRanker.pinnedLine(content: fact.content, date: date),
                    text: fact.content, vectorScore: hit.vectorScore, sourceId: fact.id))
        }
        let episodes = Self.rankedByRelevance(
            await episodeHits, terms: terms,
            text: { [$0.summary, $0.topicsCSV, $0.entitiesCSV, $0.decisions].joined(separator: " ") })
        for (rank, hit) in episodes.enumerated() {
            let ep = hit.item
            hits.append(
                .init(
                    lane: .episode, rank: rank,
                    line: MemoryFusedRanker.episodeLine(
                        summary: ep.summary, decisions: ep.decisions, conversationAt: ep.conversationAt),
                    text: [ep.summary, ep.topicsCSV, ep.entitiesCSV, ep.decisions].joined(separator: " "),
                    vectorScore: hit.vectorScore, sourceId: nil))
        }
        let turns = Self.rankedByRelevance(await transcriptHits, terms: terms, text: { $0.content })
        for (rank, hit) in turns.enumerated() {
            let turn = hit.item
            hits.append(
                .init(
                    lane: .transcript, rank: rank,
                    line: MemoryFusedRanker.transcriptLine(
                        role: turn.role, content: turn.content, createdAt: turn.createdAt),
                    text: turn.content, vectorScore: hit.vectorScore, sourceId: nil))
        }
        var evaluated = MemoryFusedRanker.evaluate(
            hits: hits, query: query, signals: signals, mode: mode, floors: floors)
        // Current facts win over older episodes and turns that still state a
        // replaced value (item D). Gate off = no filtering at all.
        if mode != .off, let namespace,
            let pairs = try? MemoryDatabase.shared.supersededFactPairs(agentId: namespace)
        {
            MemoryFusedRanker.suppressSuperseded(&evaluated, pairs: pairs, signals: signals)
        }
        return evaluated
    }

    /// Usage feeds the consolidator's promotion/decay (upstream's).
    private static func bumpUsage(_ candidates: [MemoryRecallCandidate]) {
        let ids = candidates.compactMap { $0.outcome == .injected ? $0.sourceId : nil }
        if !ids.isEmpty { try? MemoryDatabase.shared.bumpPinnedFactUsage(ids: ids) }
    }

    /// Fused recall (upstream #3693, adapted): pinned facts, episodes and
    /// transcript turns are fetched together, kept only above their relevance
    /// floors, ranked by weighted reciprocal-rank fusion and packed under ONE
    /// budget. `diagnostics`, when passed, receives every candidate and what
    /// was decided about it. Nothing is injected on a no-signal turn that
    /// clears no floor: that is the 2026-11-01 Rosy trap (see `recall`).
    func recall(
        query: String, agentId: String? = nil, projectId: UUID? = nil, days: Int, budgetTokens: Int,
        diagnostics: (@Sendable (_ candidates: [MemoryRecallCandidate]) -> Void)? = nil
    ) async -> String? {
        let cfg = MemoryConfigurationStore.load()
        guard cfg.enabled else { return nil }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        // Memory scope "This agent only" (Intel): the shared `project-<uuid>`
        // lane mixes what every agent in the project learned, so a scoped
        // agent recalls its own lane only. Identity stays user-level.
        let projectId = MemoryScopeResolver.restrictedAgentId(forNamespace: agentId) == nil ? projectId : nil

        let totalCharBudget = max(200, budgetTokens) * MemoryConfiguration.charsPerToken
        var charBudget = totalCharBudget
        var blocks: [String] = []
        let mode = cfg.relevanceGateMode

        // Upstream's relevance gate: decide from the message alone what the
        // query points at. THE TRAP: Intel recalled facts, sessions and old
        // chat excerpts on EVERY turn until 2026-11-01, and Rosy showed a
        // model answering those excerpts instead of the user. So with no
        // signal only the identity overrides are certain; a fact or episode
        // enters only above its floor, and raw transcript never enters
        // without a literal, temporal or prior-context signal.
        let loadedIdentity = try? MemoryDatabase.shared.loadIdentity()
        let signals =
            q.count >= 3
            ? Self.recallSignals(for: q, agentId: agentId, identity: loadedIdentity)
            : MemoryRelevanceGate.Signals()
        let gateFired = mode == .off || signals.anyFired

        // Layer 1: Identity. Overrides are always on (tiny, user-authored);
        // the auto-derived profile text only when a signal fired.
        var overrideLines: [String] = []
        if let identity = loadedIdentity {
            var idLines: [String] = []
            for override in identity.overrides.prefix(12) {
                let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let line = "- \(trimmed)"
                guard line.count <= charBudget else { break }
                charBudget -= line.count
                idLines.append(line)
            }
            overrideLines = idLines
            if gateFired {
                let content = identity.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty {
                    let snippet = String(content.prefix(min(charBudget, 600)))
                    if !snippet.isEmpty, snippet.count <= charBudget {
                        charBudget -= snippet.count
                        idLines.append(snippet)
                    }
                }
            }
            if !idLines.isEmpty {
                blocks.append("### About you\n" + idLines.joined(separator: "\n"))
            }
        }

        var laneBlocks: [String] = []
        // Too short to mean anything (and the gate is on): identity only.
        if q.count >= 3 || mode == .off {
            let floors = MemoryVectorFloors.provisional(for: MemoryEmbedderKind(provider: cfg.embeddingProvider))
            // Embed the query ONCE for every lane and both namespaces, and
            // not at all when no vector hit could be admitted (cloud
            // embedder with no signal): no network call on an ordinary turn.
            let embedding: QueryEmbedding =
                MemoryFusedRanker.vectorCanAdmit(signals: signals, mode: mode, floors: floors)
                ? await embedQuery(q, config: cfg) : .unavailable

            // Agent lane.
            var candidates = await fusedCandidates(
                namespace: agentId, query: q, days: days, budgetTokens: budgetTokens,
                signals: signals, mode: mode, floors: floors, embedding: embedding)
            charBudget -= MemoryFusedRanker.pack(&candidates, budgetChars: charBudget, headers: Self.laneHeaders)
            Self.bumpUsage(candidates)
            var allCandidates = candidates
            for lane in [MemoryRecallCandidate.Lane.pinned, .episode, .transcript] {
                let lines = MemoryFusedRanker.injectedLines(candidates, lane: lane)
                guard !lines.isEmpty, let header = Self.laneHeaders[lane] else { continue }
                laneBlocks.append(header + "\n" + lines.joined(separator: "\n"))
            }

            // Project lane (additive, Phase 5): every chat in a project also
            // recalls that project's shared `project-<uuid>` namespace, on top
            // of the agent's own memory above, mirroring upstream's
            // `appendProjectMemory`. Budget floored at 1/4 of the total so the
            // agent lane can't starve it, but otherwise gets whatever the
            // agent lane left unspent. Lines the agent lane already shows
            // (Jaccard > 0.85) are dropped before they cost budget.
            if let projectId {
                var projectCandidates = await fusedCandidates(
                    namespace: MemoryNamespace.project(projectId).key, query: q, days: days,
                    budgetTokens: budgetTokens, signals: signals, mode: mode, floors: floors,
                    embedding: embedding)
                let alreadyShown = (blocks + laneBlocks).flatMap { $0.split(separator: "\n") }
                    .map { TextSimilarity.tokenize(String($0)) }
                MemoryFusedRanker.dropDuplicates(&projectCandidates, against: alreadyShown)
                MemoryFusedRanker.pack(
                    &projectCandidates, budgetChars: max(totalCharBudget / 4, charBudget), headers: nil)
                Self.bumpUsage(projectCandidates)
                allCandidates += projectCandidates
                let projectLines = [MemoryRecallCandidate.Lane.pinned, .episode, .transcript]
                    .flatMap { MemoryFusedRanker.injectedLines(projectCandidates, lane: $0) }
                if !projectLines.isEmpty {
                    laneBlocks.append("### Project memory\n" + projectLines.joined(separator: "\n"))
                }
            }
            diagnostics?(allCandidates)
        }

        if laneBlocks.isEmpty {
            // No signal and nothing cleared a floor (a greeting, an ordinary
            // question): only the user's identity overrides, as before.
            guard gateFired else {
                return overrideLines.isEmpty ? nil : "### About you\n" + overrideLines.joined(separator: "\n")
            }
            guard !blocks.isEmpty else { return nil }
            return "## Relevant memory\n" + blocks.joined(separator: "\n\n")
        }
        return "## Relevant memory\n" + (blocks + laneBlocks).joined(separator: "\n\n")
    }

    /// Clearing memory deletes the DB file directly (see the Intel Memory view),
    /// which removes stored vectors too — so there's nothing extra to wipe here.
    func clearIndex() async {}

    /// Cosine similarity. Inputs are typically L2-normalized (static + OpenAI
    /// embeddings are), but we divide by norms to be safe.
    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0
        var na: Float = 0
        var nb: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(a.count))
        vDSP_svesq(a, 1, &na, vDSP_Length(a.count))
        vDSP_svesq(b, 1, &nb, vDSP_Length(b.count))
        let denom = na.squareRoot() * nb.squareRoot()
        return denom > 1e-12 ? dot / denom : 0
    }
}
#endif
