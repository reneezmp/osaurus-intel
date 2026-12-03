//
//  KeysLiveStores.swift
//  osaurus
//
//  The live side of the Keys page (`W-keys-credentials` slice 1): reads
//  presence and writes through the SAME wrappers and managers each owning
//  settings page already uses. Nothing here talks to the Security framework,
//  adds a service or account, or migrates an item.
//

import Foundation

// MARK: - Reader

/// Presence checks through the existing store APIs. Reads happen off the
/// main actor (`KeysViewModel` runs them detached). Values are read only to
/// test for presence and dropped immediately.
struct LiveKeysStatusReader: KeysStatusReader {
    func status(of ref: KeyRef) -> KeyStatus {
        switch ref {
        case .remoteAPIKey(let id):
            return Self.map(RemoteProviderKeychain.apiKeyAvailability(for: id))
        case .remoteSignIn(let id):
            return Self.map(RemoteProviderKeychain.oauthTokensAvailability(for: id))
        case .remoteHeader(let id, let name):
            return Self.present(RemoteProviderKeychain.getHeaderSecret(key: name, for: id))
        case .mcpToken(let id):
            return Self.map(MCPProviderKeychain.tokenAvailability(for: id))
        case .mcpSignIn(let id):
            return Self.map(MCPProviderKeychain.oauthTokensAvailability(for: id))
        case .mcpHeader(let id, let name):
            return Self.present(MCPProviderKeychain.getHeaderSecret(key: name, for: id))
        case .mcpEnv(let id, let name):
            return Self.present(MCPProviderKeychain.getEnvSecret(key: name, for: id))
        case .search(let definitionId, let field):
            return Self.present(SearchProviderKeychain.getSecret(field: field, for: definitionId))
        case .voiceServer:
            return Self.present(TTSRemoteAPIKeyStore.loadSync())
        case .github:
            return GitHubAuth.hasToken ? .set : .missing
        case .plugin(let pluginId, let secretId, let agentId):
            return ToolSecretsKeychain.hasSecret(id: secretId, for: pluginId, agentId: agentId) ? .set : .missing
        case .agent(let agentId, let name):
            return AgentSecretsKeychain.secretIDs(agentId: agentId).contains(name) ? .set : .missing
        }
    }

    func agentSecretNames(agentId: UUID) -> [String] {
        AgentSecretsKeychain.secretIDs(agentId: agentId)
    }

    private static func present(_ value: String?) -> KeyStatus {
        value?.isEmpty == false ? .set : .missing
    }

    private static func map(_ availability: SecretAvailability) -> KeyStatus {
        switch availability {
        case .present, .corrupt: return .set
        case .absent: return .missing
        case .unavailable: return .unknown
        }
    }
}

// MARK: - Value reader (Show / Copy)

/// Reads one value for Show / Copy, after the owner was confirmed. Blocking
/// Keychain reads: call off the main actor (`CredentialReveal.read` does).
public protocol KeysValueReader: Sendable {
    func value(of ref: KeyRef) -> String?
}

struct LiveKeysValueReader: KeysValueReader {
    func value(of ref: KeyRef) -> String? {
        let raw: String?
        switch ref {
        case .remoteAPIKey(let id): raw = RemoteProviderKeychain.getAPIKey(for: id)
        case .remoteHeader(let id, let name): raw = RemoteProviderKeychain.getHeaderSecret(key: name, for: id)
        case .mcpToken(let id): raw = MCPProviderKeychain.getToken(for: id)
        case .mcpHeader(let id, let name): raw = MCPProviderKeychain.getHeaderSecret(key: name, for: id)
        case .mcpEnv(let id, let name): raw = MCPProviderKeychain.getEnvSecret(key: name, for: id)
        case .search(let definitionId, let field): raw = SearchProviderKeychain.getSecret(field: field, for: definitionId)
        case .voiceServer: raw = TTSRemoteAPIKeyStore.loadSync()
        case .github: raw = GitHubAuth.token
        case .plugin(let pluginId, let secretId, let agentId):
            raw = ToolSecretsKeychain.getSecret(id: secretId, for: pluginId, agentId: agentId)
        case .agent(let agentId, let name): raw = AgentSecretsKeychain.getSecret(id: name, agentId: agentId)
        case .remoteSignIn, .mcpSignIn: raw = nil
        }
        return raw?.isEmpty == false ? raw : nil
    }
}

// MARK: - Writer

/// Replace and remove, routed to the owning store. Main-actor because the
/// provider managers are.
@MainActor
public protocol KeysWriter {
    /// Stores `value` (already trimmed, non-empty). False when the owning
    /// store was not found or refused the write.
    func replace(_ ref: KeyRef, with value: String) -> Bool
    func remove(_ ref: KeyRef) -> Bool
}

@MainActor
struct LiveKeysWriter: KeysWriter {
    func replace(_ ref: KeyRef, with value: String) -> Bool {
        guard ref.canReplace else { return false }
        switch ref {
        case .remoteAPIKey(let id):
            // Same call the provider edit sheet makes: also reconnects.
            guard let provider = RemoteProviderManager.shared.configuration.providers.first(where: { $0.id == id })
            else { return false }
            RemoteProviderManager.shared.updateProvider(provider, apiKey: value)
            return true
        case .remoteHeader(let id, let name):
            return RemoteProviderKeychain.saveHeaderSecret(value, key: name, for: id)
        case .mcpToken(let id):
            guard let provider = MCPProviderManager.shared.configuration.provider(id: id) else { return false }
            MCPProviderManager.shared.updateProvider(provider, token: value)
            return true
        case .mcpHeader(let id, let name):
            return MCPProviderKeychain.saveHeaderSecret(value, key: name, for: id)
        case .mcpEnv(let id, let name):
            return MCPProviderKeychain.saveEnvSecret(value, key: name, for: id)
        case .search(let definitionId, let field):
            return SearchProviderManager.shared.saveSecret(value, field: field, for: definitionId)
        case .voiceServer:
            TTSRemoteAPIKeyStore.save(value)
            return true
        case .github:
            GitHubAuth.setToken(value)
            return true
        case .plugin(let pluginId, let secretId, let agentId):
            return ToolSecretsKeychain.saveSecret(value, id: secretId, for: pluginId, agentId: agentId)
        case .agent(let agentId, let name):
            return AgentSecretsKeychain.saveSecret(value, id: name, agentId: agentId)
        case .remoteSignIn, .mcpSignIn:
            return false
        }
    }

    func remove(_ ref: KeyRef) -> Bool {
        switch ref {
        case .remoteAPIKey(let id):
            guard let provider = RemoteProviderManager.shared.configuration.providers.first(where: { $0.id == id })
            else { return false }
            RemoteProviderManager.shared.updateProvider(provider, apiKey: "")
            return true
        case .remoteSignIn(let id):
            RemoteProviderManager.shared.disconnect(providerId: id)
            return RemoteProviderKeychain.deleteOAuthTokens(for: id)
        case .remoteHeader(let id, let name):
            return RemoteProviderKeychain.deleteHeaderSecret(key: name, for: id)
        case .mcpToken(let id):
            guard let provider = MCPProviderManager.shared.configuration.provider(id: id) else { return false }
            MCPProviderManager.shared.updateProvider(provider, token: "")
            return true
        case .mcpSignIn(let id):
            MCPProviderManager.shared.disconnect(providerId: id)
            return MCPProviderKeychain.deleteOAuthTokens(for: id)
        case .mcpHeader(let id, let name):
            return MCPProviderKeychain.deleteHeaderSecret(key: name, for: id)
        case .mcpEnv(let id, let name):
            return MCPProviderKeychain.deleteEnvSecret(key: name, for: id)
        case .search(let definitionId, let field):
            return SearchProviderManager.shared.saveSecret("", field: field, for: definitionId)
        case .voiceServer:
            TTSRemoteAPIKeyStore.save("")
            return true
        case .github:
            GitHubAuth.setToken(nil)
            return true
        case .plugin(let pluginId, let secretId, let agentId):
            return ToolSecretsKeychain.deleteSecret(id: secretId, for: pluginId, agentId: agentId)
        case .agent(let agentId, let name):
            return AgentSecretsKeychain.deleteSecret(id: name, agentId: agentId)
        }
    }
}

// MARK: - Live snapshot

extension KeysSnapshot {
    /// Reads configuration from the managers. Configuration only; no
    /// Keychain access happens here.
    @MainActor
    static func live() -> KeysSnapshot {
        let remote = RemoteProviderManager.shared.configuration.providers.map {
            RemoteProvider(id: $0.id, name: $0.name, authType: $0.authType, secretHeaderKeys: $0.secretHeaderKeys)
        }
        let mcp = MCPProviderManager.shared.configuration.providers.map {
            MCPServer(
                id: $0.id, name: $0.name, authType: $0.authType, secretHeaderKeys: $0.secretHeaderKeys,
                secretEnvKeys: $0.secretEnvKeys)
        }

        var search: [SearchSecret] = []
        let searchManager = SearchProviderManager.shared
        for provider in searchManager.configuration.providers {
            guard let definition = searchManager.definition(id: provider.definitionId) else { continue }
            for field in definition.secrets ?? [] {
                search.append(
                    SearchSecret(
                        definitionId: definition.id, providerName: definition.name, field: field.id,
                        label: field.label))
            }
        }

        var plugins: [PluginSecret] = []
        for loaded in PluginManager.shared.plugins {
            let manifest = loaded.plugin.manifest
            for spec in manifest.secrets ?? [] {
                plugins.append(
                    PluginSecret(
                        pluginId: loaded.plugin.id, pluginName: manifest.name ?? loaded.plugin.id,
                        secretId: spec.id, label: spec.label, required: spec.required))
            }
        }

        let tts = TTSConfigurationStore.load()
        return KeysSnapshot(
            remoteProviders: remote, mcpServers: mcp, searchSecrets: search, pluginSecrets: plugins,
            agents: AgentManager.shared.agents.map { AgentInfo(id: $0.id, name: $0.displayName) },
            voiceUsesRemoteServer: tts.provider == .openAICompatible,
            voiceServerHost: URL(string: tts.remoteEndpoint)?.host(percentEncoded: false))
    }
}
