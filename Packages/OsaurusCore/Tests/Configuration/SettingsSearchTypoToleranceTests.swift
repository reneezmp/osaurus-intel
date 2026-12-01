//
//  SettingsSearchTypoToleranceTests.swift
//  osaurusTests
//
//  Upstream 1.x settings search (#3366) on Intel's index: typos, partial
//  words and translated labels. The chat, tool, plugin and model list
//  filters share Intel's `SearchService` and must stay plain substring.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Settings search typo tolerance")
struct SettingsSearchTypoToleranceTests {
    private func titles(_ query: String) -> [String] {
        SettingsSearchIndex.search(query).map(\.title)
    }

    /// Intel's last resort: tab name plus a title word.
    @Test func wordsAcrossFieldsMatchOnlyWhenNothingElseDoes() throws {
        let entry = try #require(
            SettingsSearchIndex.entries.first { entry in
                let query = "\(entry.tab.label) \(entry.title)"
                return SettingsSearchIndex.searchScored(query).contains { $0.rank == 5 && $0.entry.id == entry.id }
            })
        let hits = SettingsSearchIndex.searchScored("\(entry.tab.label) \(entry.title)")
        #expect(hits.allSatisfy { $0.rank == 5 })
        #expect(!SettingsSearchIndex.search("general timeout").isEmpty)
        // Anything the stricter tiers find keeps them, without extra rows.
        #expect(SettingsSearchIndex.searchScored("server").allSatisfy { $0.rank <= 2 })
        #expect(SettingsSearchIndex.search("general zzzzqqq").isEmpty)
    }

    @Test func oneTypoStillFindsTheSetting() {
        #expect(titles("hotky").contains("Global Hotkey"))
        #expect(titles("transcripton").contains("Enable Transcription Mode"))
        #expect(titles("temprature").contains("Temperature"))
    }

    @Test func partialWordsFindTheSetting() {
        #expect(titles("temper").first == "Temperature")
        #expect(titles("glob hotk").first == "Global Hotkey")
        #expect(titles("hotkey glob").first == "Global Hotkey")
        // Spaces and punctuation don't have to match the label.
        #expect(titles("globalhotkey").first == "Global Hotkey")
        #expect(titles("global-hotkey").first == "Global Hotkey")
        #expect(SettingsSearchIndex.search("auto allow").map(\.id) == SettingsSearchIndex.search("auto-allow").map(\.id))
    }

    @Test func typoMatchesNeverJoinPlentifulStrictResults() {
        // Three or more strict hits: no typo tier (ranks 3 and 4) is added.
        let results = SettingsSearchIndex.searchScored("server")
        #expect(results.count >= 3)
        #expect(results.allSatisfy { $0.rank <= 2 })
    }

    @Test func typoMatchesFollowStrictHits() {
        let ranks = SettingsSearchIndex.searchScored("hotkey").map(\.rank)
        #expect(ranks == ranks.sorted())
        #expect(ranks.first == 0)
        let ids = SettingsSearchIndex.searchScored("hotkey").map(\.entry.id)
        #expect(Set(ids).count == ids.count)
        #expect(SettingsSearchIndex.searchScored("hotky").allSatisfy { $0.rank >= 3 })
    }

    @Test func shortWordsAndNonsenseStayStrict() {
        #expect(SettingsSearchIndex.typoBudget(for: "tts") == 0)
        #expect(SettingsSearchIndex.typoBudget(for: "dock") == 1)
        #expect(SettingsSearchIndex.typoBudget(for: "temprature") == 2)
        #expect(titles("qzxv").isEmpty)
        #expect(titles("zzzzzzzzzz").isEmpty)
        #expect(titles("   ").isEmpty)
        #expect(titles("--").isEmpty)
    }

    @Test func editDistanceStopsAtTheLimit() {
        #expect(SettingsSearchIndex.editDistance("hotky", "hotkey", limit: 1) == 1)
        #expect(SettingsSearchIndex.editDistance("kitten", "sitting", limit: 3) == 3)
        #expect(SettingsSearchIndex.editDistance("abc", "abcdefgh", limit: 1) == 2)
        #expect(SettingsSearchIndex.editDistance("", "ab", limit: 2) == 2)
    }

    @Test func helpToolLookupToleratesTypos() {
        let lookup = IntelSettingsLookup.findSettings("temprature")
        #expect(lookup.entries.contains { $0.id == "settings.chat.temperature" })
        #expect(lookup.relaxedQuery == nil)
    }

    /// Rows are findable by the label shown in the UI language. SwiftPM's
    /// command-line build may ship the string catalog uncompiled, where no
    /// lookup resolves, so this needs a compiled catalog.
    @Test(.enabled(if: Self.catalogResolvesKorean))
    func translatedTitleIsSearchableInItsLocale() {
        let ko = Locale(identifier: "ko")
        let hits = SettingsSearchIndex.searchScored("전역 단축키", locale: ko)
        #expect(hits.first?.entry.id == "settings.general.hotkey")
        #expect(hits.first?.rank == 0)
        #expect(SettingsSearchIndex.search("전역 단축키", locale: Locale(identifier: "en")).isEmpty)
    }

    private static var catalogResolvesKorean: Bool {
        SettingsSearchIndex.resolveCatalogString("Global Hotkey", locale: Locale(identifier: "ko"))
            != "Global Hotkey"
    }

    @Test func listFiltersStayPlainSubstring() {
        #expect(SearchService.matches(query: "LAMA", in: "Llama-3-8B"))
        #expect(SearchService.matches(query: "", in: "anything"))
        // No subsequence, token or typo matching outside settings search: the
        // chat sidebar runs `matches` over whole messages.
        #expect(!SearchService.matches(query: "lm3", in: "Llama-3"))
        #expect(!SearchService.matches(query: "8b llama", in: "Llama-3-8B"))
        #expect(!SearchService.fuzzyMatch(query: "mstrl", in: "mistral"))
        #expect(!SearchService.fuzzyMatch(query: "llamaa", in: "llama"))
    }

    @Test func preparedMatchingUsesTokensAndNormalizedText() {
        let target = SearchService.PreparedTarget("GLM-4.7 Flash")
        #expect(SearchService.matches(.init("flash glm"), in: target))
        #expect(SearchService.matches(.init("glm47"), in: target))
        #expect(!SearchService.matches(.init("gmf"), in: target))
        #expect(SearchService.tokenize("GLM-4.7-Flash") == ["glm", "4", "7", "flash"])
        #expect(SearchService.normalizeForSearch("GLM-4.7-Flash") == "glm47flash")
    }
}
