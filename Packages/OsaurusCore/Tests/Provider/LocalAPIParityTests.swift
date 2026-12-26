//
//  LocalAPIParityTests.swift
//  OsaurusCoreTests
//
//  Upstream #3669 (the parts Intel compiles): `/responses` keeps frequency and
//  presence penalties, `/messages` honours `output_config.effort` and the
//  `thinking` switch and refuses a JSON-schema `output_config.format` instead
//  of ignoring it, and manual-thinking Anthropic models take an explicit
//  budget. Pure decoding and conversion: no server, storage, or pasteboard.
//

import Foundation
import Testing

@testable import OsaurusCore

struct LocalAPIParityTests {
    private func messages(_ extra: String) throws -> AnthropicMessagesRequest {
        let json = #"{"model":"local","max_tokens":1024,"messages":[{"role":"user","content":"hi"}]"# + extra + "}"
        return try JSONDecoder().decode(AnthropicMessagesRequest.self, from: Data(json.utf8))
    }

    @Test func responsesPenaltiesReachTheChatRequest() throws {
        let data = Data(#"{"model":"local","input":"hello","frequency_penalty":0.3,"presence_penalty":-0.2}"#.utf8)
        let request = try JSONDecoder().decode(OpenResponsesRequest.self, from: data)
        #expect(request.frequency_penalty == 0.3)
        let chat = request.toChatCompletionRequest()
        #expect(chat.frequency_penalty == Double(Float(0.3)))
        #expect(chat.presence_penalty == Double(Float(-0.2)))

        let plain = try JSONDecoder().decode(
            OpenResponsesRequest.self, from: Data(#"{"model":"local","input":"hello"}"#.utf8))
        #expect(plain.toChatCompletionRequest().frequency_penalty == nil)
    }

    @Test func messagesEffortAndThinkingMapToTheChatRequest() throws {
        let adaptive = try messages(#","thinking":{"type":"adaptive"},"output_config":{"effort":" high "}"#)
            .toChatCompletionRequest()
        #expect(adaptive.modelOptions?["reasoningEffort"]?.stringValue == "high")
        #expect(adaptive.modelOptions?["disableThinking"] == nil, "adaptive keeps the model default")

        let enabled = try messages(#","thinking":{"type":"enabled","budget_tokens":2048}"#).toChatCompletionRequest()
        #expect(enabled.modelOptions?["disableThinking"]?.boolValue == false)
        #expect(enabled.modelOptions?["reasoningEffort"] == nil)

        let disabled = try messages(#","thinking":{"type":"disabled"}"#).toChatCompletionRequest()
        #expect(disabled.modelOptions?["disableThinking"]?.boolValue == true)

        let blank = try messages(#","output_config":{"effort":"  "}"#).toChatCompletionRequest()
        #expect(blank.modelOptions == nil)
    }

    @Test func messagesJsonSchemaFormatIsCarried() throws {
        let schema = #","output_config":{"effort":"high","format":{"type":"json_schema","schema":{"type":"object"}}}"#
        let request = try messages(schema)
        #expect(request.output_config?.format?.type == "json_schema")
        let chat = try request.toValidatedChatCompletionRequest()
        #expect(chat.response_format?.type == "json_schema")
        #expect(chat.response_format?.json_schema?.schema == .object(["type": .string("object")]))
        let missing = try messages(#","output_config":{"format":{"type":"json_schema"}}"#)
        #expect(throws: (any Error).self) { try missing.toValidatedChatCompletionRequest() }
        // Effort alone is fine.
        #expect((try? messages(#","output_config":{"effort":"low"}"#).toValidatedChatCompletionRequest()) != nil)
    }

    // MARK: - Anthropic explicit thinking budget

    private static let manualOnly = AnthropicModelCapabilities(
        thinking: .init(
            supported: true,
            types: .init(
                adaptive: .init(supported: false), enabled: .init(supported: true),
                disabled: .init(supported: true))),
        effort: nil)

    @Test func explicitBudgetTurnsManualThinkingOnWithoutAnEffort() {
        let budget = AnthropicReasoningContract.wireControls(
            capabilities: Self.manualOnly, effort: nil, maxTokens: 8192, explicitBudget: 3072)
        #expect(budget?.thinking == AnthropicThinkingConfig(type: "enabled", budget_tokens: 3072))
        #expect(budget?.isManualThinking == true)

        // Kept below max_tokens; too small a budget or max is ignored.
        let clamped = AnthropicReasoningContract.wireControls(
            capabilities: Self.manualOnly, effort: nil, maxTokens: 2048, explicitBudget: 100_000)
        #expect(clamped?.thinking?.budget_tokens == 2047)
        #expect(
            AnthropicReasoningContract.wireControls(
                capabilities: Self.manualOnly, effort: nil, maxTokens: 8192, explicitBudget: 100) == nil)
        // Off wins over a budget.
        #expect(
            AnthropicReasoningContract.wireControls(
                capabilities: Self.manualOnly, effort: "none", maxTokens: 8192, explicitBudget: 3072) == nil)
    }

    @Test func explicitThinkingOnUsesTheMediumBudget() {
        let on = AnthropicReasoningContract.wireControls(
            capabilities: Self.manualOnly, effort: nil, maxTokens: 64_000, enableThinkingExplicit: true)
        #expect(on?.thinking == AnthropicThinkingConfig(type: "enabled", budget_tokens: 8192))
        #expect(
            AnthropicReasoningContract.wireControls(
                capabilities: Self.manualOnly, effort: nil, maxTokens: 64_000) == nil)
    }
}
