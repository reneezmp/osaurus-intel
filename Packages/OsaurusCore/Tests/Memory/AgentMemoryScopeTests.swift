//
//  AgentMemoryScopeTests.swift
//  OsaurusCoreTests
//
//  Per-agent Memory scope (Intel addition, 2026-12-17). Shared (nil) is today's
//  behavior; "This agent only" limits `search_memory` (all scopes) and the
//  project lane of automatic recall to the agent's own rows, and the model
//  cannot widen it with a foreign `agent_id`. Identity stays user-level.
//  Temporary roots only (`ChatHistoryTestStorage`), in-memory memory database.
//

import Foundation
import Testing

@testable import OsaurusCore

// MARK: - Codable

@Suite("Agent memory scope: Codable")
struct AgentMemoryScopeCodableTests {
    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func agentJSON(extra: String = "") -> Data {
        Data(
            """
            {"id":"33333333-3333-3333-3333-333333333333","name":"Scoped","description":"","systemPrompt":"",
             "isBuiltIn":false,"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z"\(extra)}
            """.utf8)
    }

    @Test func fileWithoutTheFieldIsShared() throws {
        let agent = try Self.decoder().decode(Agent.self, from: Self.agentJSON())
        #expect(agent.memoryScope == nil)
        #expect(MemoryScopeResolver.restrictedAgentId(scope: agent.memoryScope, agentId: agent.id) == nil)
        // Nothing is written for the default, so an older build sees an unchanged file.
        let object = try #require(
            JSONSerialization.jsonObject(with: Self.encoder().encode(agent)) as? [String: Any])
        #expect(object["memoryScope"] == nil)
    }

    @Test func thisAgentOnlyRoundTrips() throws {
        let agent = try Self.decoder().decode(
            Agent.self, from: Self.agentJSON(extra: #","memoryScope":"thisAgentOnly""#))
        #expect(agent.memoryScope == .thisAgentOnly)
        let data = try Self.encoder().encode(agent)
        #expect(try Self.decoder().decode(Agent.self, from: data).memoryScope == .thisAgentOnly)
        #expect(
            MemoryScopeResolver.restrictedAgentId(scope: agent.memoryScope, agentId: agent.id)
                == agent.id.uuidString)
    }

    @Test func explicitSharedRoundTrips() throws {
        let agent = try Self.decoder().decode(Agent.self, from: Self.agentJSON(extra: #","memoryScope":"shared""#))
        #expect(agent.memoryScope == .shared)
        #expect(MemoryScopeResolver.restrictedAgentId(scope: agent.memoryScope, agentId: agent.id) == nil)
    }

    @Test func aValueFromANewerBuildReadsAsSharedAndDoesNotDropTheAgent() throws {
        let agent = try Self.decoder().decode(Agent.self, from: Self.agentJSON(extra: #","memoryScope":"someFutureScope""#))
        #expect(agent.name == "Scoped")
        #expect(agent.memoryScope == nil)
    }

    @Test func savingKeepsTheFieldAndUnknownKeysAndSharedClearsIt() throws {
        var agent = try Self.decoder().decode(
            Agent.self,
            from: Self.agentJSON(extra: #","memoryScope":"thisAgentOnly","upstreamOnly":{"kept":true}"#))
        let existing = try Self.encoder().encode(agent)
        // The file as an upstream-flavoured build wrote it: one extra key.
        var onDisk = try #require(JSONSerialization.jsonObject(with: existing) as? [String: Any])
        onDisk["upstreamOnly"] = ["kept": true]
        let existingFile = try JSONSerialization.data(withJSONObject: onDisk)

        let merged = try #require(
            JSONSerialization.jsonObject(
                with: AgentManager.preservingUnknownFields(encoded: existing, existing: existingFile)) as? [String: Any])
        #expect(merged["memoryScope"] as? String == "thisAgentOnly")
        #expect((merged["upstreamOnly"] as? [String: Any])?["kept"] as? Bool == true)

        // Choosing Shared removes the key; the merge must not bring it back.
        agent.memoryScope = nil
        let cleared = try #require(
            JSONSerialization.jsonObject(
                with: AgentManager.preservingUnknownFields(
                    encoded: try Self.encoder().encode(agent), existing: existingFile)) as? [String: Any])
        #expect(cleared["memoryScope"] == nil)
    }
}

// MARK: - Settings search and the page

@Suite("Agent memory scope: settings search")
struct AgentMemoryScopeSearchTests {
    @Test func theScopeIsIndexedAndLandsOnTheAbilitiesTab() throws {
        let entry = try #require(SettingsSearchIndex.entries.first { $0.id == "agents.memory.scope" })
        #expect(entry.tab == .agents)
        #expect(AgentAbilitiesSettingsLanding.matches(entry.id))
        #expect(!AgentAdvancedSettingsLanding.matches(entry.id))
        #expect(!AgentAbilitiesSettingsLanding.matches("agents.deleteData"))
    }

    @Test func thePageUsesAThemedPickerAndKeepsTheScopeOnSave() throws {
        let view = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Agent/AgentsView.swift")
        let source = try String(contentsOf: view, encoding: .utf8)
        #expect(source.contains("settingsLandingAnchor(\"agents.memory.scope\")"))
        #expect(source.contains("memoryScope: current.memoryScope"))
        let row = try #require(source.range(of: "private var memoryScopeRow"))
        let body = String(source[row.lowerBound...].prefix(2500))
        #expect(body.contains("ThemedSegmentedPicker("))
        #expect(!body.contains(".segmented"))
    }
}

// MARK: - Reads

@MainActor
@Suite("Agent memory scope: reads", .serialized, .timeLimit(.minutes(2)))
struct AgentMemoryScopeReadTests {
    private static let tokenA = "Peregrine"
    private static let tokenB = "Quillfeather"

    private func withMemory(
        _ body: @MainActor @Sendable (_ scoped: Agent, _ other: Agent) async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            MemoryConfigurationStore.invalidateCache()
            MemoryDatabase.shared.close()
            try MemoryDatabase.shared.openInMemory()
            var config = MemoryConfiguration.default
            config.enabled = true
            config.embeddingProvider = "none"
            MemoryConfigurationStore.save(config)
            defer {
                MemoryDatabase.shared.close()
                MemoryConfigurationStore.invalidateCache()
            }
            try MemoryDatabase.shared.saveIdentity(
                Identity(content: "Renée lives in São Paulo.", overrides: ["User's name is Renée"]))
            let scoped = Agent(name: "scoped-\(UUID().uuidString.prefix(6))", memoryScope: .thisAgentOnly)
            let other = Agent(name: "other-\(UUID().uuidString.prefix(6))")
            AgentManager.shared.add(scoped)
            AgentManager.shared.add(other)
            do { try await body(scoped, other) } catch {
                _ = await AgentManager.shared.delete(id: scoped.id)
                _ = await AgentManager.shared.delete(id: other.id)
                throw error
            }
            _ = await AgentManager.shared.delete(id: scoped.id)
            _ = await AgentManager.shared.delete(id: other.id)
        }
    }

    private func seed(_ agent: String, token: String) throws {
        try MemoryDatabase.shared.insertPinnedFact(
            PinnedFact(
                agentId: agent, content: "The user's sailboat is named \(token) Dusk.", salience: 0.9,
                lastUsed: "2026-03-04T10:00:00Z", createdAt: "2026-03-04T10:00:00Z"))
        _ = try MemoryDatabase.shared.insertEpisode(
            Episode(
                agentId: agent, conversationId: UUID().uuidString,
                summary: "Talked about the sailboat \(token) Dusk and a coastal passage.", topicsCSV: "sailboat",
                salience: 0.9, conversationAt: "2026-04-01T09:00:00Z"))
        try MemoryDatabase.shared.insertTranscriptTurn(
            agentId: agent, conversationId: UUID().uuidString, chunkIndex: 0, role: "user",
            content: "My sailboat \(token) Dusk needs new sails.", tokenCount: 12)
    }

    private func search(_ agent: UUID?, _ json: String) async throws -> String {
        try await ChatExecutionContext.$currentAgentId.withValue(agent) {
            try await SearchMemoryTool().execute(argumentsJSON: json)
        }
    }

    private static let scopes = ["pinned", "episodes", "transcript"]

    @Test func scopedAgentSearchSeesOnlyItsOwnRowsInEveryScope() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seed(other.id.uuidString, token: Self.tokenB)
            for scope in Self.scopes {
                let result = try await search(scoped.id, #"{"scope":"\#(scope)","query":"sailboat"}"#)
                #expect(result.contains(Self.tokenA), "\(scope): own row missing")
                #expect(!result.contains(Self.tokenB), "\(scope): another agent's row leaked")
            }
        }
    }

    @Test func aForeignAgentIdIsIgnoredWhenScoped() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seed(other.id.uuidString, token: Self.tokenB)
            for scope in Self.scopes {
                let result = try await search(
                    scoped.id, #"{"scope":"\#(scope)","query":"sailboat","agent_id":"\#(other.id.uuidString)"}"#)
                #expect(result.contains(Self.tokenA), "\(scope)")
                #expect(!result.contains(Self.tokenB), "\(scope): the model widened the scope")
            }
        }
    }

    @Test func sharedAgentSearchSeesEveryAgentAndStillHonoursAgentId() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seed(other.id.uuidString, token: Self.tokenB)
            // `other` has no scope set (nil = shared): today's behavior.
            for scope in Self.scopes {
                let all = try await search(other.id, #"{"scope":"\#(scope)","query":"sailboat"}"#)
                #expect(all.contains(Self.tokenA) && all.contains(Self.tokenB), "\(scope)")
                let narrowed = try await search(
                    other.id, #"{"scope":"\#(scope)","query":"sailboat","agent_id":"\#(scoped.id.uuidString)"}"#)
                #expect(narrowed.contains(Self.tokenA) && !narrowed.contains(Self.tokenB), "\(scope)")
            }
            // No agent in the context (an HTTP or MCP caller) is also unchanged.
            let anonymous = try await search(nil, #"{"scope":"pinned","query":"sailboat"}"#)
            #expect(anonymous.contains(Self.tokenA) && anonymous.contains(Self.tokenB))
        }
    }

    @Test func sharedAgentExplicitlySetBackToSharedSeesEveryone() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seed(other.id.uuidString, token: Self.tokenB)
            AgentManager.shared.setMemoryScope(.shared, for: scoped.id)
            #expect(AgentManager.shared.agent(for: scoped.id)?.memoryScope == nil)
            let result = try await search(scoped.id, #"{"scope":"pinned","query":"sailboat"}"#)
            #expect(result.contains(Self.tokenA) && result.contains(Self.tokenB))
            AgentManager.shared.setMemoryScope(.thisAgentOnly, for: scoped.id)
            let again = try await search(scoped.id, #"{"scope":"pinned","query":"sailboat"}"#)
            #expect(again.contains(Self.tokenA) && !again.contains(Self.tokenB))
            let onDisk = try AgentManager.loadPersisted(id: scoped.id)
            #expect(onDisk.memoryScope == .thisAgentOnly)
        }
    }

    @Test func theScopedSchemaHidesAgentIdAndTheRegistryServesIt() async throws {
        try await withMemory { scoped, other in
            func properties(_ tool: Tool) -> [String: JSONValue] {
                guard case .object(let schema)? = tool.function.parameters,
                    case .object(let props)? = schema["properties"]
                else { return [:] }
                return props
            }
            let full = SearchMemoryTool().asOpenAITool()
            #expect(properties(full)["agent_id"] != nil)
            let scopedSpec = SearchMemoryTool.scopedAgentSpec()
            #expect(properties(scopedSpec)["agent_id"] == nil)
            #expect(properties(scopedSpec).keys.contains("query"))
            #expect(!(scopedSpec.function.description ?? "").contains("other agents"))
            // What each agent is offered through the registry.
            let tool = SearchMemoryTool()
            #expect(properties(ToolRegistry.shared.sandboxAwareSpec(tool, agentId: scoped.id))["agent_id"] == nil)
            #expect(properties(ToolRegistry.shared.sandboxAwareSpec(tool, agentId: other.id))["agent_id"] != nil)
            #expect(properties(ToolRegistry.shared.sandboxAwareSpec(tool, agentId: nil))["agent_id"] != nil)
        }
    }

    @Test func rememberWritesTheCallingAgentsTag() async throws {
        try await withMemory { scoped, _ in
            var settings = try #require(AgentManager.shared.agent(for: scoped.id)).settings
            settings.searchMemoryEnabled = true
            var current = try #require(AgentManager.shared.agent(for: scoped.id))
            current.settings = settings
            AgentManager.shared.update(current)
            let result = try await ChatExecutionContext.$currentAgentId.withValue(scoped.id) {
                try await RememberTool().execute(
                    argumentsJSON: #"{"content":"The user's sailboat is named Peregrine Dusk."}"#)
            }
            #expect(!ToolEnvelope.isError(result))
            let mine = try MemoryDatabase.shared.loadPinnedFacts(agentId: scoped.id.uuidString, limit: 10)
            #expect(mine.count == 1)
            let found = try await search(scoped.id, #"{"scope":"pinned","query":"sailboat"}"#)
            #expect(found.contains("Peregrine"))
        }
    }

    // MARK: Automatic recall

    private func recall(_ agent: Agent, _ query: String, project: UUID? = nil) async -> String {
        await MemorySearchService.shared.recall(
            query: query, agentId: agent.id.uuidString, projectId: project, days: 3650, budgetTokens: 800) ?? ""
    }

    @Test func automaticRecallNeverCrossesAgentsAndAScopedAgentSkipsTheProjectLane() async throws {
        try await withMemory { scoped, other in
            let project = UUID()
            let ns = MemoryNamespace.project(project).key
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seed(other.id.uuidString, token: Self.tokenB)
            try MemoryDatabase.shared.insertPinnedFact(
                PinnedFact(
                    agentId: ns, content: "The project sailboat race calendar starts in May with a regatta.",
                    salience: 0.9, lastUsed: "2026-03-04T10:00:00Z", createdAt: "2026-03-04T10:00:00Z"))

            let scopedText = await recall(scoped, "What is the name of my sailboat?", project: project)
            #expect(scopedText.contains(Self.tokenA))
            #expect(!scopedText.contains(Self.tokenB))
            #expect(!scopedText.contains("race calendar") && !scopedText.contains("### Project memory"))

            // The shared agent keeps the additive project lane, exactly as before.
            let sharedText = await recall(other, "What is the name of my sailboat?", project: project)
            #expect(sharedText.contains(Self.tokenB))
            #expect(!sharedText.contains(Self.tokenA))
            #expect(sharedText.contains("race calendar"))
        }
    }

    @Test func identityStaysSharedForAScopedAgent() async throws {
        try await withMemory { scoped, _ in
            let text = await recall(scoped, "Hello, dearie!")
            #expect(text == "### About you\n- User's name is Renée")
        }
    }

    @Test func theBudgetPreviewOfAScopedAgentListsOnlyItsRows() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seed(other.id.uuidString, token: Self.tokenB)
            let scopedPreview = await MemoryContextAssembler.assembleContext(agentId: scoped.id.uuidString)
            let otherPreview = await MemoryContextAssembler.assembleContext(agentId: other.id.uuidString)
            let scopedText = String(describing: scopedPreview ?? "")
            #expect(scopedText.contains(Self.tokenA) && !scopedText.contains(Self.tokenB))
            // Shared keeps the old whole-database estimate.
            let otherText = String(describing: otherPreview ?? "")
            #expect(otherText.contains(Self.tokenA) && otherText.contains(Self.tokenB))
        }
    }

    // MARK: Rows that are not the agent's own (2026-12-17, Rosy build 94 item CN)

    /// A row tagged with no owner (empty id), the Default agent's id, a
    /// `project-<uuid>` namespace and a foreign agent, in every table the
    /// tool and recall read. NULL cannot be stored (`agent_id TEXT NOT NULL`).
    private func seedUnowned(_ other: Agent, token: String) throws {
        let unowned = ["", "   ", Agent.defaultId.uuidString, MemoryNamespace.project(UUID()).key, other.id.uuidString]
        for id in unowned { try seed(id, token: token) }
    }

    @Test func rowsWithNoOwnerDefaultOrProjectIdsNeverReachAScopedSearch() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seedUnowned(other, token: Self.tokenB)
            for scope in Self.scopes {
                let result = try await search(scoped.id, #"{"scope":"\#(scope)","query":"sailboat"}"#)
                #expect(result.contains(Self.tokenA), "\(scope): own row missing")
                #expect(!result.contains(Self.tokenB), "\(scope): an unowned row leaked")
            }
        }
    }

    @Test func sharedSearchStillSeesUnownedRows() async throws {
        try await withMemory { _, other in
            try seedUnowned(other, token: Self.tokenB)
            for scope in Self.scopes {
                let result = try await search(other.id, #"{"scope":"\#(scope)","query":"sailboat"}"#)
                #expect(result.contains(Self.tokenB), "\(scope)")
            }
        }
    }

    @Test func recallAndPreviewOfAScopedAgentSkipUnownedRows() async throws {
        try await withMemory { scoped, other in
            try seed(scoped.id.uuidString, token: Self.tokenA)
            try seedUnowned(other, token: Self.tokenB)
            let text = await recall(scoped, "What is the name of my sailboat?")
            #expect(text.contains(Self.tokenA) && !text.contains(Self.tokenB))
            let preview = String(
                describing: await MemoryContextAssembler.assembleContext(agentId: scoped.id.uuidString) ?? "")
            #expect(preview.contains(Self.tokenA) && !preview.contains(Self.tokenB))
        }
    }

    @Test func ownershipComparisonIgnoresUUIDCaseButNothingElse() {
        let id = UUID().uuidString
        #expect(MemoryScopeResolver.owns(rowAgentId: id.lowercased(), restrictedTo: id))
        #expect(MemoryScopeResolver.owns(rowAgentId: id, restrictedTo: id))
        #expect(!MemoryScopeResolver.owns(rowAgentId: nil, restrictedTo: id))
        #expect(!MemoryScopeResolver.owns(rowAgentId: "", restrictedTo: id))
        #expect(!MemoryScopeResolver.owns(rowAgentId: Agent.defaultId.uuidString, restrictedTo: id))
        #expect(!MemoryScopeResolver.owns(rowAgentId: "project-\(id)", restrictedTo: id))
        // Shared agents (no restriction) keep everything.
        #expect(MemoryScopeResolver.owns(rowAgentId: nil, restrictedTo: nil))
    }
}
