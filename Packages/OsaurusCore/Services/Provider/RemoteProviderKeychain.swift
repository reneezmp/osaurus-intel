//
//  RemoteProviderKeychain.swift
//  osaurus
//
//  Secure Keychain storage for remote OpenAI-compatible provider credentials.
//

import Foundation
import Security

public struct RemoteProviderOAuthTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var accountId: String

    public init(accessToken: String, refreshToken: String, expiresAt: Date, accountId: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.accountId = accountId
    }

    public var isExpired: Bool {
        expiresAt <= Date().addingTimeInterval(60)
    }
}

/// Keychain wrapper for secure remote provider credential storage
public enum RemoteProviderKeychain {
    // Fork-private Keychain service on Intel. A co-installed production Osaurus
    // on the same Mac (e.g. the dev box) uses "ai.osaurus.remote"; sharing it
    // means this build's save/delete could clobber the official app's keys —
    // exactly the bug that wiped a production key before. (The earlier Intel
    // isolation was reverted by the 9b79161b upstream sync; this restores it.
    // Reliability on Rosy is handled by upstream's non-interactive Keychain
    // access, so we keep using the Keychain, just under a private service.)
    #if OSAURUS_INTEL
    private static let service = "ai.osaurus.remote.intel"
    #else
    private static let service = "ai.osaurus.remote"
    #endif

    public static func runOffCooperativeExecutor<T: Sendable>(
        _ operation: @escaping @Sendable () -> T
    ) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: operation())
            }
        }
    }

    // MARK: - API Key Management

    /// Strip surrounding whitespace and every control character from a pasted
    /// key (#3810). A key carrying one (a trailing newline is common) can't be
    /// sent as an HTTP header, so the auth header would be dropped and the
    /// provider would answer 401.
    public static func normalizedAPIKey(_ apiKey: String) -> String {
        let scalars = apiKey.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Save an API key for a provider ID
    @discardableResult
    public static func saveAPIKey(_ apiKey: String, for providerId: UUID) -> Bool {
        let account = "\(providerId.uuidString).apiKey"
        guard let keyData = normalizedAPIKey(apiKey).data(using: .utf8) else { return false }
        if KeychainQueryHelpers.disablesKeychainForProcess { return false }

        // Delete any existing key first
        deleteAPIKey(for: providerId)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    /// Retrieve an API key for a provider ID
    public static func getAPIKey(for providerId: UUID) -> String? {
        readAPIKey(for: providerId).key
    }

    private static func readAPIKey(for providerId: UUID) -> (key: String?, status: OSStatus) {
        let account = "\(providerId.uuidString).apiKey"
        if KeychainQueryHelpers.disablesKeychainForProcess { return (nil, errSecItemNotFound) }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
            kSecUseAuthenticationContext as String: KeychainQueryHelpers.nonInteractiveContext(),
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        // Normalized on read too, for keys saved before normalization.
        guard status == errSecSuccess,
            let data = result as? Data,
            let apiKey = String(data: data, encoding: .utf8).map(normalizedAPIKey)
        else {
            // `errSecItemNotFound` is ordinary: no key has been saved yet.
            // Anything else means the item EXISTS but we could not read it —
            // typically the ACL not carrying across to a newly installed
            // binary. Because the query above sets `kSecUseAuthenticationUISkip`
            // the system never prompts, so this failure is otherwise completely
            // invisible: the provider silently loses its Authorization header,
            // every /models probe 401s, and the UI just shows an empty model
            // list. Log it loudly so the next occurrence is diagnosable, and so
            // "no key stored" is distinguishable from "key locked away".
            if status != errSecItemNotFound {
                NSLog(
                    "[RemoteProviderKeychain] Could not read API key for %@ — OSStatus %d. "
                        + "The item exists but is not readable by this build; re-saving the key "
                        + "in Settings → Providers will re-authorize it.",
                    account, Int(status)
                )
            }
            return (nil, status)
        }

        return (apiKey, status)
    }

    /// Delete an API key for a provider ID
    @discardableResult
    public static func deleteAPIKey(for providerId: UUID) -> Bool {
        let account = "\(providerId.uuidString).apiKey"
        if KeychainQueryHelpers.disablesKeychainForProcess { return true }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
        ]

        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// Check if an API key exists for a provider ID
    /// Upstream's typed availability: a locked or unreadable item is
    /// `.unavailable`, not "no key saved" (#3810).
    public static func apiKeyAvailability(for providerId: UUID) -> SecretAvailability {
        if KeychainQueryHelpers.disablesKeychainForProcess { return .absent }
        let read = readAPIKey(for: providerId)
        if read.key != nil { return .present }
        switch read.status {
        case errSecItemNotFound: return .absent
        case errSecSuccess: return .corrupt
        default: return .unavailable
        }
    }

    public static func oauthTokensAvailability(for providerId: UUID) -> SecretAvailability {
        if KeychainQueryHelpers.disablesKeychainForProcess { return .absent }
        return getOAuthTokens(for: providerId) != nil ? .present : .absent
    }

    public static func hasAPIKey(for providerId: UUID) -> Bool {
        return getAPIKey(for: providerId) != nil
    }

    // MARK: - OAuth Token Management

    @discardableResult
    public static func saveOAuthTokens(_ tokens: RemoteProviderOAuthTokens, for providerId: UUID) -> Bool {
        let account = "\(providerId.uuidString).oauth.tokens"
        guard let tokenData = try? JSONEncoder().encode(tokens) else { return false }
        if KeychainQueryHelpers.disablesKeychainForProcess { return false }

        deleteOAuthTokens(for: providerId)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
            kSecValueData as String: tokenData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    @discardableResult
    public static func saveOAuthTokensOffMainActor(_ tokens: RemoteProviderOAuthTokens, for providerId: UUID) async
        -> Bool
    {
        await runOffCooperativeExecutor {
            saveOAuthTokens(tokens, for: providerId)
        }
    }

    /// Test seam: tests answer OAuth token reads from memory instead of
    /// writing fake tokens into the real keychain (tests run with
    /// `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`). Production leaves it nil.
    nonisolated(unsafe) static var oauthTokensAccessorOverride: ((UUID) -> RemoteProviderOAuthTokens?)?

    public static func getOAuthTokens(for providerId: UUID) -> RemoteProviderOAuthTokens? {
        if let override = oauthTokensAccessorOverride { return override(providerId) }
        let account = "\(providerId.uuidString).oauth.tokens"
        if KeychainQueryHelpers.disablesKeychainForProcess { return nil }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
            kSecUseAuthenticationContext as String: KeychainQueryHelpers.nonInteractiveContext(),
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
            let data = result as? Data,
            let tokens = try? JSONDecoder().decode(RemoteProviderOAuthTokens.self, from: data)
        else {
            return nil
        }

        return tokens
    }

    @discardableResult
    public static func deleteOAuthTokens(for providerId: UUID) -> Bool {
        let account = "\(providerId.uuidString).oauth.tokens"
        if KeychainQueryHelpers.disablesKeychainForProcess { return true }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
        ]

        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    public static func hasOAuthTokens(for providerId: UUID) -> Bool {
        getOAuthTokens(for: providerId) != nil
    }

    // MARK: - Header Secret Management

    /// Save a secret header value for a provider
    @discardableResult
    public static func saveHeaderSecret(_ value: String, key: String, for providerId: UUID) -> Bool {
        let account = "\(providerId.uuidString).header.\(key)"
        guard let valueData = value.data(using: .utf8) else { return false }
        if KeychainQueryHelpers.disablesKeychainForProcess { return false }

        // Delete any existing value first
        deleteHeaderSecret(key: key, for: providerId)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
            kSecValueData as String: valueData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    /// Retrieve a secret header value for a provider
    public static func getHeaderSecret(key: String, for providerId: UUID) -> String? {
        let account = "\(providerId.uuidString).header.\(key)"
        if KeychainQueryHelpers.disablesKeychainForProcess { return nil }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
            kSecUseAuthenticationContext as String: KeychainQueryHelpers.nonInteractiveContext(),
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
            let data = result as? Data,
            let value = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return value
    }

    /// Delete a secret header value for a provider
    @discardableResult
    public static func deleteHeaderSecret(key: String, for providerId: UUID) -> Bool {
        let account = "\(providerId.uuidString).header.\(key)"
        if KeychainQueryHelpers.disablesKeychainForProcess { return true }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecAttrAccount as String: account,
        ]

        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// Delete all secrets for a provider (API key + all header secrets)
    public static func deleteAllSecrets(for providerId: UUID) {
        if KeychainQueryHelpers.disablesKeychainForProcess { return }
        // Delete API key
        deleteAPIKey(for: providerId)
        deleteOAuthTokens(for: providerId)

        // Delete all header secrets by querying with prefix
        let accountPrefix = "\(providerId.uuidString)."

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SpaceKeychainScope.service(service),
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
            kSecUseAuthenticationContext as String: KeychainQueryHelpers.nonInteractiveContext(),
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
            let items = result as? [[String: Any]]
        else {
            return
        }

        for item in items {
            if let account = item[kSecAttrAccount as String] as? String,
                account.hasPrefix(accountPrefix)
            {
                let deleteQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: SpaceKeychainScope.service(service),
                    kSecAttrAccount as String: account,
                ]
                SecItemDelete(deleteQuery as CFDictionary)
            }
        }
    }
}
