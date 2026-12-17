//
//  IntelMemoryFusedRecall.swift
//  OsaurusCore (Intel fork)
//
//  The pure half of Intel's fused recall (upstream #3693, `MemoryPlanner`,
//  which Intel does not compile): per-lane relevance floors, lane boosts
//  from the relevance gate's signals, weighted reciprocal-rank fusion and
//  packing under one character budget. No database, no network, no
//  embedder: `MemorySearchService.recall` (IntelMemoryConformers.swift)
//  fetches the hits and feeds them in; tests feed them in directly.
//
//  What differs from upstream, and why:
//  - Vector floors. Upstream's 0.19 / 0.25 are for VecturaKit's hybrid score
//    (0.5 cosine + 0.5 BM25) on potion-base-4M. Intel scores pure cosine on
//    potion-base-8M, or on a cloud embedder. See `MemoryVectorFloors`.
//  - Headers and wrapper keep Intel's existing "## Relevant memory" shape.
//  - Candidates carry a `reason` for diagnostics.
//

import Foundation

// MARK: - Hits and candidates

/// A search hit with its raw cosine score, or nil when it came from the
/// FTS5 text fallback (no embedder, no stored vectors, or a failed embed).
public struct MemoryScoredHit<Item: Sendable>: Sendable {
    public let item: Item
    public let vectorScore: Double?

    public init(item: Item, vectorScore: Double?) {
        self.item = item
        self.vectorScore = vectorScore
    }
}

/// One retrieved item and what the ranker decided about it. Diagnostic
/// only: never injected as such.
public struct MemoryRecallCandidate: Sendable, Codable, Equatable {
    public enum Lane: String, Sendable, Codable {
        case pinned, episode, transcript
    }

    public enum Outcome: String, Sendable, Codable {
        case injected
        case belowThreshold
        case overBudget
        /// Near-identical to a line the agent lane already showed.
        case duplicate
        /// An older episode or turn that still states a value a newer pinned
        /// fact replaced (Rosy build 92, item D).
        case superseded
    }

    /// Why the outcome is what it is.
    public enum Reason: String, Sendable, Codable {
        /// Gate off: nothing is filtered.
        case ungated
        case passedLexical
        case passedVector
        case passedBoth
        case belowFloors
        case overBudget
        case duplicate
        case superseded
    }

    public let lane: Lane
    public let line: String
    /// Position within its lane's search results (0 = best).
    public let rank: Int
    /// Cosine from the vector index; nil for text-fallback hits.
    public let vectorScore: Double?
    /// Share of the query's content terms the item contains (saturating).
    public let lexicalScore: Double
    public let fusedScore: Double
    /// Source row id (pinned fact id), for usage bookkeeping.
    public let sourceId: String?
    public var outcome: Outcome
    public var reason: Reason
}

// MARK: - Vector floors (PROVISIONAL)

/// Which embedder produced the scores. Decides which floor set applies.
public enum MemoryEmbedderKind: String, Sendable, Equatable {
    /// The bundled model2vec (potion-base-8M) embedder.
    case staticLocal
    /// An OpenAI-compatible `/v1/embeddings` provider the user chose.
    case cloud
    /// No embedder: every hit is a text hit and vector floors never apply.
    case none

    public init(provider: String) {
        switch provider {
        case "staticLocal": self = .staticLocal
        case "none": self = .none
        // "cloud", and anything unknown: the more conservative set.
        default: self = .cloud
        }
    }
}

public struct LaneVectorFloor: Sendable, Equatable {
    /// Cosine needed when no gate signal points at the lane.
    public let base: Double
    /// Cosine needed when a signal points at the lane.
    public let signalled: Double

    public init(base: Double, signalled: Double) {
        self.base = base
        self.signalled = signalled
    }
}

/// THE single place for vector (cosine) floors.
///
/// `.staticLocal` is CALIBRATED (2026-12-15/16) with
/// `scripts/memory/cosine_probe.sh` on real potion-base-8M vectors (pure
/// cosine, 20 labelled pairs): related facts 0.18-0.68 (mean 0.40),
/// unrelated at most 0.17 (mean 0.05); episode related 0.35 vs unrelated
/// 0.03; transcript related 0.48 vs unrelated at most 0.07. The old
/// provisional 0.45 / 0.55 admitted only 3 of 8 related facts and neither
/// the episode nor the transcript hit. Floors sit above the highest
/// unrelated cosine with a margin (0.25 facts and episodes, 0.30 for
/// noisier transcripts). Lexical (FTS5) hits enter independently, so a
/// fact sharing words with the question is found even below the floor.
/// Small sample: re-run the probe if Rosy shows misses or noise. Do not
/// copy upstream's numbers here (0.19 / 0.25 are on a hybrid 0.5 cosine +
/// 0.5 BM25 scale on potion-base-4M and mean something else).
///
/// `.cloud` is uncalibrated: a cloud model's cosine distribution is not
/// known, so with no gate signal a vector hit alone never enters
/// (`base == .infinity`): it needs lexical support. When a signal fires the
/// provisional `signalled` floor lets a strong vector hit through.
public struct MemoryVectorFloors: Sendable, Equatable {
    public let pinned: LaneVectorFloor
    public let episode: LaneVectorFloor
    public let transcript: LaneVectorFloor

    public init(pinned: LaneVectorFloor, episode: LaneVectorFloor, transcript: LaneVectorFloor) {
        self.pinned = pinned
        self.episode = episode
        self.transcript = transcript
    }

    public static func provisional(for kind: MemoryEmbedderKind) -> MemoryVectorFloors {
        switch kind {
        case .staticLocal:
            // Calibrated (potion-base-8M, pure cosine); see above.
            return MemoryVectorFloors(
                pinned: LaneVectorFloor(base: 0.25, signalled: 0.25),
                episode: LaneVectorFloor(base: 0.25, signalled: 0.25),
                transcript: LaneVectorFloor(base: 0.30, signalled: 0.30)
            )
        case .cloud:
            // PROVISIONAL and uncalibrated: lexical support required
            // unless a signal fires.
            return MemoryVectorFloors(
                pinned: LaneVectorFloor(base: .infinity, signalled: 0.50),
                episode: LaneVectorFloor(base: .infinity, signalled: 0.50),
                transcript: LaneVectorFloor(base: .infinity, signalled: 0.60)
            )
        case .none:
            return MemoryVectorFloors(
                pinned: LaneVectorFloor(base: .infinity, signalled: .infinity),
                episode: LaneVectorFloor(base: .infinity, signalled: .infinity),
                transcript: LaneVectorFloor(base: .infinity, signalled: .infinity)
            )
        }
    }

    func floor(for lane: MemoryRecallCandidate.Lane) -> LaneVectorFloor {
        switch lane {
        case .pinned: return pinned
        case .episode: return episode
        case .transcript: return transcript
        }
    }
}

// MARK: - Ranker

enum MemoryFusedRanker {
    /// One raw hit from a lane search, before scoring.
    struct Hit {
        let lane: MemoryRecallCandidate.Lane
        /// Position within the lane's results (0 = best).
        let rank: Int
        /// The rendered, dated line.
        let line: String
        /// The text lexical relevance is measured on.
        let text: String
        let vectorScore: Double?
        let sourceId: String?
    }

    /// Per-lane fusion weight and relevance floors. A hit is kept when its
    /// lexical OR vector relevance clears the floor.
    struct LanePolicy: Equatable {
        let weight: Double
        let lexicalFloor: Double
        let vectorFloor: Double

        static let ungated = LanePolicy(weight: 1, lexicalFloor: 0, vectorFloor: 0)
    }

    /// Lexical floors and fusion weights are upstream's (#3693). They act on
    /// term overlap, not on an embedding, so they transfer. Vector floors
    /// come from `MemoryVectorFloors`.
    private static let pinnedBase = (weight: 1.0, lexical: 0.3)
    private static let episodeBase = (weight: 1.0, lexical: 0.3)
    private static let transcriptBase = (weight: 0.5, lexical: 0.5)
    /// RRF constant. Small, because each lane returns a handful of hits and
    /// rank 1 vs rank 5 should matter.
    static let rrfK = 10.0

    static func policy(
        for lane: MemoryRecallCandidate.Lane,
        signals: MemoryRelevanceGate.Signals,
        mode: MemoryRelevanceGateMode,
        floors: MemoryVectorFloors
    ) -> LanePolicy {
        guard mode != .off else { return .ungated }
        let base: (weight: Double, lexical: Double)
        let boosted: Bool
        switch lane {
        case .pinned:
            base = pinnedBase
            boosted = signals.pointsAtPinned
        case .episode:
            base = episodeBase
            boosted = signals.pointsAtEpisodes
        case .transcript:
            base = transcriptBase
            boosted = signals.literalRecall
        }
        let vector = floors.floor(for: lane)
        // A lane the query's phrasing points at: twice the weight, lexical
        // floor cut by a third.
        return LanePolicy(
            weight: boosted ? base.weight * 2 : base.weight,
            lexicalFloor: boosted ? base.lexical * 2 / 3 : base.lexical,
            vectorFloor: boosted ? vector.signalled : vector.base
        )
    }

    /// Per-lane result counts, scaled with the budget (upstream's).
    static func topK(for lane: MemoryRecallCandidate.Lane, budgetTokens: Int) -> Int {
        switch lane {
        case .pinned: return max(3, min(15, budgetTokens / 60))
        case .episode: return max(2, min(8, budgetTokens / 120))
        case .transcript: return max(2, min(6, budgetTokens / 200))
        }
    }

    /// Whether the transcript lane is searched at all: never without a
    /// literal, temporal or prior-context signal (the 2026-11-01 Rosy
    /// trap), unless the gate is off.
    static func includesTranscript(signals: MemoryRelevanceGate.Signals, mode: MemoryRelevanceGateMode) -> Bool {
        mode == .off || signals.pointsAtTranscript
    }

    /// Whether any searched lane could admit a hit on its vector score alone.
    /// When none can (a cloud embedder with no gate signal, or no embedder),
    /// embedding the query would cost a call for nothing.
    static func vectorCanAdmit(
        signals: MemoryRelevanceGate.Signals, mode: MemoryRelevanceGateMode, floors: MemoryVectorFloors
    ) -> Bool {
        var lanes: [MemoryRecallCandidate.Lane] = [.pinned, .episode]
        if includesTranscript(signals: signals, mode: mode) { lanes.append(.transcript) }
        return lanes.contains { policy(for: $0, signals: signals, mode: mode, floors: floors).vectorFloor.isFinite }
    }

    /// Score every hit against its lane's policy.
    static func evaluate(
        hits: [Hit],
        query: String,
        signals: MemoryRelevanceGate.Signals,
        mode: MemoryRelevanceGateMode,
        floors: MemoryVectorFloors
    ) -> [MemoryRecallCandidate] {
        let queryTerms = MemoryLexicalRelevance.weightedQueryTerms(query)
        return hits.map { hit in
            let policy = policy(for: hit.lane, signals: signals, mode: mode, floors: floors)
            let lexical = MemoryLexicalRelevance.score(queryTerms: queryTerms, text: hit.text)
            let lexicalPass = lexical >= policy.lexicalFloor
            let vectorPass = hit.vectorScore.map { $0 >= policy.vectorFloor } ?? false
            let reason: MemoryRecallCandidate.Reason
            if mode == .off {
                reason = .ungated
            } else if lexicalPass && vectorPass {
                reason = .passedBoth
            } else if lexicalPass {
                reason = .passedLexical
            } else if vectorPass {
                reason = .passedVector
            } else {
                reason = .belowFloors
            }
            let passes = reason != .belowFloors
            return MemoryRecallCandidate(
                lane: hit.lane,
                line: hit.line,
                rank: hit.rank,
                vectorScore: hit.vectorScore,
                lexicalScore: lexical,
                fusedScore: policy.weight / (rrfK + Double(hit.rank + 1)),
                sourceId: hit.sourceId,
                outcome: passes ? .injected : .belowThreshold,
                reason: reason
            )
        }
    }

    /// Mark injected candidates that near-duplicate a line already shown
    /// (Jaccard > 0.85), so they cost no budget.
    static func dropDuplicates(_ candidates: inout [MemoryRecallCandidate], against alreadyShown: [Set<String>]) {
        guard !alreadyShown.isEmpty else { return }
        for index in candidates.indices where candidates[index].outcome == .injected {
            let tokens = TextSimilarity.tokenize(candidates[index].line)
            if alreadyShown.contains(where: { TextSimilarity.jaccardTokenized($0, tokens) > 0.85 }) {
                candidates[index].outcome = .duplicate
                candidates[index].reason = .duplicate
            }
        }
    }

    /// Rosy build 92, item D: after "my gym is now Basalt" a new chat once
    /// answered the old "Ironwood", because an episode or transcript turn
    /// from before the update still said so and was recalled beside the
    /// current fact. The pinned lane already hides superseded facts; this
    /// does the same for the other two lanes. An episode or turn is dropped
    /// when it is dated on or before the update, names a distinctive word of
    /// the OLD value that the new value lacks, and does not mention the new
    /// value (a line that records the change itself stays). Not applied when
    /// the user asks about history (literal or temporal signal), or to the
    /// pinned lane.
    static func suppressSuperseded(
        _ candidates: inout [MemoryRecallCandidate],
        pairs: [MemoryDatabase.SupersededFactPair],
        signals: MemoryRelevanceGate.Signals
    ) {
        guard !pairs.isEmpty, !signals.literalRecall, !signals.temporal else { return }
        struct Stale {
            let oldOnly: Set<String>
            let newOnly: Set<String>
            let since: String
        }
        let stale: [Stale] = pairs.compactMap { pair in
            let old = Set(MemoryLexicalRelevance.tokens(pair.oldContent))
            let new = Set(MemoryLexicalRelevance.tokens(pair.newContent))
            let oldOnly = old.subtracting(new).filter { $0.count >= 4 && !FTSQueryTerms.stopwords.contains($0) }
            guard !oldOnly.isEmpty else { return nil }
            return Stale(
                oldOnly: oldOnly, newOnly: new.subtracting(old).filter { $0.count >= 3 }, since: pair.validFrom)
        }
        guard !stale.isEmpty else { return }
        for index in candidates.indices
        where candidates[index].lane != .pinned && candidates[index].outcome == .injected {
            guard let day = lineDay(candidates[index].line) else { continue }
            let tokens = Set(MemoryLexicalRelevance.tokens(candidates[index].line))
            let isStale = stale.contains { s in
                day <= s.since && !tokens.isDisjoint(with: s.oldOnly) && tokens.isDisjoint(with: s.newOnly)
            }
            if isStale {
                candidates[index].outcome = .superseded
                candidates[index].reason = .superseded
            }
        }
    }

    /// The `yyyy-MM-dd` a dated line starts with ("- [2026-12-01] ...").
    static func lineDay(_ line: String) -> String? {
        guard let open = line.firstIndex(of: "[") else { return nil }
        let rest = line[line.index(after: open)...]
        guard rest.count >= 10 else { return nil }
        return PinnedFactKey.isoDay(String(rest.prefix(10)))
    }

    /// Pack injected candidates in fused order under `budgetChars`; whatever
    /// does not fit becomes `.overBudget`. `headers` (nil for the project
    /// lane, which has one header of its own) are charged once per lane.
    /// Returns the characters used.
    @discardableResult
    static func pack(
        _ candidates: inout [MemoryRecallCandidate],
        budgetChars: Int,
        headers: [MemoryRecallCandidate.Lane: String]?
    ) -> Int {
        let order = candidates.indices
            .filter { candidates[$0].outcome == .injected }
            .sorted {
                let a = candidates[$0], b = candidates[$1]
                if a.fusedScore != b.fusedScore { return a.fusedScore > b.fusedScore }
                return max(a.lexicalScore, a.vectorScore ?? 0) > max(b.lexicalScore, b.vectorScore ?? 0)
            }
        var used = 0
        var started: Set<MemoryRecallCandidate.Lane> = []
        for index in order {
            let candidate = candidates[index]
            let headerCost = started.contains(candidate.lane) ? 0 : (headers?[candidate.lane].map { $0.count + 3 } ?? 0)
            let cost = candidate.line.count + 1 + headerCost
            if used + cost > budgetChars {
                candidates[index].outcome = .overBudget
                candidates[index].reason = .overBudget
                continue
            }
            used += cost
            started.insert(candidate.lane)
        }
        return used
    }

    /// Injected lines of one lane, best rank first.
    static func injectedLines(_ candidates: [MemoryRecallCandidate], lane: MemoryRecallCandidate.Lane) -> [String] {
        candidates.filter { $0.lane == lane && $0.outcome == .injected }
            .sorted { $0.rank < $1.rank }
            .map(\.line)
    }

    // MARK: Dated lines

    static let lineCap = 220

    private static func capped(_ text: String, _ cap: Int = lineCap) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > cap ? String(t.prefix(cap)) + "…" : t
    }

    static func pinnedLine(content: String, date: String) -> String {
        date.isEmpty ? "- \(capped(content))" : "- [\(date)] \(capped(content))"
    }

    static func episodeLine(summary: String, decisions: String, conversationAt: String) -> String {
        var line = "- [\(conversationAt.prefix(10))] \(capped(summary))"
        if let first = decisions.split(separator: "\n").first.map(String.init), !first.isEmpty {
            line += " (decision: \(capped(first, 120)))"
        }
        return line
    }

    static func transcriptLine(role: String, content: String, createdAt: String) -> String {
        let who = role == "user" ? "You" : "Assistant"
        return "- [\(createdAt.prefix(10)), \(who)] \(capped(content, 200))"
    }
}

// MARK: - Lexical relevance

/// Query/item term overlap, the relevance signal that works with or without
/// the vector index (upstream #3693).
enum MemoryLexicalRelevance {
    /// Conversational words that carry no topic, on top of
    /// `FTSQueryTerms.stopwords`. Contractions split at the apostrophe, so
    /// "don't" arrives as "don".
    static let conversationalStopwords: Set<String> = [
        "don", "doesn", "didn", "isn", "aren", "wasn", "weren", "won", "wouldn", "couldn", "shouldn",
        "know", "say", "tell", "let", "get", "got", "want", "wants", "need", "like", "make", "give",
        "thing", "things", "anything", "something", "answer", "briefly", "good", "new", "one", "now",
        "today", "really", "think", "help",
    ]

    /// Saturating: matching min(|terms|, 4) of the query's content terms
    /// scores 1, so a long question isn't penalised for its extra words.
    static let saturation = 4

    /// A query content term. Names and identifiers (capitalised mid-sentence,
    /// or containing a digit: "Margarethe", "NUC", "KX-4471") are the
    /// strongest memory keys and count double.
    struct Term: Equatable {
        let text: String
        let weight: Double
    }

    static func tokens(_ text: String) -> [String] {
        fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func weightedQueryTerms(_ query: String) -> [Term] {
        var terms: [Term] = []
        var seen: Set<String> = []
        var current = ""
        var atSentenceStart = true
        var tokenStartsSentence = true
        func emit() {
            defer { current = "" }
            let folded = fold(current)
            let isNumber = folded.allSatisfy(\.isNumber)
            guard folded.count >= 3 || (isNumber && folded.count >= 2) else { return }
            guard !FTSQueryTerms.stopwords.contains(folded), !conversationalStopwords.contains(folded) else { return }
            guard seen.insert(folded).inserted else { return }
            let isKey =
                current.contains(where: \.isNumber)
                || (!tokenStartsSentence && current.first?.isUppercase == true)
            terms.append(Term(text: folded, weight: isKey ? 2 : 1))
        }
        for ch in query {
            if ch.isLetter || ch.isNumber {
                if current.isEmpty { tokenStartsSentence = atSentenceStart }
                current.append(ch)
            } else {
                if !current.isEmpty {
                    emit()
                    atSentenceStart = false
                }
                if ".?!¿¡\n:;".contains(ch) { atSentenceStart = true }
            }
        }
        if !current.isEmpty { emit() }
        return terms
    }

    static func queryTerms(_ query: String) -> [String] {
        weightedQueryTerms(query).map(\.text)
    }

    static func score(queryTerms: [Term], text: String) -> Double {
        guard !queryTerms.isEmpty else { return 0 }
        let itemTokens = Set(tokens(text))
        let matched = queryTerms.filter { term in itemTokens.contains { matches(term.text, $0) } }
            .reduce(0) { $0 + $1.weight }
        return min(1, matched / Double(min(queryTerms.count, saturation)))
    }

    /// Exact, or a shared prefix of four or more characters either way
    /// ("name" ~ "named", "meetings" ~ "meeting").
    static func matches(_ term: String, _ token: String) -> Bool {
        if term == token { return true }
        if term.count >= 4, token.hasPrefix(term) { return true }
        if token.count >= 4, term.hasPrefix(token) { return true }
        return false
    }
}
