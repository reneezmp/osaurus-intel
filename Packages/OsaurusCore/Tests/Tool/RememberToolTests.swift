//
//  RememberToolTests.swift
//  OsaurusCoreTests
//
//  `remember` writes into the calling agent's own memory through
//  `MemoryService.storePinnedFact` (upstream #3693's `MemoryCoordinator.store`):
//  tagged `source:agent`, screened like distilled facts, superseded by key,
//  refused when memory is off. It is offered only with Memory Recall AND
//  global Memory AND the agent's own Memory switch.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct RememberToolTests {
    private static func withIsolatedMemory(
        enabled: Bool = true,
        _ body: @MainActor @Sendable () async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = enabled
            config.embeddingProvider = "none"
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            try await body()
        }
    }

    private static func run(_ agent: UUID, _ json: String) async throws -> String {
        try await ChatExecutionContext.$currentAgentId.withValue(agent) {
            try await RememberTool().execute(argumentsJSON: json)
        }
    }

    private static func addAgent(recall: Bool, memoryOff: Bool = false) -> Agent {
        var settings = AgentSettings.defaultDisabled
        settings.searchMemoryEnabled = recall
        let agent = Agent(
            name: "Remember \(UUID().uuidString)",
            disableMemory: memoryOff ? true : nil,
            settings: settings
        )
        AgentManager.shared.add(agent)
        return agent
    }

    // MARK: - The tool

    @Test func storesIntoTheCallingAgentsLaneTaggedAsAgent() async throws {
        try await Self.withIsolatedMemory {
            let agent = UUID()
            let result = try await Self.run(agent, #"{"content":"The user's sailboat is named Peregrine Dusk."}"#)
            #expect(!ToolEnvelope.isError(result))
            #expect(result.contains("Saved to memory"))
            let facts = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent.uuidString, limit: 10)
            #expect(facts.map(\.content) == ["The user's sailboat is named Peregrine Dusk."])
            #expect(facts.first?.tags.contains("source:agent") == true)
            let r1 = try MemoryDatabase.shared.loadPinnedFacts(agentId: Agent.defaultId.uuidString, limit: 10).isEmpty
            #expect(r1)
        }
    }

    @Test func theAgentComesFromTheContextNeverFromTheArguments() async throws {
        try await Self.withIsolatedMemory {
            let mine = UUID()
            let victim = UUID()
            _ = try await Self.run(
                mine,
                #"{"content":"The user's sailboat is named Peregrine Dusk.","agent_id":"\#(victim.uuidString)","agentId":"\#(victim.uuidString)"}"#
            )
            let r2 = try MemoryDatabase.shared.loadPinnedFacts(agentId: victim.uuidString, limit: 10).isEmpty
            #expect(r2)
            let r3 = try MemoryDatabase.shared.loadPinnedFacts(agentId: mine.uuidString, limit: 10).count == 1
            #expect(r3)
        }
    }

    @Test func sameKeyReplacesTheOlderFactAndRepeatsAreNoOps() async throws {
        try await Self.withIsolatedMemory {
            let agent = UUID()
            _ = try await Self.run(agent, #"{"content":"The user's gym is Ironwood Fitness.","key":"user.gym"}"#)
            let second = try await Self.run(
                agent,
                #"{"content":"The user's gym is Basalt Athletic Club.","key":"user.gym"}"#
            )
            #expect(second.contains("replaces 1 older fact"))
            let again = try await Self.run(
                agent,
                #"{"content":"The user's gym is Basalt Athletic Club.","key":"user.gym"}"#
            )
            #expect(again.contains("Already in memory"))
            let facts = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent.uuidString, limit: 10)
            #expect(facts.map(\.content) == ["The user's gym is Basalt Athletic Club."])
        }
    }

    @Test func aBadKeyStillSavesTheFact() async throws {
        try await Self.withIsolatedMemory {
            let agent = UUID()
            let result = try await Self.run(
                agent, #"{"content":"The user's sailboat is named Peregrine Dusk.","key":7}"#)
            #expect(!ToolEnvelope.isError(result))
            let r4 = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent.uuidString, limit: 10).count == 1
            #expect(r4)
        }
    }

    @Test func rejectsEmptyAndOversizedContent() async throws {
        try await Self.withIsolatedMemory {
            let empty = try await Self.run(UUID(), #"{"content":"   "}"#)
            #expect(ToolEnvelope.isError(empty))
            let long = String(repeating: "a", count: RememberTool.maxContentChars + 1)
            let oversized = try await Self.run(UUID(), #"{"content":"\#(long)"}"#)
            #expect(ToolEnvelope.isError(oversized))
        }
    }

    @Test func refusesWhenMemoryIsOff() async throws {
        try await Self.withIsolatedMemory(enabled: false) {
            let agent = UUID()
            let result = try await Self.run(agent, #"{"content":"The user's sailboat is named Peregrine Dusk."}"#)
            #expect(ToolEnvelope.isError(result))
            let r5 = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent.uuidString, limit: 10).isEmpty
            #expect(r5)
        }
    }

    @Test func refusesWhenTheAgentsOwnMemoryOrRecallSwitchIsOff() async throws {
        try await Self.withIsolatedMemory {
            let noMemory = Self.addAgent(recall: true, memoryOff: true)
            let noRecall = Self.addAgent(recall: false)
            let allOn = Self.addAgent(recall: true)
            let json = #"{"content":"The user's sailboat is named Peregrine Dusk."}"#
            let r6 = try ToolEnvelope.isError(await Self.run(noMemory.id, json))
            #expect(r6)
            let r7 = try ToolEnvelope.isError(await Self.run(noRecall.id, json))
            #expect(r7)
            let r8 = try !ToolEnvelope.isError(await Self.run(allOn.id, json))
            #expect(r8)
            for agent in [noMemory, noRecall] {
                let r9 = try MemoryDatabase.shared.loadPinnedFacts(agentId: agent.id.uuidString, limit: 10).isEmpty
                #expect(r9)
            }
            let r10 = try MemoryDatabase.shared.loadPinnedFacts(agentId: allOn.id.uuidString, limit: 10).count == 1
            #expect(r10)
            for agent in [noMemory, noRecall, allOn] { _ = await AgentManager.shared.delete(id: agent.id) }
        }
    }

    @Test func isNeverReachableFromExternalSurfaces() {
        #expect(ToolRegistry.externallyDeniedToolNames.contains("remember"))
    }

    // MARK: - Gating: off by default, on only with every switch

    private static func offered(_ agent: Agent) async -> Set<String> {
        let context = await SystemPromptComposer.composeChatContext(agentId: agent.id, query: "hi")
        return Set(context.tools.map(\.function.name))
    }

    @Test func isRegisteredAndOffByDefault() async throws {
        try await Self.withIsolatedMemory {
            #expect(ToolRegistry.shared.isBuiltInTool("remember"))
            #expect(!AgentSettings.defaultDisabled.searchMemoryEnabled)
            let fresh = Self.addAgent(recall: false)
            #expect(!(await Self.offered(fresh)).contains("remember"))
            _ = await AgentManager.shared.delete(id: fresh.id)
        }
    }

    @Test func isOfferedOnlyWithRecallAndGlobalMemoryAndTheAgentsMemory() async throws {
        try await Self.withIsolatedMemory {
            let all = Self.addAgent(recall: true)
            let noMemory = Self.addAgent(recall: true, memoryOff: true)
            let noRecall = Self.addAgent(recall: false)
            let offeredAll = await Self.offered(all)
            #expect(offeredAll.contains("remember"))
            #expect(offeredAll.contains("search_memory"))
            #expect(!(await Self.offered(noMemory)).contains("remember"))
            #expect(!(await Self.offered(noRecall)).contains("remember"))

            // Global Memory off hides it even with both agent switches on.
            var config = MemoryConfigurationStore.load()
            config.enabled = false
            MemoryConfigurationStore.save(config)
            #expect(!(await Self.offered(all)).contains("remember"))
            for agent in [all, noMemory, noRecall] { _ = await AgentManager.shared.delete(id: agent.id) }
        }
    }

    @Test func aSavedToolListNeitherHidesNorGrantsIt() async throws {
        try await Self.withIsolatedMemory {
            var onSettings = AgentSettings.defaultDisabled
            onSettings.searchMemoryEnabled = true
            let saved = Agent(
                name: "Saved \(UUID().uuidString)", toolSelectionMode: .manual, manualToolNames: [],
                settings: onSettings)
            var offSettings = AgentSettings.defaultDisabled
            offSettings.searchMemoryEnabled = false
            let off = Agent(
                name: "Saved off \(UUID().uuidString)", toolSelectionMode: .manual,
                manualToolNames: ["remember"], settings: offSettings)
            AgentManager.shared.add(saved)
            AgentManager.shared.add(off)
            #expect((await Self.offered(saved)).contains("remember"))
            #expect(!(await Self.offered(off)).contains("remember"))
            // Dispatch agrees: an unassigned `remember` is refused at run time.
            let refused = try await ChatExecutionContext.$currentAgentId.withValue(off.id) {
                try await ToolRegistry.shared.execute(
                    name: "remember", argumentsJSON: #"{"content":"The user's sailboat is named Peregrine Dusk."}"#)
            }
            #expect(ToolEnvelope.isError(refused))
            let r11 = try MemoryDatabase.shared.loadPinnedFacts(agentId: off.id.uuidString, limit: 10).isEmpty
            #expect(r11)
            for agent in [saved, off] { _ = await AgentManager.shared.delete(id: agent.id) }
        }
    }
}
