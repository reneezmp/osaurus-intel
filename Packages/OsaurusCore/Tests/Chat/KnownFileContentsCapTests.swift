//
//  KnownFileContentsCapTests.swift
//
//  Upstream #3429 / #3430 (APPLE-MACOS-2YA main-thread hangs), ported to
//  Intel's `BlockMemoizer.knownFileContents` (IntelDataConformers.swift):
//  oversized file_read envelopes are skipped before the JSON parse, the text
//  is capped before the newline split, writes/appends stay within the cap,
//  and `FileDiff.inferredEditPath` only builds the index for an excerpt long
//  enough to identify a file.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct KnownFileContentsCapTests {

    private static func readTurn(id: String, result: String) -> ChatTurn {
        let turn = ChatTurn(role: .assistant, content: "")
        turn.toolCalls = [
            ToolCall(
                id: id, type: "function",
                function: ToolCallFunction(name: "file_read", arguments: #"{"path":"x"}"#))
        ]
        turn.toolResults = [id: result]
        return turn
    }

    private static func writeTurn(id: String, content: String, mode: String?) throws -> ChatTurn {
        var args: [String: Any] = ["path": "w.txt", "content": content]
        if let mode { args["mode"] = mode }
        let data = try JSONSerialization.data(withJSONObject: args)
        let turn = ChatTurn(role: .assistant, content: "")
        turn.toolCalls = [
            ToolCall(
                id: id, type: "function",
                function: ToolCallFunction(name: "file_write", arguments: String(decoding: data, as: UTF8.self)))
        ]
        return turn
    }

    @Test func skipsOversizedReadsWithoutParsing() {
        let huge = ToolEnvelope.success(
            tool: "file_read",
            result: [
                "kind": "file", "path": "big.txt",
                "text": String(repeating: "x", count: BlockMemoizer.knownFileParseByteLimit + 1),
            ])
        let small = ToolEnvelope.success(
            tool: "file_read", result: ["kind": "file", "path": "small.txt", "text": "hello"])
        let known = BlockMemoizer.knownFileContents(in: [
            Self.readTurn(id: "1", result: huge),
            Self.readTurn(id: "2", result: small),
        ])
        #expect(known.map(\.path) == ["small.txt"])
    }

    @Test func capsHugeLineFormattedReadsBeforeSplitting() {
        // ~560KB of `N|line` rows, under the 1 MB parse limit but past the cap.
        let rows = (1 ... 20_000).map { "\($0)|line number \($0) payload" }
        let text = rows.joined(separator: "\n")
        #expect(text.count > BlockMemoizer.knownFileContentCap)
        let result = ToolEnvelope.success(
            tool: "file_read",
            result: ["kind": "file", "path": "big.txt", "source": "raw_text", "text": text, "line_format": "N|"])
        #expect(result.utf8.count <= BlockMemoizer.knownFileParseByteLimit)
        let known = BlockMemoizer.knownFileContents(in: [Self.readTurn(id: "big", result: result)])
        let content = known.first?.content ?? ""
        #expect(known.map(\.path) == ["big.txt"])
        #expect(content.count <= BlockMemoizer.knownFileContentCap)
        #expect(content.hasPrefix("line number 1 payload\nline number 2 payload"))
        // Display prefixes are stripped and no cut-off final row survives.
        #expect(!content.contains("|"))
        #expect(content.split(separator: "\n").allSatisfy { $0.hasPrefix("line number ") && $0.hasSuffix(" payload") })
    }

    @Test func capsWrittenAndAppendedContent() throws {
        let big = String(repeating: "x", count: BlockMemoizer.knownFileContentCap + 10)
        let known = BlockMemoizer.knownFileContents(in: [
            try Self.writeTurn(id: "1", content: big, mode: nil),
            try Self.writeTurn(id: "2", content: big, mode: "append"),
        ])
        #expect(known.first?.content.count == BlockMemoizer.knownFileContentCap)
    }

    @Test func knownFilesIndexIsNotBuiltForTooShortExcerpts() {
        var built = 0
        func files() -> [(path: String, content: String)] {
            built += 1
            return [(path: "a.txt", content: "a long enough line of file content here")]
        }
        // Call outside `#expect`: the macro captures call arguments for its
        // diagnostics, which would evaluate the autoclosure eagerly.
        let short = #"{"old_string": "    }"#
        let shortMatch = FileDiff.inferredEditPath(partialArgs: short, knownFiles: files())
        #expect(shortMatch == nil)
        #expect(built == 0)
        let long = #"{"old_string": "a long enough line of file"#
        let longMatch = FileDiff.inferredEditPath(partialArgs: long, knownFiles: files())
        #expect(longMatch == "a.txt")
        #expect(built == 1)
    }
}
