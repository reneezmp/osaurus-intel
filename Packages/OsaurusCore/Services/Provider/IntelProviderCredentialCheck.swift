//
//  IntelProviderCredentialCheck.swift
//  osaurus
//
//  #3810: an API-key provider must not look connected when no usable key is
//  sent. OpenRouter's `/models` is public, so discovery alone proves nothing.
//  Upstream keeps these in `RemoteProviderManager` / `RemoteProviderService`,
//  which Intel doesn't compile.
//

import Foundation

enum RemoteProviderError: LocalizedError, Equatable {
    /// API-key auth is selected but no key is saved for the provider.
    case missingAPIKey(providerName: String)
    /// A key is saved but the Keychain refused to return it (locked, or the
    /// item belongs to a differently signed build). Retryable.
    case apiKeyUnavailable(providerName: String)
    /// A key is saved but produces no sendable auth header.
    case unsendableAPIKey(providerName: String)
    /// The provider rejected the credential (HTTP 401).
    case authenticationFailed(providerName: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let name):
            return L("No API key is saved for \(name). Re-enter it in Settings → Providers.")
        case .apiKeyUnavailable(let name):
            return L(
                "Couldn't read the saved API key for \(name) from the Keychain. Unlock the Keychain, or re-enter the key in Settings → Providers."
            )
        case .unsendableAPIKey(let name):
            return L(
                "The saved API key for \(name) contains characters that can't be sent. Re-enter it in Settings → Providers."
            )
        case .authenticationFailed(let name, let detail):
            let lead = L("Authentication failed for \(name). Check or re-enter the API key in Settings → Providers.")
            return detail.isEmpty ? lead : "\(lead) (\(detail))"
        }
    }

    /// True for errors that only a credential change can fix.
    var requiresCredentialFix: Bool {
        switch self {
        case .missingAPIKey, .unsendableAPIKey, .authenticationFailed: return true
        case .apiKeyUnavailable: return false
        }
    }
}

enum IntelProviderCredentialCheck {
    /// Header that carries the API key (see `RemoteProvider.resolvedHeaders`).
    static func apiKeyHeaderName(for providerType: RemoteProviderType) -> String {
        switch providerType {
        case .anthropic: return "x-api-key"
        case .gemini: return "x-goog-api-key"
        case .azureOpenAI: return "api-key"
        case .openaiLegacy, .openResponses, .openAICodex, .osaurus, .osaurusRouter: return "Authorization"
        }
    }

    /// Whether `headers` carry an auth header that will actually be sent.
    static func hasSendableAPIKeyHeader(_ headers: [String: String], providerType: RemoteProviderType) -> Bool {
        let authNames = [apiKeyHeaderName(for: providerType), "Authorization"]
        return headers.contains { name, value in
            authNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
                && !value.trimmingCharacters(in: .whitespaces).isEmpty
                && IntelProviderDiscoveryExtras.isSafeHeader(name: name, value: value)
        }
    }

    /// Why an API-key provider has no sendable auth header.
    static func connectError(providerName: String, availability: SecretAvailability) -> RemoteProviderError {
        switch availability {
        case .present: return .unsendableAPIKey(providerName: providerName)
        case .unavailable: return .apiKeyUnavailable(providerName: providerName)
        case .absent, .corrupt: return .missingAPIKey(providerName: providerName)
        }
    }

    static func isOpenRouter(_ provider: RemoteProvider) -> Bool {
        provider.host.lowercased().trimmingCharacters(in: .whitespaces)
            == OpenRouterOAuthService.Attribution.host
    }

    /// OpenRouter answers `/models` with or without a valid key, so the key is
    /// checked against `GET /key`, which requires one. Only 401/403 is
    /// evidence about the key; anything else is left to the chat path.
    static func validateOpenRouterKey(
        provider: RemoteProvider,
        providerName: String,
        headers: [String: String],
        transport: IntelProviderDiscoveryExtras.Transport
    ) async throws {
        guard let url = provider.url(for: "/key") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        for (name, value) in headers where IntelProviderDiscoveryExtras.isSafeHeader(name: name, value: value) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        guard let (data, response) = try? await transport(request),
            let http = response as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403
        else { return }
        throw RemoteProviderError.authenticationFailed(
            providerName: providerName,
            detail: ProviderDiagnosticRedactor.safe(
                IntelProviderDiscoveryExtras.discoveryErrorMessage(statusCode: http.statusCode, body: data),
                maxLength: 240))
    }
}
