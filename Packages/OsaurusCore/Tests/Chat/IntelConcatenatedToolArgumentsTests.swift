//
//  IntelConcatenatedToolArgumentsTests.swift
//  OsaurusCoreTests
//
//  Calls that share a chat-completions `index`, and arguments that arrive as
//  `{…}{…}` (a cloud DeepSeek chat on Rosy, 2026-12-24). Scripted
//  URLProtocol only (`ToolStreamFixture`).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel concatenated tool arguments", .serialized)
struct IntelConcatenatedToolArgumentsTests {
    private static func delta(index: Int, id: String?, name: String?, arguments: String) -> String {
        var function: [String: Any] = ["arguments": arguments]
        if let name { function["name"] = name }
        var call: [String: Any] = ["index": index, "function": function]
        if let id { call["id"] = id }
        let chunk: [String: Any] = ["choices": [["index": 0, "delta": ["tool_calls": [call]]]]]
        let data = try! JSONSerialization.data(withJSONObject: chunk)
        return "data: " + String(decoding: data, as: UTF8.self) + "\n\n"
    }

    private static let utc = #"{"timezone":"UTC"}"#
    private static let gmt = #"{"timezone":"GMT"}"#

    @Test("Two calls on one index with different ids run as two calls")
    func sharedIndexDistinctIds() async throws {
        let step =
            Self.delta(index: 0, id: "c1", name: "get_current_time", arguments: #"{"timezone":"#)
            + Self.delta(index: 0, id: nil, name: nil, arguments: #""UTC"}"#)
            + Self.delta(index: 0, id: "c2", name: "get_current_time", arguments: #"{"timezone":"#)
            + Self.delta(index: 0, id: nil, name: nil, arguments: #""GMT"}"#)
            + IntelNoArgumentToolCallTests.chatFinished
        let fixture = ToolStreamFixture(
            host: "shared-index.invalid", steps: [step, IntelNoArgumentToolCallTests.chatText])
        let deltas = try await fixture.run(type: .openaiLegacy, interactive: true)
        #expect(deltas.compactMap(StreamingToolHint.decodeDone).map(\.arguments) == [Self.utc, Self.gmt])
        #expect(fixture.requestCount == 2)
    }

    @Test("A new id without a function name is a continuation, not a new call")
    func changingIdWithoutNameStaysOneCall() async throws {
        let step =
            Self.delta(index: 0, id: "c1", name: "get_current_time", arguments: #"{"timezone":"#)
            + Self.delta(index: 0, id: "c2", name: nil, arguments: #""UTC"}"#)
            + IntelNoArgumentToolCallTests.chatFinished
        let fixture = ToolStreamFixture(
            host: "changing-id.invalid", steps: [step, IntelNoArgumentToolCallTests.chatText])
        let deltas = try await fixture.run(type: .openaiLegacy)
        #expect(deltas.compactMap(StreamingToolHint.decodeDone).map(\.arguments) == [Self.utc])
    }

    @Test("The same object twice runs once with that object")
    func identicalDuplicatesCollapse() async throws {
        let step = IntelNoArgumentToolCallTests.chat(
            arguments: Self.utc + Self.utc, ending: IntelNoArgumentToolCallTests.chatFinished)
        let fixture = ToolStreamFixture(
            host: "duplicate.invalid", steps: [step, IntelNoArgumentToolCallTests.chatText])
        let deltas = try await fixture.run(type: .openaiLegacy)
        #expect(deltas.compactMap(StreamingToolHint.decodeDone).map(\.arguments) == [Self.utc])
    }

    @Test("Different objects without distinct ids are never guessed: bounded retries, then an error")
    func differentObjectsEndWithAnError() async throws {
        let step = IntelNoArgumentToolCallTests.chat(
            arguments: Self.utc + Self.gmt, ending: IntelNoArgumentToolCallTests.chatFinished)
        for (interactive, requests) in [(true, 3), (false, 1)] {
            let fixture = ToolStreamFixture(host: "two-objects.invalid", steps: [step])
            var deltas: [String] = []
            let failure = await fixture.failure(type: .openaiLegacy, interactive: interactive, into: &deltas)
            #expect(failure?.localizedDescription.contains("several sets of arguments") == true)
            #expect(deltas.compactMap(StreamingToolHint.decodeDone).isEmpty)
            #expect(fixture.requestCount == requests)
        }
    }

    @Test("A second call's card does not show the first call's arguments in front of its own")
    func previewRestartsPerCall() async throws {
        let step =
            Self.delta(index: 0, id: "c1", name: "get_current_time", arguments: Self.utc)
            + Self.delta(index: 1, id: "c2", name: "get_current_time", arguments: Self.gmt)
            + IntelNoArgumentToolCallTests.chatFinished
        let fixture = ToolStreamFixture(host: "preview.invalid", steps: [step, IntelNoArgumentToolCallTests.chatText])
        let deltas = try await fixture.run(type: .openaiLegacy)
        // What the chat shows before the first result, as `ChatView` applies the hints.
        let turn = ChatTurn(role: .assistant, content: "")
        for delta in deltas {
            if StreamingToolHint.decodeDone(delta) != nil { break }
            if let name = StreamingToolHint.decode(delta) {
                if name.isEmpty { turn.clearPendingToolArgs() }
            } else if let fragment = StreamingToolHint.decodeArgs(delta) {
                turn.appendToolArgFragment(fragment)
            }
        }
        #expect(turn.pendingToolArgPreview == Self.gmt)
    }
}
