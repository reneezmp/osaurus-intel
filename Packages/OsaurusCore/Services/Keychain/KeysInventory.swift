//
//  KeysInventory.swift
//  osaurus
//
//  `W-keys-credentials` slice 1: one list of every API key, token and
//  sign-in Osaurus keeps, built over the EXISTING stores. Upstream 1.x moved
//  these into a unified `CredentialStore` with a migration; Intel keeps every
//  item where it is (same services, same accounts) and only adds this view.
//
//  The inventory is pure: a `KeysSnapshot` (what is configured) plus a
//  `KeysStatusReader` (is each item stored) yield `KeyRow`s. A row never
//  carries a secret value; the reader answers presence only.
//
//  This file must never name the identity/master key, the storage key,
//  access keys, the Sparkle key or any Space-wipe code. `KeysInventoryTests`
//  scans the Keys sources for those names and asserts that every `KeyRef`
//  maps to an allowed service.
//

import Foundation

// MARK: - Storage references

/// Where one key lives, by the existing store that owns it. Each case maps
/// to exactly one existing wrapper (see `KeysLiveStores`); there is no new
/// keychain service or account in this feature.
public enum KeyRef: Hashable, Sendable {
    case remoteAPIKey(providerId: UUID)
    case remoteSignIn(providerId: UUID)
    case remoteHeader(providerId: UUID, name: String)
    case mcpToken(providerId: UUID)
    case mcpSignIn(providerId: UUID)
    case mcpHeader(providerId: UUID, name: String)
    case mcpEnv(providerId: UUID, name: String)
    case search(definitionId: String, field: String)
    case voiceServer
    case github
    case plugin(pluginId: String, secretId: String, agentId: UUID)
    case agent(agentId: UUID, name: String)

    /// The existing Keychain service the owning wrapper stores this item
    /// under. Informational (the wrappers keep their own private constants);
    /// `KeysInventoryTests` uses it to prove no ref can point at an excluded
    /// service.
    public var keychainService: String {
        switch self {
        case .remoteAPIKey, .remoteSignIn, .remoteHeader:
            #if OSAURUS_INTEL
            return OsaurusKeychainServices.remoteProvidersIntel
            #else
            return OsaurusKeychainServices.remoteProviders
            #endif
        case .mcpToken, .mcpSignIn, .mcpHeader, .mcpEnv:
            #if OSAURUS_INTEL
            return OsaurusKeychainServices.mcpProvidersIntel
            #else
            return OsaurusKeychainServices.mcpProviders
            #endif
        case .search: return OsaurusKeychainServices.searchProviders
        case .voiceServer: return OsaurusKeychainServices.ttsRemote
        case .github: return OsaurusKeychainServices.github
        case .plugin: return OsaurusKeychainServices.toolSecrets
        case .agent: return OsaurusKeychainServices.agentSecrets
        }
    }

    /// Sign-ins hold a token bundle, not a pasted value, so there is nothing to
    /// show or copy; every other kind is a single string Show / Copy can read.
    public var canReveal: Bool { canReplace }

    /// Sign-ins are created by signing in on the owning page, so they can be
    /// removed here (sign out) but not replaced with a pasted value.
    public var canReplace: Bool {
        switch self {
        case .remoteSignIn, .mcpSignIn: return false
        default: return true
        }
    }
}

/// Services this page must never list, read or touch. Mirrors the brief:
/// identity/master key, storage key, access keys and their stores, and the
/// Osaurus ID session. (The Sparkle signing key is not an Osaurus Keychain
/// service at all.)
public enum KeysExclusions {
    public static let excludedServices: Set<String> = [
        OsaurusKeychainServices.account,
        OsaurusKeychainServices.storage,
        OsaurusKeychainServices.accessKeys,
        OsaurusKeychainServices.addressAllowlist,
        OsaurusKeychainServices.revocations,
        OsaurusKeychainServices.osaurusID,
        // Not used by Intel today, but never listable if it appears.
        OsaurusKeychainServices.huggingFace,
        OsaurusKeychainServices.channels,
    ]

    /// The only services a `KeyRef` may map to.
    public static let allowedServices: Set<String> = {
        var set: Set<String> = [
            OsaurusKeychainServices.searchProviders, OsaurusKeychainServices.ttsRemote,
            OsaurusKeychainServices.github, OsaurusKeychainServices.toolSecrets,
            OsaurusKeychainServices.agentSecrets,
        ]
        #if OSAURUS_INTEL
        set.insert(OsaurusKeychainServices.remoteProvidersIntel)
        set.insert(OsaurusKeychainServices.mcpProvidersIntel)
        #else
        set.insert(OsaurusKeychainServices.remoteProviders)
        set.insert(OsaurusKeychainServices.mcpProviders)
        #endif
        return set
    }()
}

// MARK: - Rows

public enum KeyStatus: Equatable, Sendable {
    case set
    case missing
    /// The store could not answer right now (locked keychain). Never shown
    /// as missing.
    case unknown
}

public enum KeyKind: String, Sendable, CaseIterable {
    case apiKey, token, signIn, header, environmentVariable, pluginSecret, agentSecret

    public var title: String {
        switch self {
        case .apiKey: return L("API key")
        case .token: return L("Token")
        case .signIn: return L("Sign-in")
        case .header: return L("Header")
        case .environmentVariable: return L("Environment variable")
        case .pluginSecret: return L("Plugin secret")
        case .agentSecret: return L("Agent secret")
        }
    }
}

public enum KeyGroup: Int, CaseIterable, Sendable {
    case cloudModels, mcp, webSearch, voice, downloads, plugins, agents

    public var title: String {
        switch self {
        case .cloudModels: return L("Cloud Models")
        case .mcp: return L("Tools & MCP")
        case .webSearch: return L("Web Search")
        case .voice: return L("Voice")
        case .downloads: return L("GitHub")
        case .plugins: return L("Plugins")
        case .agents: return L("Agents")
        }
    }

    /// The management tab that owns the keys of this group.
    var tab: ManagementTab {
        switch self {
        case .cloudModels: return .providers
        case .mcp: return .tools
        case .webSearch: return .search
        case .voice: return .voice
        case .downloads, .plugins: return .plugins
        case .agents: return .agents
        }
    }
}

/// One line of the Keys page. Holds no secret value.
public struct KeyRow: Identifiable, Equatable, Sendable {
    public let ref: KeyRef
    public let group: KeyGroup
    public let kind: KeyKind
    /// Row title: provider, field or key name.
    public let name: String
    /// Where the key is used (settings page or the agent/plugin it belongs to).
    public let usedIn: String
    public let status: KeyStatus
    /// A plugin declared this secret as required.
    public let isRequired: Bool
    /// Open-its-settings-page target.
    public let destination: KeyDestination

    public var id: String { KeyRow.identifier(for: ref) }

    static func identifier(for ref: KeyRef) -> String {
        switch ref {
        case .remoteAPIKey(let id): return "remote:\(id.uuidString):apiKey"
        case .remoteSignIn(let id): return "remote:\(id.uuidString):signIn"
        case .remoteHeader(let id, let name): return "remote:\(id.uuidString):header:\(name)"
        case .mcpToken(let id): return "mcp:\(id.uuidString):token"
        case .mcpSignIn(let id): return "mcp:\(id.uuidString):signIn"
        case .mcpHeader(let id, let name): return "mcp:\(id.uuidString):header:\(name)"
        case .mcpEnv(let id, let name): return "mcp:\(id.uuidString):env:\(name)"
        case .search(let definition, let field): return "search:\(definition):\(field)"
        case .voiceServer: return "voice"
        case .github: return "github"
        case .plugin(let plugin, let secret, let agent): return "plugin:\(plugin):\(secret):\(agent.uuidString)"
        case .agent(let agent, let name): return "agent:\(agent.uuidString):\(name)"
        }
    }
}

/// Where "Open Settings" goes. Applied by the view; kept as data so the
/// inventory stays testable.
public struct KeyDestination: Equatable, Sendable {
    public let tab: ManagementTab
    public var mcpProviderId: UUID?
    public var pluginId: String?
}

// MARK: - Snapshot of what is configured

/// Everything the inventory needs to know about configuration, copied off the
/// managers so rows can be built off the main actor and in tests.
public struct KeysSnapshot: Sendable {
    public struct RemoteProvider: Sendable {
        public var id: UUID
        public var name: String
        public var authType: RemoteProviderAuthType
        public var secretHeaderKeys: [String]
        public init(
            id: UUID, name: String, authType: RemoteProviderAuthType, secretHeaderKeys: [String] = []
        ) {
            self.id = id
            self.name = name
            self.authType = authType
            self.secretHeaderKeys = secretHeaderKeys
        }
    }

    public struct MCPServer: Sendable {
        public var id: UUID
        public var name: String
        public var authType: MCPProviderAuthType
        public var secretHeaderKeys: [String]
        public var secretEnvKeys: [String]
        public init(
            id: UUID, name: String, authType: MCPProviderAuthType, secretHeaderKeys: [String] = [],
            secretEnvKeys: [String] = []
        ) {
            self.id = id
            self.name = name
            self.authType = authType
            self.secretHeaderKeys = secretHeaderKeys
            self.secretEnvKeys = secretEnvKeys
        }
    }

    public struct SearchSecret: Sendable {
        public var definitionId: String
        public var providerName: String
        public var field: String
        public var label: String
        public init(definitionId: String, providerName: String, field: String, label: String) {
            self.definitionId = definitionId
            self.providerName = providerName
            self.field = field
            self.label = label
        }
    }

    public struct PluginSecret: Sendable {
        public var pluginId: String
        public var pluginName: String
        public var secretId: String
        public var label: String
        public var required: Bool
        public init(pluginId: String, pluginName: String, secretId: String, label: String, required: Bool) {
            self.pluginId = pluginId
            self.pluginName = pluginName
            self.secretId = secretId
            self.label = label
            self.required = required
        }
    }

    public struct AgentInfo: Sendable {
        public var id: UUID
        public var name: String
        public init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public var remoteProviders: [RemoteProvider]
    public var mcpServers: [MCPServer]
    public var searchSecrets: [SearchSecret]
    public var pluginSecrets: [PluginSecret]
    public var agents: [AgentInfo]
    /// True while Voice sends its key to an OpenAI-compatible server.
    public var voiceUsesRemoteServer: Bool
    public var voiceServerHost: String?

    public init(
        remoteProviders: [RemoteProvider] = [], mcpServers: [MCPServer] = [],
        searchSecrets: [SearchSecret] = [], pluginSecrets: [PluginSecret] = [],
        agents: [AgentInfo] = [], voiceUsesRemoteServer: Bool = false, voiceServerHost: String? = nil
    ) {
        self.remoteProviders = remoteProviders
        self.mcpServers = mcpServers
        self.searchSecrets = searchSecrets
        self.pluginSecrets = pluginSecrets
        self.agents = agents
        self.voiceUsesRemoteServer = voiceUsesRemoteServer
        self.voiceServerHost = voiceServerHost
    }
}

/// Presence answers from the existing stores. Never returns a value.
public protocol KeysStatusReader: Sendable {
    func status(of ref: KeyRef) -> KeyStatus
    /// Names (not values) of the keys stored for one agent.
    func agentSecretNames(agentId: UUID) -> [String]
}

// MARK: - Builder

public enum KeysInventory {
    /// Builds every row, in display order: group, then name.
    public static func rows(snapshot: KeysSnapshot, reader: KeysStatusReader) -> [KeyRow] {
        var rows: [KeyRow] = []

        func add(
            _ ref: KeyRef, _ group: KeyGroup, _ kind: KeyKind, name: String, usedIn: String,
            required: Bool = false, destination: KeyDestination? = nil, onlyWhenSet: Bool = false
        ) {
            let status = reader.status(of: ref)
            if onlyWhenSet, status != .set { return }
            rows.append(
                KeyRow(
                    ref: ref, group: group, kind: kind, name: name, usedIn: usedIn, status: status,
                    isRequired: required, destination: destination ?? KeyDestination(tab: group.tab)))
        }

        let cloudPlace = ManagementTab.providers.label
        for provider in snapshot.remoteProviders {
            switch provider.authType {
            case .apiKey:
                add(.remoteAPIKey(providerId: provider.id), .cloudModels, .apiKey, name: provider.name, usedIn: cloudPlace)
            case .openAICodexOAuth, .xaiOAuth:
                add(.remoteSignIn(providerId: provider.id), .cloudModels, .signIn, name: provider.name, usedIn: cloudPlace)
            case .none:
                break
            }
            for header in provider.secretHeaderKeys {
                add(
                    .remoteHeader(providerId: provider.id, name: header), .cloudModels, .header,
                    name: "\(provider.name) · \(header)", usedIn: cloudPlace)
            }
        }

        let mcpPlace = ManagementTab.tools.label
        for server in snapshot.mcpServers {
            let destination = KeyDestination(tab: .tools, mcpProviderId: server.id)
            switch server.authType {
            case .bearerToken:
                add(.mcpToken(providerId: server.id), .mcp, .token, name: server.name, usedIn: mcpPlace, destination: destination)
            case .oauth:
                add(.mcpSignIn(providerId: server.id), .mcp, .signIn, name: server.name, usedIn: mcpPlace, destination: destination)
            case .none:
                break
            }
            for header in server.secretHeaderKeys {
                add(
                    .mcpHeader(providerId: server.id, name: header), .mcp, .header,
                    name: "\(server.name) · \(header)", usedIn: mcpPlace, destination: destination)
            }
            for variable in server.secretEnvKeys {
                add(
                    .mcpEnv(providerId: server.id, name: variable), .mcp, .environmentVariable,
                    name: "\(server.name) · \(variable)", usedIn: mcpPlace, destination: destination)
            }
        }

        let searchPlace = ManagementTab.search.label
        for secret in snapshot.searchSecrets {
            add(
                .search(definitionId: secret.definitionId, field: secret.field), .webSearch, .apiKey,
                name: "\(secret.providerName) · \(secret.label)", usedIn: searchPlace)
        }

        // Voice: listed while the server is in use, or when a stored key could still be removed.
        add(
            .voiceServer, .voice, .apiKey, name: snapshot.voiceServerHost ?? L("Text-to-Speech Server"),
            usedIn: L("Voice → Text to Speech"), onlyWhenSet: !snapshot.voiceUsesRemoteServer)

        add(.github, .downloads, .token, name: "GitHub", usedIn: L("Importing skills and plugins"))

        // Plugin secrets: the Plugins tab writes under the default agent, so that row always
        // shows; another agent's own value shows only when it exists.
        for secret in snapshot.pluginSecrets {
            let destination = KeyDestination(tab: .plugins, pluginId: secret.pluginId)
            let defaultRef = KeyRef.plugin(pluginId: secret.pluginId, secretId: secret.secretId, agentId: Agent.defaultId)
            add(
                defaultRef, .plugins, .pluginSecret, name: secret.label, usedIn: secret.pluginName,
                required: secret.required, destination: destination)
            for agent in snapshot.agents where agent.id != Agent.defaultId {
                add(
                    .plugin(pluginId: secret.pluginId, secretId: secret.secretId, agentId: agent.id),
                    .plugins, .pluginSecret, name: secret.label, usedIn: "\(secret.pluginName) · \(agent.name)",
                    required: secret.required, destination: destination, onlyWhenSet: true)
            }
        }

        // Agent secrets: every stored name, per agent.
        for agent in snapshot.agents {
            for name in reader.agentSecretNames(agentId: agent.id) {
                add(.agent(agentId: agent.id, name: name), .agents, .agentSecret, name: name, usedIn: agent.name)
            }
        }

        return rows.sorted {
            ($0.group.rawValue, $0.name.lowercased(), $0.usedIn.lowercased())
                < ($1.group.rawValue, $1.name.lowercased(), $1.usedIn.lowercased())
        }
    }
}
