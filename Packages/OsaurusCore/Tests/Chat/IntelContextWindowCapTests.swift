//
//  IntelContextWindowCapTests.swift
//  osaurusTests
//
//  Upstream #3550 on Intel: the effective chat window is the tightest of the
//  agent's own cap (`generation_settings.context_length_cap`), the global
//  Context Window Cap, and the model window. A cap only ever lowers the
//  window, the context chip names the cap that decided, and old `agents.json`
//  / `chat.json` files without the keys decode unchanged.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct IntelContextWindowCapTests {

    private func resolution(_ tokens: Int, _ source: IntelContextBudget.WindowSource = .modelCatalog)
        -> IntelContextBudget.WindowResolution
    {
        .init(tokens: tokens, source: source)
    }

    @Test func tightestOfAgentGlobalAndModelWins() {
        let model = resolution(262_144)

        let agentOnly = IntelContextBudget.applyingContextCaps(model, globalCap: nil, agentCap: 32_768)
        #expect(agentOnly == .init(tokens: 32_768, source: .agentCap))

        let globalTighter = IntelContextBudget.applyingContextCaps(model, globalCap: 16_384, agentCap: 32_768)
        #expect(globalTighter == .init(tokens: 16_384, source: .userCap))

        let agentTighter = IntelContextBudget.applyingContextCaps(model, globalCap: 65_536, agentCap: 32_768)
        #expect(agentTighter == .init(tokens: 32_768, source: .agentCap))

        let none = IntelContextBudget.applyingContextCaps(model, globalCap: nil, agentCap: nil)
        #expect(none == model)

        // Equal caps: the agent is the one the chip names.
        let equal = IntelContextBudget.applyingContextCaps(model, globalCap: 32_768, agentCap: 32_768)
        #expect(equal == .init(tokens: 32_768, source: .agentCap))
    }

    @Test func aCapAboveTheWindowIsIgnoredAndNonPositiveInherits() {
        let small = resolution(8_192)
        #expect(IntelContextBudget.applyingContextCaps(small, globalCap: nil, agentCap: 32_768) == small)
        #expect(IntelContextBudget.applyingContextCaps(small, globalCap: 65_536, agentCap: nil) == small)
        for bad in [0, -1] {
            let out = IntelContextBudget.applyingContextCaps(resolution(32_768), globalCap: 8_192, agentCap: bad)
            #expect(out == .init(tokens: 8_192, source: .userCap))
        }
    }

    @Test func resolveWindowAppliesBothCapsToTheSettingFallback() {
        let config = ChatConfiguration.shared
        let saved = (config.contextLength, config.contextLengthCap)
        defer { (config.contextLength, config.contextLengthCap) = saved }
        let unknown = "someprovider/unknown-model-\(UUID().uuidString)"
        config.contextLength = 128_000
        config.contextLengthCap = nil

        #expect(IntelContextBudget.resolveWindow(modelId: unknown) == .init(tokens: 128_000, source: .userSetting))
        #expect(
            IntelContextBudget.resolveWindow(modelId: unknown, agentContextLengthCap: 32_000)
                == .init(tokens: 32_000, source: .agentCap))
        config.contextLengthCap = 16_000
        #expect(IntelContextBudget.resolveWindow(modelId: unknown) == .init(tokens: 16_000, source: .userCap))
        #expect(
            IntelContextBudget.resolveWindow(modelId: unknown, agentContextLengthCap: 32_000)
                == .init(tokens: 16_000, source: .userCap))
        #expect(IntelContextBudget.resolveWindow(modelId: nil) == .init(tokens: 16_000, source: .userCap))
    }

    @Test func loopWindowHonoursTheSameCaps() async {
        let config = ChatConfiguration.shared
        let saved = (config.contextLength, config.contextLengthCap)
        defer { (config.contextLength, config.contextLengthCap) = saved }
        let unknown = "someprovider/unknown-model-\(UUID().uuidString)"
        config.contextLength = 128_000
        config.contextLengthCap = nil
        #expect(await AgentLoopBudget.resolveContextWindow(modelId: unknown) == 128_000)
        #expect(await AgentLoopBudget.resolveContextWindow(modelId: unknown, agentContextLengthCap: 40_000) == 40_000)
        config.contextLengthCap = 20_000
        #expect(await AgentLoopBudget.resolveContextWindow(modelId: unknown, agentContextLengthCap: 40_000) == 20_000)
    }

    @Test func storedAgentCapComesFromTheAgentsGenerationSettings() async {
        let agent = Agent(
            name: "Cap Agent \(UUID().uuidString)",
            generationSettings: AgentGenerationSettings(contextLengthCap: 24_000),
            autonomousExec: AutonomousExecConfig(enabled: false))
        AgentManager.shared.add(agent)
        #expect(IntelContextBudget.storedAgentContextLengthCap(for: agent.id) == 24_000)
        #expect(IntelContextBudget.storedAgentContextLengthCap(for: Agent.defaultId) == nil)
        #expect(IntelContextBudget.storedAgentContextLengthCap(for: nil) == nil)
        _ = await AgentManager.shared.delete(id: agent.id)
    }

    // MARK: - Persistence

    @Test func oldChatJSONWithoutTheCapDecodesUnchangedAndTheCapRoundTrips() async throws {
        try await ChatHistoryTestStorage.run {
            let file = OsaurusPaths.chatConfigFile()
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"maxToolAttempts": 7, "contextLength": 64000}"#.utf8).write(to: file)

            let legacy = ChatConfiguration()
            legacy.loadFromDiskIfPresent()
            #expect(legacy.maxToolAttempts == 7)
            #expect(legacy.contextLength == 64_000)
            #expect(legacy.contextLengthCap == nil)

            legacy.contextLengthCap = 32_768
            legacy.persistToDisk()
            let reloaded = ChatConfiguration()
            reloaded.loadFromDiskIfPresent()
            #expect(reloaded.contextLengthCap == 32_768)
            #expect(reloaded.contextLength == 64_000)

            reloaded.contextLengthCap = nil
            reloaded.persistToDisk()
            let cleared = ChatConfiguration()
            cleared.loadFromDiskIfPresent()
            #expect(cleared.contextLengthCap == nil)
        }
    }

    @Test func agentSettingsCapRoundTripsInheritsAndValidates() throws {
        let capped = AgentGenerationSettings(contextLengthCap: 32_768)
        #expect(!capped.isEmpty)
        let data = try JSONEncoder().encode(capped)
        #expect(try JSONDecoder().decode(AgentGenerationSettings.self, from: data).contextLengthCap == 32_768)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["context_length_cap"] as? Int == 32_768)

        // Settings saved before the key existed.
        let legacy = try JSONDecoder().decode(
            AgentGenerationSettings.self, from: Data(#"{"top_p":0.5,"reasoning_effort":"low"}"#.utf8))
        #expect(legacy.contextLengthCap == nil)
        #expect(legacy.topP == 0.5)
        let empty = try JSONDecoder().decode(AgentGenerationSettings.self, from: Data("{}".utf8))
        #expect(empty.isEmpty)
        let explicitNull = try JSONDecoder().decode(
            AgentGenerationSettings.self, from: Data(#"{"context_length_cap":null}"#.utf8))
        #expect(explicitNull.contextLengthCap == nil)

        #expect(throws: (any Error).self) { try AgentGenerationSettings(contextLengthCap: 0).validate() }
        #expect(throws: (any Error).self) { try AgentGenerationSettings(contextLengthCap: -32).validate() }
        try AgentGenerationSettings(contextLengthCap: 32_768).validate()
    }

    @Test func oldAgentJSONWithoutTheCapDecodesUnchanged() throws {
        let agent = Agent(
            name: "Legacy Agent", generationSettings: AgentGenerationSettings(topP: 0.3),
            autonomousExec: AutonomousExecConfig(enabled: false))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoded = try decoder.decode(Agent.self, from: try encoder.encode(agent))
        #expect(decoded.generationSettings == agent.generationSettings)
        #expect(decoded.generationSettings?.contextLengthCap == nil)
    }

    @Test func editorDraftKeepsTheCapAcrossSaves() throws {
        let kept = try AgentGenerationDraft(
            settings: AgentGenerationSettings(topP: 0, contextLengthCap: 32_768)
        ).validated()
        #expect(kept.settings?.contextLengthCap == 32_768)
        #expect(kept.settings?.topP == 0)
        let inherited = try AgentGenerationDraft().validated()
        #expect(inherited.settings == nil)
    }

    // MARK: - Declarative config

    @Test func configDocumentCarriesTheAgentCapAndPlannerRejectsOutOfRange() throws {
        let document = try ConfigYAML.decode(
            """
            agents:
              - name: Mycroft
                generation_settings:
                  context_length_cap: 32768
            """)
        #expect(document.agents?.first?.generationSettings.valueOrNil?.contextLengthCap == 32_768)
        let cleared = try ConfigYAML.decode(
            """
            agents:
              - name: Mycroft
                generation_settings:
                  context_length_cap: null
            """)
        #expect(cleared.agents?.first?.generationSettings.valueOrNil?.contextLengthCap == nil)

        var entry = AgentEntry(name: "Capped")
        entry.generationSettings = .value(AgentGenerationSettings(contextLengthCap: 512))
        var tooLow = OsaurusConfigDocument()
        tooLow.agents = [entry]
        do {
            _ = try ConfigPlanner.plan(document: tooLow, prune: false)
            Issue.record("a cap below 2048 must fail validation")
        } catch let error as ConfigPlanIssues {
            #expect(error.issues.contains { $0.contains("generation_settings.context_length_cap") })
        }

        entry.generationSettings = .value(AgentGenerationSettings(contextLengthCap: 32_768))
        var ok = OsaurusConfigDocument()
        ok.agents = [entry]
        let plan = try ConfigPlanner.plan(document: ok, prune: false)
        // A new agent with a cap goes through the review like any other change.
        #expect(!plan.actions.isEmpty)
    }
}
