//
//  IntelMemoryCosineProbeTests.swift
//  OsaurusCoreTests
//
//  OPT-IN calibration probe for the PROVISIONAL vector floors in
//  `MemoryVectorFloors` (IntelMemoryFusedRecall.swift). It does nothing
//  unless OSAURUS_COSINE_PROBE_DIR names a directory that holds the
//  converted potion-base-8M files (potion.f32, vocab.txt, meta.json). It
//  never downloads a model and never looks in the app's folders. Run with
//  scripts/memory/cosine_probe.sh, which goes through the safe test gate.
//
//  Output: one `COSINE_PROBE` line per pair (cosine, label, query, text) and
//  a summary with the highest unrelated and the lowest related cosine per
//  lane kind, which is what a floor must sit between.
//

import Foundation
import Testing

@testable import OsaurusCore

struct IntelMemoryCosineProbeTests {
    private struct Pair {
        let related: Bool
        let lane: String
        let query: String
        let text: String
    }

    private static let pairs: [Pair] = [
        // Related: a fact the question is about.
        Pair(related: true, lane: "fact", query: "What is the name of my boat?", text: "The user's sailboat is named Peregrine Dusk."),
        Pair(related: true, lane: "fact", query: "Which gym do I go to?", text: "The user's gym is Basalt Athletic Club."),
        Pair(related: true, lane: "fact", query: "Where does my sister live?", text: "The user's sister Margarethe lives in Tromsø."),
        Pair(related: true, lane: "fact", query: "What do I drink in the morning?", text: "The user drinks black coffee every morning."),
        Pair(related: true, lane: "fact", query: "Suggest the next upgrade for the home lab", text: "The user's home lab runs on a ZimaBoard named Tidewater."),
        Pair(related: true, lane: "fact", query: "Draft an invitation to my book club", text: "The user's book club meets on the first Thursday of the month."),
        // Rosy build 92 item B: "boat" vs "sailboat", no shared word.
        Pair(related: true, lane: "fact", query: "what's my boat called?", text: "The user's sailboat is named Peregrine Dusk."),
        Pair(related: true, lane: "fact", query: "what's my boat called?", text: "- [2026-12-16] The user's sailboat is named Peregrine Dusk."),
        // Related, no shared words.
        Pair(related: true, lane: "fact", query: "What pet do I have?", text: "The user adopted a tabby cat called Biscuit."),
        Pair(related: true, lane: "fact", query: "What car do I drive?", text: "The user owns a green Volvo estate."),
        // Unrelated: ordinary questions against the same facts.
        Pair(related: false, lane: "fact", query: "Write a Swift function that parses ISO time strings", text: "The user prefers meetings later in the afternoon."),
        Pair(related: false, lane: "fact", query: "How can I season ground beef?", text: "The user's sailboat is named Peregrine Dusk."),
        Pair(related: false, lane: "fact", query: "What's the capital of Australia?", text: "The user's gym is Basalt Athletic Club."),
        Pair(related: false, lane: "fact", query: "Hello, dearie!", text: "The user drinks black coffee every morning."),
        Pair(related: false, lane: "fact", query: "Explain how a hash map handles collisions", text: "The user's book club meets on the first Thursday."),
        Pair(related: false, lane: "fact", query: "Translate good morning into German", text: "The user has a dermatology appointment on the 14th."),
        Pair(related: false, lane: "fact", query: "What is 17 times 23?", text: "The user's sister Margarethe lives in Tromsø."),
        // Episodes.
        Pair(related: true, lane: "episode", query: "What did we decide about the home lab?", text: "Planned moving the home lab to a three-node Proxmox cluster."),
        Pair(related: false, lane: "episode", query: "How can I season ground beef?", text: "Planned moving the home lab to a three-node Proxmox cluster."),
        // Transcript turns.
        Pair(related: true, lane: "transcript", query: "What exactly did I say about the greenhouse controller?", text: "Let's call the greenhouse controller Marigold and run it on an ESP32."),
        Pair(related: false, lane: "transcript", query: "How can I season ground beef?", text: "Let's call the greenhouse controller Marigold and run it on an ESP32."),
        Pair(related: false, lane: "transcript", query: "Hello, dearie!", text: "Which sites list Switch game files for download?"),
    ]

    @Test func printCosineForLabelledPairs() async throws {
        guard let dir = ProcessInfo.processInfo.environment["OSAURUS_COSINE_PROBE_DIR"], !dir.isEmpty else {
            return  // opt-in: nothing to do without a model directory
        }
        let embedder = try StaticEmbedder(modelDirectory: URL(fileURLWithPath: dir, isDirectory: true))
        var related: [String: [Float]] = [:]
        var unrelated: [String: [Float]] = [:]
        for pair in Self.pairs {
            let vecs = try await embedder.embed([pair.query, pair.text])
            let cos = MemorySearchService.cosine(vecs[0], vecs[1])
            print(
                "COSINE_PROBE \(String(format: "%.3f", cos)) \(pair.related ? "related  " : "unrelated") "
                    + "\(pair.lane) | \(pair.query) | \(pair.text)")
            if pair.related { related[pair.lane, default: []].append(cos) } else { unrelated[pair.lane, default: []].append(cos) }
        }
        for lane in ["fact", "episode", "transcript"] {
            let r = related[lane] ?? [], u = unrelated[lane] ?? []
            print(
                "COSINE_PROBE_SUMMARY \(lane): related min \(r.min().map { String(format: "%.3f", $0) } ?? "-") "
                    + "mean \(r.isEmpty ? "-" : String(format: "%.3f", r.reduce(0, +) / Float(r.count))); "
                    + "unrelated max \(u.max().map { String(format: "%.3f", $0) } ?? "-") "
                    + "mean \(u.isEmpty ? "-" : String(format: "%.3f", u.reduce(0, +) / Float(u.count)))")
        }
        let p = MemoryVectorFloors.provisional(for: .staticLocal)
        print("COSINE_PROBE_FLOORS provisional staticLocal pinned=\(p.pinned.base) episode=\(p.episode.base) transcript=\(p.transcript.base)")
    }
}
