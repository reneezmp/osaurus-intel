//
//  IntelBuiltInToolSwitchTests.swift
//  osaurusTests
//
//  Rosy build 95: a plugin exported its own `search_memory`, its tools were
//  switched off and the plugin uninstalled, and chats never got the built-in
//  `search_memory` again. As upstream, the saved per-tool switch never turns
//  off a built-in; uninstalling a plugin forgets its tools' saved settings and
//  brings a replaced built-in back. Temp storage roots only.
//

import Foundation
import Testing

@testable import OsaurusCore

private struct SwitchFixtureTool: OsaurusTool {
    let name: String
    let description = "Fixture standing in for a plugin or MCP tool"
    let parameters: JSONValue? = .object(["type": .string("object"), "properties": .object([:])])
    func execute(argumentsJSON: String) async throws -> String { "{}" }
}

@Suite("Intel built-in tool switch", .serialized)
@MainActor
struct IntelBuiltInToolSwitchTests {
    private static let builtIn = "search_memory"
    private static let disabledMessage = "disabled in the Tools settings"

    private func withRoot(_ body: @escaping @Sendable @MainActor () async throws -> Void) async throws {
        try await StoragePathsTestLock.shared.run {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "osaurus-builtinoff-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let previousRoot = OsaurusPaths.overrideRoot
            OsaurusPaths.overrideRoot = root
            defer {
                OsaurusPaths.overrideRoot = previousRoot
                try? FileManager.default.removeItem(at: root)
            }
            try await body()
        }
    }

    private static var policiesFile: URL {
        OsaurusPaths.config().appendingPathComponent("tool-policies.json")
    }

    private static func offered(_ registry: ToolRegistry) -> Set<String> {
        Set(registry.openAISpecs().map(\.function.name))
    }

    private static func suffix() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    private static func loadedPlugin(id: String, toolIds: [String]) throws -> PluginManager.LoadedPlugin {
        let tools = toolIds.map { #"{"id":"\#($0)","description":"Plugin tool"}"# }.joined(separator: ",")
        let manifest = try JSONDecoder().decode(
            PluginManifest.self,
            from: Data(#"{"plugin_id":"\#(id)","capabilities":{"tools":[\#(tools)]}}"#.utf8))
        let api = osr_plugin_api(
            free_string: { ptr in free(UnsafeMutableRawPointer(mutating: ptr)) },
            init: { nil },
            destroy: { _ in },
            get_manifest: { _ in nil },
            invoke: { _, _, _, _ in nil },
            version: 2,
            handle_route: nil,
            on_config_changed: nil,
            on_task_event: nil
        )
        let plugin = ExternalPlugin(
            handle: try #require(dlopen(nil, RTLD_NOW)),
            api: api,
            ctx: UnsafeMutableRawPointer(bitPattern: 0x1)!,
            manifest: manifest,
            path: OsaurusPaths.root().appendingPathComponent("\(id)/plugin.dylib").path,
            abiVersion: 2
        )
        return PluginManager.LoadedPlugin(
            plugin: plugin,
            handle: try #require(dlopen(nil, RTLD_NOW)),
            tools: (manifest.capabilities.tools ?? []).map { ExternalTool(plugin: plugin, spec: $0) },
            skills: [],
            routes: [],
            webConfig: nil,
            readmePath: nil,
            changelogPath: nil
        )
    }

    @Test("A saved 'off' from an existing file never switches a built-in off, and the file is left alone")
    func staleFileKeepsBuiltInOn() async throws {
        try await withRoot {
            try FileManager.default.createDirectory(
                at: OsaurusPaths.config(), withIntermediateDirectories: true)
            let saved = Data(#"{"disabled":["gone_plugin_tool","search_memory"],"policies":{}}"#.utf8)
            try saved.write(to: Self.policiesFile)
            let registry = ToolRegistry()
            #expect(Self.offered(registry).contains(Self.builtIn))
            #expect(registry.openAISpecs(named: [Self.builtIn]).count == 1)
            #expect(registry.isGlobalEnabled(Self.builtIn))
            #expect(registry.entry(named: Self.builtIn)?.enabled == true)
            #expect(registry.listTools().first { $0.name == Self.builtIn }?.enabled == true)
            #expect(registry.availability(forTool: Self.builtIn).reasonCodes == [.alreadyLoaded])
            #expect(registry.explicitToolSettings().enabled[Self.builtIn] == nil)
            #expect(registry.explicitToolSettings().enabled["gone_plugin_tool"] == false)
            let result = try await registry.execute(name: Self.builtIn, argumentsJSON: "{}")
            #expect(!result.contains(Self.disabledMessage))
            #expect(try Data(contentsOf: Self.policiesFile) == saved)
        }
    }

    @Test("Uninstalling a plugin forgets its tools' settings and brings the built-in back")
    func uninstallForgetsAndRestores() async throws {
        try await withRoot {
            let registry = ToolRegistry.shared
            let own = "rag_tool_\(Self.suffix())"
            let pluginId = "test.rag.\(Self.suffix())"
            let loaded = try Self.loadedPlugin(id: pluginId, toolIds: [Self.builtIn, own])
            PluginManager.shared.injectLoadedPluginForTesting(loaded)
            for tool in loaded.tools { registry.registerPluginTool(tool, group: pluginId) }
            var settings = AgentSettings.defaultDisabled
            settings.toolPolicies = [own: .auto, "unrelated_tool": .auto]
            let agent = Agent(name: "Uninstall \(Self.suffix())", settings: settings)
            AgentManager.shared.add(agent)

            registry.setEnabled(false, for: Self.builtIn)
            registry.setEnabled(false, for: own)
            registry.setPolicy(.auto, for: own)
            registry.setPolicy(.auto, for: Self.builtIn)
            #expect(!Self.offered(registry).contains(Self.builtIn))

            try await PluginRepositoryService.shared.uninstall(pluginId: pluginId)

            // Without a restart.
            #expect(!registry.isPluginTool(Self.builtIn))
            #expect(registry.listTools().contains { $0.name == Self.builtIn && $0.enabled })
            #expect(Self.offered(registry).contains(Self.builtIn))
            #expect(!registry.isRegistered(own))
            #expect(registry.configuredPolicy(for: Self.builtIn) == nil)

            // After a restart, from the persisted file.
            let restarted = ToolRegistry()
            #expect(Self.offered(restarted).contains(Self.builtIn))
            #expect(restarted.isGlobalEnabled(own))
            #expect(restarted.configuredPolicy(for: own) == nil)
            #expect(restarted.configuredPolicy(for: Self.builtIn) == nil)
            let text = String(decoding: try Data(contentsOf: Self.policiesFile), as: UTF8.self)
            #expect(!text.contains(own))
            #expect(!text.contains(Self.builtIn))
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.toolPolicies == ["unrelated_tool": .auto])
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    @Test("A plugin or MCP tool over a built-in name still obeys its switch")
    func overrideObeysSwitch() async throws {
        for isMCP in [false, true] {
            try await withRoot {
                let registry = ToolRegistry()
                let tool = SwitchFixtureTool(name: Self.builtIn)
                if isMCP { registry.registerMCPTool(tool) } else { registry.registerPluginTool(tool, group: "Fixture") }
                registry.setEnabled(false, for: Self.builtIn)
                #expect(!registry.isGlobalEnabled(Self.builtIn))
                #expect(!Self.offered(registry).contains(Self.builtIn))
                #expect(registry.openAISpecs(named: [Self.builtIn]).isEmpty)
                #expect(registry.entry(named: Self.builtIn)?.enabled == false)
                #expect(registry.availability(forTool: Self.builtIn).reasonCodes.contains(.disabled))
                let result = try await registry.execute(name: Self.builtIn, argumentsJSON: "{}")
                #expect(result.contains(Self.disabledMessage))

                // The choice survives a restart while the tool is still there.
                let restarted = ToolRegistry()
                restarted.registerPluginTool(tool, group: "Fixture")
                #expect(!Self.offered(restarted).contains(Self.builtIn))
            }
        }
    }

    @Test("Unloading (not uninstalling) keeps the user's choices; the built-in returns and stays")
    func unloadKeepsChoices() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            let own = "plugin_tool_\(Self.suffix())"
            registry.registerPluginTool(SwitchFixtureTool(name: own), group: "Fixture")
            registry.registerPluginTool(SwitchFixtureTool(name: Self.builtIn), group: "Fixture")
            registry.setEnabled(false, for: own)
            registry.setPolicy(.deny, for: own)

            registry.unregister(names: [own, Self.builtIn])
            registry.unregister(names: [Self.builtIn])  // MCP disconnects can repeat this
            #expect(Self.offered(registry).contains(Self.builtIn))
            #expect(!registry.isRegistered(own))

            let restarted = ToolRegistry()
            restarted.registerPluginTool(SwitchFixtureTool(name: own), group: "Fixture")
            #expect(!restarted.isGlobalEnabled(own))
            #expect(restarted.configuredPolicy(for: own) == .deny)
        }
    }

    @Test("Uninstall keeps a Deny or Ask on a built-in's name, but never an Allowed")
    func uninstallKeepsRestrictionsOnBuiltIns() async throws {
        try await withRoot {
            let own = "plugin_tool_\(Self.suffix())"
            for policy in [ToolPermissionPolicy.deny, .ask, .auto] {
                let registry = ToolRegistry()
                registry.setPolicy(policy, for: Self.builtIn)
                registry.setPolicy(policy, for: own)
                registry.forgetSettings(forUninstalledTools: [Self.builtIn, own], stillProvided: [])
                #expect(registry.configuredPolicy(for: Self.builtIn) == (policy == .auto ? nil : policy))
                #expect(registry.configuredPolicy(for: own) == nil)
            }
        }
    }

    @Test("Deny still blocks a built-in")
    func denyStillBlocksBuiltIn() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            registry.setPolicy(.deny, for: Self.builtIn)
            #expect(registry.effectivePolicy(for: Self.builtIn, argumentsJSON: "{}") == .deny)
            #expect(registry.availability(forTool: Self.builtIn).reasonCodes.contains(.permissionBlocked))
            await #expect(throws: (any Error).self) {
                try await ChatExecutionContext.$denyUnapprovedToolPrompts.withValue(true) {
                    try await registry.execute(name: Self.builtIn, argumentsJSON: "{}")
                }
            }
        }
    }

    @Test("Memory Recall still decides search_memory after a plugin's 'off' is left behind")
    func memoryRecallStillGates() async throws {
        try await ChatHistoryTestStorage.run {
            let registry = ToolRegistry.shared
            registry.registerPluginTool(SwitchFixtureTool(name: Self.builtIn), group: "Fixture")
            registry.setEnabled(false, for: Self.builtIn)
            registry.unregister(names: [Self.builtIn])
            defer { registry.setEnabled(true, for: Self.builtIn) }
            for recall in [true, false] {
                var settings = AgentSettings.defaultDisabled
                settings.searchMemoryEnabled = recall
                let agent = Agent(name: "Recall \(Self.suffix())", manualToolNames: [], settings: settings)
                AgentManager.shared.add(agent)
                let context = await SystemPromptComposer.composeChatContext(agentId: agent.id, query: "hi")
                #expect(context.tools.contains { $0.function.name == Self.builtIn } == recall)
                _ = await AgentManager.shared.delete(id: agent.id)
            }
        }
    }
}
