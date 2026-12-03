//
//  CredentialResolver.swift
//  osaurus
//
//  Resolution rule for every credential the unified store holds: the agent's
//  own value if it has one, otherwise the global value, otherwise a legacy
//  Keychain item that the importer has not copied yet (ported from upstream;
//  Intel's slice 2 has no sandbox environment, so only the key/slot parts).
//

import Foundation

public enum CredentialResolver {
    /// Env var names a credential may never override in a sandbox exec.
    static let reservedEnvVarNames: Set<String> = [
        "PATH", "HOME", "SHELL", "USER", "LOGNAME",
        "VIRTUAL_ENV", "OSAURUS_PLUGIN", "NODE_PATH",
    ]
    /// Loader variables (`LD_PRELOAD`, `DYLD_INSERT_LIBRARIES`, ...) change
    /// what code runs, so every name with these prefixes is reserved.
    static let reservedEnvVarPrefixes = ["LD_", "DYLD_"]

    public static func isReservedEnvVar(_ name: String) -> Bool {
        let upper = name.uppercased()
        return reservedEnvVarNames.contains(upper) || reservedEnvVarPrefixes.contains { upper.hasPrefix($0) }
    }

    // MARK: - Single keys

    public static func value(_ key: String, agentId: UUID?, store: CredentialStore = .current) -> String? {
        if let agentId, let value = store.value(key, scope: .agent(agentId)) { return value }
        return store.value(key, scope: .global)
    }

    public static func source(
        _ key: String, agentId: UUID?, store: CredentialStore = .current
    ) -> CredentialValueSource? {
        if let agentId, store.hasValue(key, scope: .agent(agentId)) { return .agent }
        if store.hasValue(key, scope: .global) { return .global }
        return nil
    }

    // MARK: - Slots

    /// An item saved before the unified store that may fill a key until the
    /// importer copies it. Read only while the item is unimported and the
    /// user has not deleted the key.
    public struct LegacyItem: Sendable {
        let id: String
        let read: @Sendable () -> String?

        public init(_ id: String, read: @escaping @Sendable () -> String?) {
            self.id = id
            self.read = read
        }
    }

    /// `key` for `agentId`: the agent's value, the global value, then the
    /// first non-empty legacy item.
    public static func resolve(
        _ key: String, agentId: UUID?, legacy: [LegacyItem] = [], store: CredentialStore = .current
    ) -> String? {
        if let value = value(key, agentId: agentId, store: store), !value.isEmpty { return value }
        return legacyValue(key, agentId: agentId, legacy: legacy, store: store)
    }

    public static func resolve(
        _ slot: CredentialSlot, agentId: UUID?, legacy: [LegacyItem] = [], store: CredentialStore = .current
    ) -> String? {
        resolve(slot.effectiveKey(in: store), agentId: agentId, legacy: legacy, store: store)
    }

    /// The value stored for exactly `scope` (no agent-to-global fallback),
    /// then the first legacy item that may still stand in for it. Used where
    /// a legacy store was already namespaced per agent (plugin and agent
    /// secrets), so "this agent's own value" must stay exact.
    static func exact(
        _ key: String, scope: CredentialScope, legacy: [LegacyItem], store: CredentialStore = .current
    ) -> String? {
        if let value = store.value(key, scope: scope), !value.isEmpty { return value }
        guard !legacy.isEmpty, !store.isDeleted(key, scope: scope) else { return nil }
        for item in legacy where !store.hasImportedLegacy(item.id) {
            if let value = item.read(), !value.isEmpty { return value }
        }
        return nil
    }

    private static func legacyValue(
        _ key: String, agentId: UUID?, legacy: [LegacyItem], store: CredentialStore
    ) -> String? {
        guard !legacy.isEmpty, !wasDeleted(key, agentId: agentId, store: store) else { return nil }
        for item in legacy where !store.hasImportedLegacy(item.id) {
            if let value = item.read(), !value.isEmpty { return value }
        }
        return nil
    }

    /// Whether the user deleted `key` where `agentId` reads it, which turns
    /// the legacy fallback off for it.
    static func wasDeleted(_ key: String, agentId: UUID?, store: CredentialStore) -> Bool {
        if store.isDeleted(key, scope: .global) { return true }
        guard let agentId else { return false }
        return store.isDeleted(key, scope: .agent(agentId))
    }

    /// Removes slot bindings. The credentials stay.
    static func forget<S: Sequence>(slots: S, store: CredentialStore = .current) where S.Element == String {
        for slot in slots { store.setBinding(slot: slot, key: nil) }
    }
}
