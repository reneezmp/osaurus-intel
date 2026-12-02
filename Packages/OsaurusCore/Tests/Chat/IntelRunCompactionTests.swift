//
//  IntelRunCompactionTests.swift
//  osaurusTests
//
//  Upstream #3258 (compaction between tool batches), opt-in on Intel:
//  setting default and round-trip, threshold, cut selection, the fake
//  summariser through the engine (off = no call, on = one call at 85%,
//  error = fail closed, one attempt per run), the wrap-up nudge, the chat's
//  summary recording and the search entry. Never reaches a provider: the
//  engine runs against an in-process fixture and the summariser is a fake.
//

import Foundation
import Testing

@testable import OsaurusCore

private actor SummaryCalls {
    private(set) var count = 0
    private(set) var coveredRoles: [[String]] = []
    func record(_ covered: [ChatMessage]) {
        count += 1
        coveredRoles.append(covered.map(\.role))
    }
}

@Suite("Intel run compaction (logic)")
struct IntelRunCompactionLogicTests {
    private func toolBatchTail(bigChars: Int, results: Int = 1, calls: Int = 1) -> [ChatMessage] {
        var tail = [
            ChatMessage(role: "user", content: "Do the task."),
            ChatMessage(
                role: "assistant", content: nil,
                tool_calls: [
                    ToolCall(id: "old", type: "function", function: ToolCallFunction(name: "t", arguments: "{}"))
                ]),
            ChatMessage(role: "tool", content: String(repeating: "x", count: bigChars), tool_call_id: "old"),
        ]
        tail.append(
            ChatMessage(
                role: "assistant", content: nil,
                tool_calls: (0 ..< calls).map {
                    ToolCall(id: "new\($0)", type: "function", function: ToolCallFunction(name: "t", arguments: "{}"))
                }))
        for index in 0 ..< results {
            tail.append(ChatMessage(role: "tool", content: "ok", tool_call_id: "new\(index)"))
        }
        return tail
    }

    @Test("The setting is off by default")
    func defaultsOff() {
        #expect(ChatConfiguration().autoCompactLongChats == false)
    }

    @Test("The setting round-trips through chat.json")
    func settingRoundTrips() async throws {
        try await ChatHistoryTestStorage.run {
            let config = ChatConfigurationStore.load()
            let saved = config.autoCompactLongChats
            defer { config.autoCompactLongChats = saved }
            config.autoCompactLongChats = true
            config.persistToDisk()
            let json = try String(contentsOf: OsaurusPaths.chatConfigFile(), encoding: .utf8)
            #expect(json.contains("\"autoCompactLongChats\" : true"))
            let reloaded = ChatConfiguration()
            #expect(reloaded.autoCompactLongChats == false)
            reloaded.loadFromDiskIfPresent()
            #expect(reloaded.autoCompactLongChats == true)
            config.autoCompactLongChats = false
            config.persistToDisk()
            reloaded.loadFromDiskIfPresent()
            #expect(reloaded.autoCompactLongChats == false)
        }
    }

    @Test("The settings form carries the toggle and applies it")
    func formAppliesToggle() {
        let chat = ChatConfiguration()
        var form = ChatSettingsView.SaveableFormState(
            systemPrompt: "", temperature: "", maxTokens: "", contextLength: "", topP: "", maxToolAttempts: "",
            clipboard: true, autoTitles: true, followUps: true, backfillDescriptions: false, memoryEnabled: false)
        #expect(form.autoCompactLongChats == false)
        ChatSettingsView.apply(form, to: chat)
        #expect(chat.autoCompactLongChats == false)
        form.autoCompactLongChats = true
        ChatSettingsView.apply(form, to: chat)
        #expect(chat.autoCompactLongChats == true)
    }

    @Test("The threshold is 85% of the history budget")
    func threshold() {
        #expect(IntelRunCompaction.usageThreshold == 0.85)
        #expect(!IntelRunCompaction.shouldCompact(historyTokens: 8_499, historyBudget: 10_000))
        #expect(IntelRunCompaction.shouldCompact(historyTokens: 8_500, historyBudget: 10_000))
        #expect(IntelRunCompaction.shouldCompact(historyTokens: 20_000, historyBudget: 10_000))
        #expect(!IntelRunCompaction.shouldCompact(historyTokens: 1_000, historyBudget: 0))
    }

    @Test("No config without the setting, a model, or when a harness agent owns the context")
    func configGates() {
        let noop: IntelRunCompaction.Summarize = { _, _ in "s" }
        #expect(
            IntelRunCompaction.makeConfig(
                enabled: false, configuredModel: "p/m", chatModel: "c", isHarness: false, summarize: noop) == nil)
        #expect(
            IntelRunCompaction.makeConfig(
                enabled: true, configuredModel: nil, chatModel: nil, isHarness: false, summarize: noop) == nil)
        #expect(
            IntelRunCompaction.makeConfig(
                enabled: true, configuredModel: "  ", chatModel: " ", isHarness: false, summarize: noop) == nil)
        #expect(
            IntelRunCompaction.makeConfig(
                enabled: true, configuredModel: "p/m", chatModel: "c", isHarness: true, summarize: noop) == nil)
        #expect(
            IntelRunCompaction.makeConfig(
                enabled: true, configuredModel: "p/m", chatModel: "c", isHarness: false, summarize: noop)?.model
                == "p/m")
        #expect(
            IntelRunCompaction.makeConfig(
                enabled: true, configuredModel: nil, chatModel: "c", isHarness: false, summarize: noop)?.model
                == "c")
    }

    @Test("The cut keeps the latest complete batch and never splits calls from results")
    func cut() {
        #expect(IntelRunCompaction.cutIndex(tail: toolBatchTail(bigChars: 40_000)) == 3)
        // Parallel batch with a missing result is not a safe boundary.
        #expect(IntelRunCompaction.cutIndex(tail: toolBatchTail(bigChars: 40_000, results: 1, calls: 2)) == nil)
        // A tail that does not end in a tool result is not between batches.
        #expect(
            IntelRunCompaction.cutIndex(
                tail: toolBatchTail(bigChars: 40_000) + [ChatMessage(role: "user", content: "steer")]) == nil)
        // Small history: nothing worth a paid request.
        #expect(IntelRunCompaction.cutIndex(tail: toolBatchTail(bigChars: 100)) == nil)
    }

    @Test("A first bulk batch that fills the window alone is covered whole")
    func lastResortCut() {
        let tail = [
            ChatMessage(role: "user", content: "Read it."),
            ChatMessage(
                role: "assistant", content: nil,
                tool_calls: [
                    ToolCall(id: "a", type: "function", function: ToolCallFunction(name: "t", arguments: "{}"))
                ]),
            ChatMessage(role: "tool", content: String(repeating: "y", count: 40_000), tool_call_id: "a"),
        ]
        #expect(IntelRunCompaction.cutIndex(tail: tail) == 3)
    }

    @Test("Compaction replaces the older span, keeps the batch and the latest request")
    func compactRewritesWire() async throws {
        let calls = SummaryCalls()
        let config = IntelRunCompaction.Config(model: "fake/model") { covered, _ in
            await calls.record(covered)
            return "Short summary."
        }
        let wire: [[String: Any]] =
            [["role": "system", "content": "sys"]]
            + toolBatchTail(bigChars: 40_000).map { message -> [String: Any] in
                var dict: [String: Any] = ["role": message.role]
                if let content = message.content { dict["content"] = content }
                if let id = message.tool_call_id { dict["tool_call_id"] = id }
                if let toolCalls = message.tool_calls {
                    dict["tool_calls"] = toolCalls.map {
                        ["id": $0.id, "type": "function", "function": ["name": $0.function.name, "arguments": "{}"]]
                            as [String: Any]
                    }
                }
                return dict
            }
        let outcome = try #require(try await IntelRunCompaction.compact(.init(wire: wire), config: config))
        #expect(await calls.count == 1)
        #expect(outcome.report.kind == .done)
        #expect(outcome.report.model == "fake/model")
        #expect(outcome.report.firstKeptToolCallId == "new0")
        #expect(outcome.report.savedTokens > 0)
        let roles = outcome.wire.map { $0["role"] as? String ?? "" }
        #expect(roles == ["system", "user", "assistant", "tool"])
        let summary = outcome.wire[1]["content"] as? String ?? ""
        #expect(summary.contains("Short summary."))
        // The latest user request stays verbatim next to the summary.
        #expect(summary.contains("Do the task."))
    }

    @Test("A summary that is not smaller fails closed")
    func summaryNotSmallerThrows() async {
        let config = IntelRunCompaction.Config(model: "m") { _, _ in String(repeating: "word ", count: 30_000) }
        let wire: [[String: Any]] = [
            ["role": "user", "content": "go"],
            ["role": "assistant", "content": "", "tool_calls": [["id": "a", "type": "function", "function": ["name": "t", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "a", "content": String(repeating: "z", count: 20_000)],
        ]
        await #expect(throws: IntelContextCompaction.Failure.summaryNotSmaller) {
            _ = try await IntelRunCompaction.compact(.init(wire: wire), config: config)
        }
    }

    @Test("The hint round-trips")
    func hintRoundTrips() {
        let report = IntelRunCompaction.Report(
            kind: .done, summaryText: "S", model: "p/m", savedTokens: 1234, firstKeptToolCallId: "c1", message: "")
        #expect(StreamingCompactionHint.decode(StreamingCompactionHint.encode(report)) == report)
        #expect(StreamingCompactionHint.decode("plain text") == nil)
        #expect(StreamingSteerHint.decode(StreamingCompactionHint.encode(report)) == nil)
    }

    @Test("The setting has a search entry inside the Advanced disclosure")
    func searchEntry() {
        #expect(SettingsSearchIndex.search("compact automatically").first?.id == "settings.chat.autoCompact")
        #expect(SettingsSearchIndex.search("automatic compaction").contains { $0.id == "settings.chat.autoCompact" })
        #expect(ChatSettingsView.advancedAnchorIds.contains("settings.chat.autoCompact"))
        // The compaction model entry is still the top hit for its own name.
        #expect(SettingsSearchIndex.search("compaction model").first?.id == "settings.chat.compactionModel")
    }
}

@MainActor
@Suite("Intel run compaction (chat records it)")
struct IntelRunCompactionSessionTests {
    private func chainTurns() -> (turns: [ChatTurn], keptCallId: String) {
        let user = ChatTurn(role: .user, content: "Do the task.")
        let oldCall = ChatTurn(role: .assistant, content: "")
        oldCall.toolCalls = [
            ToolCall(id: "old", type: "function", function: ToolCallFunction(name: "t", arguments: "{}"))
        ]
        let oldResult = ChatTurn(role: .tool, content: "result")
        oldResult.toolCallId = "old"
        let newCall = ChatTurn(role: .assistant, content: "")
        newCall.toolCalls = [
            ToolCall(id: "new", type: "function", function: ToolCallFunction(name: "t", arguments: "{}"))
        ]
        let newResult = ChatTurn(role: .tool, content: "ok")
        newResult.toolCallId = "new"
        let placeholder = ChatTurn(role: .assistant, content: "")
        return ([user, oldCall, oldResult, newCall, newResult, placeholder], "new")
    }

    @Test("A done hint stores a summary over the turns before the kept batch and shows the marker")
    func doneStoresSummary() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            let (turns, kept) = chainTurns()
            session.turns = turns
            let runId = UUID()
            session.activeRunId = runId
            session.handleAutoCompaction(
                .init(kind: .done, summaryText: "Earlier work.", model: "fake/model", savedTokens: 900, firstKeptToolCallId: kept),
                runId: runId)
            let summary = try #require(session.conversationSummary)
            #expect(summary.coveredTurnIds == turns.prefix(3).map(\.id))
            #expect(summary.modelIdentifier == "fake/model")
            #expect(summary.savedTokensEstimate == 900)
            #expect(session.visibleBlocks.contains { $0.id.hasPrefix("compaction-") })
        }
    }

    @Test("A failed hint leaves the chat unchanged")
    func failedLeavesChat() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.turns = chainTurns().turns
            let runId = UUID()
            session.activeRunId = runId
            session.handleAutoCompaction(.init(kind: .failed, model: "m", message: "boom"), runId: runId)
            #expect(session.conversationSummary == nil)
            #expect(session.compactionState == .idle)
        }
    }

    @Test("A kept batch that cannot be matched stores nothing")
    func unmatchedStoresNothing() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.turns = chainTurns().turns
            let runId = UUID()
            session.activeRunId = runId
            session.handleAutoCompaction(
                .init(kind: .done, summaryText: "s", model: "m", savedTokens: 5, firstKeptToolCallId: "missing"),
                runId: runId)
            #expect(session.conversationSummary == nil)
        }
    }
}

@Suite("Intel run compaction (engine)", .serialized)
struct IntelRunCompactionEngineTests {
    private static func frame(_ delta: String, finish: String? = nil) -> String {
        let reason = finish.map { "\"\($0)\"" } ?? "null"
        return "data: {\"choices\":[{\"index\":0,\"delta\":{\(delta)},\"finish_reason\":\(reason)}]}\n\n"
    }

    private static func call(_ id: String) -> String {
        frame(
            #""tool_calls":[{"index":0,"id":""# + id
                + #"","type":"function","function":{"name":"compaction_fixture_tool","arguments":"{}"}}]"#)
            + frame("", finish: "tool_calls") + "data: [DONE]\n\n"
    }

    private static let answer = frame("\"content\":\"Done.\"") + frame("", finish: "stop") + "data: [DONE]\n\n"

    private static let tool = Tool(
        function: ToolFunction(
            name: "compaction_fixture_tool", description: "Fixture",
            parameters: .object(["type": .string("object"), "properties": .object([:])])))

    /// Earlier tool work in the request, so round 2 starts with a heavy history.
    private static func heavyHistory(chars: Int) -> [ChatMessage] {
        [
            ChatMessage(role: "user", content: "Audit the project."),
            ChatMessage(
                role: "assistant", content: nil,
                tool_calls: [
                    ToolCall(
                        id: "old", type: "function",
                        function: ToolCallFunction(name: "compaction_fixture_tool", arguments: "{}"))
                ]),
            ChatMessage(role: "tool", content: String(repeating: "w", count: chars), tool_call_id: "old"),
            ChatMessage(role: "user", content: "Continue with the next step."),
        ]
    }

    /// Several mid-size tool exchanges that together sit at `fraction` of the
    /// history budget for the test window: under the trim's limit (so the trim
    /// leaves them alone) but over the nudge's 90% when `fraction` is 0.95.
    private static func historyNearBudget(fraction: Double, window: Int) -> [ChatMessage] {
        let manager = IntelWireHistoryTrim.makeBudgetManager(
            contextWindow: window, systemPromptChars: 0, toolTokens: 200, maxResponseTokens: nil)
        let target = Int(Double(manager.historyBudget) * fraction)
        var messages = [ChatMessage(role: "user", content: "Audit the project.")]
        var index = 0
        while ContextBudgetManager.estimateTokens(for: messages) < target {
            index += 1
            messages.append(
                ChatMessage(
                    role: "assistant", content: nil,
                    tool_calls: [
                        ToolCall(
                            id: "old\(index)", type: "function",
                            function: ToolCallFunction(name: "compaction_fixture_tool", arguments: "{}"))
                    ]))
            messages.append(
                ChatMessage(
                    role: "tool", content: String(repeating: "w", count: 2_000), tool_call_id: "old\(index)"))
        }
        messages.append(ChatMessage(role: "user", content: "Continue with the next step."))
        return messages
    }

    private func run(
        config: IntelRunCompaction.Config?, responses: [String], chars: Int = 60_000,
        messages: [ChatMessage]? = nil
    ) async throws -> (deltas: [String], bodies: [String]) {
        CompactionFixtureProtocol.configure(responses: responses)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CompactionFixtureProtocol.self]
        let provider = RemoteProvider(
            name: "Fixture", host: CompactionFixtureProtocol.host, providerProtocol: .https,
            port: nil, basePath: "/v1", customHeaders: [:], authType: .none,
            providerType: .openaiLegacy, enabled: true, autoConnect: false, timeout: 5)
        let engine = ChatEngine(provider: provider, session: URLSession(configuration: configuration))
        var request = ChatCompletionRequest(
            model: "fixture-model", messages: messages ?? Self.heavyHistory(chars: chars), tools: [Self.tool])
        request.contextPositionCap = 16_384
        let stream = try await ChatExecutionContext.$interactiveChatRun.withValue(true) {
            try await ChatExecutionContext.$autoCompaction.withValue(config) {
                try await engine.streamChat(request: request)
            }
        }
        var deltas: [String] = []
        for try await delta in stream { deltas.append(delta) }
        return (deltas, CompactionFixtureProtocol.bodies)
    }

    private func hints(_ deltas: [String]) -> [IntelRunCompaction.Report] {
        deltas.compactMap(StreamingCompactionHint.decode)
    }

    @Test("Off (no binding): no summary request, no hint, the run is unchanged")
    func offMakesNoCall() async throws {
        let (deltas, bodies) = try await run(config: nil, responses: [Self.call("call_1"), Self.answer])
        #expect(bodies.count == 2)
        #expect(hints(deltas).isEmpty)
        #expect(!bodies[1].contains("FAKE-SUMMARY"))
    }

    @Test("On: crossing 85% between tool batches summarizes once, before the next request")
    func onCompactsOnce() async throws {
        let calls = SummaryCalls()
        let config = IntelRunCompaction.Config(model: "fake/summarizer") { covered, _ in
            await calls.record(covered)
            return "FAKE-SUMMARY of the audit."
        }
        let (deltas, bodies) = try await run(config: config, responses: [Self.call("call_1"), Self.answer])
        #expect(await calls.count == 1)
        #expect(await calls.coveredRoles.first == ["user", "assistant", "tool", "user"])
        let reports = hints(deltas)
        #expect(reports.map(\.kind) == [.start, .done])
        #expect(reports.last?.model == "fake/summarizer")
        #expect(reports.last?.firstKeptToolCallId == "call_1")
        #expect(bodies.count == 2)
        #expect(!bodies[0].contains("FAKE-SUMMARY"))
        #expect(bodies[1].contains("FAKE-SUMMARY"))
        // The compaction ran first: the next request no longer carries the heavy result.
        #expect(!bodies[1].contains(String(repeating: "w", count: 2_000)))
        // Nudge: dropped once compaction succeeded.
        #expect(!bodies[1].contains("Context is nearly full"))
        #expect(deltas.last == "Done.")
    }

    @Test("A small history does not trigger a summary request")
    func belowThresholdMakesNoCall() async throws {
        let calls = SummaryCalls()
        let config = IntelRunCompaction.Config(model: "fake/summarizer") { covered, _ in
            await calls.record(covered)
            return "FAKE-SUMMARY"
        }
        let (deltas, _) = try await run(
            config: config, responses: [Self.call("call_1"), Self.answer], chars: 400)
        #expect(await calls.count == 0)
        #expect(hints(deltas).isEmpty)
    }

    @Test("A summariser error fails closed: the run continues uncompacted and says so")
    func errorFailsClosed() async throws {
        struct Boom: LocalizedError { var errorDescription: String? { "provider unreachable" } }
        let calls = SummaryCalls()
        let config = IntelRunCompaction.Config(model: "fake/summarizer") { covered, _ in
            await calls.record(covered)
            throw Boom()
        }
        let (deltas, bodies) = try await run(config: config, responses: [Self.call("call_1"), Self.answer])
        #expect(await calls.count == 1)
        let reports = hints(deltas)
        #expect(reports.map(\.kind) == [.start, .failed])
        #expect(reports.last?.message == "provider unreachable")
        #expect(bodies.count == 2)
        #expect(!bodies[1].contains("FAKE-SUMMARY"))
        #expect(deltas.last == "Done.")
    }

    @Test("At most one attempt per run, even when it failed")
    func oneAttemptPerRun() async throws {
        struct Boom: Error {}
        let calls = SummaryCalls()
        let config = IntelRunCompaction.Config(model: "fake/summarizer") { covered, _ in
            await calls.record(covered)
            throw Boom()
        }
        let (_, bodies) = try await run(
            config: config, responses: [Self.call("call_1"), Self.call("call_2"), Self.answer])
        #expect(bodies.count == 3)
        #expect(await calls.count == 1)
    }

    @Test("The wrap-up nudge stays when compaction is off or did not help")
    func nudgeStaysWithoutCompaction() async throws {
        // Heavy history, nothing compacts: the trimmed history sits near the
        // limit on a tool tail, so the nudge rides the next request.
        let near = Self.historyNearBudget(fraction: 0.95, window: 16_384)
        let (_, offBodies) = try await run(
            config: nil, responses: [Self.call("call_1"), Self.answer], messages: near)
        #expect(offBodies[1].contains("Context is nearly full"))
        struct Boom: Error {}
        let failing = IntelRunCompaction.Config(model: "m") { _, _ in throw Boom() }
        let (_, failedBodies) = try await run(
            config: failing, responses: [Self.call("call_1"), Self.answer], messages: near)
        #expect(failedBodies[1].contains("Context is nearly full"))
    }
}

private final class CompactionFixtureProtocol: URLProtocol, @unchecked Sendable {
    static let host = "compaction-fixture.invalid"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queue: [String] = []
    nonisolated(unsafe) private static var captured: [String] = []
    static var bodies: [String] { lock.lock(); defer { lock.unlock() }; return captured }
    static func configure(responses: [String]) {
        lock.lock(); defer { lock.unlock() }
        queue = responses; captured = []
    }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
            stream.close()
        }
        Self.lock.lock()
        Self.captured.append(String(decoding: body, as: UTF8.self))
        let text = Self.queue.isEmpty ? "data: [DONE]\n\n" : Self.queue.removeFirst()
        Self.lock.unlock()
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
