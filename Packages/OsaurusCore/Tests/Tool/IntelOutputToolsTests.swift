//
//  IntelOutputToolsTests.swift
//  osaurusTests
//
//  W-tools-misc (2026-10-11): upstream's `share_artifact`, `render_chart` and
//  `search_memory` are registered on Intel, with upstream's per-agent opt-ins
//  for the last two.
//

import Foundation
import Testing

@testable import OsaurusCore

struct IntelOutputToolsTests {
    @MainActor @Test func outputToolsAreRegisteredBuiltIns() {
        let names = Set(ToolRegistry.shared.openAISpecs().map(\.function.name))
        for name in ["share_artifact", "render_chart", "search_memory"] {
            #expect(names.contains(name), "\(name) is registered")
        }
    }

    @Test func chartAndRecallSwitchesDefaultOffAndRoundTrip() throws {
        let fresh = AgentSettings.defaultDisabled
        #expect(!fresh.renderChartEnabled)
        #expect(!fresh.searchMemoryEnabled)

        var settings = fresh
        settings.renderChartEnabled = true
        settings.searchMemoryEnabled = true
        let back = try JSONDecoder().decode(AgentSettings.self, from: JSONEncoder().encode(settings))
        #expect(back.renderChartEnabled)
        #expect(back.searchMemoryEnabled)

        // Settings saved before these switches existed decode as off.
        let legacy = try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"dbEnabled":false}"#.utf8))
        #expect(!legacy.renderChartEnabled)
        #expect(!legacy.searchMemoryEnabled)
    }

    @Test func nonShareResultsPassThrough() async {
        let result = ToolEnvelope.success(tool: "file_read", text: "x")
        #expect(await ChatEngine.processedShareArtifactResult(name: "file_read", result: result) == result)
    }

    /// Found on Rosy (build 98): the Intel registry always resolves the
    /// execution mode to `.none`, so a chat with a working folder refused
    /// every `share_artifact` path. The folder the file tools use counts.
    @Test func sharesAFileFromTheChatFolder() async throws {
        try await withChatFolder { folder in
            let file = folder.appendingPathComponent("form.pdf")
            try Data("pdf".utf8).write(to: file)
            for path in ["form.pdf", file.path] {
                let result = try await share(path, folder: folder)
                #expect(!ToolEnvelope.isError(result), "\(path): \(result)")
                let artifact = try #require(SharedArtifact.fromEnrichedToolResult(result))
                #expect(artifact.filename == "form.pdf")
                #expect(FileManager.default.contents(atPath: artifact.hostPath) == Data("pdf".utf8))
            }
        }
    }

    @Test func stillRefusesFilesOutsideTheChatFolder() async throws {
        try await withChatFolder { folder in
            let outside = folder.deletingLastPathComponent().appendingPathComponent("secret.txt")
            try Data("s".utf8).write(to: outside)
            let link = folder.appendingPathComponent("link.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
            for path in [outside.path, "../secret.txt", "link.txt"] {
                #expect(ToolEnvelope.isError(try await share(path, folder: folder)), "\(path)")
            }
            // No folder: nothing on disk can be shared by path.
            let inside = folder.appendingPathComponent("a.txt")
            try Data("a".utf8).write(to: inside)
            #expect(ToolEnvelope.isError(try await share(inside.path, folder: nil)))
        }
    }

    private func share(_ path: String, folder: URL?) async throws -> String {
        let arguments = String(decoding: try JSONEncoder().encode(["path": path]), as: UTF8.self)
        let raw = try await ShareArtifactTool().execute(argumentsJSON: arguments)
        return await ChatExecutionContext.$currentSessionId.withValue(UUID().uuidString) {
            await ChatExecutionContext.$currentExecutionMode.withValue(ExecutionMode.none) {
                await ChatExecutionContext.$currentFolderRoot.withValue(folder) {
                    await ChatEngine.processedShareArtifactResult(name: "share_artifact", result: raw)
                }
            }
        }
    }

    private func withChatFolder(_ body: @Sendable (URL) async throws -> Void) async throws {
        try await StoragePathsTestLock.shared.run {
            let previous = OsaurusPaths.overrideRoot
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("intel-share-\(UUID().uuidString)", isDirectory: true)
            let folder = root.appendingPathComponent("folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            OsaurusPaths.overrideRoot = root.appendingPathComponent("data", isDirectory: true)
            defer {
                OsaurusPaths.overrideRoot = previous
                try? FileManager.default.removeItem(at: root)
            }
            try await body(folder)
        }
    }
}
