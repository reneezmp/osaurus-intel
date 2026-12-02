//
//  ToolApprovalEducation.swift
//  osaurus
//
//  One source for the copy that explains skipped approval cards: what keeps
//  asking, and what each per-agent Tool Approvals mode does. Shared by the
//  global Auto-Allow switch, the agent's Tool Approvals card and its confirm
//  alert, the approval card's Never Ask entry, and the composer chip.
//
//  Intel wording: no workflow runs and no shared agents, and the list is the
//  one `ToolApprovalSafety` enforces.
//

import Foundation

enum ToolApprovalEducation {
    /// What still asks when an agent's Never Ask or per-tool Auto is on.
    /// Mirrors `ToolApprovalSafety`.
    static var stillAsks: [String] {
        [
            L("Tools set to Deny, which never run."),
            L("Sending messages or mail, and deleting events, reminders or knowledge. These ask every time."),
            L("MCP tools their server marks as destructive, until you choose Always Allow for that tool."),
            L("Anything that spends money, such as image and video generation."),
            L("Secrets and credentials, configuration changes, and turning on network access."),
            L("Delegating to other agents, AppleScript confirmation, and Computer or Browser Use."),
        ]
    }

    /// One-line form of `stillAsks` for captions and tooltips.
    static var stillAsksSummary: String {
        L(
            "Deny, send and delete, destructive MCP tools, spending, secrets, configuration, network access, delegation, AppleScript, and Computer or Browser Use still ask."
        )
    }

    static func neverAskConfirmTitle(agentName: String) -> String {
        L("Never Ask for \(agentName)?")
    }

    static func neverAskConfirmMessage(agentName: String) -> String {
        let list = stillAsks.map { "• " + $0 }.joined(separator: "\n")
        return L(
            "\(agentName) will run ordinary tools without showing an approval card, in chats. Tools can run code and modify files, so use this only for an agent whose tools you trust."
        ) + "\n\n" + L("Still asks:") + "\n" + list
    }

    static var neverAskConfirmButton: String { L("Never Ask") }

    static func alwaysAllowForAgentMessage(agentName: String) -> String {
        L(
            "This tool will run without asking in \(agentName)'s chats. Other agents still ask. You can change this on \(agentName)'s Tools tab."
        )
    }

    static var alwaysAllowForEveryAgentMessage: String {
        L("This tool will run without asking for every agent. You can change this under Tools & MCP → All Tools.")
    }

    /// What the agent's Tool Approvals setting does right now.
    static func caption(mode: AgentToolApprovalMode, globalAutoAllow: Bool) -> String {
        switch mode {
        case .useGlobal:
            return globalAutoAllow
                ? L("Auto-Allow All Tool Calls is on, so approval cards are skipped.")
                : L("Tools set to Ask show an approval card, as set under Tools & MCP → All Tools.")
        case .ask:
            return L(
                "Tools set to Ask always show an approval card for this agent, even when Auto-Allow All Tool Calls is on."
            )
        case .neverAsk:
            return L("Approval cards are skipped for ordinary tools. \(stillAsksSummary)")
        }
    }
}
