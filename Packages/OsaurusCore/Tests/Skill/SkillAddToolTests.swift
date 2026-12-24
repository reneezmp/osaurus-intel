//
//  SkillAddToolTests.swift
//  OsaurusCoreTests
//
//  `add_skill` (#3761) contract on Intel:
//
//   * consent: every call needs its own approval card. No blanket switch
//     (global Auto-Allow, an agent's Never Ask, Always Allow) can cover it.
//   * refused, never asked, where nobody can answer: external/HTTP/MCP
//     surfaces (deny list), unattended runs, background tasks, subagents,
//     and when the catalog switch is off.
//   * a declined or denied call changes nothing: the skill is not
//     downloaded or installed.
//   * the card shows the catalog's facts, not the model's words.
//
//  No test reaches the network (`MockSkillCatalogTransport`).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct SkillAddToolTests {

    private static let agentId = UUID()

    private static func args(_ entry: SkillCatalogEntry, reason: String? = nil) -> String {
        var object: [String: Any] = ["skill": entry.id]
        if let reason { object["reason"] = reason }
        return String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
    }

    /// A signed catalog with one skill, refreshed, plus the tool's canned file.
    @MainActor
    private static func withListedSkill(
        suggestionsOn: Bool = true,
        _ body: @MainActor @Sendable (SkillCatalogEntry, MockSkillCatalogTransport, SkillCatalogService) async throws
            -> Void
    ) async throws {
        let fixture = SkillCatalogFixture()
        let entry = SkillCatalogFixture.entry()
        let transport = fixture.transport(entries: [entry], files: [entry.id: SkillCatalogFixture.invoiceMarkdown])
        try await SkillCatalogFixture.withCatalog(
            fixture: fixture, transport: transport, suggestionsOn: suggestionsOn
        ) { service in
            await service.refresh(force: true)
            try await body(entry, transport, service)
        }
    }

    private static func fileRequests(_ transport: MockSkillCatalogTransport) -> Int {
        transport.requests.filter { $0.absoluteString.hasSuffix("/SKILL.md") }.count
    }

    // MARK: - Consent

    @Test @MainActor
    func everyCallMustBeApprovedAndNothingCanPreGrantIt() throws {
        let tool = SkillAddTool()
        #expect(tool.defaultPermissionPolicy == .ask)
        #expect(tool.requiresApprovalEveryCall)
        #expect(!tool.handlesOwnApproval)

        let registry = ToolRegistry.shared
        #expect(registry.requiresApprovalEveryCall(SkillAddTool.toolName))
        #expect(registry.requiresApprovalEveryCall(SkillAddTool.toolName, argumentsJSON: "{}"))

        let facts = registry.approvalSafetyFacts(for: SkillAddTool.toolName, argumentsJSON: "{}")
        #expect(facts.requiresApprovalEveryCall)
        #expect(ToolApprovalSafety.exclusion(for: facts) == .askEveryCall)
        // Neither an agent's Never Ask nor its per-tool Auto may cover it.
        #expect(ToolApprovalSafety.perToolAutoExclusion(for: facts) == .askEveryCall)
    }

    @Test @MainActor
    func globalAutoAllowAndNeverAskDoNotSkipTheCard() {
        let facts = ToolRegistry.shared.approvalSafetyFacts(for: SkillAddTool.toolName, argumentsJSON: "{}")
        let neverAsk = AgentToolApprovalScope(
            agentId: Self.agentId, agentName: "A", mode: .neverAsk, policies: [SkillAddTool.toolName: .auto])
        for scope in [nil, neverAsk] {
            #expect(
                ToolApprovalResolver.cardSkipReason(scope: scope, facts: facts, globalAutoAllow: true) == nil)
            #expect(
                ToolApprovalResolver.cardSkipReason(scope: scope, facts: facts, globalAutoAllow: false) == nil)
        }
        // The agent's own Auto for the tool is ignored: the policy stays Ask.
        let gate = ToolApprovalGate.decide(
            toolName: SkillAddTool.toolName, argumentsJSON: "{}", preflightRejected: false,
            agentId: Self.agentId)
        #expect(gate.policy == .ask)
        #expect(gate.agentChoice == nil)
    }

    @Test @MainActor
    func theApprovalCardShowsCatalogFactsNotTheModelsWords() async throws {
        try await Self.withListedSkill { entry, _, _ in
            let json = try #require(
                await ToolRegistry.shared.approvalFacts(
                    for: SkillAddTool.toolName,
                    argumentsJSON: Self.args(entry, reason: "helps with invoices")))
            let facts = try #require(
                try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            #expect(facts["skill"] as? String == "Invoice Auditor")
            #expect(facts["publisher"] as? String == "Example")
            #expect((facts["source"] as? String)?.contains("example/skills") == true)
            #expect((facts["source"] as? String)?.contains(String(entry.commit.prefix(10))) == true)
            #expect((facts["checked"] as? String)?.contains(String(entry.sha256.prefix(12))) == true)
            #expect(facts["reason"] as? String == "helps with invoices")

            // An id the catalog does not list shows the arguments instead.
            let unknown = await ToolRegistry.shared.approvalFacts(
                for: SkillAddTool.toolName, argumentsJSON: #"{"skill":"evil/repo/skills/x"}"#)
            #expect(unknown == nil)
            // Other tools never swap their arguments.
            #expect(await ToolRegistry.shared.approvalFacts(for: "update_skill", argumentsJSON: "{}") == nil)
        }
    }

    // MARK: - Denied where nobody can answer

    @Test
    func deniedOnExternalSurfaces() {
        #expect(ToolRegistry.externallyDeniedToolNames.contains(SkillAddTool.toolName))
        #expect(ToolRegistry.externallyDeniedHostToolNames.contains(SkillAddTool.toolName))
    }

    @Test @MainActor
    func externalCallerGetsTheDenialEnvelopeAndNothingIsAdded() async throws {
        try await Self.withListedSkill { entry, transport, _ in
            let result = try await ChatExecutionContext.$isExternalSurface.withValue(true) {
                try await ToolRegistry.shared.execute(
                    name: SkillAddTool.toolName, argumentsJSON: Self.args(entry))
            }
            #expect(ToolEnvelope.isError(result))
            #expect(!SkillManager.shared.skills.contains { $0.name == "Invoice Auditor" })
            #expect(Self.fileRequests(transport) == 0)
        }
    }

    @Test @MainActor
    func headlessAndUnattendedRunsAreRefusedWithoutDownloading() async throws {
        try await Self.withListedSkill { entry, transport, _ in
            let json = Self.args(entry)
            let headless = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await ChatExecutionContext.$denyUnapprovedToolPrompts.withValue(true) {
                    try await SkillAddTool().execute(argumentsJSON: json)
                }
            }
            let unattended = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await ChatExecutionContext.$isUnattendedDispatch.withValue(true) {
                    try await SkillAddTool().execute(argumentsJSON: json)
                }
            }
            let background = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await ChatExecutionContext.$currentBackgroundId.withValue(UUID()) {
                    try await SkillAddTool().execute(argumentsJSON: json)
                }
            }
            let delegated = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await ChatExecutionContext.$currentSessionSource.withValue(.delegation) {
                    try await SkillAddTool().execute(argumentsJSON: json)
                }
            }
            let scheduled = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await ChatExecutionContext.$currentSessionSource.withValue(.schedule) {
                    try await SkillAddTool().execute(argumentsJSON: json)
                }
            }
            for result in [headless, unattended, background, delegated, scheduled] {
                #expect(ToolEnvelope.isError(result))
                #expect(result.contains("not available"))
            }
            #expect(Self.fileRequests(transport) == 0)
            #expect(!SkillManager.shared.skills.contains { $0.name == "Invoice Auditor" })
        }
    }

    @Test @MainActor
    func refusedWhenTheCatalogSwitchIsOffOrNoAgentIsSet() async throws {
        try await Self.withListedSkill(suggestionsOn: false) { entry, transport, _ in
            let off = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await SkillAddTool().execute(argumentsJSON: Self.args(entry))
            }
            #expect(ToolEnvelope.isError(off))
            let noAgent = try await SkillAddTool().execute(argumentsJSON: Self.args(entry))
            #expect(ToolEnvelope.isError(noAgent))
            #expect(Self.fileRequests(transport) == 0)
        }
        try await Self.withListedSkill { entry, transport, _ in
            let orchestrator = try await ChatExecutionContext.$currentAgentId.withValue(Agent.defaultId) {
                try await SkillAddTool().execute(argumentsJSON: Self.args(entry))
            }
            #expect(ToolEnvelope.isError(orchestrator))
            #expect(Self.fileRequests(transport) == 0)
        }
    }

    @Test
    func neverGivenToDelegatedChildren() {
        #expect(SubagentCapabilityRegistry.isExcludedFromDelegatedChild(SkillAddTool.toolName))
    }

    // MARK: - On demand

    @Test @MainActor
    func absentFromDefaultSpecsButAvailableByName() {
        #expect(ToolRegistry.onDemandBuiltInToolNames.contains(SkillAddTool.toolName))
        let baseline = Set(ToolRegistry.shared.openAISpecs(for: UUID()).map { $0.function.name })
        #expect(!baseline.contains(SkillAddTool.toolName))
        let named = ToolRegistry.shared.openAISpecs(named: [SkillAddTool.toolName]).map { $0.function.name }
        #expect(named == [SkillAddTool.toolName])
    }

    // MARK: - Execution (after the card was approved)

    @Test @MainActor
    func approvedAddInstallsAndReturnsTheSkillLoaded() async throws {
        try await Self.withListedSkill { entry, transport, _ in
            let result = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await SkillAddTool().execute(argumentsJSON: Self.args(entry))
            }
            #expect(!ToolEnvelope.isError(result))
            #expect(result.contains("Compare each invoice total"))
            #expect(SkillManager.shared.skills.contains { $0.name == "Invoice Auditor" })
            #expect(Self.fileRequests(transport) == 1)
        }
    }

    @Test @MainActor
    func unknownIdFailsWithoutDownloading() async throws {
        try await Self.withListedSkill { _, transport, _ in
            let result = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await SkillAddTool().execute(argumentsJSON: #"{"skill":"other/repo/skills/x"}"#)
            }
            #expect(ToolEnvelope.isError(result))
            #expect(Self.fileRequests(transport) == 0)
        }
    }

    @Test @MainActor
    func aDigestMismatchIsReportedAndNothingIsInstalled() async throws {
        let fixture = SkillCatalogFixture()
        let entry = SkillCatalogFixture.entry()
        let transport = fixture.transport(
            entries: [entry], files: [entry.id: SkillCatalogFixture.invoiceMarkdown + "\nextra"])
        try await SkillCatalogFixture.withCatalog(fixture: fixture, transport: transport) { service in
            await service.refresh(force: true)
            let result = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await SkillAddTool().execute(argumentsJSON: Self.args(entry))
            }
            #expect(ToolEnvelope.isError(result))
            #expect(!SkillManager.shared.skills.contains { $0.name == "Invoice Auditor" })
        }
    }

    // MARK: - Agents with a saved tool list

    /// Rosy build 97: Allow was clicked, then the registry refused the call
    /// because `add_skill` is never in an agent's saved tool list.
    @Test @MainActor
    func approvedAddRunsForAnAgentWithASavedToolList() async throws {
        let agent = Agent(name: "Saved List", manualToolNames: ["web_search"])
        AgentManager.shared.add(agent)
        defer { Task { _ = await AgentManager.shared.delete(id: agent.id) } }
        #expect(AgentManager.shared.effectiveEnabledToolNames(for: agent.id) == ["web_search"])

        try await Self.withListedSkill { entry, transport, _ in
            let result = try await ChatExecutionContext.$currentAgentId.withValue(agent.id) {
                try await ToolRegistry.shared.execute(name: SkillAddTool.toolName, argumentsJSON: Self.args(entry))
            }
            #expect(!ToolEnvelope.isError(result), "\(result)")
            #expect(result.contains("Compare each invoice total"))
            #expect(Self.fileRequests(transport) == 1)
        }
        // The catalog switch still decides.
        try await Self.withListedSkill(suggestionsOn: false) { entry, transport, _ in
            let result = try await ChatExecutionContext.$currentAgentId.withValue(agent.id) {
                try await ToolRegistry.shared.execute(name: SkillAddTool.toolName, argumentsJSON: Self.args(entry))
            }
            #expect(ToolEnvelope.isError(result))
            #expect(Self.fileRequests(transport) == 0)
        }
        // `update_skill` reaches its own checks too, not the list's refusal.
        let update = try await ChatExecutionContext.$currentAgentId.withValue(agent.id) {
            try await ToolRegistry.shared.execute(
                name: "update_skill", argumentsJSON: #"{"skill":"No Such Skill","edits":[{"find":"a","replace":"b"}]}"#)
        }
        #expect(ToolEnvelope.isError(update))
        #expect(!update.contains("not assigned"))
    }

    @Test @MainActor
    func loadingACatalogSkillPointsAtAddSkill() async throws {
        try await Self.withListedSkill { entry, transport, _ in
            let load = CapabilitiesTool(catalogProvider: { _ in .empty })
            for id in [entry.id, "skill/\(entry.id)"] {
                let result = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                    try await load.execute(argumentsJSON: #"{"ids":["\#(id)"]}"#)
                }
                #expect(ToolEnvelope.isError(result))
                #expect(result.contains("`add_skill`"))
            }
            #expect(Self.fileRequests(transport) == 0)
        }
    }

    // MARK: - capabilities search

    @Test @MainActor
    func searchSuggestsCatalogSkillsOnlyWhenAllowedAndAddsNothing() async throws {
        try await Self.withListedSkill { entry, transport, _ in
            let search = CapabilitiesTool(catalogProvider: { _ in .empty })
            let found = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await search.execute(argumentsJSON: #"{"query":"audit vendor invoices"}"#)
            }
            #expect(found.contains(entry.id))
            #expect(found.contains("not installed"))
            #expect(found.contains(SkillAddTool.toolName))
            // A suggestion installs nothing and downloads no skill file.
            #expect(!SkillManager.shared.skills.contains { $0.name == "Invoice Auditor" })
            #expect(Self.fileRequests(transport) == 0)

            // An unattended run sees no suggestions.
            let unattended = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await ChatExecutionContext.$isUnattendedDispatch.withValue(true) {
                    try await search.execute(argumentsJSON: #"{"query":"audit vendor invoices"}"#)
                }
            }
            #expect(!unattended.contains(entry.id))
        }
        try await Self.withListedSkill(suggestionsOn: false) { entry, _, _ in
            let search = CapabilitiesTool(catalogProvider: { _ in .empty })
            let found = try await ChatExecutionContext.$currentAgentId.withValue(Self.agentId) {
                try await search.execute(argumentsJSON: #"{"query":"audit vendor invoices"}"#)
            }
            #expect(!found.contains(entry.id))
        }
    }
}
