//
//  AgentToolPolicyMenu.swift
//  osaurus
//
//  One tool's Auto / Ask / Deny for a single custom agent, on the tool rows of
//  its Tools tab (`AgentSettings.toolPolicies`, `agents[].tools.policies`).
//  "Default" removes the override so the global policy applies again. Allow
//  automatically is not offered for a tool `ToolApprovalSafety` keeps asking
//  about (spend, secrets, config, network, Computer Use, delegation,
//  send / delete, own review), because it could never take effect.
//  Upstream 1.x #3434.
//

import SwiftUI

struct AgentToolPolicyMenu: View {
    let agentId: UUID
    let toolName: String

    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared

    private var override: ToolPermissionPolicy? {
        agentManager.agent(for: agentId)?.settings.toolPolicies[toolName]
    }

    private var offersAuto: Bool {
        let facts = ToolRegistry.shared.approvalSafetyFacts(for: toolName, argumentsJSON: "{}")
        return ToolApprovalSafety.perToolAutoExclusion(for: facts) == nil
    }

    private var tint: Color {
        override.map { ToolPolicyStyle.color(for: $0, theme: theme) } ?? theme.secondaryText
    }

    var body: some View {
        MenuPill(fill: tint.opacity(0.14), stroke: tint.opacity(0.22)) {
            Button {
                agentManager.updateToolPolicy(for: agentId, tool: toolName, policy: nil)
            } label: {
                HStack {
                    Text("Default", bundle: .module)
                    if override == nil { Image(systemName: "checkmark") }
                }
            }
            ForEach(offeredPolicies, id: \.self) { policy in
                Button {
                    agentManager.updateToolPolicy(for: agentId, tool: toolName, policy: policy)
                } label: {
                    HStack {
                        Image(systemName: ToolPolicyStyle.icon(for: policy))
                        Text(ToolPolicyStyle.title(for: policy))
                        if override == policy { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: override.map { ToolPolicyStyle.icon(for: $0) } ?? "slider.horizontal.3")
                    .font(.system(size: 9, weight: .semibold))
                Text(verbatim: override.map { ToolPolicyStyle.compactTitle(for: $0) } ?? L("Default"))
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
        }
        .fixedSize()
        .help(Text("Choose how this agent handles this tool: the default, automatic, ask first, or blocked", bundle: .module))
        .accessibilityLabel(Text("Permission behavior for \(toolName) for this agent", bundle: .module))
    }

    private var offeredPolicies: [ToolPermissionPolicy] {
        offersAuto ? [.auto, .ask, .deny] : [.ask, .deny]
    }
}
