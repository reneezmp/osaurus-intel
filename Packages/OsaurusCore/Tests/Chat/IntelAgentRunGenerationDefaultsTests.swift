//
//  IntelAgentRunGenerationDefaultsTests.swift
//  osaurusTests
//
//  Upstream #3610, cloud half: an agent's saved generation settings apply to
//  `/agents/{id}/run` and to plugin inference, and the request's own values
//  win. Local-only keys are not stored on Intel.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Agent run generation defaults")
struct IntelAgentRunGenerationDefaultsTests {
    private func request(
        model: String = "gpt-4o-mini", topP: Double? = nil, stop: [String]? = nil,
        presence: Double? = nil
    ) -> ChatCompletionRequest {
        ChatCompletionRequest(
            model: model,
            messages: [ChatMessage(role: "user", content: "hi")],
            temperature: nil, max_tokens: nil, stream: true, top_p: topP,
            frequency_penalty: nil, presence_penalty: presence, stop: stop, n: nil,
            tools: nil, tool_choice: nil, session_id: nil
        )
    }

    private let saved = AgentGenerationSettings(
        topP: 0.8, topK: 40, minP: 0.05, frequencyPenalty: 0.3, presencePenalty: 0.4,
        seed: 17, stop: ["END"])

    /// What the provider body would carry: caller values under explicit ones.
    private func wired(_ req: ChatCompletionRequest) -> ChatExplicitSampling? {
        IntelSamplingWire.effectiveSampling(
            explicit: req.explicitSampling, caller: req.callerSampling, wire: .chatCompletions(acceptsExtensions: true))
    }

    @Test("saved sampling applies when the request sent none")
    func appliesWhenAbsent() {
        var req = request()
        req.applyAgentGenerationDefaults(saved)
        let sampling = wired(req)
        #expect(sampling?.topP == 0.8)
        #expect(sampling?.topK == 40)
        #expect(sampling?.minP == 0.05)
        #expect(sampling?.frequencyPenalty == 0.3)
        #expect(sampling?.presencePenalty == 0.4)
        #expect(sampling?.seed == 17)
        #expect(sampling?.stop == ["END"])
    }

    @Test("values in the request win over the agent's, key by key")
    func requestWins() {
        var req = request(topP: 0.5, stop: ["STOP"], presence: 0)
        req.applyAgentGenerationDefaults(saved)
        let sampling = wired(req)
        #expect(sampling?.topP == 0.5)
        #expect(sampling?.stop == ["STOP"])
        #expect(sampling?.presencePenalty == 0)
        // Keys the request left out still come from the agent.
        #expect(sampling?.topK == 40)
        #expect(sampling?.seed == 17)
        #expect(sampling?.frequencyPenalty == 0.3)
    }

    @Test("no saved settings, or empty ones, change nothing")
    func nothingToApply() {
        var none = request(topP: 0.5)
        none.applyAgentGenerationDefaults(nil)
        #expect(none.explicitSampling == nil)
        #expect(none.callerSampling == nil)
        var empty = request()
        empty.applyAgentGenerationDefaults(AgentGenerationSettings())
        #expect(empty.explicitSampling == nil)
        #expect(empty.modelOptions == nil)
    }

    @Test("an agent's Thinking choice rides modelOptions for a model that offers it")
    func reasoningApplies() {
        var req = request(model: "qwen3-8b")
        req.applyAgentGenerationDefaults(AgentGenerationSettings(enableThinking: false))
        #expect(req.modelOptions?["disableThinking"]?.boolValue == true)
    }

    @Test("a choice already on the request wins, and an unsupported one is dropped")
    func reasoningRules() {
        var set = request(model: "qwen3-8b")
        set.modelOptions = ["disableThinking": .bool(false)]
        set.applyAgentGenerationDefaults(AgentGenerationSettings(enableThinking: false))
        #expect(set.modelOptions?["disableThinking"]?.boolValue == false)

        var unknown = request(model: "some-unknown-model-xyz")
        unknown.applyAgentGenerationDefaults(
            AgentGenerationSettings(topP: 0.7, reasoningEffort: "high"))
        #expect(unknown.modelOptions == nil)
        // The sampling still applies.
        #expect(wired(unknown)?.topP == 0.7)
    }

    @Test("local-only settings are not on Intel's settings type")
    func noLocalKeys() throws {
        let json = #"{"top_p":0.5,"keep_cache_in_ram":true,"speculative_decoding":{"enabled":true}}"#
        let decoded = try JSONDecoder().decode(AgentGenerationSettings.self, from: Data(json.utf8))
        #expect(decoded == AgentGenerationSettings(topP: 0.5))
    }

    @Test("plugin inference applies the agent's defaults under the plugin's own values")
    func pluginEnrichment() {
        let ctx = PluginHostContext.AgentContext(
            agentId: UUID(), systemPrompt: "sys", memorySection: nil, model: "gpt-4o-mini",
            temperature: nil, maxTokens: nil, tools: nil, executionMode: .none,
            toolsDisabled: false, generationSettings: saved)
        let options = PluginHostContext.InferenceOptions(from: [:])
        let inference = PluginHostContext.enrichRequest(
            request(topP: 0.5), context: ctx, options: options)
        let sampling = wired(inference.request)
        #expect(sampling?.topP == 0.5)
        #expect(sampling?.topK == 40)
        #expect(sampling?.stop == ["END"])
    }

    @Test("plugin inference sends the agent's temperature, and the plugin's own wins")
    func pluginTemperature() {
        let ctx = PluginHostContext.AgentContext(
            agentId: UUID(), systemPrompt: "sys", memorySection: nil, model: "gpt-4o-mini",
            temperature: 0.45, maxTokens: nil, tools: nil, executionMode: .none,
            toolsDisabled: false, generationSettings: nil)
        let options = PluginHostContext.InferenceOptions(from: [:])
        let inherited = PluginHostContext.enrichRequest(request(), context: ctx, options: options)
        #expect(wired(inherited.request)?.temperature.map { abs($0 - 0.45) < 0.001 } == true)
        let own = ChatCompletionRequest(
            model: "gpt-4o-mini", messages: [ChatMessage(role: "user", content: "hi")], temperature: 0.1)
        let explicit = PluginHostContext.enrichRequest(own, context: ctx, options: options)
        #expect(wired(explicit.request)?.temperature == 0.1)
    }
}
