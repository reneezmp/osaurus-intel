// Copyright © 2026 osaurus.

import Foundation
import Testing

@testable import OsaurusCore

/// Upstream 1.x #3434 / #3489: `agents[].tool_approvals` and
/// `agents[].tools.policies` in the declarative document, with Intel's rules:
/// loosening either is HIGH RISK, never applies without the user's approval,
/// and never travels in a template, a bundle import or an agent draft.
@Suite("Agent tool approvals in osaurus_config", .serialized)
struct AgentToolApprovalsDeclarativeTests {

    // MARK: Helpers

    @MainActor
    private func withProbeAgent(
        _ body: @escaping @MainActor @Sendable (Agent) async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Agent(
                name: "approvals-cfg-\(UUID().uuidString.prefix(6))",
                agentAddress: "test-approvals-cfg-\(UUID().uuidString)",
                settings: AgentSettings.defaultDisabled)
            AgentManager.shared.add(agent)
            do {
                try await body(agent)
            } catch {
                _ = await AgentManager.shared.delete(id: agent.id)
                throw error
            }
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    private func yaml(_ name: String, mode: String? = nil, policies: [String: String] = [:]) -> String {
        var text = "agents:\n  - name: \(name)\n"
        if let mode { text += "    tool_approvals: \(mode)\n" }
        if !policies.isEmpty {
            text += "    tools:\n      policies:\n"
            for (tool, value) in policies.sorted(by: { $0.key < $1.key }) { text += "        \(tool): \(value)\n" }
        }
        return text
    }

    private func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    // MARK: Document

    @Test("tool_approvals and tools.policies round trip through YAML")
    func yamlRoundTrip() throws {
        let document = try ConfigYAML.decode(
            yaml("A", mode: "never_ask", policies: ["file_read": "auto", "shell_run": "default"]))
        let entry = try #require(document.agents?.first)
        #expect(entry.toolApprovals == .neverAsk)
        #expect(entry.tools?.policies == ["file_read": "auto", "shell_run": "default"])
        let text = try ConfigYAML.encode(document)
        #expect(text.contains("tool_approvals: never_ask"))
        #expect(text.contains("file_read: auto"))
    }

    @Test("a bad tool_approvals or policy value is rejected before anything changes")
    @MainActor
    func invalidValues() throws {
        // Both are refused while the document is read, before any plan exists.
        #expect(throws: (any Error).self) { _ = try ConfigYAML.decode(self.yaml("A", mode: "whenever")) }
        #expect(throws: (any Error).self) {
            _ = try ConfigYAML.decode(self.yaml("A", policies: ["file_read": "maybe"]))
        }
        // A document built in code is checked by the planner as well.
        var entry = AgentEntry(name: "A")
        var tools = AgentToolsEntry()
        tools.policies = ["file_read": "maybe"]
        entry.tools = tools
        var document = OsaurusConfigDocument()
        document.version = 1
        document.agents = [entry]
        var rejected = false
        do { _ = try ConfigPlanner.plan(document: document, prune: false) } catch is ConfigPlanIssues { rejected = true }
        #expect(rejected)
    }

    @Test("export lists a non-default mode and policies, and nothing for the default")
    @MainActor
    func exportOnlyWhenSet() async throws {
        try await withProbeAgent { agent in
            #expect(ConfigExporter.exportAgent(agent).toolApprovals == nil)
            #expect(ConfigExporter.exportAgent(agent).tools?.policies == nil)
            var changed = try #require(AgentManager.shared.agent(for: agent.id))
            changed.settings.toolApprovalMode = .neverAsk
            changed.settings.toolPolicies = ["file_read": .auto]
            AgentManager.shared.update(changed)
            let exported = ConfigExporter.exportAgent(try #require(AgentManager.shared.agent(for: agent.id)))
            #expect(exported.toolApprovals == .neverAsk)
            #expect(exported.tools?.policies == ["file_read": "auto"])
        }
    }

    // MARK: Plan: high risk

    @Test("Never Ask and an Auto policy are flagged HIGH RISK; Ask, Deny and Use Global are not")
    @MainActor
    func planFlagsLoosening() async throws {
        try await withProbeAgent { agent in
            let never = try ConfigPlanner.plan(
                document: try ConfigYAML.decode(yaml(agent.name, mode: "never_ask")), prune: false)
            #expect(never.hasHighRiskChanges)
            #expect(never.risks.contains(ConfigRisk.neverAsk(agent.name)))

            let auto = try ConfigPlanner.plan(
                document: try ConfigYAML.decode(yaml(agent.name, policies: ["file_read": "auto"])), prune: false)
            #expect(auto.hasHighRiskChanges)
            #expect(auto.risks.contains(ConfigRisk.agentAutoPolicy(agent.name, "file_read")))

            let tighter = try ConfigPlanner.plan(
                document: try ConfigYAML.decode(
                    yaml(
                        agent.name, mode: "ask",
                        policies: ["file_read": "ask", "shell_run": "deny", "web_search": "default"])),
                prune: false)
            #expect(!tighter.hasHighRiskChanges, "\(tighter.risks)")
            #expect(tighter.risks.isEmpty)
        }
    }

    @Test("an Auto policy on a send/delete tool is flagged as inert, on a draft-or-send tool as partial")
    @MainActor
    func planFlagsPerCallTools() async throws {
        try await withProbeAgent { agent in
            let plan = try ConfigPlanner.plan(
                document: try ConfigYAML.decode(
                    yaml(agent.name, policies: ["calendar_delete_event": "auto", "mail_compose": "auto"])),
                prune: false)
            #expect(plan.risks.contains(ConfigRisk.agentAutoPolicyIgnoredPerCall(agent.name, "calendar_delete_event")))
            #expect(plan.risks.contains(ConfigRisk.agentAutoPolicySendsStillAsk(agent.name, "mail_compose")))
        }
    }

    @Test("a new agent that asks for Never Ask is flagged too")
    @MainActor
    func planFlagsCreate() throws {
        let plan = try ConfigPlanner.plan(
            document: try ConfigYAML.decode(yaml("Brand New Probe", mode: "never_ask")), prune: false)
        #expect(plan.hasHighRiskChanges)
        #expect(plan.risks.contains(ConfigRisk.neverAsk("Brand New Probe")))
    }

    // MARK: Apply

    @Test("apply sets the mode and policies, `default` clears one, and absent leaves both alone")
    @MainActor
    func applySetsAndPreserves() async throws {
        try await withProbeAgent { agent in
            let set = try ConfigYAML.decode(
                yaml(agent.name, mode: "never_ask", policies: ["file_read": "auto", "shell_run": "deny"]))
            _ = await ConfigApplier.apply(document: set, prune: false)
            var stored = try #require(AgentManager.shared.agent(for: agent.id))
            #expect(stored.settings.toolApprovalMode == .neverAsk)
            #expect(stored.settings.toolPolicies == ["file_read": .auto, "shell_run": .deny])

            _ = await ConfigApplier.apply(
                document: try ConfigYAML.decode(yaml(agent.name, policies: ["file_read": "default"])), prune: false)
            stored = try #require(AgentManager.shared.agent(for: agent.id))
            #expect(stored.settings.toolPolicies == ["shell_run": .deny])
            #expect(stored.settings.toolApprovalMode == .neverAsk)

            _ = await ConfigApplier.apply(
                document: try ConfigYAML.decode("agents:\n  - name: \(agent.name)\n"), prune: false)
            stored = try #require(AgentManager.shared.agent(for: agent.id))
            #expect(stored.settings.toolApprovalMode == .neverAsk)
            #expect(stored.settings.toolPolicies == ["shell_run": .deny])

            _ = await ConfigApplier.apply(
                document: try ConfigYAML.decode(yaml(agent.name, mode: "use_global")), prune: false)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .useGlobal)
        }
    }

    // MARK: The approval gate

    @Test("osaurus_config never applies a tool_approvals change on a denied, timed-out or cancelled plan")
    @MainActor
    func configToolNeedsTheUsersApproval() async throws {
        try await withProbeAgent { agent in
            let args = json([
                "action": "apply", "yaml": yaml(agent.name, mode: "never_ask", policies: ["file_read": "auto"]),
            ])
            for outcome in [ConfigApprovalOutcome.denied, .timedOut, .cancelled] {
                let result = try await ChatExecutionContext.$currentAgentId.withValue(Agent.defaultId) {
                    try await ChatExecutionContext.$interactiveChatRun.withValue(true) {
                        try await OsaurusConfigTool.$approvalOverrideForTests.withValue({ _, _ in outcome }) {
                            try await OsaurusConfigTool().execute(argumentsJSON: args)
                        }
                    }
                }
                #expect(ToolEnvelope.isError(result), "\(outcome): \(result)")
                let stored = try #require(AgentManager.shared.agent(for: agent.id))
                #expect(stored.settings.toolApprovalMode == .useGlobal, "\(outcome) applied Never Ask")
                #expect(stored.settings.toolPolicies.isEmpty, "\(outcome) applied a policy")
            }
        }
    }

    @Test("osaurus_config shows the user the high-risk plan, and applies only after they approve it")
    @MainActor
    func configToolShowsThePlanThenApplies() async throws {
        try await withProbeAgent { agent in
            let args = json(["action": "apply", "yaml": yaml(agent.name, mode: "never_ask")])
            let seen = PlanBox()
            _ = try await ChatExecutionContext.$currentAgentId.withValue(Agent.defaultId) {
                try await ChatExecutionContext.$interactiveChatRun.withValue(true) {
                    try await OsaurusConfigTool.$approvalOverrideForTests.withValue({ plan, _ in
                        await seen.set(plan)
                        return .denied
                    }) {
                        try await OsaurusConfigTool().execute(argumentsJSON: args)
                    }
                }
            }
            let plan = try #require(await seen.value)
            #expect(plan.hasHighRiskChanges)
            #expect(plan.risks.contains(ConfigRisk.neverAsk(agent.name)))
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .useGlobal)

            let result = try await ChatExecutionContext.$currentAgentId.withValue(Agent.defaultId) {
                try await ChatExecutionContext.$interactiveChatRun.withValue(true) {
                    try await OsaurusConfigTool.$approvalOverrideForTests.withValue({ _, _ in .approved }) {
                        try await OsaurusConfigTool().execute(argumentsJSON: args)
                    }
                }
            }
            #expect(!ToolEnvelope.isError(result), "\(result)")
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .neverAsk)
        }
    }

    @Test("an unattended or external run cannot apply tool_approvals at all")
    @MainActor
    func unattendedAndExternalRunsAreRefused() async throws {
        try await withProbeAgent { agent in
            let args = json(["action": "apply", "yaml": yaml(agent.name, mode: "never_ask")])
            let unattended = try await ChatExecutionContext.$currentAgentId.withValue(Agent.defaultId) {
                try await OsaurusConfigTool().execute(argumentsJSON: args)
            }
            #expect(unattended.contains("permission_denied"), "\(unattended)")
            let external = try await ChatExecutionContext.$currentAgentId.withValue(Agent.defaultId) {
                try await ChatExecutionContext.$interactiveChatRun.withValue(true) {
                    try await ChatExecutionContext.$isExternalSurface.withValue(true) {
                        try await OsaurusConfigTool().execute(argumentsJSON: args)
                    }
                }
            }
            #expect(external.contains("permission_denied"), "\(external)")
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolApprovalMode == .useGlobal)
        }
    }

    // MARK: Never carried by a template, an import or a draft

    @Test("an agent draft ignores tool_approvals and policies and says so")
    @MainActor
    func draftIgnoresApprovals() throws {
        var entry = AgentEntry(name: "Draft Probe")
        entry.toolApprovals = .neverAsk
        var tools = AgentToolsEntry()
        tools.policies = ["file_read": "auto"]
        entry.tools = tools
        let (agent, outcome) = ConfigApplier.draftAgent(from: entry)
        #expect(agent.settings.toolApprovalMode == .useGlobal)
        #expect(agent.settings.toolPolicies.isEmpty)
        #expect(outcome.notes.contains { $0.contains("tool_approvals") })
    }

    @Test("a bundle import never applies tool_approvals or policies, to a new or an existing agent")
    @MainActor
    func bundleImportNeverCarriesApprovals() async throws {
        try await withProbeAgent { agent in
            let existing = try ConfigYAML.decode(
                yaml(agent.name, mode: "never_ask", policies: ["file_read": "auto"]))
            _ = await ConfigApplier.apply(document: existing, prune: false, options: .bundleImport)
            var stored = try #require(AgentManager.shared.agent(for: agent.id))
            #expect(stored.settings.toolApprovalMode == .useGlobal)
            #expect(stored.settings.toolPolicies.isEmpty)

            let fresh = "bundle-new-\(UUID().uuidString.prefix(6))"
            _ = await ConfigApplier.apply(
                document: try ConfigYAML.decode(yaml(fresh, mode: "never_ask", policies: ["file_read": "auto"])),
                prune: false, options: .bundleImport)
            stored = try #require(
                AgentManager.shared.agents.first { $0.name.caseInsensitiveCompare(fresh) == .orderedSame })
            #expect(stored.settings.toolApprovalMode == .useGlobal)
            #expect(stored.settings.toolPolicies.isEmpty)
            _ = await AgentManager.shared.delete(id: stored.id)
        }
    }

    @Test("a template never carries the switch out, and a hand-edited one cannot install with it")
    @MainActor
    func templatesNeverCarryApprovals() async throws {
        try await withProbeAgent { agent in
            var changed = try #require(AgentManager.shared.agent(for: agent.id))
            changed.settings.toolApprovalMode = .neverAsk
            changed.settings.toolPolicies = ["file_read": .auto]
            AgentManager.shared.update(changed)
            let stored = try #require(AgentManager.shared.agent(for: agent.id))

            let template = Template.make(from: stored)
            #expect(template.agent.toolApprovals == nil)
            #expect(template.agent.tools?.policies == nil)

            var handEdited = template
            var edited = handEdited.agent
            edited.toolApprovals = .neverAsk
            var tools = edited.tools ?? AgentToolsEntry()
            tools.policies = ["file_read": "auto"]
            edited.tools = tools
            handEdited.agent = edited
            let installed = try #require(handEdited.document().agents?.first)
            #expect(installed.toolApprovals == nil)
            #expect(installed.tools?.policies == nil)

            // Overrides from the orchestrator cannot smuggle them in either.
            var overrides = AgentEntry(name: "Renamed")
            overrides.tools = tools
            overrides.toolApprovals = .neverAsk
            let merged = try #require(template.document(overrides: overrides).agents?.first)
            #expect(merged.toolApprovals == nil)
            #expect(merged.tools?.policies == nil)
        }
    }

    @Test("Duplicate copies the agent's settings but starts back at the default approvals")
    @MainActor
    func duplicateDoesNotCopyApprovals() async throws {
        try await withProbeAgent { agent in
            var changed = try #require(AgentManager.shared.agent(for: agent.id))
            changed.settings.toolApprovalMode = .neverAsk
            changed.settings.toolPolicies = ["file_read": .auto]
            let copy = AgentManager.duplicateRecord(from: changed, name: "Copy")
            #expect(copy.settings.toolApprovalMode == .useGlobal)
            #expect(copy.settings.toolPolicies.isEmpty)
        }
    }
}

private actor PlanBox {
    private(set) var value: ConfigPlan?
    func set(_ plan: ConfigPlan) { value = plan }
}
