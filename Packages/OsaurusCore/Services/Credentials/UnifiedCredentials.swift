//
//  UnifiedCredentials.swift
//  osaurus
//
//  The kill switch for `W-keys-credentials` slice 2 and the names consumers
//  need to build slot keys.
//
//  Switch: `osaurus.credentials.useUnifiedStore` in UserDefaults, default ON.
//  ON  = MCP tokens/headers/env, declared plugin secrets and agent secrets
//        read the unified store first and fall back to the legacy Keychain
//        item (until it is imported), and writes go to the unified store.
//  OFF = only the legacy items are read and written, exactly as before slice
//        2; the unified store and the importer are not touched.
//  Turning it OFF does not delete anything. Values changed while it was ON
//  live only in the unified store and are not seen again until it is turned
//  back ON; the legacy items keep the value they had at import time.
//
//  A test process (in-memory Keychain, or the Keychain disabled) always
//  reads OFF unless a test binds `withEnabledForTesting`, so no existing
//  suite can reach the unified store by accident.
//

import Foundation

public enum UnifiedCredentials {
    public static let defaultsKey = "osaurus.credentials.useUnifiedStore"

    /// Test seam: forces the switch for a task tree.
    @TaskLocal static var testOverride: Bool?

    static func withEnabledForTesting<T>(_ enabled: Bool = true, _ body: () throws -> T) rethrows -> T {
        try $testOverride.withValue(enabled) { try body() }
    }

    static func withEnabledForTesting<T>(_ enabled: Bool = true, _ body: @Sendable () async throws -> T) async rethrows
        -> T
    {
        try await $testOverride.withValue(enabled) { try await body() }
    }

    /// The user's choice (default ON). Ignores the test-process rule.
    public static var userPreference: Bool {
        get { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            NotificationCenter.default.post(name: .credentialsDidChange, object: nil)
        }
    }

    public static var isEnabled: Bool {
        if let testOverride { return testOverride }
        if KeychainQueryHelpers.usesInMemoryKeychainStoreForTests || KeychainQueryHelpers.disablesKeychainForProcess {
            return false
        }
        return userPreference
    }
}

/// Owner names for default key suggestions (`GITHUB_TOKEN`). The Keychain
/// wrappers only know ids, so names are recorded when the importer or the
/// managers learn them; an unknown owner falls back to a short id.
enum CredentialOwners {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var mcpNames: [UUID: String] = [:]

    static func record(mcp providers: [MCPProvider]) {
        lock.withLock { for provider in providers { mcpNames[provider.id] = provider.name } }
    }

    static func mcpName(_ id: UUID) -> String {
        lock.withLock { mcpNames[id] } ?? "MCP_" + String(id.uuidString.prefix(8))
    }
}
