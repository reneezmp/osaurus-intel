//
//  IntelSearchService.swift
//  OsaurusCore
//
//  Intel's `SearchService` (upstream `Services/SearchService.swift` is not
//  compiled: it filters `MLXModel`s). Two kinds of matching live here:
//
//  - `matches(query:in:)` and `fuzzyMatch(query:in:)`: plain case-insensitive
//    substring, used by the chat, tool, plugin and model list filters. Some of
//    them search whole messages, where upstream's subsequence matching would
//    hit almost anything.
//  - Prepared token matching, upstream 1.x's own code (#3366), used by
//    settings search (`SettingsSearchIndex`).
//

#if OSAURUS_INTEL

import Foundation

enum SearchService {

    // MARK: - List filters (substring)

    static func matches(query: String, in text: String) -> Bool {
        guard !query.isEmpty else { return true }
        return text.localizedCaseInsensitiveContains(query)
    }

    /// Plugins/Tools search filters use this.
    static func fuzzyMatch(query: String, in target: String) -> Bool {
        guard !query.isEmpty else { return true }
        return target.localizedCaseInsensitiveContains(query)
    }

    // MARK: - Text Processing

    /// Normalizes text by removing special characters and converting to lowercase.
    static func normalizeForSearch(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Splits text into lowercase tokens on non-alphanumeric characters.
    static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    // MARK: - Prepared matching

    /// Query-side work (trim, tokenize, normalize) hoisted out of the
    /// per-target loop.
    struct PreparedQuery {
        let tokens: [String]
        let normalized: String
        fileprivate let tokenBytes: [[UInt8]]
        fileprivate let normalizedBytes: [UInt8]

        init(_ query: String) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            self.tokens = SearchService.tokenize(trimmed)
            self.normalized = SearchService.normalizeForSearch(trimmed)
            self.tokenBytes = tokens.map { Array($0.utf8) }
            self.normalizedBytes = Array(normalized.utf8)
        }
    }

    /// Target-side work for `matches`, for targets searched many times.
    struct PreparedTarget {
        let tokens: [[UInt8]]
        let normalized: [UInt8]

        init(_ target: String) {
            self.tokens = SearchService.tokenize(target).map { Array($0.utf8) }
            self.normalized = Array(SearchService.normalizeForSearch(target).utf8)
        }
    }

    /// Token or normalized-substring match against a prepared target; no
    /// fuzzy subsequence. Both sides are already lowercased, so matching
    /// compares UTF-8 bytes. A query with no alphanumeric tokens matches
    /// everything.
    static func matches(_ query: PreparedQuery, in target: PreparedTarget) -> Bool {
        guard !query.tokens.isEmpty else { return true }
        let tokenized = query.tokenBytes.allSatisfy { queryToken in
            target.tokens.contains { contains($0, queryToken) } || contains(target.normalized, queryToken)
        }
        return tokenized || contains(target.normalized, query.normalizedBytes)
    }

    /// Whether `needle` appears contiguously in `haystack`.
    static func contains<Element: Equatable>(_ haystack: [Element], _ needle: [Element]) -> Bool {
        guard let first = needle.first else { return true }
        guard haystack.count >= needle.count else { return false }
        var start = 0
        while start <= haystack.count - needle.count {
            if haystack[start] == first {
                var offset = 1
                while offset < needle.count, haystack[start + offset] == needle[offset] { offset += 1 }
                if offset == needle.count { return true }
            }
            start += 1
        }
        return false
    }
}

#endif
