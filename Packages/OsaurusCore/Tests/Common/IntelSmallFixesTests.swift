//
//  IntelSmallFixesTests.swift
//  osaurus
//
//  Small fixes before test build 100: name colours that survive a restart,
//  secret cards that survive their view, text that survives a refused send,
//  and plugin changes made from Terminal.
//

import Foundation
import OsaurusRepository
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct IntelSmallFixesTests {
    private var package: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: package.appendingPathComponent(path), encoding: .utf8)
    }

    /// `hashValue` is seeded per launch, so a colour made from it changes
    /// every time the app starts.
    @Test func noViewDerivesAColourFromHashValue() throws {
        let views = package.appendingPathComponent("Views")
        let files = try #require(FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            if try String(contentsOf: file, encoding: .utf8).contains("hashValue %") {
                offenders.append(file.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty, "use StableHue.hue(for:)")
    }

    @Test func theQueueHoldsASecretUntilItIsAnswered() {
        let queue = PromptQueue()
        var answers: [String?] = []
        let secret = SecretPromptState(
            key: "K", description: "", instructions: "", agentId: UUID().uuidString,
            completion: { answers.append($0) })
        queue.enqueue(.secret(secret))
        #expect(queue.holds(secret))
        #expect(answers.isEmpty)
        // Stop, or a chat that is thrown away, drains the queue.
        queue.drainAll()
        #expect(!queue.holds(secret))
        #expect(answers.count == 1 && answers.first == .some(nil))
    }

    @Test func theChatTellsTheSecretCardWhetherItIsStillQueued() throws {
        #expect(try source("Views/Chat/ChatView.swift").contains("session?.promptQueue.holds(s)"))
        #expect(try source("Views/Chat/SecretPromptOverlay.swift").contains("if !isStillQueued() { state.cancel() }"))
    }

    @Test func aMessageRefusedForItsLockedModelGoesBackToTheComposer() async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Agent(
                name: "Locked \(UUID().uuidString)", autonomousExec: AutonomousExecConfig(enabled: false))
            AgentManager.shared.add(agent)
            AgentManager.shared.updateDefaultModel(for: agent.id, model: "mlx-test/gone")
            AgentManager.shared.updateModelLocked(for: agent.id, locked: true)
            let session = ChatSession()
            session.agentId = agent.id
            for _ in 0 ..< 3 { await Task.yield() }
            session.pickerItems = [ModelPickerItem(id: "mlx-test/other", displayName: "Other", source: .local)]
            ModelPickerItemCache.shared.publish(session.pickerItems)
            defer { ModelPickerItemCache.shared.invalidateCache() }
            #expect(session.lockedModelUnavailable == "mlx-test/gone")

            session.input = ""
            session.sendFromComposer("please keep me")
            for _ in 0 ..< 50 where session.input.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
            #expect(session.input == "please keep me")
            #expect(session.turns.isEmpty)
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    /// The command-line tool posts these exact names.
    @Test func theAppListensForTheNamesTheCommandLineToolPosts() throws {
        let cli = package.deletingLastPathComponent()
            .appendingPathComponent("OsaurusCLI/Sources/OsaurusCLICore/Commands")
        let files = try #require(FileManager.default.enumerator(at: cli, includingPropertiesForKeys: nil))
        var text = ""
        for case let file as URL in files where file.pathExtension == "swift" {
            text += try String(contentsOf: file, encoding: .utf8)
        }
        for command in IntelControlCommands.Command.allCases {
            #expect(text.contains("\"\(command.rawValue)\""), "\(command)")
        }
        #expect(try source("AppDelegate.swift").contains("IntelControlCommands.shared.install()"))
    }

    /// Any program can post these, so none may start, stop or expose the server.
    @Test func noCommandTouchesTheServer() {
        let names = IntelControlCommands.Command.allCases.map(\.rawValue)
        #expect(!names.contains { $0.hasSuffix(".serve") || $0.hasSuffix(".stop") })
    }

    @Test func settingsSearchFindsSkillSuggestions() throws {
        let entry = SettingsSearchIndex.entries.first { $0.id == "skills.suggest" }
        #expect(entry?.tab == .skills)
        #expect(try source("Views/Skill/SkillsView.swift").contains("settingsLandingAnchor(\"skills.suggest\")"))
    }

    @Test func onlyPluginsGoneFromDiskLoseTheirToolSettings() async throws {
        try await ChatHistoryTestStorage.run {
            let gone = "test.gone-\(UUID().uuidString.lowercased())"
            let kept = "test.kept-\(UUID().uuidString.lowercased())"
            let goneTool = "gone_tool_\(UUID().uuidString.prefix(6).lowercased())"
            let keptTool = "kept_tool_\(UUID().uuidString.prefix(6).lowercased())"
            // The plugin folder has its own root, apart from `OsaurusPaths`.
            let tools = FileManager.default.temporaryDirectory
                .appendingPathComponent("osaurus-smallfixes-\(UUID().uuidString)")
            let previousTools = ToolsPaths.overrideRoot
            ToolsPaths.overrideRoot = tools
            defer {
                ToolsPaths.overrideRoot = previousTools
                try? FileManager.default.removeItem(at: tools)
            }
            let folder = PluginInstallManager.toolsPluginDirectory(pluginId: kept)
            try #require(folder.path.hasPrefix(tools.path))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var agent = Agent(name: "Policies \(UUID().uuidString)")
            agent.settings.toolPolicies = [goneTool: .deny, keptTool: .deny]
            AgentManager.shared.add(agent)

            PluginRepositoryService.shared.forgetSettingsOfPluginsGoneFromDisk([
                gone: [goneTool], kept: [keptTool],
            ])

            let after = AgentManager.shared.agent(for: agent.id)?.settings.toolPolicies
            #expect(after?[goneTool] == nil)
            #expect(after?[keptTool] == .deny)
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }
}
