// Copyright © 2026 osaurus.

import Foundation
import Testing

@testable import OsaurusCore

/// Upstream 1.x #3434 / #3489 / #3481 with Intel's hard limits (owner rules,
/// 2026-12-02): an agent's Never Ask and per-tool Auto only ever answer an
/// ORDINARY registry tool call. Each exclusion is pinned here, as are the
/// defaults (nothing changes until the person flips it) and the audit marker.
@Suite("Per-agent tool approvals")
@MainActor
struct AgentToolApprovalsTests {

    // MARK: Helpers

    private static func scope(
        mode: AgentToolApprovalMode, policies: [String: ToolPermissionPolicy] = [:]
    ) -> AgentToolApprovalScope {
        AgentToolApprovalScope(agentId: UUID(), agentName: "Probe", mode: mode, policies: policies)
    }

    private static func facts(
        _ name: String, everyCall: Bool = false, ownApproval: Bool = false, exempt: Bool = false
    ) -> ToolApprovalSafety.Facts {
        .init(
            toolName: name, requiresApprovalEveryCall: everyCall, handlesOwnApproval: ownApproval,
            blanketExempt: exempt)
    }

    /// Names that must keep asking whatever an agent is set to, by rule.
    private static let excludedNames: [(String, ToolApprovalExclusion)] = [
        // spend: media generation, paid requests
        ("generate_image", .spend), ("image", .spend), ("video", .spend), ("checkout_cart", .spend),
        // secrets and credentials
        ("sandbox_secret_set", .secret), ("store_api_key", .secret), ("keychain_read", .secret),
        // configuration
        ("osaurus_config", .configuration), ("update_settings", .configuration),
        // network exposure
        ("relay_enable", .networkExposure), ("expose_to_network", .networkExposure),
        // Computer Use, Browser Use, AppleScript
        ("computer_use", .computerUse), ("browser_use", .computerUse), ("applescript_run", .computerUse),
        // delegation
        ("spawn_agent", .spend), ("delegate_task", .delegation),
        // send / delete style
        ("messages_send", .sendOrDelete), ("calendar_delete_event", .sendOrDelete),
    ]

    private static let ordinaryNames = [
        "file_read", "file_write", "shell_run", "web_search", "git_status", "todo", "calculate",
        "capabilities_load", "render_chart", "share_artifact",
    ]

    // MARK: Defaults

    @Test("a new agent asks: mode is Use Global Setting, no per-tool policies, and nothing is skipped")
    func defaultsAsk() throws {
        let settings = AgentSettings.defaultDisabled
        #expect(settings.toolApprovalMode == .useGlobal)
        #expect(settings.toolPolicies.isEmpty)
        // Neither key is written for the default, so older builds see the same file.
        let encoded = try JSONEncoder().encode(settings)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["toolApprovalMode"] == nil)
        #expect(object["toolPolicies"] == nil)
        for name in Self.ordinaryNames {
            #expect(
                ToolApprovalResolver.cardSkipReason(
                    scope: Self.scope(mode: .useGlobal), facts: Self.facts(name), globalAutoAllow: false) == nil,
                "\(name)")
            #expect(
                ToolApprovalResolver.cardSkipReason(scope: nil, facts: Self.facts(name), globalAutoAllow: false)
                    == nil, "\(name)")
        }
    }

    @Test("an unknown mode or policy in a saved agent falls back to the strict value")
    func lenientDecodeNeverLoosens() throws {
        let settings = AgentSettings.defaultDisabled
        let data = try JSONEncoder().encode(settings)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["toolApprovalMode"] = "always_yes"
        object["toolPolicies"] = ["file_read": "auto", "file_write": "whenever"]
        let decoded = try JSONDecoder().decode(
            AgentSettings.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(decoded.toolApprovalMode == .useGlobal)
        #expect(decoded.toolPolicies == ["file_read": .auto])
    }

    @Test("a saved Never Ask and policies survive a round trip")
    func roundTrip() throws {
        var settings = AgentSettings.defaultDisabled
        settings.toolApprovalMode = .neverAsk
        settings.toolPolicies = ["file_read": .auto, "shell_run": .deny]
        let decoded = try JSONDecoder().decode(AgentSettings.self, from: try JSONEncoder().encode(settings))
        #expect(decoded.toolApprovalMode == .neverAsk)
        #expect(decoded.toolPolicies == settings.toolPolicies)
    }

    // MARK: Never Ask

    @Test("Never Ask skips the card for an ordinary tool, and the marker says why")
    func neverAskSkipsOrdinary() {
        for name in Self.ordinaryNames {
            #expect(
                ToolApprovalResolver.cardSkipReason(
                    scope: Self.scope(mode: .neverAsk), facts: Self.facts(name), globalAutoAllow: false)
                    == .agentNeverAsk, "\(name)")
        }
    }

    @Test("Never Ask never covers spend, secrets, config, network, Computer/Browser Use, delegation, send/delete")
    func neverAskExclusions() {
        for (name, reason) in Self.excludedNames {
            #expect(ToolApprovalSafety.exclusion(forToolNamed: name) == reason, "\(name)")
            #expect(
                ToolApprovalResolver.cardSkipReason(
                    scope: Self.scope(mode: .neverAsk), facts: Self.facts(name), globalAutoAllow: false) == nil,
                "Never Ask answered \(name)")
        }
    }

    @Test("Never Ask never covers per-call, own-review and destructive MCP tools")
    func neverAskRegistryFlags() {
        let neverAsk = Self.scope(mode: .neverAsk)
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: neverAsk, facts: Self.facts("some_tool", everyCall: true), globalAutoAllow: false) == nil)
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: neverAsk, facts: Self.facts("some_tool", ownApproval: true), globalAutoAllow: false) == nil)
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: neverAsk, facts: Self.facts("some_tool", exempt: true), globalAutoAllow: false) == nil)
        // Not even the global switch covers per-call or destructive MCP tools.
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: neverAsk, facts: Self.facts("some_tool", everyCall: true), globalAutoAllow: true) == nil)
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: neverAsk, facts: Self.facts("some_tool", exempt: true), globalAutoAllow: true) == nil)
    }

    @Test("Ask keeps the card even when the global switch is on; Use Global follows it")
    func askAndGlobal() {
        let ordinary = Self.facts("file_write")
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: Self.scope(mode: .ask), facts: ordinary, globalAutoAllow: true) == nil)
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: Self.scope(mode: .useGlobal), facts: ordinary, globalAutoAllow: true) == .globalAutoAllow)
        // Excluded under Never Ask: the agent setting adds nothing, the global one still decides.
        #expect(
            ToolApprovalResolver.cardSkipReason(
                scope: Self.scope(mode: .neverAsk), facts: Self.facts("generate_image"), globalAutoAllow: true)
                == .globalAutoAllow)
    }

    // MARK: Per-tool policies

    @Test("an agent's Auto lifts an ordinary tool from Ask and is marked; Ask and Deny tighten")
    func perToolPolicies() {
        let scope = Self.scope(
            mode: .useGlobal, policies: ["file_write": .auto, "shell_run": .deny, "web_search": .ask])
        let write = ToolApprovalResolver.policy(
            tool: "file_write", global: .ask, scope: scope, facts: Self.facts("file_write"))
        #expect(write == .auto)
        #expect(
            ToolApprovalResolver.policySkipReason(tool: "file_write", global: .ask, effective: write, scope: scope)
                == .agentToolPolicy)
        #expect(
            ToolApprovalResolver.policy(tool: "shell_run", global: .ask, scope: scope, facts: Self.facts("shell_run"))
                == .deny)
        #expect(
            ToolApprovalResolver.policy(tool: "web_search", global: .auto, scope: scope, facts: Self.facts("web_search"))
                == .ask)
        // Nothing loosened when the global policy already runs the tool.
        #expect(
            ToolApprovalResolver.policySkipReason(tool: "file_write", global: .auto, effective: .auto, scope: scope)
                == nil)
    }

    @Test("an agent's Auto never beats a global Deny")
    func globalDenyWins() {
        let scope = Self.scope(mode: .neverAsk, policies: ["file_write": .auto])
        #expect(
            ToolApprovalResolver.policy(
                tool: "file_write", global: .deny, scope: scope, facts: Self.facts("file_write")) == .deny)
    }

    @Test("an agent's Auto is ignored for every excluded tool")
    func perToolAutoExclusions() {
        for (name, _) in Self.excludedNames {
            let scope = Self.scope(mode: .useGlobal, policies: [name: .auto])
            #expect(
                ToolApprovalResolver.policy(tool: name, global: .ask, scope: scope, facts: Self.facts(name)) == .ask,
                "Auto lifted \(name)")
        }
        let scope = Self.scope(mode: .useGlobal, policies: ["some_tool": .auto])
        for facts in [
            Self.facts("some_tool", everyCall: true), Self.facts("some_tool", ownApproval: true),
        ] {
            #expect(ToolApprovalResolver.policy(tool: "some_tool", global: .ask, scope: scope, facts: facts) == .ask)
        }
    }

    @Test("a destructive MCP tool takes only a grant that names it, never a blanket one (#3481)")
    func destructiveMCPTakesOnlyPerToolGrants() {
        // The person's own per-tool Auto for that one tool is allowed ...
        let named = Self.scope(mode: .useGlobal, policies: ["mcp_files_wipe": .auto])
        #expect(
            ToolApprovalResolver.policy(
                tool: "mcp_files_wipe", global: .ask, scope: named, facts: Self.facts("mcp_files_wipe", exempt: true))
                == .auto)
        // ... but a flagged name stays excluded even then,
        let flagged = Self.scope(mode: .useGlobal, policies: ["mcp_relay_wipe": .auto])
        #expect(
            ToolApprovalResolver.policy(
                tool: "mcp_relay_wipe", global: .ask, scope: flagged, facts: Self.facts("mcp_relay_wipe", exempt: true))
                == .ask)
        // ... and Never Ask / the global switch never cover it.
        let facts = Self.facts("mcp_files_wipe", exempt: true)
        #expect(ToolApprovalSafety.exclusion(for: facts) == .destructiveMCP)
        for mode in AgentToolApprovalMode.allCases {
            for global in [false, true] {
                #expect(
                    ToolApprovalResolver.cardSkipReason(
                        scope: Self.scope(mode: mode), facts: facts, globalAutoAllow: global) == nil)
            }
        }
    }

    // MARK: Hard rules shared with "Approve the rest"

    @Test("every fragment 'Approve the rest' keeps is also excluded here")
    func sameListAsApproveTheRest() {
        for (fragment, _) in AttentionBatch.keptNameFragments {
            #expect(ToolApprovalSafety.exclusion(forToolNamed: "my_\(fragment)_tool") != nil, "\(fragment)")
        }
        #expect(ToolApprovalSafety.exclusion(forToolNamed: "") != nil)
        for name in Self.ordinaryNames { #expect(ToolApprovalSafety.exclusion(forToolNamed: name) == nil, "\(name)") }
    }

    // MARK: Audit marker

    @Test("the audit marker records, peeks, is taken once, and stays bounded")
    func auditMarker() {
        ToolApprovalAudit.record(.agentNeverAsk, callId: "audit-a")
        #expect(ToolApprovalAudit.peek(callId: "audit-a") == .agentNeverAsk)
        #expect(ToolApprovalAudit.take(callId: "audit-a") == .agentNeverAsk)
        #expect(ToolApprovalAudit.take(callId: "audit-a") == nil)
        // Nothing to record: nothing stored.
        ToolApprovalAudit.record(nil, callId: "audit-b")
        ToolApprovalAudit.record(.agentNeverAsk, callId: nil)
        #expect(ToolApprovalAudit.take(callId: "audit-b") == nil)
        for index in 0..<(ToolApprovalAudit.capacity + 20) {
            ToolApprovalAudit.record(.agentToolPolicy, callId: "audit-cap-\(index)")
        }
        #expect(ToolApprovalAudit.peek(callId: "audit-cap-0") == nil)
        #expect(ToolApprovalAudit.take(callId: "audit-cap-\(ToolApprovalAudit.capacity + 19)") == .agentToolPolicy)
    }

    @Test("a finished tool call carries its marker into the turn, which saves and reloads it")
    func auditMarkerReachesTheTurn() throws {
        let turn = ChatTurn(role: .assistant, content: "")
        ToolApprovalAudit.record(.agentNeverAsk, callId: "turn-call")
        turn.setToolResult("ok", for: "turn-call")
        #expect(turn.toolCallApprovalSkips["turn-call"] == .agentNeverAsk)
        // A call that asked has no marker.
        turn.setToolResult("ok", for: "asked-call")
        #expect(turn.toolCallApprovalSkips["asked-call"] == nil)

        let data = ChatTurnData(from: turn)
        let decoded = try JSONDecoder().decode(ChatTurnData.self, from: try JSONEncoder().encode(data))
        #expect(decoded.toolCallApprovalSkips == ["turn-call": .agentNeverAsk])
        let restored = ChatTurn(from: decoded)
        #expect(restored.toolCallApprovalSkips == ["turn-call": .agentNeverAsk])
    }

    @Test("the Insights tool-call row keeps the marker and re-encodes unmarked rows unchanged")
    func insightsMarker() throws {
        let marked = ToolCallLog(name: "file_read", arguments: "{}", approvalSkip: .agentNeverAsk)
        #expect(marked.approvalSkip == .agentNeverAsk)
        let decoded = try JSONDecoder().decode(ToolCallLog.self, from: try JSONEncoder().encode(marked))
        #expect(decoded.approvalSkip == .agentNeverAsk)
        let plain = ToolCallLog(name: "file_read", arguments: "{}")
        let object = try #require(
            try JSONSerialization.jsonObject(with: try JSONEncoder().encode(plain)) as? [String: Any])
        #expect(object["approvalSkip"] == nil)
        // A withheld-content copy keeps the marker.
        #expect(marked.withoutContent().approvalSkip == .agentNeverAsk)
    }

    // MARK: AgentManager

    @Test("only a custom agent can change its approvals; built-in agents always follow the global setting")
    @MainActor
    func managerGuards() async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Agent(
                name: "approvals-\(UUID().uuidString.prefix(6))", agentAddress: "test-approvals-\(UUID().uuidString)",
                settings: AgentSettings.defaultDisabled)
            AgentManager.shared.add(agent)
            defer { Task { _ = await AgentManager.shared.delete(id: agent.id) } }

            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .useGlobal)
            AgentManager.shared.updateToolApprovalMode(for: agent.id, mode: .neverAsk)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .neverAsk)
            #expect(ToolApprovalResolver.scope(agentId: agent.id)?.mode == .neverAsk)

            AgentManager.shared.updateToolPolicy(for: agent.id, tool: "file_read", policy: .auto)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolPolicies == ["file_read": .auto])
            AgentManager.shared.updateToolPolicy(for: agent.id, tool: "file_read", policy: nil)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolPolicies.isEmpty == true)
            AgentManager.shared.updateToolPolicy(for: agent.id, tool: "a", policy: .ask)
            AgentManager.shared.updateToolPolicy(for: agent.id, tool: "b", policy: .deny)
            AgentManager.shared.resetToolPolicies(for: agent.id)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolPolicies.isEmpty == true)

            // The Default agent follows the global setting only.
            AgentManager.shared.updateToolApprovalMode(for: Agent.defaultId, mode: .neverAsk)
            #expect(AgentManager.shared.agent(for: Agent.defaultId)?.settings.toolApprovalMode != .neverAsk)
            #expect(ToolApprovalResolver.scope(agentId: Agent.defaultId) == nil)
            #expect(ToolApprovalResolver.scope(agentId: nil) == nil)
            #expect(ToolApprovalResolver.scope(agentId: UUID()) == nil)
        }
    }
}
