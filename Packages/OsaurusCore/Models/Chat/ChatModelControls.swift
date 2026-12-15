//
//  ChatModelControls.swift
//  osaurus
//
//  Explicit model-picker choices for one conversation and model (upstream
//  #3355). Missing values inherit the saved agent and the model's own
//  defaults. A chat's Thinking / reasoning-effort choice is saved on the
//  conversation (`ChatSessionData.modelControls`) and never written to the
//  per-model option store or the agent, so it can't leak into other chats.
//
//  Intel keeps the reasoning half only: upstream's `speculativeDecoding`
//  control is a local-MLX setting (Incompatible on Intel). Its JSON key is
//  ignored on decode, so a session file from either app still loads.
//

import Foundation

public struct ChatModelControls: Codable, Equatable, Sendable {
    public var enableThinking: Bool?
    public var reasoningEffort: String?

    public init(enableThinking: Bool? = nil, reasoningEffort: String? = nil) {
        self.enableThinking = enableThinking
        self.reasoningEffort = reasoningEffort
    }

    static func key(for modelID: String) -> String { modelID.lowercased() }

    var hasReasoningOverride: Bool { enableThinking != nil || reasoningEffort != nil }
    var isEmpty: Bool { !hasReasoningOverride }

    /// An effort level replaces any Thinking choice; nil inherits again.
    mutating func chooseReasoningEffort(_ effort: String?) {
        enableThinking = nil
        reasoningEffort = effort
    }

    /// A Thinking choice replaces any effort level; nil inherits again.
    mutating func chooseThinking(_ enabled: Bool?) {
        enableThinking = enabled
        reasoningEffort = nil
    }

    /// Reuse the existing agent/request composition without changing the saved
    /// agent. Switching reasoning controls replaces both reasoning fields.
    func applying(to saved: AgentGenerationSettings?) -> AgentGenerationSettings? {
        guard !isEmpty else { return saved }
        var effective = saved ?? AgentGenerationSettings()
        effective.enableThinking = enableThinking
        effective.reasoningEffort = reasoningEffort
        return effective
    }
}
