//
//  AgentAdvancedTabSaveTests.swift
//  osaurusTests
//
//  Rosy build 92: the Advanced tab's Generation Overrides did not persist (the
//  editor's Save read stale @State instead of the values it had just
//  validated), and a new agent could show Memory ON while Diagnostics read
//  "off (this agent)". Runs against a temporary data root.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Agent Advanced tab saves", .serialized)
struct AgentAdvancedTabSaveTests {

    @MainActor
    private func withAgent(
        _ body: @MainActor @Sendable (Agent) async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Agent(name: "adv-\(UUID().uuidString.prefix(6))", settings: AgentSettings.defaultDisabled)
            AgentManager.shared.add(agent)
            do { try await body(agent) } catch {
                _ = await AgentManager.shared.delete(id: agent.id)
                throw error
            }
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    // MARK: Generation overrides

    @Test @MainActor
    func editorValuesReachTheAgentFile() async throws {
        try await withAgent { agent in
            var draft = AgentGenerationDraft()
            draft.temperature = .init("0.4")
            draft.maxTokens = .init("2048")
            draft.contextLengthCap = .init("8192")
            draft.reasoningEffort = "low"
            let values = try draft.validated()

            // What the form's save writes: the editor's values, not its mirrors.
            var current = try #require(AgentManager.shared.agent(for: agent.id))
            let fields = AgentDetailView.generationFields(current: current, applying: values)
            current.temperature = fields.temperature
            current.maxTokens = fields.maxTokens
            current.generationSettings = fields.settings
            AgentManager.shared.update(current)

            let onDisk = try AgentManager.loadPersisted(id: agent.id)
            #expect(onDisk.temperature == 0.4)
            #expect(onDisk.maxTokens == 2048)
            #expect(onDisk.generationSettings?.contextLengthCap == 8192)
            #expect(onDisk.generationSettings?.reasoningEffort == "low")
        }
    }

    @Test @MainActor
    func aSaveWithoutEditorValuesKeepsTheLiveGenerationSettings() async throws {
        try await withAgent { agent in
            var current = try #require(AgentManager.shared.agent(for: agent.id))
            // Saved elsewhere (the chat picker's "Make default for this agent").
            current.generationSettings = AgentGenerationSettings(reasoningEffort: "high", contextLengthCap: 16000)
            AgentManager.shared.update(current)
            let live = try #require(AgentManager.shared.agent(for: agent.id))
            let fields = AgentDetailView.generationFields(current: live, applying: nil)
            #expect(fields.settings?.reasoningEffort == "high")
            #expect(fields.settings?.contextLengthCap == 16000)
        }
    }

    // MARK: Memory and tools switches

    @Test @MainActor
    func aNewAgentRecordsMemoryAndSwitchOffThenOnClearsIt() async throws {
        try await withAgent { agent in
            let fresh = try #require(AgentManager.shared.agent(for: agent.id))
            #expect(fresh.memoryEnabled)
            #expect(fresh.disableMemory == nil)

            AgentManager.shared.setMemoryEnabled(false, for: agent.id)
            let off = try AgentManager.loadPersisted(id: agent.id)
            #expect(off.disableMemory == true)
            #expect(AgentManager.shared.effectiveMemoryDisabled(for: agent.id))

            AgentManager.shared.setMemoryEnabled(true, for: agent.id)
            let onDisk = try AgentManager.loadPersisted(id: agent.id)
            #expect(onDisk.memoryEnabled)
            #expect(onDisk.disableMemory == nil)
            // What Diagnostics reads per agent.
            #expect(AgentManager.shared.agent(for: agent.id)?.disableMemory == nil)
        }
    }

    @Test @MainActor
    func enablingMemoryClearsAnAgentCreatedWithItOff() async throws {
        try await ChatHistoryTestStorage.run { () async throws -> Void in
            let agent = AgentManager.shared.createFromPhone(name: "phone-\(UUID().uuidString.prefix(6))")
            #expect(AgentManager.shared.agent(for: agent.id)?.disableMemory == true)
            AgentManager.shared.setMemoryEnabled(true, for: agent.id)
            let afterMemory = try AgentManager.loadPersisted(id: agent.id)
            #expect(afterMemory.memoryEnabled)
            AgentManager.shared.setToolsEnabled(true, for: agent.id)
            let afterTools = try AgentManager.loadPersisted(id: agent.id)
            #expect(afterTools.toolsEnabled)
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    @Test
    func anUpstreamAliasKeyInTheOldFileDoesNotUndoTheSwitch() throws {
        let id = UUID()
        let existing = Data(
            """
            {"id":"\(id.uuidString)","name":"Up","description":"","systemPrompt":"",
             "isBuiltIn":false,"createdAt":"2026-09-01T00:00:00Z","updatedAt":"2026-09-01T00:00:00Z",
             "memoryEnabled":false,"toolsEnabled":false}
            """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var agent = try decoder.decode(Agent.self, from: existing)
        #expect(!agent.memoryEnabled)
        agent.memoryEnabled = true
        agent.toolsEnabled = true
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let merged = AgentManager.preservingUnknownFields(encoded: try encoder.encode(agent), existing: existing)
        let reloaded = try decoder.decode(Agent.self, from: merged)
        #expect(reloaded.memoryEnabled)
        #expect(reloaded.toolsEnabled)
    }

    // MARK: "Disable ..." switch labels (Rosy build 93, BT regression)

    @Test
    func disableSwitchesMeanTheirLabel() {
        // "Disable Memory" ON  <=>  memory disabled.
        #expect(AgentFeatureSwitchMapping.disableIsOn(featureEnabled: true) == false)
        #expect(AgentFeatureSwitchMapping.disableIsOn(featureEnabled: false) == true)
        // Flipping "Disable X" ON turns the feature OFF, and the reverse.
        #expect(AgentFeatureSwitchMapping.featureEnabled(disableIsOn: true) == false)
        #expect(AgentFeatureSwitchMapping.featureEnabled(disableIsOn: false) == true)
    }

    @Test
    func advancedRowsUseTheInvertedBindings() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Agent/AgentsView.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        #expect(source.contains("isOn: disableToolsSwitch"))
        #expect(source.contains("isOn: disableMemorySwitch"))
        // The "enabled" bindings still serve the Abilities tab only.
        #expect(source.contains("isOn: toolsSwitch,"))
        #expect(source.contains("isOn: memorySwitch,"))
    }
}
