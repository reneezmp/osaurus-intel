//
//  AgentModelLockTests.swift
//  OsaurusCoreTests
//
//  Upstream #3423 on Intel: `modelLocked` pins a custom agent's chats to its
//  `defaultModel`. It must survive the agent JSON round trip and Duplicate,
//  travel through the declarative document as `model_locked`, be turned on by
//  templates whose main model slot is `strictness: always`, be honored only
//  where `AgentManager.lockedModel` says it applies, and fail clearly (never
//  switch silently) when the locked model is unavailable.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct AgentModelLockTests {

    private func lockedAgent(model: String? = "anthropic/sonnet-5") -> Agent {
        var agent = AgentManager.newCustomAgentRecord(name: "Locked Bot")
        agent.defaultModel = model
        agent.modelLocked = true
        return agent
    }

    private func localItem(_ id: String) -> ModelPickerItem {
        ModelPickerItem(id: id, displayName: id, source: .local)
    }

    // MARK: - Persistence

    @Test
    func roundTripsThroughAgentJSON_andDefaultsToNil() throws {
        let data = try JSONEncoder().encode(lockedAgent())
        #expect(try JSONDecoder().decode(Agent.self, from: data).modelLocked == true)

        // An agent file written before the key existed.
        var json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        json?["modelLocked"] = nil
        let legacy = try JSONSerialization.data(withJSONObject: json ?? [:])
        let decoded = try JSONDecoder().decode(Agent.self, from: legacy)
        #expect(decoded.modelLocked == nil)
        #expect(decoded.defaultModel == "anthropic/sonnet-5")
    }

    @Test
    func duplicateCarriesTheLock() {
        let copy = AgentManager.duplicateRecord(from: lockedAgent(), name: "Locked Bot Copy")
        #expect(copy.modelLocked == true)
        #expect(copy.defaultModel == "anthropic/sonnet-5")
    }

    // MARK: - lockedModel gating

    @Test
    func lockedModel_returnsTrimmedModelOnlyWhenEveryConditionHolds() {
        #expect(AgentManager.lockedModel(of: lockedAgent(model: "  anthropic/sonnet-5 \n")) == "anthropic/sonnet-5")

        var off = lockedAgent()
        off.modelLocked = nil
        #expect(AgentManager.lockedModel(of: off) == nil)

        #expect(AgentManager.lockedModel(of: lockedAgent(model: nil)) == nil)
        #expect(AgentManager.lockedModel(of: lockedAgent(model: "   ")) == nil)

        var harness = lockedAgent()
        harness.runtime = .harness(UUID())
        #expect(AgentManager.lockedModel(of: harness) == nil)

        var builtInLoop = lockedAgent()
        builtInLoop.runtime = .builtIn
        #expect(AgentManager.lockedModel(of: builtInLoop) == "anthropic/sonnet-5")

        var orchestrator = Agent.default
        orchestrator.defaultModel = "anthropic/sonnet-5"
        orchestrator.modelLocked = true
        #expect(AgentManager.lockedModel(of: orchestrator) == nil)
    }

    @Test
    func updateModelLocked_togglesAndClearsToNil() async {
        var agent = AgentManager.newCustomAgentRecord(name: "Lock Toggle \(UUID().uuidString)")
        agent.defaultModel = "foundation"
        AgentManager.shared.add(agent)

        AgentManager.shared.updateModelLocked(for: agent.id, locked: true)
        #expect(AgentManager.shared.agent(for: agent.id)?.modelLocked == true)
        #expect(AgentManager.shared.lockedModel(for: agent.id) == "foundation")

        AgentManager.shared.updateModelLocked(for: agent.id, locked: false)
        #expect(AgentManager.shared.agent(for: agent.id)?.modelLocked == nil)
        #expect(AgentManager.shared.lockedModel(for: agent.id) == nil)

        AgentManager.shared.updateModelLocked(for: Agent.defaultId, locked: true)
        #expect(AgentManager.shared.agent(for: Agent.defaultId)?.modelLocked != true)
        #expect(AgentManager.shared.lockedModel(for: nil) == nil)
        _ = await AgentManager.shared.delete(id: agent.id)
    }

    // MARK: - Declarative document

    @Test
    func declarativeDocument_carriesModelLocked() throws {
        let yaml = """
            version: 1
            agents:
              - name: Locked Bot
                model: foundation
                model_locked: true
            """
        let document = try ConfigYAML.decode(yaml)
        #expect(document.agents?.first?.modelLocked == true)
        #expect(try ConfigYAML.encode(document).contains("model_locked: true"))

        let absent = try ConfigYAML.decode("version: 1\nagents:\n  - name: Plain\n")
        #expect(absent.agents?.first?.modelLocked == nil)
    }

    @Test
    func exporter_writesOnlyALock() {
        #expect(ConfigExporter.exportAgent(lockedAgent()).modelLocked == true)
        var unlocked = lockedAgent()
        unlocked.modelLocked = nil
        #expect(ConfigExporter.exportAgent(unlocked).modelLocked == nil)
    }

    @Test
    func configApply_goesThroughThePlanAndSetsTheLock() async throws {
        var agent = AgentManager.newCustomAgentRecord(name: "Lock Config \(UUID().uuidString)")
        agent.defaultModel = "foundation"
        AgentManager.shared.add(agent)

        var entry = AgentEntry(name: agent.name)
        entry.modelLocked = true
        var document = OsaurusConfigDocument()
        document.agents = [entry]
        let plan = try ConfigPlanner.plan(document: document, prune: false)
        // The change shows up in the review the user sees; nothing applies silently.
        #expect(plan.actions.contains { $0.changes.contains { $0.contains("model_locked") } })
        #expect(AgentManager.shared.agent(for: agent.id)?.modelLocked == nil)

        _ = await ConfigApplier.apply(document: document, prune: false)
        #expect(AgentManager.shared.agent(for: agent.id)?.modelLocked == true)

        // Omitting the key preserves it; an explicit false clears it.
        var untouched = AgentEntry(name: agent.name)
        untouched.description = "changed"
        var keep = OsaurusConfigDocument()
        keep.agents = [untouched]
        _ = await ConfigApplier.apply(document: keep, prune: false)
        #expect(AgentManager.shared.agent(for: agent.id)?.modelLocked == true)

        entry.modelLocked = false
        document.agents = [entry]
        _ = await ConfigApplier.apply(document: document, prune: false)
        #expect(AgentManager.shared.agent(for: agent.id)?.modelLocked == nil)
        _ = await AgentManager.shared.delete(id: agent.id)
    }

    // MARK: - Templates

    private func template(
        model: String? = "foundation", policy: TemplateRequirement.ModelPolicy?, locked: Bool? = nil
    ) -> AgentTemplate {
        var entry = AgentEntry(name: "T")
        if let model { entry.model = .value(model) }
        entry.modelLocked = locked
        var requirements = TemplateRequirements()
        if let model, let policy {
            requirements.models = [ModelRequirement(slot: ModelRequirement.agentSlot, preferred: model, strictness: policy)]
        }
        return AgentTemplate(name: "T", agent: entry, requirements: requirements)
    }

    @Test
    func alwaysMainModel_locksTheInstalledAgent() {
        #expect(template(policy: .always).resolvedEntry().modelLocked == true)
        #expect(template(policy: .preferred).resolvedEntry().modelLocked == nil)
        #expect(template(policy: nil).resolvedEntry().modelLocked == nil)
        #expect(template(model: nil, policy: .always).resolvedEntry().modelLocked == nil)
    }

    @Test
    func explicitOverrideOrEntryValue_winsOverStrictness() {
        var overrides = AgentEntry(name: "")
        overrides.modelLocked = false
        #expect(template(policy: .always).resolvedEntry(overrides: overrides).modelLocked == false)
        #expect(template(policy: .preferred, locked: true).resolvedEntry().modelLocked == true)
    }

    @Test
    func lockedEntry_derivesAnAlwaysRequirement() {
        var entry = AgentEntry(name: "T")
        entry.model = .value("foundation")
        entry.modelLocked = true
        let locked = AgentTemplate.agentRequirements(entry: entry, carried: TemplateRequirements())
        #expect(locked.models.first?.strictness == .always)

        entry.modelLocked = nil
        let unlocked = AgentTemplate.agentRequirements(entry: entry, carried: TemplateRequirements())
        #expect(unlocked.models.first?.strictness == .preferred)
    }

    // MARK: - Chat session

    private func makeLocked(model: String) -> (agent: Agent, cleanup: () async -> Void) {
        let agent = Agent(
            name: "Locked Chat Agent \(UUID().uuidString)",
            autonomousExec: AutonomousExecConfig(enabled: false))
        AgentManager.shared.add(agent)
        AgentManager.shared.updateDefaultModel(for: agent.id, model: model)
        AgentManager.shared.updateModelLocked(for: agent.id, locked: true)
        return (agent, { _ = await AgentManager.shared.delete(id: agent.id) })
    }

    private func makeSession(
        agentId: UUID, source: SessionSource, persistedModel: String, items: [ModelPickerItem]
    ) async -> ChatSession {
        let session = ChatSession()
        session.agentId = agentId
        for _ in 0 ..< 3 { await Task.yield() }
        session.source = source
        session.pickerItems = items
        session.selectedModel = persistedModel
        return session
    }

    @Test
    func lockedWindowChatDispatchUsesTheLockedModel() async {
        let (agent, cleanup) = makeLocked(model: "mlx-test/locked")
        let session = await makeSession(
            agentId: agent.id, source: .chat, persistedModel: "mlx-test/manual-pick",
            items: [localItem("mlx-test/manual-pick"), localItem("mlx-test/locked")])
        session.applyAgentDefaultModelForDispatch()
        #expect(session.selectedModel == "mlx-test/locked")
        await cleanup()
    }

    @Test
    func lockedModelMissingFromThePickerNeverFallsBack() async {
        let (agent, cleanup) = makeLocked(model: "mlx-test/gone")
        let items = [localItem("mlx-test/old-model"), localItem("mlx-test/other")]
        let session = await makeSession(
            agentId: agent.id, source: .schedule, persistedModel: "mlx-test/old-model", items: items)
        session.applyAgentDefaultModelForDispatch()
        // The locked id itself stays selected, so the run fails on it instead
        // of silently using another model.
        #expect(session.selectedModel == "mlx-test/gone")
        #expect(ChatSession.lockedModelSelection(for: agent.id, in: items) == "mlx-test/gone")
        await cleanup()
    }

    @Test
    func aPickOnALockedAgentSnapsBackAndNeverRewritesTheSavedModel() async {
        let (agent, cleanup) = makeLocked(model: "mlx-test/locked")
        let session = await makeSession(
            agentId: agent.id, source: .chat, persistedModel: "mlx-test/locked",
            items: [localItem("mlx-test/other"), localItem("mlx-test/locked")])
        session.selectedModel = "mlx-test/other"
        for _ in 0 ..< 3 { await Task.yield() }
        #expect(session.selectedModel == "mlx-test/locked")
        #expect(AgentManager.shared.agent(for: agent.id)?.defaultModel == "mlx-test/locked")
        await cleanup()
    }

    @Test
    func unlockingRestoresTheUsualWindowChatBehaviour() async {
        let (agent, cleanup) = makeLocked(model: "mlx-test/locked")
        AgentManager.shared.updateModelLocked(for: agent.id, locked: false)
        let session = await makeSession(
            agentId: agent.id, source: .chat, persistedModel: "mlx-test/manual-pick",
            items: [localItem("mlx-test/manual-pick"), localItem("mlx-test/locked")])
        session.applyAgentDefaultModelForDispatch()
        #expect(session.selectedModel == "mlx-test/manual-pick")
        #expect(ChatSession.lockedModelSelection(for: agent.id, in: []) == nil)
        await cleanup()
    }

    @Test
    func lockedSelectionResolvesABareIdToTheOwningProvider() async {
        let (agent, cleanup) = makeLocked(model: "sonnet-5")
        let items = [localItem("anthropic/sonnet-5"), localItem("other/model")]
        #expect(ChatSession.lockedModelSelection(for: agent.id, in: items) == "anthropic/sonnet-5")
        await cleanup()
    }
}
