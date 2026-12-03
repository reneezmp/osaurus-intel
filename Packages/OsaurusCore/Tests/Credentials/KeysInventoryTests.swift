//
//  KeysInventoryTests.swift
//  OsaurusCoreTests
//
//  `W-keys-credentials` slice 1: the Keys page is a view over the existing
//  stores. These tests use fakes and the existing in-memory test stores only;
//  they never write the real Keychain.
//

import Foundation
import Testing

@testable import OsaurusCore

// MARK: - Fakes

/// Presence answers from a dictionary. It holds secret VALUES on purpose, so
/// the tests can prove they never reach a row or the model.
private final class FakeKeyStores: KeysStatusReader, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [KeyRef: String] = [:]
    private var agentNames: [UUID: [String]] = [:]
    private var unknown: Set<KeyRef> = []

    func put(_ ref: KeyRef, _ value: String) {
        lock.withLock {
            values[ref] = value
            if case .agent(let agentId, let name) = ref, !(agentNames[agentId] ?? []).contains(name) {
                agentNames[agentId, default: []].append(name)
            }
        }
    }

    func markUnknown(_ ref: KeyRef) { lock.withLock { _ = unknown.insert(ref) } }

    func drop(_ ref: KeyRef) {
        lock.withLock {
            _ = values.removeValue(forKey: ref)
            if case .agent(let agentId, let name) = ref { agentNames[agentId]?.removeAll { $0 == name } }
        }
    }

    func status(of ref: KeyRef) -> KeyStatus {
        lock.withLock {
            if unknown.contains(ref) { return .unknown }
            return values[ref] == nil ? .missing : .set
        }
    }

    func agentSecretNames(agentId: UUID) -> [String] {
        lock.withLock { agentNames[agentId]?.sorted() ?? [] }
    }
}

@MainActor
private final class FakeKeysWriter: KeysWriter {
    let stores: FakeKeyStores
    var replaced: [(KeyRef, String)] = []
    var removed: [KeyRef] = []
    var succeed = true

    init(_ stores: FakeKeyStores) { self.stores = stores }

    func replace(_ ref: KeyRef, with value: String) -> Bool {
        replaced.append((ref, value))
        guard succeed else { return false }
        stores.put(ref, value)
        return true
    }

    func remove(_ ref: KeyRef) -> Bool {
        removed.append(ref)
        guard succeed else { return false }
        stores.drop(ref)
        return true
    }
}

// MARK: - Fixtures

private enum Fixture {
    static let cloud = UUID()
    static let codex = UUID()
    static let mcpBearer = UUID()
    static let mcpOAuth = UUID()
    static let mcpOpen = UUID()
    static let agent = UUID()

    static let snapshot = KeysSnapshot(
        remoteProviders: [
            .init(id: cloud, name: "Acme Cloud", authType: .apiKey, secretHeaderKeys: ["X-Org"]),
            .init(id: codex, name: "ChatGPT", authType: .openAICodexOAuth),
            .init(id: UUID(), name: "Local Server", authType: .none),
        ],
        mcpServers: [
            .init(
                id: mcpBearer, name: "Docs", authType: .bearerToken, secretHeaderKeys: ["X-Team"],
                secretEnvKeys: ["DOCS_KEY"]),
            .init(id: mcpOAuth, name: "Mail", authType: .oauth),
            .init(id: mcpOpen, name: "Public", authType: .none),
        ],
        searchSecrets: [
            .init(definitionId: "brave", providerName: "Brave", field: "apiKey", label: "API Key")
        ],
        pluginSecrets: [
            .init(pluginId: "demo.plugin", pluginName: "Demo", secretId: "token", label: "Token", required: true)
        ],
        agents: [
            .init(id: Agent.defaultId, name: "Default"),
            .init(id: agent, name: "Researcher"),
        ],
        voiceUsesRemoteServer: false,
        voiceServerHost: "tts.local")
}

@Suite("Keys inventory (W-keys-credentials slice 1)")
struct KeysInventoryTests {
    // MARK: Inventory

    @Test("Lists every place a key or sign-in is kept, with kind and status")
    func listsRowsWithStatus() {
        let stores = FakeKeyStores()
        stores.put(.remoteAPIKey(providerId: Fixture.cloud), "sk-cloud")
        stores.put(.mcpEnv(providerId: Fixture.mcpBearer, name: "DOCS_KEY"), "env-value")
        stores.put(.plugin(pluginId: "demo.plugin", secretId: "token", agentId: Agent.defaultId), "plugin-value")
        stores.put(.agent(agentId: Fixture.agent, name: "NOTION_KEY"), "agent-value")

        let rows = KeysInventory.rows(snapshot: Fixture.snapshot, reader: stores)
        func row(_ ref: KeyRef) -> KeyRow? { rows.first { $0.ref == ref } }

        #expect(row(.remoteAPIKey(providerId: Fixture.cloud))?.status == .set)
        #expect(row(.remoteAPIKey(providerId: Fixture.cloud))?.kind == .apiKey)
        #expect(row(.remoteHeader(providerId: Fixture.cloud, name: "X-Org"))?.status == .missing)
        #expect(row(.remoteSignIn(providerId: Fixture.codex))?.kind == .signIn)
        #expect(row(.remoteSignIn(providerId: Fixture.codex))?.status == .missing)
        #expect(row(.mcpToken(providerId: Fixture.mcpBearer))?.kind == .token)
        #expect(row(.mcpHeader(providerId: Fixture.mcpBearer, name: "X-Team")) != nil)
        #expect(row(.mcpEnv(providerId: Fixture.mcpBearer, name: "DOCS_KEY"))?.status == .set)
        #expect(row(.mcpSignIn(providerId: Fixture.mcpOAuth))?.kind == .signIn)
        #expect(row(.search(definitionId: "brave", field: "apiKey"))?.group == .webSearch)
        #expect(row(.github)?.status == .missing)
        let plugin = row(.plugin(pluginId: "demo.plugin", secretId: "token", agentId: Agent.defaultId))
        #expect(plugin?.status == .set)
        #expect(plugin?.isRequired == true)
        #expect(plugin?.destination.pluginId == "demo.plugin")
        #expect(row(.agent(agentId: Fixture.agent, name: "NOTION_KEY"))?.usedIn == "Researcher")
        #expect(row(.mcpToken(providerId: Fixture.mcpBearer))?.destination.mcpProviderId == Fixture.mcpBearer)

        // Providers without credentials produce no row; the voice key is hidden while unused and unset.
        #expect(!rows.contains { $0.name == "Local Server" || $0.name == "Public" })
        #expect(row(.voiceServer) == nil)
    }

    @Test("A locked keychain shows Unknown, never Not set")
    func unknownIsNotMissing() {
        let stores = FakeKeyStores()
        stores.markUnknown(.remoteAPIKey(providerId: Fixture.cloud))
        let rows = KeysInventory.rows(snapshot: Fixture.snapshot, reader: stores)
        #expect(rows.first { $0.ref == .remoteAPIKey(providerId: Fixture.cloud) }?.status == .unknown)
    }

    @Test("Voice key lists while the server is in use, or when a stored key could be removed")
    func voiceVisibility() {
        let stores = FakeKeyStores()
        var snapshot = Fixture.snapshot
        snapshot.voiceUsesRemoteServer = true
        #expect(KeysInventory.rows(snapshot: snapshot, reader: stores).contains { $0.ref == .voiceServer })
        snapshot.voiceUsesRemoteServer = false
        stores.put(.voiceServer, "tts-key")
        #expect(KeysInventory.rows(snapshot: snapshot, reader: stores).contains { $0.ref == .voiceServer })
    }

    @Test("Another agent's own plugin value lists only when it exists")
    func perAgentPluginValue() {
        let stores = FakeKeyStores()
        let own = KeyRef.plugin(pluginId: "demo.plugin", secretId: "token", agentId: Fixture.agent)
        #expect(!KeysInventory.rows(snapshot: Fixture.snapshot, reader: stores).contains { $0.ref == own })
        stores.put(own, "agent-token")
        let rows = KeysInventory.rows(snapshot: Fixture.snapshot, reader: stores)
        #expect(rows.first { $0.ref == own }?.usedIn == "Demo · Researcher")
    }

    @Test("Secret values never appear in rows")
    func valuesNeverInRows() {
        let stores = FakeKeyStores()
        let secrets = ["sk-SECRET-1", "env-SECRET-2", "plugin-SECRET-3", "agent-SECRET-4"]
        stores.put(.remoteAPIKey(providerId: Fixture.cloud), secrets[0])
        stores.put(.mcpEnv(providerId: Fixture.mcpBearer, name: "DOCS_KEY"), secrets[1])
        stores.put(.plugin(pluginId: "demo.plugin", secretId: "token", agentId: Agent.defaultId), secrets[2])
        stores.put(.agent(agentId: Fixture.agent, name: "NOTION_KEY"), secrets[3])
        let dump = String(reflecting: KeysInventory.rows(snapshot: Fixture.snapshot, reader: stores))
        for secret in secrets { #expect(!dump.contains(secret)) }
    }

    // MARK: Exclusions

    @Test("Identity, storage, access-key and session services are excluded and unreachable")
    func excludedServices() {
        #expect(KeysExclusions.excludedServices.contains("com.osaurus.account"))
        #expect(KeysExclusions.excludedServices.contains(OsaurusKeychainServices.storage))
        #expect(KeysExclusions.excludedServices.contains(OsaurusKeychainServices.accessKeys))
        #expect(KeysExclusions.excludedServices.contains(OsaurusKeychainServices.osaurusID))
        #expect(KeysExclusions.allowedServices.isDisjoint(with: KeysExclusions.excludedServices))

        let id = UUID()
        let refs: [KeyRef] = [
            .remoteAPIKey(providerId: id), .remoteSignIn(providerId: id), .remoteHeader(providerId: id, name: "h"),
            .mcpToken(providerId: id), .mcpSignIn(providerId: id), .mcpHeader(providerId: id, name: "h"),
            .mcpEnv(providerId: id, name: "e"), .search(definitionId: "d", field: "f"), .voiceServer, .github,
            .plugin(pluginId: "p", secretId: "s", agentId: id), .agent(agentId: id, name: "n"),
        ]
        for ref in refs {
            #expect(KeysExclusions.allowedServices.contains(ref.keychainService), "\(ref)")
            #expect(!KeysExclusions.excludedServices.contains(ref.keychainService), "\(ref)")
        }
        // Every service the inventory can name is one of Osaurus's own.
        #expect(KeysExclusions.allowedServices.isSubset(of: Set(OsaurusKeychainServices.all)))
    }

    @Test("The Keys code never names the identity key, Sparkle, access keys or Space wiping")
    func sourcesAvoidForbiddenNames() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = [
            "Services/Keychain/KeysInventory.swift", "Services/Keychain/KeysLiveStores.swift",
            "Views/Settings/KeysView.swift", "Services/Credentials/CredentialReveal.swift",
        ]
        let forbidden = [
            "MasterKey", "MasterMnemonic", "master-key", "Sparkle", "SUPublicEDKey", "APIKeyManager",
            "StorageKeyManager", "SpaceKeychainScope", "SecItemAdd", "SecItemDelete", "SecItemCopyMatching",
            "kSecClass", "OsaurusIDSessionStore", "WhitelistStore", "RevocationStore",
        ]
        for file in files {
            let raw = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            // Comments may explain what is excluded; only code counts.
            let code = raw.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            for token in forbidden { #expect(!code.contains(token), "\(file) mentions \(token)") }
            if !file.hasSuffix("KeysInventory.swift") {
                // Only the exclusion list names the services that must stay off-limits.
                #expect(!code.contains("OsaurusKeychainServices.account"), "\(file)")
                #expect(!code.contains("OsaurusKeychainServices.storage"), "\(file)")
            }
        }
        // The page adds no service or account of its own.
        let live = try String(
            contentsOf: root.appendingPathComponent("Services/Keychain/KeysLiveStores.swift"), encoding: .utf8)
        #expect(!live.contains("service:"))
    }

    // MARK: View model

    @MainActor
    @Test("Replace and Remove go to the writer, then the list refreshes")
    func viewModelRoutesToStores() async throws {
        let stores = FakeKeyStores()
        let writer = FakeKeysWriter(stores)
        let model = KeysViewModel(snapshot: { Fixture.snapshot }, reader: stores, writer: writer, warmUp: {}, confirmOwner: { _ in true })
        await model.reload()
        let ref = KeyRef.remoteAPIKey(providerId: Fixture.cloud)
        let missing = try #require(model.rows.first { $0.ref == ref })
        #expect(missing.status == .missing)

        #expect(await model.replace(missing, with: "  sk-new-VALUE  "))
        #expect(writer.replaced.count == 1)
        #expect(writer.replaced.first?.0 == ref)
        #expect(writer.replaced.first?.1 == "sk-new-VALUE")  // trimmed
        let stored = try #require(model.rows.first { $0.ref == ref })
        #expect(stored.status == .set)
        // The model keeps no value anywhere.
        #expect(!String(reflecting: model.rows).contains("sk-new-VALUE"))
        #expect(!Mirror(reflecting: model).children.contains { "\($0.value)".contains("sk-new-VALUE") })

        #expect(await model.remove(stored))
        #expect(writer.removed == [ref])
        #expect(model.rows.first { $0.ref == ref }?.status == .missing)
    }

    @MainActor
    @Test("Blank values and sign-in replacement never reach the writer")
    func viewModelRejectsBlankAndSignIn() async throws {
        let stores = FakeKeyStores()
        let writer = FakeKeysWriter(stores)
        let model = KeysViewModel(snapshot: { Fixture.snapshot }, reader: stores, writer: writer, warmUp: {}, confirmOwner: { _ in true })
        await model.reload()
        let apiKey = try #require(model.rows.first { $0.ref == .remoteAPIKey(providerId: Fixture.cloud) })
        let signIn = try #require(model.rows.first { $0.ref == .remoteSignIn(providerId: Fixture.codex) })
        #expect(await model.replace(apiKey, with: "   ") == false)
        #expect(await model.replace(signIn, with: "pasted") == false)
        #expect(writer.replaced.isEmpty)
        #expect(!signIn.ref.canReplace)
    }

    @MainActor
    @Test("A failed write is reported and the list still refreshes")
    func viewModelReportsFailure() async throws {
        let stores = FakeKeyStores()
        let writer = FakeKeysWriter(stores)
        writer.succeed = false
        let model = KeysViewModel(snapshot: { Fixture.snapshot }, reader: stores, writer: writer, warmUp: {}, confirmOwner: { _ in true })
        await model.reload()
        let row = try #require(model.rows.first { $0.ref == .github })
        #expect(await model.replace(row, with: "ghp_x") == false)
        #expect(model.lastError != nil)
    }

    // MARK: Live wrappers (existing in-memory test seams only)

    @MainActor
    @Test("Live writer and reader use the existing agent-secret store")
    func liveAgentSecrets() {
        AgentSecretsKeychain._withInMemoryStoreForTesting {
            let writer = LiveKeysWriter()
            let reader = LiveKeysStatusReader()
            let agent = UUID()
            let ref = KeyRef.agent(agentId: agent, name: "TEST_KEY")
            #expect(reader.status(of: ref) == .missing)
            #expect(writer.replace(ref, with: "v1"))
            #expect(AgentSecretsKeychain.getSecret(id: "TEST_KEY", agentId: agent) == "v1")
            #expect(reader.status(of: ref) == .set)
            #expect(reader.agentSecretNames(agentId: agent) == ["TEST_KEY"])
            #expect(writer.remove(ref))
            #expect(AgentSecretsKeychain.getSecret(id: "TEST_KEY", agentId: agent) == nil)
            #expect(reader.status(of: ref) == .missing)
        }
    }

    @MainActor
    @Test("Live writer and reader use the existing plugin-secret store")
    func livePluginSecrets() {
        let pluginId = "keys.inventory.test.\(UUID().uuidString)"
        let ref = KeyRef.plugin(pluginId: pluginId, secretId: "token", agentId: Agent.defaultId)
        defer { _ = ToolSecretsKeychain.deleteSecret(id: "token", for: pluginId, agentId: Agent.defaultId) }
        let writer = LiveKeysWriter()
        let reader = LiveKeysStatusReader()
        #expect(reader.status(of: ref) == .missing)
        #expect(writer.replace(ref, with: "p1"))
        #expect(ToolSecretsKeychain.getSecret(id: "token", for: pluginId, agentId: Agent.defaultId) == "p1")
        #expect(reader.status(of: ref) == .set)
        #expect(writer.remove(ref))
        #expect(reader.status(of: ref) == .missing)
    }

    @MainActor
    @Test("Sign-ins cannot be replaced by the live writer")
    func liveWriterRefusesSignInReplace() {
        let writer = LiveKeysWriter()
        #expect(writer.replace(.mcpSignIn(providerId: UUID()), with: "x") == false)
        #expect(writer.replace(.remoteSignIn(providerId: UUID()), with: "x") == false)
    }

    // MARK: Settings wiring

    @Test("Keys is a General tab with a search entry")
    func settingsWiring() throws {
        #expect(ManagementSection.general.tabs.contains(.keys))
        #expect(ManagementTab.keys.isAvailableOnIntel)
        #expect(SettingsSearchIndex.search("api keys").contains { $0.id == "keys.overview" })
        let entry = try #require(SettingsSearchIndex.entries.first { $0.id == "keys.overview" })
        #expect(entry.isTabLevel)
        #expect(entry.tab == .keys)
    }
}
