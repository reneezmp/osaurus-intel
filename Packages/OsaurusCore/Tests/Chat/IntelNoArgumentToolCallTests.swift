//
//  IntelNoArgumentToolCallTests.swift
//  OsaurusCoreTests
//
//  #3842: a tool without arguments must run with `{}`, on every live
//  streaming wire, and a call cut off before its arguments must not run.
//  In-process scripted URLProtocol only: never the network or a provider.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel no-argument tool calls (#3842)", .serialized)
struct IntelNoArgumentToolCallTests {
    static func anthropic(deltas: [String], input: String = "{}", cut: Bool = false, stop: String = "tool_use")
        -> String
    {
        var events = [
            #"{"type":"message_start","message":{"usage":{"input_tokens":5,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_1","name":"get_current_time","input":\#(input)}}"#,
        ]
        for delta in deltas {
            let escaped = delta.replacingOccurrences(of: "\"", with: "\\\"")
            events.append(
                #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"\#(escaped)"}}"#
            )
        }
        if !cut {
            events += [
                #"{"type":"content_block_stop","index":0}"#,
                #"{"type":"message_delta","delta":{"stop_reason":"\#(stop)"},"usage":{"output_tokens":3}}"#,
                #"{"type":"message_stop"}"#,
            ]
        }
        return events.map { "data: \($0)\n\n" }.joined()
    }

    static let anthropicText = [
        #"{"type":"message_start","message":{"usage":{"input_tokens":5,"output_tokens":1}}}"#,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
        #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"done"}}"#,
        #"{"type":"content_block_stop","index":0}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}"#,
        #"{"type":"message_stop"}"#,
    ].map { "data: \($0)\n\n" }.joined()

    @Test("Anthropic: no delta, an empty delta, or a start-block input all run the tool")
    func anthropicArgumentShapes() async throws {
        let cases: [(deltas: [String], input: String, expected: String)] = [
            ([], "{}", "{}"),
            ([""], "{}", "{}"),
            ([], #"{"timezone":"UTC"}"#, #"{"timezone":"UTC"}"#),
            ([#"{"timezone":"#, #""UTC"}"#], "{}", #"{"timezone":"UTC"}"#),
        ]
        for item in cases {
            let fixture = ToolStreamFixture(
                host: "anthropic-args.invalid",
                steps: [Self.anthropic(deltas: item.deltas, input: item.input), Self.anthropicText])
            let deltas = try await fixture.run(type: .anthropic)
            let done = deltas.compactMap(StreamingToolHint.decodeDone)
            #expect(done.map(\.arguments) == [item.expected])
            #expect(done.allSatisfy { !ToolEnvelope.isError($0.result) })
            #expect(fixture.requestCount == 2)
        }
    }

    @Test("Anthropic: a call cut off before its arguments, or by the output limit, never runs")
    func anthropicCutCallNeverRuns() async throws {
        for step in [
            Self.anthropic(deltas: [], cut: true),
            Self.anthropic(deltas: [""], cut: true),
            Self.anthropic(deltas: [], stop: "max_tokens"),
        ] {
            let fixture = ToolStreamFixture(host: "anthropic-cut.invalid", steps: [step])
            var deltas: [String] = []
            let failure = await fixture.failure(type: .anthropic, into: &deltas)
            #expect(failure != nil)
            #expect(deltas.compactMap(StreamingToolHint.decodeDone).isEmpty)
            #expect(fixture.requestCount == 1)
        }
    }

    static func chat(arguments: String, ending: String) -> String {
        let escaped = arguments.replacingOccurrences(of: "\"", with: "\\\"")
        return
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"get_current_time","arguments":"\#(escaped)"}}]}}]}"#
            + "\n\n" + ending
    }
    static let chatFinished =
        #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}"# + "\n\ndata: [DONE]\n\n"
    static let chatText =
        #"data: {"choices":[{"index":0,"delta":{"content":"done"},"finish_reason":"stop"}]}"#
        + "\n\ndata: [DONE]\n\n"

    @Test("Chat completions: empty or blank arguments of a finished call become {}")
    func chatCompletionsEmptyArguments() async throws {
        for arguments in ["", "  "] {
            for ending in [Self.chatFinished, "data: [DONE]\n\n"] {
                let fixture = ToolStreamFixture(
                    host: "chat-args.invalid", steps: [Self.chat(arguments: arguments, ending: ending), Self.chatText])
                let deltas = try await fixture.run(type: .openaiLegacy)
                #expect(deltas.compactMap(StreamingToolHint.decodeDone).map(\.arguments) == ["{}"])
            }
        }
    }

    @Test("Chat completions: a stream that ends without saying so, before any argument, runs nothing")
    func chatCompletionsAbruptEnd() async throws {
        let fixture = ToolStreamFixture(host: "chat-cut.invalid", steps: [Self.chat(arguments: "", ending: "")])
        var deltas: [String] = []
        let failure = await fixture.failure(type: .openaiLegacy, into: &deltas)
        #expect(failure?.localizedDescription.contains("get_current_time") == true)
        #expect(deltas.compactMap(StreamingToolHint.decodeDone).isEmpty)
    }

    @Test("Responses: a completed call with empty arguments runs with {}")
    func responsesEmptyArguments() async throws {
        let item =
            #"{"id":"fc1","type":"function_call","call_id":"c1","name":"get_current_time","arguments":"","status":"completed"}"#
        let call =
            "data: {\"type\":\"response.output_item.added\",\"output_index\":0,\"item\":\(item)}\n\n"
            + "data: {\"type\":\"response.output_item.done\",\"output_index\":0,\"item\":\(item)}\n\n"
            + "data: {\"type\":\"response.completed\",\"response\":{\"id\":\"r1\",\"status\":\"completed\",\"output\":[\(item)]}}\n\n"
        let message =
            #"{"id":"m1","type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"done","annotations":[]}]}"#
        let text =
            "data: {\"type\":\"response.completed\",\"response\":{\"id\":\"r2\",\"status\":\"completed\",\"output\":[\(message)]}}\n\n"
        let fixture = ToolStreamFixture(host: "responses-args.invalid", steps: [call, text])
        let deltas = try await fixture.run(type: .openResponses)
        #expect(deltas.compactMap(StreamingToolHint.decodeDone).map(\.arguments) == ["{}"])
    }
}

// MARK: - Fixture

/// Scripted SSE server for one host. `holdsLast` leaves the last stream open.
final class ToolStreamFixture: @unchecked Sendable {
    let host: String

    init(host: String, steps: [String], holdsLast: Bool = false) {
        self.host = host
        ToolStreamProtocol.configure(host: host, steps: steps, holdsLast: holdsLast)
    }

    var requestCount: Int { ToolStreamProtocol.bodies().count }
    var stoppedCount: Int { ToolStreamProtocol.stopped() }

    func requestJSON(_ index: Int) -> [String: Any]? {
        let bodies = ToolStreamProtocol.bodies()
        guard bodies.indices.contains(index) else { return nil }
        return try? JSONSerialization.jsonObject(with: bodies[index]) as? [String: Any]
    }

    func stream(
        type: RemoteProviderType, interactive: Bool = false,
        configure: (inout ChatCompletionRequest) -> Void = { _ in }
    ) async throws -> AsyncThrowingStream<String, Error> {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ToolStreamProtocol.self]
        let provider = RemoteProvider(
            name: "Fixture", host: host, providerProtocol: .https,
            port: nil, basePath: "/v1", customHeaders: [:], authType: .none,
            providerType: type, enabled: true, autoConnect: false, timeout: 5)
        let engine = ChatEngine(provider: provider, session: URLSession(configuration: configuration))
        var request = ChatCompletionRequest(
            model: "fixture-model", messages: [ChatMessage(role: "user", content: "What time is it?")])
        request.reportsToolStarts = true
        request.tools = await ToolRegistry.shared.openAISpecs().filter { $0.function.name == "get_current_time" }
        configure(&request)
        return try await ChatExecutionContext.$interactiveChatRun.withValue(interactive) {
            try await engine.streamChat(request: request)
        }
    }

    func run(type: RemoteProviderType, interactive: Bool = false) async throws -> [String] {
        var deltas: [String] = []
        for try await delta in try await stream(type: type, interactive: interactive) { deltas.append(delta) }
        return deltas
    }

    func failure(type: RemoteProviderType, interactive: Bool = false, into deltas: inout [String]) async -> Error? {
        do {
            for try await delta in try await stream(type: type, interactive: interactive) { deltas.append(delta) }
            return nil
        } catch {
            return error
        }
    }
}

final class ToolStreamProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var host = ""
    nonisolated(unsafe) private static var queue: [String] = []
    nonisolated(unsafe) private static var holds = false
    nonisolated(unsafe) private static var log: [Data] = []
    nonisolated(unsafe) private static var stops = 0

    static func configure(host: String, steps: [String], holdsLast: Bool) {
        lock.lock(); defer { lock.unlock() }
        self.host = host
        queue = steps
        holds = holdsLast
        log = []
        stops = 0
    }
    static func bodies() -> [Data] { lock.lock(); defer { lock.unlock() }; return log }
    static func stopped() -> Int { lock.lock(); defer { lock.unlock() }; return stops }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return request.url?.host == host
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var sent = request.httpBody ?? Data()
        if sent.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                sent.append(buffer, count: n)
            }
            stream.close()
        }
        Self.lock.lock()
        Self.log.append(sent)
        // A script that runs out repeats its last step, so a retry loop shows
        // up in the request count instead of ending on an empty stream.
        let text = Self.queue.count > 1 ? Self.queue.removeFirst() : (Self.queue.first ?? "")
        let hold = Self.holds && Self.queue.count <= 1
        Self.lock.unlock()
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        if !hold { client?.urlProtocolDidFinishLoading(self) }
    }
    override func stopLoading() {
        Self.lock.lock(); defer { Self.lock.unlock() }
        Self.stops += 1
    }
}
