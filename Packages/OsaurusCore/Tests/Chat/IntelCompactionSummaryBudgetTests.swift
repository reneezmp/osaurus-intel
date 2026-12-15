//
//  IntelCompactionSummaryBudgetTests.swift
//  OsaurusCoreTests
//
//  Upstream #3738 (compaction half): the summary's output budget scales with
//  the context window instead of a fixed 1024 tokens, and the prompt asks for
//  a concise summary.
//

import Foundation
import Testing

@testable import OsaurusCore

private final class BudgetEngine: ChatEngineProtocol, @unchecked Sendable {
    private(set) var requests: [ChatCompletionRequest] = []

    func streamChat(request: ChatCompletionRequest) async throws -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func completeChat(request: ChatCompletionRequest) async throws -> ChatCompletionResponse {
        requests.append(request)
        return ChatCompletionResponse(
            id: "t", object: "chat.completion", created: 0, model: request.model,
            choices: [
                .init(
                    index: 0,
                    message: .init(role: "assistant", content: "A summary.", tool_calls: nil, reasoning_content: nil),
                    finish_reason: "stop")
            ],
            usage: nil)
    }
}

@MainActor
@Suite("Intel compaction summary budget (#3738)")
struct IntelCompactionSummaryBudgetTests {
    @Test("Large windows get 4096, reasoning that cannot be disabled gets 8192")
    func ceilings() {
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 131_072) == 4096)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 131_072, reasoningCanBeDisabled: false) == 8192)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: nil) == 4096)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 0) == 4096)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: nil, reasoningCanBeDisabled: false) == 8192)
    }

    @Test("Small windows scale to a quarter of the window, never below 1024")
    func scaling() {
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 16_000) == 4000)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 8_192) == 2048)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 2_000) == 1024)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 16_000, reasoningCanBeDisabled: false) == 4000)
        #expect(IntelContextCompaction.summaryMaxTokens(contextWindow: 40_000, reasoningCanBeDisabled: false) == 8192)
    }

    @Test("The prompt asks for a concise summary")
    func promptGuidance() {
        #expect(IntelContextCompaction.systemPrompt.contains("under ~800 words"))
        #expect(IntelContextCompaction.systemPrompt.contains("output only the summary"))
    }

    @Test("The request carries the scaled budget and keeps reasoning off")
    func requestCarriesBudget() async throws {
        let engine = BudgetEngine()
        let text = try await IntelContextCompaction.requestSummaryText(
            transcript: "[User]: hi", model: "m", engine: engine, contextWindow: 200_000)
        #expect(text == "A summary.")
        #expect(engine.requests.first?.max_tokens == 4096)
        #expect(engine.requests.first?.modelOptions?["disableThinking"] == .bool(true))

        let small = BudgetEngine()
        _ = try await IntelContextCompaction.requestSummaryText(
            transcript: "[User]: hi", model: "m", engine: small, contextWindow: 8_192)
        #expect(small.requests.first?.max_tokens == 2048)
    }
}
