//
//  ChatModelControlsTests.swift
//  osaurusTests
//
//  Upstream #3355 on Intel: the built-in chat's Thinking / reasoning-effort
//  choice belongs to the conversation. It is saved on `ChatSessionData`, never
//  written to the shared per-model option store or the agent, applied on top
//  of the agent's saved settings for that chat only, and old session files
//  without the key decode unchanged.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ChatModelControlsTests {

    @Test func emptyControlsLeaveTheSavedSettingsAlone() {
        #expect(ChatModelControls().isEmpty)
        #expect(ChatModelControls().applying(to: nil) == nil)
        let saved = AgentGenerationSettings(topP: 0.4, enableThinking: true)
        #expect(ChatModelControls().applying(to: saved) == saved)
    }

    @Test func chatChoiceReplacesBothReasoningFieldsAndKeepsOtherSettings() {
        let saved = AgentGenerationSettings(topP: 0.4, enableThinking: true, reasoningEffort: "high")
        let off = ChatModelControls(enableThinking: false).applying(to: saved)
        #expect(off?.enableThinking == false)
        #expect(off?.reasoningEffort == nil)
        #expect(off?.topP == 0.4)

        let effort = ChatModelControls(reasoningEffort: "low").applying(to: saved)
        #expect(effort?.enableThinking == nil)
        #expect(effort?.reasoningEffort == "low")

        // Without saved settings the chat choice stands alone.
        #expect(ChatModelControls(enableThinking: true).applying(to: nil)?.enableThinking == true)
    }

    @Test func keysAreCaseInsensitiveModelIds() {
        #expect(ChatModelControls.key(for: "Anthropic/Sonnet-5") == "anthropic/sonnet-5")
    }

    @Test func sessionDataRoundTripsControlsAndOldFilesDecodeUnchanged() throws {
        var data = ChatSessionData(title: "Controls")
        data.modelControls = ["anthropic/sonnet-5": ChatModelControls(enableThinking: false)]
        let encoded = try JSONEncoder().encode(data)
        let decoded = try JSONDecoder().decode(ChatSessionData.self, from: encoded)
        #expect(decoded.modelControls?["anthropic/sonnet-5"]?.enableThinking == false)

        // A session saved before the key existed.
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["modelControls"] = nil
        let old = try JSONDecoder().decode(
            ChatSessionData.self, from: try JSONSerialization.data(withJSONObject: json))
        #expect(old.modelControls == nil)
        #expect(old.title == "Controls")

        // A malformed block must not make the chat vanish.
        json["modelControls"] = "garbage"
        let bad = try JSONDecoder().decode(
            ChatSessionData.self, from: try JSONSerialization.data(withJSONObject: json))
        #expect(bad.modelControls == nil)
        #expect(bad.title == "Controls")

        // Upstream's speculation key is ignored on decode.
        let upstream = try JSONDecoder().decode(
            [String: ChatModelControls].self,
            from: Data(#"{"m":{"enableThinking":true,"speculativeDecoding":true}}"#.utf8))
        #expect(upstream["m"] == ChatModelControls(enableThinking: true))
    }

    @Test func controlsStayInTheConversationAndFeedOnlyThatChat() async {
        let first = ChatSession()
        let second = ChatSession()
        for _ in 0 ..< 3 { await Task.yield() }
        let model = "mlx-test/thinker"
        first.updateModelControls([ChatModelControls.key(for: model): ChatModelControls(enableThinking: false)])

        let firstSettings = first.effectiveGenerationSettings(for: Agent.defaultId, model: model)
        #expect(firstSettings?.enableThinking == false)
        // The other chat, and any other model, are untouched.
        #expect(second.effectiveGenerationSettings(for: Agent.defaultId, model: model) == nil)
        #expect(first.effectiveGenerationSettings(for: Agent.defaultId, model: "mlx-test/other") == nil)

        // The choice reaches the turn's frozen generation controls.
        let controls = ChatTurnGenerationControls.capture(
            activeModelOptions: [:], agentSettings: firstSettings)
        #expect(controls.agentSettings?.enableThinking == false)

        // Nothing wrote the shared per-model store.
        #expect(ModelOptionsStore.shared.loadOptions(for: model)?["disableThinking"] == nil)

        // The session snapshot carries the choice; a new chat starts clean.
        #expect(first.toSessionData().modelControls?[ChatModelControls.key(for: model)]?.enableThinking == false)
        #expect(second.toSessionData().modelControls == nil)
        first.reset()
        #expect(first.modelControls.isEmpty)
    }
}
