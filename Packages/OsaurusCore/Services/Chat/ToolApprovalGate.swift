//
//  ToolApprovalGate.swift
//  osaurus
//
//  Composes the registry's policy for one tool call with the calling custom
//  agent's Tool Approvals (upstream 1.x #3434). Both `CloudChatEngine`
//  approval gates build one of these per call, so the rules live in one place
//  (`ToolApprovalResolver`, bounded by `ToolApprovalSafety`) and the two
//  paths cannot drift apart.
//

import Foundation

struct ToolApprovalGate: Sendable {
    let toolName: String
    let argumentsJSON: String
    let scope: AgentToolApprovalScope?
    let facts: ToolApprovalSafety.Facts
    /// The global (registry) policy for this exact call.
    let globalPolicy: ToolPermissionPolicy
    /// The policy after the agent's per-tool override.
    let policy: ToolPermissionPolicy

    /// A call whose arguments failed preflight is treated as Auto (the
    /// executor returns the `invalid_args` envelope), as before.
    @MainActor
    static func decide(
        toolName: String, argumentsJSON: String, preflightRejected: Bool,
        agentId: UUID? = ChatExecutionContext.currentAgentId
    ) -> ToolApprovalGate {
        let registry = ToolRegistry.shared
        let global: ToolPermissionPolicy =
            preflightRejected ? .auto : registry.effectivePolicy(for: toolName, argumentsJSON: argumentsJSON)
        let scope = ToolApprovalResolver.scope(agentId: agentId)
        let facts = registry.approvalSafetyFacts(for: toolName, argumentsJSON: argumentsJSON)
        let effective =
            preflightRejected
            ? global : ToolApprovalResolver.policy(tool: toolName, global: global, scope: scope, facts: facts)
        return ToolApprovalGate(
            toolName: toolName, argumentsJSON: argumentsJSON, scope: scope, facts: facts,
            globalPolicy: global, policy: effective)
    }

    /// Set when the agent's own Auto (not the registry's) let the call run.
    @MainActor
    var policySkipReason: ToolApprovalSkipReason? {
        ToolApprovalResolver.policySkipReason(
            tool: toolName, global: globalPolicy, effective: policy, scope: scope)
    }

    /// Whether the card that an `.ask` policy would show is skipped now.
    @MainActor
    func cardSkipReason(
        globalAutoAllow: Bool = ToolApprovalSettings.autoAllowAll
    ) -> ToolApprovalSkipReason? {
        ToolApprovalResolver.cardSkipReason(scope: scope, facts: facts, globalAutoAllow: globalAutoAllow)
    }

    /// Whether the card may be allowed away from the panel: a notification's
    /// Allow, or "Approve the rest" (`AttentionBatch`, which checks again).
    /// Same bound as Never Ask, so sends, deletes, spend, secrets, delegation
    /// and destructive MCP tools stay with the card.
    var isOrdinaryToolCall: Bool { ToolApprovalSafety.exclusion(for: facts) == nil }

    /// The "Don't ask again" target for the card, nil when nothing an agent
    /// can be granted covers this call.
    var agentChoice: ToolPermissionPromptService.AgentApprovalChoice? {
        guard let scope, ToolApprovalSafety.perToolAutoExclusion(for: facts) == nil else { return nil }
        return scope.approvalChoice(offersNeverAsk: ToolApprovalSafety.exclusion(for: facts) == nil)
    }

    /// Re-checked right before a queued card would be shown: an earlier card
    /// may have turned Never Ask on or Auto-allowed this tool for the agent
    /// while this one waited. A tool turned to Deny is refused. Records the
    /// audit marker itself, since the engine only sees an approval.
    @MainActor
    func revalidation(callId: String?) -> ToolPermissionPromptService.Revalidation {
        let name = toolName
        let args = argumentsJSON
        let agentId = scope?.agentId
        return { @Sendable () async -> ToolPermissionPromptService.PromptResolution? in
            await MainActor.run {
                let again = ToolApprovalGate.decide(
                    toolName: name, argumentsJSON: args, preflightRejected: false, agentId: agentId)
                if again.policy == .deny { return .denied }
                if again.policy == .auto {
                    ToolApprovalAudit.record(again.policySkipReason, callId: callId)
                    return .allowOnce
                }
                if let reason = again.cardSkipReason() {
                    ToolApprovalAudit.record(reason, callId: callId)
                    return .allowOnce
                }
                return nil
            }
        }
    }
}
