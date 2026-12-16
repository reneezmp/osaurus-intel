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

/// The explicit "Make default" step for a conversation's reasoning choice
/// (upstream #3707). The choice goes to the layer that would otherwise shadow
/// it: the agent when it saves its own reasoning, else the model's default
/// shared by every agent and chat that inherits.
enum ChatReasoningDefault {
    enum Target: Equatable {
        case agent(UUID)
        case model
    }

    static func target(agentId: UUID, savedAgentSettings: AgentGenerationSettings?) -> Target {
        savedAgentSettings?.hasReasoningOverride == true ? .agent(agentId) : .model
    }

    /// Writes the conversation's reasoning choice for `model` as a lasting default.
    /// The caller clears the conversation's choice afterwards.
    @MainActor
    @discardableResult
    static func save(
        _ controls: ChatModelControls,
        model: String,
        agentId: UUID,
        agentManager: AgentManager = .shared
    ) throws -> Target {
        guard controls.hasReasoningOverride else {
            throw ChatTurnOverrides.ValidationError.invalid("Choose a Thinking or reasoning effort setting first.")
        }
        let target = target(agentId: agentId, savedAgentSettings: agentManager.effectiveGenerationSettings(for: agentId))
        switch target {
        case .agent(let id):
            agentManager.updateReasoning(enableThinking: controls.enableThinking, effort: controls.reasoningEffort, for: id)
        case .model:
            try ModelOptionsSnapshot.saveReasoningDefault(
                model: model, enableThinking: controls.enableThinking, effort: controls.reasoningEffort)
        }
        return target
    }

    /// Whether the stored per-model options carry a saved reasoning default.
    static func hasModelDefault(_ storedOptions: [String: ModelOptionValue]) -> Bool {
        storedOptions.keys.contains { ChatTurnGenerationControls.reasoningOptionKeys.contains($0) }
    }
}
