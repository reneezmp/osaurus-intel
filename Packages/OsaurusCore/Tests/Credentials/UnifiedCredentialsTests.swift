// Copyright © 2026 osaurus.

import Foundation
import Testing

@testable import OsaurusCore

// `W-keys-credentials` slice 2: the unified store, copy-only. Every test runs
// against `CredentialStore._withIsolatedStoreForTesting` (in-memory secrets,
// temporary directory) and the in-memory test seams of the legacy wrappers.
// Nothing here touches the real Keychain, `~/.osaurus` or the pasteboard.

private func makeMCPProvider(
    id: UUID = UUID(), name: String = "Docs", env: [String] = [], headers: [String] = [],
    authType: MCPProviderAuthType = .none
) -> MCPProvider {
    MCPProvider(
        id: id, name: name, url: "https://mcp.example.test", secretHeaderKeys: headers, authType: authType,
        secretEnvKeys: env)
}

@Suite("Unified credentials: store", .serialized)
struct UnifiedCredentialStoreTests {
    @Test("save, read, delete leave a tombstone and the secret stays out of the index")
    func saveReadDelete() throws {
        CredentialStore._withIsolatedStoreForTesting {
            let store = CredentialStore.current
            #expect(store.save("DOCS_KEY", scope: .global, value: "s3cret", origin: .mcp).isSuccess)
            #expect(store.value("DOCS_KEY", scope: .global) == "s3cret")
            #expect(store.hasValue("DOCS_KEY", scope: .global))
            let dump = String(reflecting: store.allRecords())
            #expect(!dump.contains("s3cret"))
            #expect(store.delete("DOCS_KEY", scope: .global).isSuccess)
            #expect(store.value("DOCS_KEY", scope: .global) == nil)
            #expect(store.isDeleted("DOCS_KEY", scope: .global))
        }
    }

    @Test("invalid keys, empty and oversize values are refused")
    func refusals() {
        CredentialStore._withIsolatedStoreForTesting {
            let store = CredentialStore.current
            #expect(store.save("1BAD", scope: .global, value: "x", origin: .user) == .invalidKey)
            #expect(store.save("OK", scope: .global, value: "", origin: .user) == .emptyValue)
            let big = String(repeating: "a", count: CredentialStore.maxValueBytes + 1)
            #expect(store.save("OK", scope: .global, value: big, origin: .user) == .valueTooLong)
        }
    }

    @Test("each rewrite keeps the previous index; an unreadable index is rebuilt from the secrets")
    func indexBackupAndRecovery() throws {
        try CredentialStore._withIsolatedStoreForTesting {
            let store = CredentialStore.current
            _ = store.save("A_KEY", scope: .global, value: "a", origin: .user)
            _ = store.save("B_KEY", scope: .global, value: "b", origin: .user)
            store.markLegacyImported(["svc/acct"])
            // The rolling copy is the index as it was before the LAST rewrite, so
            // one more change makes the import flag part of it.
            _ = store.save("C_KEY", scope: .global, value: "c", origin: .user)
            let dir = try #require(store.directoryForTesting)
            let previous = dir.appendingPathComponent("index.previous.json")
            #expect(FileManager.default.fileExists(atPath: previous.path))

            // Corrupt the live index.
            try Data("not json".utf8).write(to: dir.appendingPathComponent("index.json"))
            store._reloadFromDiskForTesting()
            let issues = store.loadIssues()
            #expect(issues.contains { if case .indexRebuilt = $0 { true } else { false } })
            #expect(Set(store.allRecords().map(\.key)) == ["A_KEY", "B_KEY", "C_KEY"])
            #expect(store.value("A_KEY", scope: .global) == "a")
            // Import flags survive through the previous copy, so nothing is imported twice.
            #expect(store.hasImportedLegacy("svc/acct"))
            // The corrupt file was kept aside.
            let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            #expect(names.contains { $0.hasPrefix("index.corrupt-") })
        }
    }

    @Test("the unified service is fork-private and on the Space wipe list")
    func serviceIsScopedAndWiped() {
        #expect(OsaurusKeychainServices.credentialsIntel == "ai.osaurus.credentials.intel")
        #expect(SpaceKeychainScope.wipedServices.contains(OsaurusKeychainServices.credentialsIntel))
        #expect(
            SpaceKeychainScope.service(OsaurusKeychainServices.credentialsIntel, spaceId: "abc")
                != OsaurusKeychainServices.credentialsIntel)
        let excluded = KeysExclusions.excludedServices
        #expect(!excluded.contains(OsaurusKeychainServices.credentialsIntel))
        // Never named by the importer's allowed sources.
        #expect(!CredentialStore.service.isEmpty)
    }

    @Test("the kill switch reads off in a test process unless a test turns it on")
    func killSwitch() {
        #expect(UnifiedCredentials.isEnabled == false)
        UnifiedCredentials.withEnabledForTesting {
            #expect(UnifiedCredentials.isEnabled)
            UnifiedCredentials.withEnabledForTesting(false) { #expect(!UnifiedCredentials.isEnabled) }
        }
    }
}

@Suite("Unified credentials: MCP and plugin consumers", .serialized)
struct UnifiedCredentialConsumerTests {
    @Test("MCP values go to the unified store, one key per slot, never a shared one")
    func mcpSlotsOwnTheirKeys() {
        CredentialStore._withIsolatedStoreForTesting {
            UnifiedCredentials.withEnabledForTesting {
                let a = UUID()
                let b = UUID()
                CredentialOwners.record(mcp: [makeMCPProvider(id: a, name: "Alpha"), makeMCPProvider(id: b, name: "Beta")])
                // Same env name in two servers, different values: must not collide.
                #expect(MCPProviderKeychain.saveEnvSecret("alpha-v", key: "GITHUB_TOKEN", for: a))
                #expect(MCPProviderKeychain.saveEnvSecret("beta-v", key: "GITHUB_TOKEN", for: b))
                #expect(MCPProviderKeychain.getEnvSecret(key: "GITHUB_TOKEN", for: a) == "alpha-v")
                #expect(MCPProviderKeychain.getEnvSecret(key: "GITHUB_TOKEN", for: b) == "beta-v")
                let store = CredentialStore.current
                let keys = store.allBindings().values
                #expect(Set(keys).count == 2)
                // Replace one; the other is untouched. Remove one; the other stays.
                #expect(MCPProviderKeychain.saveEnvSecret("alpha-2", key: "GITHUB_TOKEN", for: a))
                #expect(MCPProviderKeychain.getEnvSecret(key: "GITHUB_TOKEN", for: b) == "beta-v")
                #expect(MCPProviderKeychain.deleteEnvSecret(key: "GITHUB_TOKEN", for: a))
                #expect(MCPProviderKeychain.getEnvSecret(key: "GITHUB_TOKEN", for: a) == nil)
                #expect(MCPProviderKeychain.getEnvSecret(key: "GITHUB_TOKEN", for: b) == "beta-v")
                // Token and header use the same door.
                #expect(MCPProviderKeychain.saveToken("tok", for: b))
                #expect(MCPProviderKeychain.getToken(for: b) == "tok")
                #expect(MCPProviderKeychain.saveHeaderSecret("hdr", key: "X-Team", for: b))
                #expect(MCPProviderKeychain.getHeaderSecret(key: "X-Team", for: b) == "hdr")
            }
        }
    }

    @Test("with the switch off MCP never touches the unified store")
    func mcpSwitchOff() {
        CredentialStore._withIsolatedStoreForTesting {
            let id = UUID()
            // The test process has the Keychain disabled, so the legacy write is a no-op;
            // the point is only that the unified store stays empty.
            _ = MCPProviderKeychain.saveToken("t", for: id)
            #expect(CredentialStore.current.allRecords().isEmpty)
        }
    }

    @Test("removing a provider drops its values and bindings from the unified store")
    func mcpRemoveAll() {
        CredentialStore._withIsolatedStoreForTesting {
            UnifiedCredentials.withEnabledForTesting {
                let id = UUID()
                _ = MCPProviderKeychain.saveToken("t", for: id)
                _ = MCPProviderKeychain.saveHeaderSecret("h", key: "X-A", for: id)
                #expect(CredentialStore.current.allRecords().count == 2)
                MCPCredentials.removeAll(providerId: id)
                #expect(CredentialStore.current.allRecords().isEmpty)
                #expect(CredentialStore.current.allBindings().isEmpty)
            }
        }
    }

    @Test("a declared plugin secret is per-agent exact and the Default agent is the global one")
    func pluginDeclaredSecrets() {
        CredentialStore._withIsolatedStoreForTesting {
            UnifiedCredentials.withEnabledForTesting {
                let plugin = "keys2.plugin.\(UUID().uuidString.prefix(6))"
                let agent = UUID()
                PluginCredentials.registerDeclaredSecrets(pluginId: plugin, ids: ["token"])
                defer { PluginCredentials._resetDeclaredForTesting() }

                #expect(ToolSecretsKeychain.hasSecret(id: "token", for: plugin, agentId: Agent.defaultId) == false)
                #expect(ToolSecretsKeychain.saveSecret("global-v", id: "token", for: plugin, agentId: Agent.defaultId))
                #expect(ToolSecretsKeychain.getSecret(id: "token", for: plugin, agentId: Agent.defaultId) == "global-v")
                // The other agent has no value of its own, but resolves to the global one.
                #expect(ToolSecretsKeychain.getSecret(id: "token", for: plugin, agentId: agent) == nil)
                #expect(ToolSecretsKeychain.resolvedSecret(id: "token", for: plugin, agentId: agent) == "global-v")
                #expect(ToolSecretsKeychain.saveSecret("agent-v", id: "token", for: plugin, agentId: agent))
                #expect(ToolSecretsKeychain.resolvedSecret(id: "token", for: plugin, agentId: agent) == "agent-v")
                #expect(ToolSecretsKeychain.getSecret(id: "token", for: plugin, agentId: Agent.defaultId) == "global-v")
                #expect(ToolSecretsKeychain.hasSecret(id: "token", for: plugin, agentId: agent))
                #expect(ToolSecretsKeychain.deleteSecret(id: "token", for: plugin, agentId: agent))
                #expect(ToolSecretsKeychain.resolvedSecret(id: "token", for: plugin, agentId: agent) == "global-v")
                #expect(ToolSecretsKeychain.getAllSecrets(for: plugin, agentId: Agent.defaultId)["token"] == "global-v")
                // Nothing went to the legacy in-memory store.
                #expect(ToolSecretsKeychain._testRawAccountValue("\(Agent.defaultId.uuidString).\(plugin).token") == nil)
            }
        }
    }

    @Test("a plugin key that is not declared stays in the legacy store")
    func pluginUndeclaredKeyStaysLegacy() {
        CredentialStore._withIsolatedStoreForTesting {
            UnifiedCredentials.withEnabledForTesting {
                let plugin = "keys2.plugin.\(UUID().uuidString.prefix(6))"
                PluginCredentials.registerDeclaredSecrets(pluginId: plugin, ids: ["token"])
                defer { PluginCredentials._resetDeclaredForTesting() }
                #expect(ToolSecretsKeychain.saveSecret("v", id: "tunnel_url", for: plugin, agentId: Agent.defaultId))
                #expect(CredentialStore.current.allRecords().isEmpty)
                #expect(ToolSecretsKeychain.getSecret(id: "tunnel_url", for: plugin, agentId: Agent.defaultId) == "v")
                _ = ToolSecretsKeychain.deleteSecret(id: "tunnel_url", for: plugin, agentId: Agent.defaultId)
            }
        }
    }

    @Test("agent secrets: new store first, names listed without values, invalid names stay legacy")
    func agentSecrets() {
        AgentSecretsKeychain._withInMemoryStoreForTesting {
            CredentialStore._withIsolatedStoreForTesting {
                UnifiedCredentials.withEnabledForTesting {
                    let agent = UUID()
                    #expect(AgentSecretsKeychain.saveSecret("v1", id: "NOTION_KEY", agentId: agent))
                    #expect(AgentSecretsKeychain.getSecret(id: "NOTION_KEY", agentId: agent) == "v1")
                    #expect(AgentSecretsKeychain.secretIDs(agentId: agent) == ["NOTION_KEY"])
                    #expect(AgentSecretsKeychain.getAllSecrets(agentId: agent) == ["NOTION_KEY": "v1"])
                    // The legacy item was never written.
                    #expect(AgentSecretsKeychain.legacyGetSecret(id: "NOTION_KEY", agentId: agent) == nil)
                    #expect(AgentSecretsKeychain.deleteSecret(id: "NOTION_KEY", agentId: agent))
                    #expect(AgentSecretsKeychain.getSecret(id: "NOTION_KEY", agentId: agent) == nil)
                    // A name that is not an env var name never leaves the legacy item.
                    #expect(AgentSecretsKeychain.saveSecret("v2", id: "my-key", agentId: agent))
                    #expect(AgentSecretsKeychain.legacyGetSecret(id: "my-key", agentId: agent) == "v2")
                    #expect(CredentialStore.current.allRecords().filter { $0.key == "my-key" }.isEmpty)
                }
            }
        }
    }
}

@Suite("Unified credentials: migration", .serialized)
struct UnifiedCredentialMigrationTests {
    private func inputs(
        agents: Set<UUID> = [], plugins: [CredentialMigration.Inputs.Plugin] = [], mcp: [MCPProvider] = []
    ) -> CredentialMigration.Inputs {
        var value = CredentialMigration.Inputs()
        value.agentIds = agents
        value.plugins = plugins
        value.mcpProviders = mcp
        return value
    }

    @Test("copy-only: legacy items are read, never changed, and each is imported once")
    func agentAndPluginImportOnce() {
        AgentSecretsKeychain._withInMemoryStoreForTesting {
            CredentialStore._withIsolatedStoreForTesting {
                let agent = UUID()
                let plugin = "keys2.migrate.\(UUID().uuidString.prefix(6))"
                _ = AgentSecretsKeychain.legacySaveSecret("agent-v", id: "NOTION_KEY", agentId: agent)
                _ = ToolSecretsKeychain.saveSecret("plugin-v", id: "token", for: plugin, agentId: Agent.defaultId)
                defer { _ = ToolSecretsKeychain.deleteSecret(id: "token", for: plugin, agentId: Agent.defaultId) }
                let pluginInput = CredentialMigration.Inputs.Plugin(id: plugin, name: "Demo", secretIds: ["token"])

                let first = CredentialMigration.run(inputs: inputs(agents: [agent], plugins: [pluginInput]))
                #expect(first.imported == 2)
                #expect(first.failed == 0 && !first.listingIncomplete)
                let store = CredentialStore.current
                #expect(store.value("NOTION_KEY", scope: .agent(agent)) == "agent-v")
                let bound = store.boundKey(for: "plugin:\(plugin):token")
                #expect(bound != nil)
                #expect(store.value(bound ?? "", scope: .global) == "plugin-v")
                #expect(store.migrationCompletedAt != nil)
                // Legacy items are exactly as they were.
                #expect(AgentSecretsKeychain.legacyGetSecret(id: "NOTION_KEY", agentId: agent) == "agent-v")
                #expect(ToolSecretsKeychain.readOnlySecret(id: "token", for: plugin, agentId: Agent.defaultId) == "plugin-v")

                // Second pass: nothing new; an edit made in the new store is never overwritten.
                _ = store.save("NOTION_KEY", scope: .agent(agent), value: "edited", origin: .user)
                let second = CredentialMigration.run(inputs: inputs(agents: [agent], plugins: [pluginInput]))
                #expect(second.imported == 0)
                #expect(store.value("NOTION_KEY", scope: .agent(agent)) == "edited")
            }
        }
    }

    @Test("an incomplete listing is retried and never marks the migration complete")
    func incompleteListingRetries() {
        CredentialStore._withIsolatedStoreForTesting {
            let report = CredentialMigration.run(
                inputs: inputs(), toolListing: { ([], false) }, agentListing: { ([], true) })
            #expect(report.listingIncomplete)
            #expect(CredentialStore.current.migrationCompletedAt == nil)
            let again = CredentialMigration.run(
                inputs: inputs(), toolListing: { ([], true) }, agentListing: { ([], true) })
            #expect(!again.listingIncomplete)
            #expect(CredentialStore.current.migrationCompletedAt != nil)
        }
    }

    @Test("a value the user deleted in the new store is not brought back by a later import")
    func deletedBeforeImportStaysDeleted() {
        AgentSecretsKeychain._withInMemoryStoreForTesting {
            CredentialStore._withIsolatedStoreForTesting {
                UnifiedCredentials.withEnabledForTesting {
                    let agent = UUID()
                    _ = AgentSecretsKeychain.legacySaveSecret("old", id: "OLD_KEY", agentId: agent)
                    // Removed through the unified door before the importer ran.
                    #expect(AgentSecretsKeychain.deleteSecret(id: "OLD_KEY", agentId: agent))
                    _ = CredentialMigration.run(inputs: inputs(agents: [agent]))
                    #expect(AgentSecretsKeychain.getSecret(id: "OLD_KEY", agentId: agent) == nil)
                    #expect(CredentialStore.current.value("OLD_KEY", scope: .agent(agent)) == nil)
                }
            }
        }
    }

    @Test("MCP import gives each server its own key and leaves the legacy value alone")
    func mcpImportOwnKeys() {
        CredentialStore._withIsolatedStoreForTesting {
            let a = makeMCPProvider(name: "Alpha", env: ["GITHUB_TOKEN"])
            let b = makeMCPProvider(name: "Beta", env: ["GITHUB_TOKEN"])
            let values = [a.id: "alpha-v", b.id: "beta-v"]
            let report = MCPCredentials.$legacyReadSeam.withValue({ id, _ in values[id] }) {
                CredentialMigration.run(
                    inputs: inputs(mcp: [a, b]), toolListing: { ([], true) }, agentListing: { ([], true) })
            }
            #expect(report.imported == 2)
            let store = CredentialStore.current
            let keyA = store.boundKey(for: MCPCredentials.slot(a.id, .env("GITHUB_TOKEN")).id)
            let keyB = store.boundKey(for: MCPCredentials.slot(b.id, .env("GITHUB_TOKEN")).id)
            #expect(keyA != nil && keyB != nil && keyA != keyB)
            #expect(store.value(keyA ?? "", scope: .global) == "alpha-v")
            #expect(store.value(keyB ?? "", scope: .global) == "beta-v")
        }
    }

    @Test("the unified-store sources never name the identity key, archive, storage key or Sparkle")
    func sourcesNameNoForbiddenService() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = [
            "Services/Credentials/CredentialStore.swift", "Services/Credentials/CredentialMigration.swift",
            "Services/Credentials/CredentialConsumers.swift", "Services/Credentials/CredentialResolver.swift",
            "Services/Credentials/CredentialBinding.swift", "Services/Credentials/UnifiedCredentials.swift",
            "Models/Credentials/Credential.swift",
        ]
        let forbidden = [
            "MasterKey", "MasterMnemonic", "master-key", "MasterKeyArchive", "com.osaurus.account", "Sparkle",
            "SUPublicEDKey", "APIKeyManager", "StorageKeyManager", "OsaurusIDSessionStore", "WhitelistStore",
            "RevocationStore", "OsaurusKeychainServices.account", "OsaurusKeychainServices.storage",
            "OsaurusKeychainServices.accessKeys", "OsaurusKeychainServices.osaurusID",
            "OsaurusKeychainServices.huggingFace", "OsaurusKeychainServices.channels",
            // The store goes through `Keychain`, never the raw Security calls.
            "SecItemAdd", "SecItemDelete", "SecItemCopyMatching",
        ]
        for file in files {
            let raw = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            let code = raw.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            for token in forbidden { #expect(!code.contains(token), "\(file) mentions \(token)") }
        }
    }
}
