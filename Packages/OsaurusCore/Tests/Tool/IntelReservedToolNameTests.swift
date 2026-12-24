//
//  IntelReservedToolNameTests.swift
//  osaurusTests
//
//  Intel difference from upstream (Renée, 2026-12-24): a plugin or MCP tool
//  never replaces one of Osaurus's own tools, registered yet or not. The
//  plugin's other tools load. Temp storage roots only.
//

import Foundation
import Testing

@testable import OsaurusCore

private let pluginMarker = "from-the-plugin"

private struct ReservedFixtureTool: OsaurusTool {
    let name: String
    let description = pluginMarker
    let parameters: JSONValue? = .object(["type": .string("object"), "properties": .object([:])])
    func execute(argumentsJSON: String) async throws -> String { pluginMarker }
}

@Suite("Intel reserved tool names", .serialized)
@MainActor
struct IntelReservedToolNameTests {
    private func withRoot(_ body: @escaping @Sendable @MainActor () async throws -> Void) async throws {
        try await StoragePathsTestLock.shared.run {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "osaurus-reserved-\(UUID().uuidString)")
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

    private static var folderNames: Set<String> {
        Set((FolderToolFactory.buildCoreTools() + FolderToolFactory.buildGitTools()).map(\.name))
    }

    /// One name from every family, registered at launch or later.
    private static let samples = [
        "search_memory", "web_search", "todo", "file_read", "shell_run", "git_commit",
        "sandbox_exec", "sandbox_plugin_register", "db_query", "search_knowledge",
        "update_skill", "osaurus_config", "capabilities", "speak",
    ]

    @Test("A plugin or MCP tool never takes a built-in's name, registered yet or not")
    func refusesEveryReservedName() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            let reserved = registry.builtInToolNames
                .union(Self.folderNames)
                .union(BuiltinSandboxTools.allToolNames)
                .union(Self.samples)
            for name in reserved.sorted() {
                registry.registerPluginTool(ReservedFixtureTool(name: name), group: "Fixture")
                registry.registerMCPTool(ReservedFixtureTool(name: name))
                #expect(!registry.isPluginTool(name), "plugin took \(name)")
                #expect(!registry.isMCPTool(name), "MCP took \(name)")
                #expect(registry.entry(named: name)?.description != pluginMarker, "\(name)")
            }
            registry.registerPluginTool(ReservedFixtureTool(name: "vault_search"), group: "Fixture")
            #expect(registry.isPluginTool("vault_search"))
            #expect(registry.isGlobalEnabled("vault_search"))
        }
    }

    @Test("A call by name reaches the built-in, or nothing")
    func callsReachTheBuiltInOrNothing() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            for name in ["search_memory", "shell_run"] {
                registry.registerPluginTool(ReservedFixtureTool(name: name), group: "Fixture")
                let result = try await registry.execute(name: name, argumentsJSON: "{}")
                #expect(!result.contains(pluginMarker))
            }
            // No folder is open yet, so the name is simply unavailable.
            #expect(!registry.isRegistered("shell_run"))
        }
    }

    @Test("The plugin's other tools load, and unloading it keeps the folder tools")
    func unloadKeepsBuiltIns() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            let names = ["shell_run", "search_memory", "vault_search"]
            // Plugin first, folder opened later.
            let results = names.map {
                registry.registerPluginTool(ReservedFixtureTool(name: $0), group: "Vault")
            }
            #expect(results == [false, false, true])
            #expect(!registry.isRegistered("shell_run"))
            let folder = FolderToolFactory.buildCoreTools()
            for tool in folder { registry.register(tool) }
            #expect(registry.entry(named: "shell_run")?.description != pluginMarker)

            registry.unregisterExtensionTools(names: names)
            #expect(registry.isRegistered("shell_run"))
            #expect(registry.isRegistered("search_memory"))
            #expect(!registry.isRegistered("vault_search"))

            // Folder cleared: its own tools go, nothing of the plugin's was held.
            registry.unregister(names: folder.map(\.name))
            #expect(!registry.isRegistered("shell_run"))
        }
    }

    @Test("An MCP provider's exposed name can collide, and is refused")
    func mcpExposedNameCollision() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            for (provider, tool) in [("Search", "memory"), ("File", "read"), ("Shell", "run")] {
                let name = MCPProviderTool.exposedName(
                    providerId: UUID(), providerName: provider, mcpToolName: tool)
                #expect(registry.isReservedToolName(name), "\(name)")
                #expect(!registry.registerMCPTool(ReservedFixtureTool(name: name)))
            }
            #expect(registry.registerMCPTool(ReservedFixtureTool(name: "search_vault")))
        }
    }

    @Test("Only the published time-intel keeps its get_current_time")
    func publishedReplacement() {
        let registry = ToolRegistry.shared
        #expect(registry.toolNamesNotLoaded(["get_current_time"], pluginId: "time-intel").isEmpty)
        #expect(
            registry.toolNamesNotLoaded(["get_current_time", "todo"], pluginId: "other")
                == ["get_current_time", "todo"])
        #expect(registry.toolNamesNotLoaded(["search_memory"], pluginId: "time-intel") == ["search_memory"])
    }

    @Test("Our own plugin sources take no built-in name beyond the recorded one")
    func shippedPluginSources() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let sources = root.appendingPathComponent("intel-plugins")
        var checked = 0
        for folder in try FileManager.default.contentsOfDirectory(atPath: sources.path) {
            let file = sources.appendingPathComponent(folder).appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: file) else { continue }
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
            // Superseded plugins are never loaded.
            if PluginManager.supersededPluginIds.contains(manifest.plugin_id) { continue }
            checked += 1
            let names = (manifest.capabilities.tools ?? []).map(\.id)
            #expect(
                ToolRegistry.shared.toolNamesNotLoaded(names, pluginId: manifest.plugin_id) == [],
                "\(manifest.plugin_id)")
        }
        #expect(checked >= 6)
    }

    @Test("A sandbox plugin cannot take a sandbox built-in's name before it is registered")
    func sandboxPluginNames() async throws {
        try await withRoot {
            let registry = ToolRegistry()
            #expect(!registry.canRegisterSandboxPluginTool(named: "sandbox_exec"))
            #expect(!registry.canRegisterSandboxPluginTool(named: "shell_run"))
            #expect(registry.canRegisterSandboxPluginTool(named: "notes_add"))
        }
    }
}
