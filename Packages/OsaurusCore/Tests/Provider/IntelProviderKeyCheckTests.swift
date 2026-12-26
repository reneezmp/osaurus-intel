//
//  IntelProviderKeyCheckTests.swift
//  OsaurusCoreTests
//
//  #3810: a provider with no usable key must not look connected. Injected
//  transport only; the keychain is disabled and nothing reaches a provider.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel provider key check (#3810)", .serialized)
struct IntelProviderKeyCheckTests {
    private static func provider(
        host: String, auth: RemoteProviderAuthType, headers: [String: String] = [:]
    ) -> RemoteProvider {
        RemoteProvider(
            name: "Key \(host)", host: host, providerProtocol: .https, port: nil, basePath: "/api/v1",
            customHeaders: headers, authType: auth, providerType: .openaiLegacy, enabled: true,
            autoConnect: false, timeout: 5)
    }

    /// `/models` answers like OpenRouter (public); `/key` needs "Bearer good".
    private static let publicModels: IntelProviderDiscoveryExtras.Transport = { request in
        let checksKey = request.url?.lastPathComponent == "key"
        let good = request.value(forHTTPHeaderField: "Authorization") == "Bearer good"
        let status = checksKey && !good ? 401 : 200
        let body = status == 401 ? #"{"error":{"message":"No auth credentials found"}}"# : #"{"data":[{"id":"m1"}]}"#
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
        return (Data(body.utf8), response)
    }

    /// Adds the provider, refreshes it through the fixture, runs `body`.
    @MainActor
    private static func withRefreshed(
        _ provider: RemoteProvider, _ body: (RemoteProviderManager) throws -> Void
    ) async throws {
        let manager = RemoteProviderManager.shared
        let transport = manager.discoveryTransport
        manager.discoveryTransport = publicModels
        manager.addProvider(provider, apiKey: nil)
        await manager.refreshModels(for: provider.id)
        // `addProvider` starts its own refresh: let it end on the fixture too.
        try? await Task.sleep(nanoseconds: 200_000_000)
        defer {
            manager.removeProvider(id: provider.id)
            manager.discoveryTransport = transport
        }
        try body(manager)
    }

    @MainActor
    private static func state(of provider: RemoteProvider) async throws -> RemoteProviderState? {
        var state: RemoteProviderState?
        try await withRefreshed(provider) { state = $0.providerStates[provider.id] }
        return state
    }

    @Test @MainActor func noKeyIsNotConnected() async throws {
        let state = try #require(try await Self.state(of: Self.provider(host: "openrouter.ai", auth: .apiKey)))
        #expect(!state.isConnected && state.requiresAuth && state.discoveredModels.isEmpty)
        #expect(state.lastError?.contains("No API key is saved") == true)
    }

    @Test @MainActor func aRejectedOpenRouterKeyIsNotConnected() async throws {
        let provider = Self.provider(host: "openrouter.ai", auth: .apiKey, headers: ["Authorization": "Bearer bad"])
        let state = try #require(try await Self.state(of: provider))
        #expect(!state.isConnected && state.requiresAuth)
        #expect(state.lastError?.contains("Authentication failed") == true)
    }

    @Test @MainActor func aGoodKeyAndKeylessServersStillConnect() async throws {
        for provider in [
            Self.provider(host: "openrouter.ai", auth: .apiKey, headers: ["Authorization": "Bearer good"]),
            Self.provider(host: "localhost", auth: .none),
            Self.provider(host: "custom.invalid", auth: .none),
        ] {
            let state = try #require(try await Self.state(of: provider))
            #expect(state.isConnected && !state.requiresAuth && state.discoveredModels == ["m1"])
        }
    }

    @Test @MainActor func aChat401MarksOnlyAnAPIKeyProviderAndKeepsItsModels() async throws {
        let keyed = Self.provider(host: "custom.invalid", auth: .apiKey, headers: ["Authorization": "Bearer good"])
        try await Self.withRefreshed(keyed) { manager in
            #expect(manager.providerStates[keyed.id]?.isConnected == true)
            manager.handleAPIKeyAuthFailure(providerId: keyed.id, detail: "bad key")
            let state = try #require(manager.providerStates[keyed.id])
            #expect(!state.isConnected && state.requiresAuth && state.discoveredModels == ["m1"])
            #expect(state.lastError?.contains("bad key") == true)
        }
        let keyless = Self.provider(host: "custom.invalid", auth: .none)
        try await Self.withRefreshed(keyless) { manager in
            manager.handleAPIKeyAuthFailure(providerId: keyless.id, detail: "bad key")
            #expect(manager.providerStates[keyless.id]?.isConnected == true)
        }
    }

    @Test @MainActor func aLockedKeychainIsTemporaryAndNotAMissingKey() {
        let locked = IntelProviderCredentialCheck.connectError(providerName: "P", availability: .unavailable)
        #expect(locked == .apiKeyUnavailable(providerName: "P"))
        #expect(!locked.requiresCredentialFix)
        #expect(RemoteProviderManager.isTransientConnectError(locked))
        #expect(
            IntelProviderCredentialCheck.connectError(providerName: "P", availability: .absent)
                == .missingAPIKey(providerName: "P"))
    }

    @Test func pastedKeysLoseControlCharacters() {
        #expect(RemoteProviderKeychain.normalizedAPIKey("  sk-abc\r\n\u{01}\t ") == "sk-abc")
    }
}
