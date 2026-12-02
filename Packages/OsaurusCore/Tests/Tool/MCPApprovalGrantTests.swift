// Copyright © 2026 osaurus.

import Foundation
import MCP
import Testing

@testable import OsaurusCore

/// Upstream 1.x #3481: custom MCP tools no longer force a per-call card. They
/// take For the Rest of This Reply and Always Allow (this agent, every agent)
/// like any tool; a tool the server declares destructive takes only grants
/// that name it. Intel keeps the spec default for tools with no hints (not
/// read-only, destructive), so a connector without annotations is never
/// covered by Auto-Allow All Tool Calls or an agent's Never Ask either.
@Suite("MCP tool approval grants (#3481)")
@MainActor
struct MCPApprovalGrantTests {

    private static func tool(_ name: String, _ annotations: MCP.Tool.Annotations? = nil) -> MCPProviderTool {
        MCPProviderTool(
            mcpTool: MCP.Tool(
                name: name, description: nil, inputSchema: .object([:]), annotations: annotations ?? .init()),
            providerId: UUID(), providerName: "Probe")
    }

    private static func facts(for tool: MCPProviderTool) -> ToolApprovalSafety.Facts {
        .init(
            toolName: tool.name, blanketExempt: tool.isExemptFromBlanketApproval)
    }

    private static func scope(_ mode: AgentToolApprovalMode, _ policies: [String: ToolPermissionPolicy] = [:])
        -> AgentToolApprovalScope
    {
        AgentToolApprovalScope(agentId: UUID(), agentName: "Probe", mode: mode, policies: policies)
    }

    // MARK: No hint makes an MCP tool per-call

    @Test("no hint combination makes an MCP tool ask on every call: every one can be pre-granted")
    func neverPerCall() {
        let all: [MCP.Tool.Annotations] = [
            .init(), .init(readOnlyHint: true), .init(readOnlyHint: true, openWorldHint: true),
            .init(destructiveHint: true), .init(readOnlyHint: false, destructiveHint: false),
            .init(readOnlyHint: true, destructiveHint: true),
        ]
        for annotations in all {
            let tool: Any = Self.tool("t", annotations)
            #expect(!(tool is PerCallApprovalTool))
            #expect(!(tool is ArgumentAwarePerCallApprovalTool))
        }
    }

    @Test("blanket exemption: read-only and explicitly non-destructive tools are ordinary; destructive and unannotated are not")
    func blanketExemption() {
        #expect(!Self.tool("a", .init(readOnlyHint: true)).isExemptFromBlanketApproval)
        #expect(!Self.tool("b", .init(readOnlyHint: true, destructiveHint: true)).isExemptFromBlanketApproval)
        #expect(!Self.tool("c", .init(readOnlyHint: false, destructiveHint: false)).isExemptFromBlanketApproval)
        #expect(Self.tool("d", .init(destructiveHint: true)).isExemptFromBlanketApproval)
        // Intel: no annotations at all follows the spec default (destructive).
        #expect(Self.tool("e").isExemptFromBlanketApproval)
        #expect(Self.tool("f", .init(readOnlyHint: false)).isExemptFromBlanketApproval)
    }

    // MARK: Registry

    @Test("the registry offers Auto for MCP tools, keeps a stored Auto, and reports destructive ones as blanket exempt")
    func registryOffersAuto() {
        let registry = ToolRegistry.shared
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let plain = Self.tool("plain_\(suffix)", .init(readOnlyHint: false, destructiveHint: false))
        let wipe = Self.tool("wipe_\(suffix)", .init(destructiveHint: true))
        registry.register(plain)
        registry.register(wipe)
        defer { registry.unregister(names: [plain.name, wipe.name]) }
        for tool in [plain, wipe] {
            #expect(!registry.requiresPerCallApproval(tool.name), "\(tool.name)")
            #expect(!registry.mayRequirePerCallApproval(tool.name), "\(tool.name)")
            #expect(registry.policyInfo(for: tool.name)?.effectivePolicy == .ask, "\(tool.name)")
            registry.setPolicy(.auto, for: tool.name)
            #expect(registry.policyInfo(for: tool.name)?.effectivePolicy == .auto, "\(tool.name)")
        }
        #expect(!registry.approvalSafetyFacts(for: plain.name, argumentsJSON: "{}").blanketExempt)
        #expect(registry.approvalSafetyFacts(for: wipe.name, argumentsJSON: "{}").blanketExempt)
        #expect(!registry.approvalSafetyFacts(for: wipe.name, argumentsJSON: "{}").requiresApprovalEveryCall)
    }

    // MARK: Never Ask and the global switch never cover a destructive MCP tool

    @Test("Never Ask, Use Global with Auto-Allow on, and the global switch all still ask for a destructive MCP tool")
    func blanketSettingsDoNotCoverIt() {
        let destructive = Self.facts(for: Self.tool("wipe", .init(destructiveHint: true)))
        for mode in AgentToolApprovalMode.allCases {
            #expect(
                ToolApprovalResolver.cardSkipReason(
                    scope: Self.scope(mode), facts: destructive, globalAutoAllow: true) == nil,
                "\(mode) skipped a destructive MCP card")
        }
        #expect(ToolApprovalResolver.cardSkipReason(scope: nil, facts: destructive, globalAutoAllow: true) == nil)
        // The same settings do cover an explicitly non-destructive MCP tool.
        let plain = Self.facts(for: Self.tool("plain", .init(readOnlyHint: false, destructiveHint: false)))
        #expect(
            ToolApprovalResolver.cardSkipReason(scope: Self.scope(.neverAsk), facts: plain, globalAutoAllow: false)
                == .agentNeverAsk)
    }

    @Test("an agent's own Auto for the destructive tool by name is honoured: the grant named it")
    func perToolGrantCovers() {
        let destructive = Self.facts(for: Self.tool("wipe", .init(destructiveHint: true)))
        let scope = Self.scope(.ask, ["wipe": .auto])
        #expect(
            ToolApprovalResolver.policy(tool: "wipe", global: .ask, scope: scope, facts: destructive) == .auto)
        #expect(
            ToolApprovalResolver.policySkipReason(
                tool: "wipe", global: .ask, effective: .auto, scope: scope) == .agentToolPolicy)
    }

    @Test("the card offers the agent grant but hides Never Ask for a destructive MCP tool")
    func cardHidesNeverAsk() {
        let scope = Self.scope(.useGlobal)
        let destructive = Self.facts(for: Self.tool("wipe", .init(destructiveHint: true)))
        let gate = ToolApprovalGate(
            toolName: "wipe", argumentsJSON: "{}", scope: scope, facts: destructive, globalPolicy: .ask,
            policy: .ask)
        let choice = gate.agentChoice
        #expect(choice != nil)
        #expect(choice?.offersNeverAsk == false)
        let ordinary = ToolApprovalGate(
            toolName: "plain", argumentsJSON: "{}", scope: scope,
            facts: Self.facts(for: Self.tool("plain", .init(readOnlyHint: false, destructiveHint: false))),
            globalPolicy: .ask, policy: .ask)
        #expect(ordinary.agentChoice?.offersNeverAsk == true)
    }

    // MARK: Committing a choice re-checks the limits

    @Test("committing Never Ask for a destructive MCP tool changes nothing; committing the named grant does")
    func commitReChecksLimits() async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Agent(
                name: "mcp-grant-\(UUID().uuidString.prefix(6))", agentAddress: "test-mcp-grant-\(UUID().uuidString)",
                settings: AgentSettings.defaultDisabled)
            AgentManager.shared.add(agent)
            let registry = ToolRegistry.shared
            let wipe = Self.tool("wipe_\(UUID().uuidString.prefix(8).lowercased())", .init(destructiveHint: true))
            registry.register(wipe)
            defer {
                registry.unregister(names: [wipe.name])
                Task { _ = await AgentManager.shared.delete(id: agent.id) }
            }
            let choice = ToolPermissionPromptService.AgentApprovalChoice(
                agentId: agent.id, agentName: agent.name, offersNeverAsk: true)

            ToolPermissionPromptService.commitAgentChoice(
                .neverAskForAgent, choice: choice, toolName: wipe.name, argumentsJSON: "{}")
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .useGlobal)

            ToolPermissionPromptService.commitAgentChoice(
                .alwaysAllowForAgent, choice: choice, toolName: wipe.name, argumentsJSON: "{}")
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolPolicies[wipe.name] == .auto)
        }
    }

    @Test("committing a grant for an excluded tool name never persists, whatever the card offered")
    func commitRefusesExcludedNames() async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Agent(
                name: "mcp-excl-\(UUID().uuidString.prefix(6))", agentAddress: "test-mcp-excl-\(UUID().uuidString)",
                settings: AgentSettings.defaultDisabled)
            AgentManager.shared.add(agent)
            defer { Task { _ = await AgentManager.shared.delete(id: agent.id) } }
            let choice = ToolPermissionPromptService.AgentApprovalChoice(
                agentId: agent.id, agentName: agent.name, offersNeverAsk: true)
            for name in ["generate_image", "osaurus_config", "relay_enable", "computer_use", "messages_send"] {
                ToolPermissionPromptService.commitAgentChoice(
                    .alwaysAllowForAgent, choice: choice, toolName: name, argumentsJSON: "{}")
                ToolPermissionPromptService.commitAgentChoice(
                    .neverAskForAgent, choice: choice, toolName: name, argumentsJSON: "{}")
            }
            let stored = try #require(AgentManager.shared.agent(for: agent.id))
            #expect(stored.settings.toolPolicies.isEmpty)
            #expect(stored.settings.toolApprovalMode == .useGlobal)
        }
    }

    @Test("a paired phone can approve a card but never turn on Never Ask or a grant")
    func phoneCannotChangeSettings() {
        // The phone's decision vocabulary has no agent-scoped entry, and
        // `resolveRemotely` refuses the agent-scoped resolutions outright.
        #expect(HTTPHandler.promptResolution(for: "never_ask_for_agent") == nil)
        #expect(HTTPHandler.promptResolution(for: "always_allow_for_agent") == nil)
        #expect(
            !ToolPermissionPromptService.resolveRemotely(id: UUID(), outcome: .neverAskForAgent))
        #expect(
            !ToolPermissionPromptService.resolveRemotely(id: UUID(), outcome: .alwaysAllowForAgent))
    }
}
