//
//  FolderToolsOfferedScopeTests.swift
//
//  `FolderTools` reads the tools a request offered from the execution
//  context (`ChatExecutionContext.offeredToolNames`, Intel's slice of
//  upstream's `toolExecutionScope`) instead of hopping to the main actor to
//  ask `ToolRegistry`. Pins: scope resolution off the main actor, the
//  registry fallback when no scope is bound, and that read-only folder and
//  no-folder errors are unchanged by a bound scope.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct FolderToolsOfferedScopeTests {

    private static func makeBigFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-offered-scope-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let line = String(repeating: "x", count: 59) + "\n"
        try String(repeating: line, count: 3000)
            .write(to: dir.appendingPathComponent("big.txt"), atomically: true, encoding: .utf8)
        return dir
    }

    /// Reads chunk 2 of the over-ceiling file and returns `paging_warning`.
    private static func pagingWarning(root: URL) async throws -> String? {
        let result = try await FileReadTool(rootPath: root).execute(
            argumentsJSON: #"{"path":"big.txt","start_line":2}"#)
        let data = try #require(result.data(using: .utf8))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let payload = (json["result"] as? [String: Any]) ?? json
        return payload["paging_warning"] as? String
    }

    @Test("The offered scope picks the suggested alternatives, resolved off the main actor")
    func scopeResolvedOffMain() async throws {
        let root = try Self.makeBigFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let warning = try await Task.detached {
            try await ChatExecutionContext.$offeredToolNames.withValue(["file_search"]) {
                #expect(pthread_main_np() == 0)
                return try await Self.pagingWarning(root: root)
            }
        }.value
        let text = try #require(warning)
        #expect(text.contains("`file_search`"))
        #expect(!text.contains("`file_edit`"))
        #expect(!text.contains("`shell_run`"))
        #expect(!text.contains("redact_file"))
    }

    @Test("An empty offered scope names no alternatives but still warns")
    func emptyScope() async throws {
        let root = try Self.makeBigFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let warning = try await ChatExecutionContext.$offeredToolNames.withValue([]) {
            try await Self.pagingWarning(root: root)
        }
        let text = try #require(warning)
        #expect(text.contains("Do NOT keep reading sequentially."))
        #expect(!text.contains("Act with tools"))
    }

    @Test("A bound scope never reads the registry; none bound falls back to it")
    func registryFallback() async throws {
        let root = try Self.makeBigFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let scoped = try await ChatExecutionContext.$offeredToolNames.withValue(["shell_run", "file_edit"]) {
            try await Self.pagingWarning(root: root)
        }
        let scopedText = try #require(scoped)
        #expect(scopedText.contains("`shell_run`") && scopedText.contains("`file_edit`"))
        #expect(!scopedText.contains("`file_search`"))

        // No scope: the registry's registered folder tools decide, as before.
        await FolderToolManager.shared.ensureFolderToolsRegistered()
        let unscoped = try await Self.pagingWarning(root: root)
        let unscopedText = try #require(unscoped)
        #expect(unscopedText.contains("`file_search`"))
    }

    @Test("The engine helpers derive the scope from the active schema")
    func engineHelpers() {
        #expect(ChatExecutionContext.offeredNames(nil) == nil)
        #expect(ChatExecutionContext.offersFileRead(nil) == false)
        let tools = [
            Tool(
                type: "function",
                function: ToolFunction(name: "file_read")),
            Tool(
                type: "function",
                function: ToolFunction(name: "file_search")),
        ]
        #expect(ChatExecutionContext.offeredNames(tools) == ["file_read", "file_search"])
        #expect(ChatExecutionContext.offersFileRead(tools))
        #expect(ChatExecutionContext.offersFileRead([tools[1]]) == false)
        #expect(ChatExecutionContext.offeredNames([]) == [])
    }

    @Test("A read-only folder still refuses writes with a scope bound")
    func readOnlyStillRefuses() async throws {
        try await ChatHistoryTestStorage.run {
            FolderToolManager.shared.ensureFolderToolsRegistered()
            var settings = AgentSettings.defaultDisabled
            settings.workingFolderReadOnly = true
            let agent = Agent(
                name: "scope-ro-\(UUID().uuidString.prefix(8))",
                agentAddress: "test-scope-ro-\(UUID().uuidString)",
                settings: settings)
            await MainActor.run { AgentManager.shared.add(agent) }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("osaurus-scope-ro-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let result = try await ChatExecutionContext.$currentAgentId.withValue(agent.id) {
                try await ChatExecutionContext.$currentFolderRoot.withValue(folder) {
                    try await ChatExecutionContext.$currentSessionId.withValue("scope-ro-\(UUID().uuidString)") {
                        try await ChatExecutionContext.$offeredToolNames.withValue(["file_write", "file_read"]) {
                            try await ToolRegistry.shared.execute(
                                name: "file_write", argumentsJSON: #"{"path":"new.txt","content":"x"}"#)
                        }
                    }
                }
            }
            #expect(result.contains("working folder is read only") && ToolEnvelope.isError(result))
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("new.txt").path))
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    @Test("No folder gives the same error with a scope bound as without")
    func noFolderSameError() async throws {
        await FolderToolManager.shared.ensureFolderToolsRegistered()
        let plain = try await ToolRegistry.shared.execute(
            name: "file_read", argumentsJSON: #"{"path":"a.txt"}"#)
        let scoped = try await ChatExecutionContext.$offeredToolNames.withValue(["file_read"]) {
            try await ToolRegistry.shared.execute(name: "file_read", argumentsJSON: #"{"path":"a.txt"}"#)
        }
        #expect(ToolEnvelope.isError(plain))
        #expect(plain == scoped)
    }
}
