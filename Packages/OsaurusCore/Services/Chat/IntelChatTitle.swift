//
//  IntelChatTitle.swift
//  osaurus
//
//  Intel's compiled counterpart of the quality gate in upstream Classic's
//  `ChatTitleService` (excluded here: it is built on `CoreModelService`).
//  `sanitize` keeps upstream's rules; the Intel additions keep a title from
//  ever coming from reasoning or a reply cut short (an Osaurus Router
//  reasoning model titled a chat `Top Level Contents* (Wait, Dropbox`).
//  Every rejection returns nil, so the first-message title stays.
//

import Foundation

enum ChatTitleService {
    /// Display caps aligned with `ChatSessionData.generateTitle`'s 50-char
    /// preview so a generated title never renders longer than the fallback.
    static let maxTitleChars = 50
    static let maxTitleWords = 8
    /// Intel: a first line this far past the caps is prose, not a long title,
    /// so it is rejected rather than cut down to its first words.
    static let proseWordLimit = 16
    static let proseCharLimit = 120

    /// Intel: the title in a one-shot reply, or nil. A reply that stopped at
    /// the output limit (or a content filter) is whatever the model had got
    /// to, often its deliberation, so it is never a title.
    static func title(from response: ChatCompletionResponse) -> String? {
        guard let choice = response.choices.first,
            !IntelContextCompaction.isTruncated(finishReason: choice.finish_reason),
            choice.finish_reason != "content_filter",
            let content = choice.message?.content
        else { return nil }
        return sanitize(content)
    }

    // MARK: - Sanitization

    /// Normalize a raw model completion into a sidebar-ready title, or nil
    /// when the output isn't usable.
    static func sanitize(_ raw: String) -> String? {
        let lines = strippingThinking(raw)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // First non-empty line only — chatty models sometimes append an
        // explanation on a second line despite the contract.
        guard var title = lines.first else { return nil }
        // Intel: "Here is the title:" followed by more lines is a preamble.
        if lines.count > 1, title.hasSuffix(":") || title.hasSuffix("：") { return nil }

        // Drop a leading "Title:" label some models echo back.
        if let range = title.range(of: #"^\s*title\s*:\s*"#, options: [.regularExpression, .caseInsensitive]) {
            title.removeSubrange(range)
        }

        // Strip markdown emphasis / heading noise and wrapping quotes.
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "#*_`"))
        title = title.trimmingCharacters(in: Self.wrappingQuoteCharacters)
        // Trailing sentence punctuation reads wrong on a title.
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = title.last, Self.trailingPunctuation.contains(last) {
            title.removeLast()
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !title.isEmpty else { return nil }
        // Structural characters mean the model leaked markup/JSON — the same
        // corruption signal the greeting service gates on. Reject outright
        // rather than salvage.
        if title.contains(where: { "<>{}|".contains($0) }) { return nil }
        // Intel: deliberation written as the answer.
        if unmatchedBracketIndex(in: title) != nil || readsAsDeliberation(title) { return nil }

        // Word cap first (drops trailing words wholesale), then a
        // word-boundary character clamp matching the preview title's length.
        let words = title.split(separator: " ", omittingEmptySubsequences: true)
        if words.count > Self.proseWordLimit || title.count > Self.proseCharLimit { return nil }
        title = words.prefix(Self.maxTitleWords).joined(separator: " ")
        if title.count > Self.maxTitleChars {
            var clamped = ""
            for word in title.split(separator: " ", omittingEmptySubsequences: true) {
                let candidate = clamped.isEmpty ? String(word) : clamped + " " + word
                if candidate.count > Self.maxTitleChars { break }
                clamped = candidate
            }
            // A single over-budget token falls back to a hard prefix.
            title = clamped.isEmpty ? String(title.prefix(Self.maxTitleChars)) : clamped
        }
        // Intel: the caps can cut inside "(Part 2)"; drop the opened bracket.
        while let index = unmatchedBracketIndex(in: title) {
            title = String(title[..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return title.isEmpty ? nil : title
    }

    /// Intel: remove inline reasoning. Complete blocks go; text before a stray
    /// closing tag (a template that opened the block itself) and after an
    /// unclosed opening tag is reasoning too.
    static func strippingThinking(_ raw: String) -> String {
        let names = "(?:think|thinking|reasoning)"
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        var text = raw.replacingOccurrences(
            of: "(?s)<\(names)>.*?</\(names)>", with: "\n", options: options)
        while let close = text.range(of: "</\(names)>", options: options) {
            text = String(text[close.upperBound...])
        }
        if let open = text.range(of: "<\(names)>", options: options) {
            text = String(text[..<open.lowerBound])
        }
        return text
    }

    /// The first bracket without a partner, or nil when all are paired.
    private static func unmatchedBracketIndex(in text: String) -> String.Index? {
        let pairs: [Character: Character] = [")": "(", "]": "[", "）": "（", "】": "【"]
        let openers = Set(pairs.values)
        var stack: [(Character, String.Index)] = []
        for index in text.indices {
            let character = text[index]
            if openers.contains(character) {
                stack.append((character, index))
            } else if let opener = pairs[character] {
                guard stack.last?.0 == opener else { return index }
                stack.removeLast()
            }
        }
        return stack.first?.1
    }

    /// Phrases a model uses while talking to itself, anchored so ordinary
    /// titles that merely contain "wait" or "need" pass.
    private static func readsAsDeliberation(_ title: String) -> Bool {
        [
            #"(^|\()\s*(wait|hmm+|okay|ok|alright|actually)\s*[,…]"#,
            #"^the user (is|wants|asks|asked|says|said|needs|would)\b"#,
            #"^let me (think|see|check|count|re-?read|figure)\b"#,
            #"^(i|we) (need|should|must|have) to\b"#,
        ].contains { title.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    private static let wrappingQuoteCharacters = CharacterSet(charactersIn: "\"'“”‘’«»")
    private static let trailingPunctuation: Set<Character> = [".", "!", "?", "…", ",", ";", ":", "。", "！", "？"]
}
