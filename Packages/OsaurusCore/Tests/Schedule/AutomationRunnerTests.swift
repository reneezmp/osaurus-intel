//
//  AutomationRunnerTests.swift
//  osaurusTests
//
//  Schedules and watchers: one retry after an early provider failure, and
//  when a turn that never ends is stopped (#3822 parts).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Automation runs")
@MainActor
struct AutomationRunnerTests {
    private typealias Completion = BackgroundTaskManager.CompletionWithToolFailure

    private static func failed(_ message: String, early: Bool) -> Completion {
        Completion(result: .failed(message), terminalToolFailure: nil, providerFailedBeforeOutput: early)
    }

    /// Runs the policy over scripted attempts; returns the result and the ids tried.
    private func run(_ script: [Completion?]) async -> (DispatchResult?, [UUID], backoffs: Int) {
        var ids: [UUID] = []
        var backoffs = 0
        let request = DispatchRequest(prompt: "go", source: .schedule, externalSessionKey: "k", reattachSession: false)
        let result = await AutomationRunner.run(
            request, waitForProvider: {}, backoff: { backoffs += 1 },
            attempt: { attempt in
                #expect(attempt.prompt == "go" && attempt.externalSessionKey == "k" && !attempt.reattachSession)
                ids.append(attempt.id)
                return script[ids.count - 1]
            })
        return (result, ids, backoffs)
    }

    @Test("An early provider failure is tried once more, in a chat of its own")
    func retriesOnce() async {
        let ok = Completion(result: .completed(sessionId: nil), terminalToolFailure: nil)
        let (result, ids, backoffs) = await run([Self.failed("drop", early: true), ok])
        #expect(Set(ids).count == 2 && backoffs == 1)
        guard case .completed = result else { Issue.record("expected completed"); return }

        let twice = await run([Self.failed("one", early: true), Self.failed("two", early: true)])
        #expect(twice.1.count == 2)
        guard case .failed("two") = twice.0 else { Issue.record("expected the second failure"); return }
    }

    @Test("A run that did something, was stopped or was refused is not repeated")
    func doesNotRetry() async {
        #expect(await run([Self.failed("late", early: false)]).1.count == 1)
        #expect(await run([Completion(result: .cancelled, terminalToolFailure: nil)]).1.count == 1)
        let refused = await run([nil])
        #expect(refused.0 == nil && refused.1.count == 1)
    }

    @Test("Only failures that can pass, before any output or tool, allow a retry")
    func retryPolicy() {
        #expect(ProviderRetryPolicy.isPassing(URLError(.networkConnectionLost)))
        #expect(ProviderRetryPolicy.isPassing(CloudChatError.rateLimited(retryAfter: nil, statusCode: 429)))
        #expect(ProviderRetryPolicy.isPassing(CloudChatError.httpError(provider: "p", status: 502, message: "")))
        #expect(!ProviderRetryPolicy.isPassing(CloudChatError.httpError(provider: "p", status: 401, message: "")))
        #expect(!ProviderRetryPolicy.isPassing(ChatEngine.EngineError.routerSpendNotAuthorized))

        let user = ChatTurn(role: .user, content: "go")
        #expect(ProviderRetryPolicy.didNothing([user, ChatTurn(role: .assistant, content: "")]))
        #expect(!ProviderRetryPolicy.didNothing([user, ChatTurn(role: .assistant, content: "Hel")]))
        let called = ChatTurn(role: .assistant, content: "")
        called.toolCalls = [
            ToolCall(id: "c", type: "function", function: ToolCallFunction(name: "file_write", arguments: "{}"))
        ]
        #expect(!ProviderRetryPolicy.didNothing([user, called, ChatTurn(role: .assistant, content: "")]))
    }

    /// Ticks the watch every poll for `seconds`; returns the first verdict that isn't fine.
    private func tick(
        _ watch: inout TurnWatch, from start: Date, seconds: TimeInterval,
        _ snapshot: (Int) -> TurnWatch.Snapshot
    ) -> TurnWatch.Verdict {
        for step in 1 ... Int(seconds / TurnWatch.pollSeconds) {
            let now = start.addingTimeInterval(Double(step) * TurnWatch.pollSeconds)
            let verdict = watch.observe(snapshot(step), at: now)
            if verdict != .fine { return verdict }
        }
        return .fine
    }

    @Test("A silent turn is stopped; a working, queued or slept one is not")
    func watch() {
        let start = Date(timeIntervalSince1970: 0)
        var silent = TurnWatch(now: start)
        #expect(tick(&silent, from: start, seconds: 20 * 60) { _ in .init(status: .running) } == .stalled)

        var tool = TurnWatch(now: start)
        #expect(tick(&tool, from: start, seconds: 60 * 60) { _ in .init(status: .running, toolRunning: true) } == .fine)

        var writing = TurnWatch(now: start)
        let grows: (Int) -> TurnWatch.Snapshot = { .init(status: .running, progress: .init(lastTurnLength: $0)) }
        #expect(tick(&writing, from: start, seconds: 60 * 60, grows) == .fine)
        #expect(tick(&writing, from: start.addingTimeInterval(3600), seconds: 2 * 3600, grows) == .timedOut)

        var queued = TurnWatch(now: start)
        #expect(tick(&queued, from: start, seconds: 5 * 3600) { _ in .init(status: .queued) } == .fine)

        var asked = TurnWatch(now: start)
        #expect(tick(&asked, from: start, seconds: 2 * 3600) { _ in .init(status: .waitingForInput) } == .unanswered)

        var slept = TurnWatch(now: start)
        _ = slept.observe(.init(status: .running), at: start.addingTimeInterval(5))
        #expect(slept.observe(.init(status: .running), at: start.addingTimeInterval(8 * 3600)) == .fine)
    }
}
