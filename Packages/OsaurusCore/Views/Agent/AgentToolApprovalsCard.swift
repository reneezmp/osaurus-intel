//
//  AgentToolApprovalsCard.swift
//  osaurus
//
//  The per-agent Tool Approvals mode (`AgentSettings.toolApprovalMode`,
//  `agents[].tool_approvals`) at the top of a custom agent's Tools tab.
//  Use Global Setting follows Auto-Allow All Tool Calls; Ask keeps the
//  approval card even when that switch is on; Never Ask skips it for ordinary
//  tools only (`ToolApprovalSafety`). Choosing Never Ask goes through a
//  confirm alert. Upstream 1.x #3434.
//

import SwiftUI

struct AgentToolApprovalsCard: View {
    let agentId: UUID

    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared
    @AppStorage(ToolApprovalSettings.autoAllowAllDefaultsKey)
    private var globalAutoAllow: Bool = false
    @State private var showNeverAskConfirm = false

    private static let glyphTileSize: CGFloat = 26

    private var agent: Agent? { agentManager.agent(for: agentId) }
    private var mode: AgentToolApprovalMode { agent?.settings.toolApprovalMode ?? .useGlobal }

    private var skipsCards: Bool {
        mode == .neverAsk || (mode == .useGlobal && globalAutoAllow)
    }

    private var policyCount: Int { agent?.settings.toolPolicies.count ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            modeRow
            Divider().opacity(0.4)
            policiesRow
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(theme.cardBorder, lineWidth: 1)
                )
        )
        .themedAlert(
            ToolApprovalEducation.neverAskConfirmTitle(agentName: agent?.displayName ?? L("This Agent")),
            isPresented: $showNeverAskConfirm,
            message: ToolApprovalEducation.neverAskConfirmMessage(agentName: agent?.displayName ?? L("This agent")),
            primaryButton: .destructive(ToolApprovalEducation.neverAskConfirmButton) { set(.neverAsk) },
            secondaryButton: .cancel(L("Cancel"))
        )
    }

    private var policiesRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Per-Tool Policies", bundle: .module)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(policiesSummary)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if policyCount > 0 {
                Button {
                    AgentManager.shared.resetToolPolicies(for: agentId)
                } label: {
                    Text("Reset All", bundle: .module)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(theme.inputBackground))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, Self.glyphTileSize + 12)
    }

    private var policiesSummary: String {
        switch policyCount {
        case 0: return L("Set Auto, Ask or Deny for this agent with the menu on an enabled tool's row.")
        case 1: return L("1 tool has its own policy for this agent. A tool set to Deny for every agent stays denied.")
        default:
            return L("\(policyCount) tools have their own policy for this agent. A tool set to Deny for every agent stays denied.")
        }
    }

    private var modeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: skipsCards ? "hand.raised.slash" : "hand.raised")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(skipsCards ? theme.warningColor : theme.secondaryText)
                .frame(width: Self.glyphTileSize, height: Self.glyphTileSize)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.inputBackground))

            VStack(alignment: .leading, spacing: 2) {
                Text("Tool Approvals", bundle: .module)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(ToolApprovalEducation.caption(mode: mode, globalAutoAllow: globalAutoAllow))
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            ThemedMenuPicker(
                selection: Binding(get: { mode }, set: { request($0) }),
                options: AgentToolApprovalMode.allCases.map { (value: $0, title: $0.displayName) },
                width: 170
            )
            .accessibilityLabel(Text("Tool Approvals", bundle: .module))
        }
    }

    private func request(_ newMode: AgentToolApprovalMode) {
        guard newMode != mode else { return }
        if newMode == .neverAsk {
            showNeverAskConfirm = true
        } else {
            set(newMode)
        }
    }

    private func set(_ newMode: AgentToolApprovalMode) {
        AgentManager.shared.updateToolApprovalMode(for: agentId, mode: newMode)
    }
}
