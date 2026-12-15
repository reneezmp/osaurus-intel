//
//  SpawnedAgentDatabaseTests.swift
//  osaurusTests
//
//  Agent DB in spawned and delegated runs (upstream #3660, Intel subset): a
//  delegated child of a Database agent resolves every `db_*` tool (Intel
//  children run as `.delegation` chat sessions, not in-process tool loops),
//  Stop interrupts a runaway `db_query` and leaves the database usable, and
//  a saved view is queryable through the tools. Upstream's in-process child
//  schema and child-prompt tests need `TextSubagentKind` helpers Intel lacks.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct SpawnedAgentDatabaseTests {

    private func withAgent(
        dbEnabled: Bool = true,
        body: @MainActor @Sendable (UUID) async throws -> Void
    ) async throws {
        try await SandboxTestLock.runWithStoragePaths {
            var agent = AgentManager.newCustomAgentRecord(
                name: "SpawnedDBAgent-\(UUID().uuidString.prefix(6))"
            )
            agent.settings.dbEnabled = dbEnabled
            AgentManager.shared.add(agent)
            defer { AgentDatabaseStore.shared.close(agent.id) }
            do { try await body(agent.id) } catch {
                _ = await AgentManager.shared.delete(id: agent.id)
                throw error
            }
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    @Test("delegated chat session of a Database agent resolves every db_* tool")
    @MainActor
    func delegatedSessionResolvesDatabaseTools() async throws {
        try await withAgent { agentId in
            let composed = await ChatExecutionContext.$currentSessionSource.withValue(.delegation) {
                await SystemPromptComposer.composeChatContext(agentId: agentId, query: "task")
            }
            let names = Set(composed.tools.map(\.function.name))
            #expect(names.isSuperset(of: ToolRegistry.databaseToolNames))
        }
    }

    @Test("delegated chat session of an agent with Database off carries no db_* tools")
    @MainActor
    func delegatedSessionWithDatabaseOffHasNoDatabaseTools() async throws {
        try await withAgent(dbEnabled: false) { agentId in
            let composed = await ChatExecutionContext.$currentSessionSource.withValue(.delegation) {
                await SystemPromptComposer.composeChatContext(agentId: agentId, query: "task")
            }
            let names = Set(composed.tools.map(\.function.name))
            #expect(names.isDisjoint(with: ToolRegistry.databaseToolNames))
        }
    }

    @Test("Stop during a runaway db_query interrupts it and leaves the database usable")
    @MainActor
    func cancelledQueryStopsAndDatabaseStaysUsable() async throws {
        try await withAgent { agentId in
            _ = try AgentDatabaseStore.shared.database(for: agentId)
            let args = #"{"sql":"WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c"}"#
            let task = Task { () -> String in
                await ChatExecutionContext.$currentAgentId.withValue(agentId) {
                    (try? await DBQueryTool().execute(argumentsJSON: args)) ?? "threw"
                }
            }
            try await Task.sleep(for: .milliseconds(300))
            // The CTE never finishes on its own, so any bound proves the
            // interrupt; this one leaves room for a loaded test host.
            let start = Date()
            task.cancel()
            let result = await task.value
            #expect(Date().timeIntervalSince(start) < 10)
            #expect(ToolEnvelope.isError(result) || result == "threw")

            let after = try LocalAgentBridge.shared.query(agentId: agentId, sql: "SELECT 1", params: [])
            #expect(after.rows == [[.integer(1)]])
        }
    }

    @Test("a view saved through db_define_view is queryable by name through db_query")
    @MainActor
    func savedViewIsQueryableThroughTools() async throws {
        try await withAgent { agentId in
            let results = try await ChatExecutionContext.$currentAgentId.withValue(agentId) {
                () async throws -> [String] in
                let created = try await DBExecuteTool().execute(
                    argumentsJSON: #"{"sql":"CREATE TABLE orders (cust TEXT, total INTEGER); INSERT INTO orders VALUES ('Ada',150),('Zara',200);"}"#
                )
                let defined = try await DBDefineViewTool().execute(
                    argumentsJSON: #"{"name":"spend","sql":"SELECT cust, SUM(total) AS total FROM orders GROUP BY cust","render_hint":"table","refresh":"always"}"#
                )
                let queried = try await DBQueryTool().execute(
                    argumentsJSON: #"{"sql":"SELECT cust FROM spend ORDER BY total DESC LIMIT 1"}"#
                )
                return [created, defined, queried]
            }
            for result in results { #expect(!ToolEnvelope.isError(result), "\(result)") }
            #expect(results.last?.contains("Zara") == true)
        }
    }
}
