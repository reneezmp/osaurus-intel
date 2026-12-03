//
//  CredentialConsumers.swift
//  osaurus
//
//  The three consumers `W-keys-credentials` slice 2 wires to the unified
//  store: MCP tokens/headers/env, declared plugin secrets and agent secrets
//  (upstream `MCPCredentials`, `PluginCredentials` and the agent half of
//  `CredentialResolver`, reshaped for Intel). The Keychain wrappers
//  (`MCPProviderKeychain`, `ToolSecretsKeychain`, `AgentSecretsKeychain`)
//  call these when `UnifiedCredentials.isEnabled`, so every existing caller
//  (runtime, owner pages, the Keys page) goes through the same door.
//
//  Intel difference from upstream, on purpose: a slot never reads or writes
//  a key that another slot owns. Upstream lets slots with the same default
//  key (`GITHUB_TOKEN`) share one value; here every slot has its own key
//  (bound in `bindings.json` when first saved or imported), so Replace or
//  Remove on one consumer can never change another. An unbound slot reads
//  only its legacy Keychain item.
//

import Foundation

// MARK: - Slot ownership

extension CredentialStore {
    /// Slot ids bound to `key`, other than `slotId`.
    func otherSlots(boundTo key: String, except slotId: String) -> [String] {
        allBindings().filter { $0.value == key && $0.key != slotId }.map(\.key)
    }

    /// The key this slot may write: its binding, else the first key that
    /// no record uses (any scope) and no other slot is bound to.
    func ownedKey(for slot: CredentialSlot, owner: String) -> String {
        if let bound = boundKey(for: slot.id) { return bound }
        func free(_ key: String) -> Bool {
            guard CredentialKeys.isValid(key) else { return false }
            if allRecords().contains(where: { $0.key == key }) { return false }
            return !allBindings().values.contains(key)
        }
        let base = slot.defaultKey
        if free(base) { return base }
        let prefixed = CredentialKeys.prefixed(owner, base)
        if free(prefixed) { return prefixed }
        var n = 2
        while !free("\(prefixed)_\(n)") { n += 1 }
        return "\(prefixed)_\(n)"
    }
}

// MARK: - MCP

enum MCPCredentials {
    enum Field: Equatable {
        case token
        case header(String)
        case env(String)

        var suffix: String {
            switch self {
            case .token: return "token"
            case .header(let name): return "header.\(name)"
            case .env(let name): return "env.\(name)"
            }
        }
    }

    static func slot(_ providerId: UUID, _ field: Field, name: String? = nil) -> CredentialSlot {
        let owner = name ?? CredentialOwners.mcpName(providerId)
        switch field {
        case .token: return .mcpToken(providerId: providerId, providerName: owner)
        case .header(let header): return .mcpHeader(providerId: providerId, providerName: owner, header: header)
        case .env(let env): return .mcpEnv(providerId: providerId, providerName: owner, name: env)
        }
    }

    /// Stable id of the legacy Keychain item, recorded in the index once copied.
    static func legacyId(providerId: UUID, field: Field) -> String {
        "\(OsaurusKeychainServices.mcpProvidersIntel)/\(providerId.uuidString).\(field.suffix)"
    }

    private static func legacyItem(_ providerId: UUID, _ field: Field) -> CredentialResolver.LegacyItem {
        CredentialResolver.LegacyItem(legacyId(providerId: providerId, field: field)) {
            legacyRead(providerId, field)
        }
    }

    /// Test seam: stands in for the legacy Keychain items (the test process has
    /// the real Keychain disabled).
    @TaskLocal static var legacyReadSeam: (@Sendable (UUID, Field) -> String?)?

    static func legacyRead(_ providerId: UUID, _ field: Field) -> String? {
        if let legacyReadSeam { return legacyReadSeam(providerId, field) }
        switch field {
        case .token: return MCPProviderKeychain.legacyGetToken(for: providerId)
        case .header(let name): return MCPProviderKeychain.legacyGetHeaderSecret(key: name, for: providerId)
        case .env(let name): return MCPProviderKeychain.legacyGetEnvSecret(key: name, for: providerId)
        }
    }

    /// New store first (through the slot's own binding), then the legacy item.
    static func value(_ providerId: UUID, _ field: Field, store: CredentialStore = .current) -> String? {
        let slot = slot(providerId, field)
        if let key = store.boundKey(for: slot.id) {
            return CredentialResolver.exact(
                key, scope: .global, legacy: [legacyItem(providerId, field)], store: store)
        }
        // Unbound: nothing was imported or saved for this slot yet.
        guard !store.hasImportedLegacy(legacyId(providerId: providerId, field: field)) else { return nil }
        return legacyRead(providerId, field).flatMap { $0.isEmpty ? nil : $0 }
    }

    @discardableResult
    static func save(
        _ value: String, providerId: UUID, field: Field, store: CredentialStore = .current
    ) -> Bool {
        let slot = slot(providerId, field)
        let key = store.ownedKey(for: slot, owner: slot.consumer)
        let outcome = store.save(key, scope: .global, value: value, kind: .secret, origin: .mcp)
        guard outcome.isSuccess else { return false }
        if store.boundKey(for: slot.id) != key { store.setBinding(slot: slot.id, key: key) }
        // The legacy item stays as it is; mark it handled so the importer
        // never copies it over the value just saved.
        store.markLegacyImported([legacyId(providerId: providerId, field: field)])
        return true
    }

    @discardableResult
    static func delete(providerId: UUID, field: Field, store: CredentialStore = .current) -> Bool {
        let slot = slot(providerId, field)
        let id = legacyId(providerId: providerId, field: field)
        guard let key = store.boundKey(for: slot.id) else {
            // Never copied or saved: only the legacy item exists. Mark it
            // handled so it stops filling the slot; the item itself is not
            // deleted here.
            store.markLegacyImported([id])
            return true
        }
        let outcome = store.delete(key, scope: .global)
        if outcome.isSuccess { store.markLegacyImported([id]) }
        return outcome.isSuccess
    }

    /// The provider was removed: delete the values its slots own (every slot
    /// has its own key) and drop the bindings. Legacy items are not touched.
    static func removeAll(providerId: UUID, store: CredentialStore = .current) {
        let prefix = "mcp:\(providerId.uuidString.lowercased()):"
        let bindings = store.allBindings().filter { $0.key.hasPrefix(prefix) }
        for (slotId, key) in bindings {
            if store.otherSlots(boundTo: key, except: slotId).isEmpty { store.delete(key, scope: .global) }
        }
        CredentialResolver.forget(slots: bindings.keys, store: store)
    }
}

// MARK: - Plugin secrets

enum PluginCredentials {
    static func slot(pluginId: String, pluginName: String? = nil, specId: String, required: Bool = true)
        -> CredentialSlot
    {
        CredentialSlot.plugin(
            pluginId: pluginId, pluginName: pluginName ?? pluginId, specId: specId, required: required)
    }

    // MARK: Declared secret ids

    private static let declaredLock = NSLock()
    nonisolated(unsafe) private static var declared: [String: Set<String>] = [:]

    /// Recorded when a plugin's manifest is known, so reads and writes of a
    /// declared secret can route to the unified store from any thread.
    static func registerDeclaredSecrets(pluginId: String, ids: [String]) {
        declaredLock.withLock { declared[pluginId] = Set(ids) }
    }

    static func isDeclaredSecret(pluginId: String, key: String) -> Bool {
        declaredLock.withLock { declared[pluginId]?.contains(key) ?? false }
    }

    static func declaredIds(pluginId: String) -> [String] {
        declaredLock.withLock { declared[pluginId].map { Array($0).sorted() } ?? [] }
    }

    /// Plugin uninstall: delete the values its declared slots own, in every
    /// scope, and drop the bindings. Legacy items are not touched.
    static func removeAll(pluginId: String, store: CredentialStore = .current) {
        let prefix = "plugin:\(pluginId):"
        let bindings = store.allBindings().filter { $0.key.hasPrefix(prefix) }
        for (slotId, key) in bindings where store.otherSlots(boundTo: key, except: slotId).isEmpty {
            for record in store.allRecords() where record.key == key { store.delete(key, scope: record.scope) }
        }
        CredentialResolver.forget(slots: bindings.keys, store: store)
    }

    /// Presence from the index alone, or nil when the legacy item may still
    /// hold the answer (the caller then uses the memoized legacy check).
    static func presence(pluginId: String, specId: String, agentId: UUID, store: CredentialStore = .current) -> Bool? {
        let id = legacyId(pluginId: pluginId, specId: specId, agentId: agentId)
        if let key = store.boundKey(for: slot(pluginId: pluginId, specId: specId).id) {
            if store.hasValue(key, scope: scope(agentId)) { return true }
            if store.isDeleted(key, scope: scope(agentId)) || store.hasImportedLegacy(id) { return false }
            return nil
        }
        return store.hasImportedLegacy(id) ? false : nil
    }

    static func _resetDeclaredForTesting() {
        declaredLock.withLock { declared.removeAll() }
    }

    // MARK: Values

    private static func scope(_ agentId: UUID) -> CredentialScope {
        agentId == Agent.defaultId ? .global : .agent(agentId)
    }

    static func legacyId(pluginId: String, specId: String, agentId: UUID) -> String {
        ToolSecretsKeychain.legacyId(agentId: agentId, pluginId: pluginId, key: specId)
    }

    /// The value in exactly `agentId`'s namespace: the Default agent's is the
    /// "global" one. Mirrors `ToolSecretsKeychain.getSecret`'s exact read.
    static func value(pluginId: String, specId: String, agentId: UUID, store: CredentialStore = .current) -> String? {
        let slot = slot(pluginId: pluginId, specId: specId)
        let id = legacyId(pluginId: pluginId, specId: specId, agentId: agentId)
        let item = CredentialResolver.LegacyItem(id) {
            ToolSecretsKeychain.readOnlySecret(id: specId, for: pluginId, agentId: agentId)
        }
        if let key = store.boundKey(for: slot.id) {
            return CredentialResolver.exact(key, scope: scope(agentId), legacy: [item], store: store)
        }
        guard !store.hasImportedLegacy(id) else { return nil }
        return item.read().flatMap { $0.isEmpty ? nil : $0 }
    }

    @discardableResult
    static func save(
        _ value: String, pluginId: String, specId: String, agentId: UUID, store: CredentialStore = .current
    ) -> Bool {
        let slot = slot(pluginId: pluginId, specId: specId)
        let key = store.ownedKey(for: slot, owner: CredentialKeys.pluginOwner(pluginId))
        let outcome = store.save(key, scope: scope(agentId), value: value, kind: .secret, origin: .plugin)
        guard outcome.isSuccess else { return false }
        if store.boundKey(for: slot.id) != key { store.setBinding(slot: slot.id, key: key) }
        store.markLegacyImported([legacyId(pluginId: pluginId, specId: specId, agentId: agentId)])
        return true
    }

    @discardableResult
    static func delete(pluginId: String, specId: String, agentId: UUID, store: CredentialStore = .current) -> Bool {
        let slot = slot(pluginId: pluginId, specId: specId)
        let id = legacyId(pluginId: pluginId, specId: specId, agentId: agentId)
        guard let key = store.boundKey(for: slot.id) else {
            store.markLegacyImported([id])
            return true
        }
        let outcome = store.delete(key, scope: scope(agentId))
        if outcome.isSuccess { store.markLegacyImported([id]) }
        return outcome.isSuccess
    }
}

// MARK: - Agent secrets

enum AgentCredentials {
    /// An agent secret's id is its key; ids that are not valid env-var names
    /// stay in the legacy Keychain item (nothing is lost, nothing is renamed).
    static func handles(_ id: String) -> Bool { CredentialKeys.isValid(id) }

    static func legacyId(agentId: UUID, key: String) -> String {
        "\(OsaurusKeychainServices.agentSecrets)/\(agentId.uuidString).\(key)"
    }

    static func value(id: String, agentId: UUID, store: CredentialStore = .current) -> String? {
        let item = CredentialResolver.LegacyItem(legacyId(agentId: agentId, key: id)) {
            AgentSecretsKeychain.legacyGetSecret(id: id, agentId: agentId)
        }
        return CredentialResolver.exact(id, scope: .agent(agentId), legacy: [item], store: store)
    }

    @discardableResult
    static func save(_ value: String, id: String, agentId: UUID, store: CredentialStore = .current) -> Bool {
        let outcome = store.save(id, scope: .agent(agentId), value: value, kind: .secret, origin: .sandboxPrompt)
        guard outcome.isSuccess else { return false }
        store.markLegacyImported([legacyId(agentId: agentId, key: id)])
        return true
    }

    @discardableResult
    static func delete(id: String, agentId: UUID, store: CredentialStore = .current) -> Bool {
        let outcome = store.delete(id, scope: .agent(agentId))
        if outcome.isSuccess { store.markLegacyImported([legacyId(agentId: agentId, key: id)]) }
        return outcome.isSuccess
    }

    /// Names saved for `agentId` in the unified store (index only).
    static func names(agentId: UUID, store: CredentialStore = .current) -> [String] {
        store.records(in: .agent(agentId)).filter { $0.kind == .secret }.map(\.key)
    }

    /// Every secret value saved for `agentId` in the unified store.
    static func values(agentId: UUID, store: CredentialStore = .current) -> [String: String] {
        var out: [String: String] = [:]
        for name in names(agentId: agentId, store: store) {
            if let value = store.value(name, scope: .agent(agentId)) { out[name] = value }
        }
        return out
    }
}
