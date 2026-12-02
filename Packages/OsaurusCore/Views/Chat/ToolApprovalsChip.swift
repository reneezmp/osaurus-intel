//
//  ToolApprovalsChip.swift
//  osaurus
//
//  The composer's "Approvals Off" chip: shown while approval cards are
//  skipped for this chat's agent, by its Never Ask or by the global
//  Auto-Allow All Tool Calls switch. The popover says why, what still asks,
//  and offers to turn cards back on without leaving the chat. Upstream 1.x
//  #3434.
//

import SwiftUI

struct ToolApprovalsChip: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared
    @AppStorage(ToolApprovalSettings.autoAllowAllDefaultsKey) private var globalAutoAllow = false

    let agentId: UUID
    let compact: Bool

    @State private var showsPopover = false
    @State private var isHovered = false

    var body: some View {
        if let reason = ToolApprovalResolver.chatSkipReason(agentId: agentId, globalAutoAllow: globalAutoAllow) {
            Button { showsPopover.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "hand.raised.slash.fill")
                        .font(.system(size: CGFloat(theme.captionSize) - 2, weight: .medium))
                        .foregroundColor(theme.warningColor)
                    if !compact {
                        Text("Approvals Off", bundle: .module)
                            .font(theme.font(size: CGFloat(theme.captionSize), weight: .medium))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(isHovered ? theme.warningColor.opacity(0.2) : theme.warningColor.opacity(0.12))
                )
                .overlay(Capsule().strokeBorder(theme.warningColor.opacity(0.45), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(ToolApprovalsChipPopover.cause(for: reason, agentName: agentName))
            .accessibilityLabel(Text("Approvals Off", bundle: .module))
            .accessibilityIdentifier("composer.approvalsOff")
            .popover(isPresented: $showsPopover, arrowEdge: .top) {
                ToolApprovalsChipPopover(
                    agentId: agentId,
                    agentName: agentName,
                    isCustomAgent: isCustomAgent,
                    reason: reason,
                    onDone: { showsPopover = false }
                )
                .environment(\.theme, theme)
            }
        }
    }

    private var agent: Agent? { agentManager.agent(for: agentId) }
    private var agentName: String { agent?.displayName ?? L("This agent") }
    private var isCustomAgent: Bool { agent?.isBuiltIn == false }
}

struct ToolApprovalsChipPopover: View {
    @Environment(\.theme) private var theme
    @AppStorage(ToolApprovalSettings.autoAllowAllDefaultsKey) private var globalAutoAllow = false

    let agentId: UUID
    let agentName: String
    let isCustomAgent: Bool
    let reason: ToolApprovalSkipReason
    let onDone: () -> Void

    static func cause(for reason: ToolApprovalSkipReason, agentName: String) -> String {
        switch reason {
        case .agentNeverAsk:
            return L("\(agentName) is set to Never Ask, so ordinary tool calls run without an approval card.")
        case .globalAutoAllow, .agentToolPolicy:
            return L("Auto-Allow All Tool Calls is on, so tool calls run without an approval card.")
        }
    }

    /// Never Ask goes back to the global setting, or to Ask when that would
    /// still skip cards. The global switch is turned off only where it is
    /// the agent's only setting (the built-in agents).
    private var turnBackOnTitle: String {
        reason == .agentNeverAsk || !isCustomAgent ? L("Turn Back On") : L("Ask for This Agent")
    }

    private var turnBackOnNote: String? {
        guard reason != .agentNeverAsk, !isCustomAgent else { return nil }
        return L("This turns off Auto-Allow All Tool Calls for every agent.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.slash.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.warningColor)
                Text("Approvals are off", bundle: .module)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
            }

            Text(verbatim: Self.cause(for: reason, agentName: agentName))
                .font(.system(size: 11))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Still asks:", bundle: .module)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                ForEach(ToolApprovalEducation.stillAsks, id: \.self) { line in
                    Text(verbatim: "• " + line)
                        .font(.system(size: 11))
                        .foregroundColor(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let turnBackOnNote {
                Text(verbatim: turnBackOnNote)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(action: turnBackOn) {
                    Text(verbatim: turnBackOnTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(theme.inputBackground))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("composer.approvalsOff.turnBackOn")
                Spacer(minLength: 0)
                Button(action: openSettings) {
                    Label(L("Open Settings"), systemImage: "gearshape")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(theme.primaryBackground)
    }

    private func turnBackOn() {
        if isCustomAgent {
            let mode: AgentToolApprovalMode =
                reason == .agentNeverAsk && !globalAutoAllow ? .useGlobal : .ask
            AgentManager.shared.updateToolApprovalMode(for: agentId, mode: mode)
        } else {
            globalAutoAllow = false
        }
        onDone()
    }

    private func openSettings() {
        onDone()
        if isCustomAgent {
            AppDelegate.shared?.showManagementWindow(initialTab: .agents, deeplinkAgentId: agentId)
            NotificationCenter.default.post(
                name: .agentDetailDeeplink, object: nil,
                userInfo: ["agentId": agentId, "tab": "capabilities"])
        } else {
            AppDelegate.shared?.showManagementWindow(initialTab: .tools)
        }
    }
}
