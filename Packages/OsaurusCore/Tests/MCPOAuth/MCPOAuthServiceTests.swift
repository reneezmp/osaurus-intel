//
//  MCPOAuthServiceTests.swift
//  osaurusTests
//
//  Pure helpers for the MCP OAuth orchestration service:
//    - authorizationURL parameter shape (PKCE + state + resource indicator)
//    - scope resolution precedence
//    - token-response parsing (with/without expires_in, with/without refresh_token)
//    - refresh-token rotation behavior
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("MCP OAuth service helpers")
struct MCPOAuthServiceTests {
    @Test func authorizationURLContainsRequiredParameters() {
        let url = MCPOAuthService.authorizationURL(
            authorizationEndpoint: URL(string: "https://auth.example.com/authorize")!,
            clientId: "client_abc",
            redirectURI: "http://127.0.0.1:54321/callback",
            codeChallenge: "challenge",
            state: "state-hex",
            scopes: ["openid", "offline_access"],
            resource: "https://mcp.example.com/mcp"
        )
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        #expect(params["response_type"] == "code")
        #expect(params["client_id"] == "client_abc")
        #expect(params["redirect_uri"] == "http://127.0.0.1:54321/callback")
        #expect(params["code_challenge"] == "challenge")
        #expect(params["code_challenge_method"] == "S256")
        #expect(params["state"] == "state-hex")
        #expect(params["scope"] == "openid offline_access")
        // RFC 8707 — must be present on every authorize request.
        #expect(params["resource"] == "https://mcp.example.com/mcp")
    }

    @Test func authorizationURLOmitsResourceWhenNil() {
        let url = MCPOAuthService.authorizationURL(
            authorizationEndpoint: URL(string: "https://auth.example.com/authorize")!,
            clientId: "c",
            redirectURI: "http://127.0.0.1:1/callback",
            codeChallenge: "c",
            state: "s",
            scopes: [],
            resource: nil
        )
        let params = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { $0.name }
        #expect(!params.contains("resource"))
        #expect(!params.contains("scope"))
    }

    @Test func parseTokenResponseHandlesFullPayload() throws {
        let json = """
            {
              "access_token": "AT",
              "refresh_token": "RT",
              "expires_in": 3600,
              "scope": "read write"
            }
            """
        let parsed = try MCPOAuthService.parseTokenResponse(Data(json.utf8))
        #expect(parsed.accessToken == "AT")
        #expect(parsed.refreshToken == "RT")
        #expect(parsed.scope == "read write")
        // 3600s ahead of "now", with sub-second timing slack.
        #expect(abs(parsed.expiresAt.timeIntervalSinceNow - 3600) < 5)
    }

    @Test func parseTokenResponseDefaultsExpiry() throws {
        // Some servers omit expires_in. We must still pick a sensible default so the
        // refresh-before-connect path eventually fires.
        let json = #"{"access_token":"AT","refresh_token":"RT"}"#
        let parsed = try MCPOAuthService.parseTokenResponse(Data(json.utf8))
        #expect(parsed.accessToken == "AT")
        #expect(parsed.refreshToken == "RT")
        #expect(parsed.expiresAt > Date().addingTimeInterval(60))
    }

    @Test func parseTokenResponseRejectsMissingAccessToken() {
        #expect(throws: MCPOAuthError.self) {
            _ = try MCPOAuthService.parseTokenResponse(Data(#"{"refresh_token":"x"}"#.utf8))
        }
    }

    @Test func resolveScopesPrefersHintOverEverything() {
        let provider = MCPProvider(name: "p", url: "https://x", authType: .oauth)
        let prm = makePRM(scopes: ["prm-scope"])
        let asm = makeASM(scopes: ["asm-scope"])
        let hint = MCPBearerChallenge(scope: "hint-a hint-b")

        let resolved = MCPOAuthService.resolveScopes(provider: provider, prm: prm, asm: asm, hint: hint)
        #expect(resolved == ["hint-a", "hint-b"])
    }

    @Test func resolveScopesFallsBackToProviderThenPRMThenASMThenDefault() {
        let prm = makePRM(scopes: ["prm-only"])
        let asm = makeASM(scopes: ["asm-only"])

        let withSaved = MCPProvider(
            name: "p",
            url: "https://x",
            authType: .oauth,
            oauth: MCPOAuthConfig(scopes: ["saved"])
        )
        #expect(MCPOAuthService.resolveScopes(provider: withSaved, prm: prm, asm: asm, hint: nil) == ["saved"])

        let withPRM = MCPProvider(name: "p", url: "https://x", authType: .oauth)
        #expect(MCPOAuthService.resolveScopes(provider: withPRM, prm: prm, asm: asm, hint: nil) == ["prm-only"])

        let withASMOnly = MCPProvider(name: "p", url: "https://x", authType: .oauth)
        let asmOnlyPRM = makePRM(scopes: nil)
        #expect(
            MCPOAuthService.resolveScopes(provider: withASMOnly, prm: asmOnlyPRM, asm: asm, hint: nil) == ["asm-only"]
        )

        let bare = MCPProvider(name: "p", url: "https://x", authType: .oauth)
        let emptyPRM = makePRM(scopes: nil)
        let emptyASM = makeASM(scopes: nil)
        #expect(
            MCPOAuthService.resolveScopes(provider: bare, prm: emptyPRM, asm: emptyASM, hint: nil)
                == MCPOAuthService.defaultScopes
        )
    }

    @Test func refreshTokenRotationKeepsExistingRefreshTokenWhenServerOmitsIt() async throws {
        var capturedForm: [String: String]?
        MCPOAuthService.tokenRequestOverride = { _, form in
            capturedForm = form
            // Simulate Notion-style omission of refresh_token on rotation.
            return MCPOAuthService.ParsedTokenResponse(
                accessToken: "AT2",
                refreshToken: nil,
                expiresAt: Date().addingTimeInterval(3600),
                scope: "read"
            )
        }
        defer { MCPOAuthService.tokenRequestOverride = nil }

        let provider = MCPProvider(
            name: "p",
            url: "https://mcp.example.com/mcp",
            authType: .oauth,
            oauth: MCPOAuthConfig(
                clientId: "client_abc",
                scopes: ["read"],
                resource: "https://mcp.example.com/mcp",
                tokenEndpoint: "https://auth.example.com/token"
            )
        )
        let original = MCPOAuthTokens(
            accessToken: "AT1",
            refreshToken: "RT1",
            expiresAt: Date().addingTimeInterval(-10),
            scope: "read"
        )

        let refreshed = try await MCPOAuthService.refresh(provider: provider, tokens: original, persist: false)
        #expect(refreshed.accessToken == "AT2")
        // RFC 6749 §6: when the server omits a new refresh_token, keep the old one.
        #expect(refreshed.refreshToken == "RT1")
        // The form must include grant_type=refresh_token + client_id + resource.
        #expect(capturedForm?["grant_type"] == "refresh_token")
        #expect(capturedForm?["client_id"] == "client_abc")
        #expect(capturedForm?["refresh_token"] == "RT1")
        #expect(capturedForm?["resource"] == "https://mcp.example.com/mcp")
        #expect(capturedForm?["scope"] == nil)
    }

    @Test func offlineAccessParametersForGoogleAndDropbox() {
        let googleAuth = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        #expect(
            MCPOAuthService.offlineAccessParameters(
                for: googleAuth,
                grantTypesSupported: ["authorization_code", "refresh_token"]
            ) == ["access_type": "offline", "prompt": "consent"]
        )
        #expect(
            MCPOAuthService.offlineAccessParameters(
                for: googleAuth,
                grantTypesSupported: ["authorization_code"]
            ).isEmpty
        )

        let dropboxAuth = URL(string: "https://www.dropbox.com/oauth2/authorize")!
        #expect(
            MCPOAuthService.offlineAccessParameters(
                for: dropboxAuth,
                grantTypesSupported: ["authorization_code", "refresh_token"]
            ) == ["token_access_type": "offline"]
        )

        let genericAuth = URL(string: "https://auth.example.com/authorize")!
        #expect(MCPOAuthService.offlineAccessParameters(for: genericAuth).isEmpty)
    }

    @Test func authorizationURLIncludesExtraParametersWithoutDuplicatingExistingOnes() {
        let googleURL = MCPOAuthService.authorizationURL(
            authorizationEndpoint: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            clientId: "google-client",
            redirectURI: "http://127.0.0.1:33267/callback",
            codeChallenge: "challenge",
            state: "state-hex",
            scopes: ["https://www.googleapis.com/auth/drive"],
            resource: "https://drivemcp.googleapis.com/mcp/v1",
            extraParameters: MCPOAuthService.offlineAccessParameters(
                for: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            )
        )
        let googleItems = URLComponents(url: googleURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let googleParams = Dictionary(uniqueKeysWithValues: googleItems.map { ($0.name, $0.value ?? "") })
        #expect(googleParams["access_type"] == "offline")
        #expect(googleParams["prompt"] == "consent")
        #expect(googleParams["resource"] == "https://drivemcp.googleapis.com/mcp/v1")

        let customEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?prompt=select_account")!
        let customURL = MCPOAuthService.authorizationURL(
            authorizationEndpoint: customEndpoint,
            clientId: "google-client",
            redirectURI: "http://127.0.0.1:33267/callback",
            codeChallenge: "challenge",
            state: "state-hex",
            scopes: [],
            resource: nil,
            extraParameters: ["access_type": "offline", "prompt": "consent"]
        )
        let customItems = URLComponents(url: customURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let promptItems = customItems.filter { $0.name == "prompt" }
        #expect(promptItems.count == 1)
        #expect(promptItems.first?.value == "select_account")
        #expect(customItems.first { $0.name == "access_type" }?.value == "offline")
    }

    @Test func parseTokenResponseTreatsEmptyRefreshTokenAsNil() throws {
        let json = #"{"access_token":"AT","refresh_token":"","expires_in":3600}"#
        let parsed = try MCPOAuthService.parseTokenResponse(Data(json.utf8))
        #expect(parsed.accessToken == "AT")
        #expect(parsed.refreshToken == nil)
    }

    @Test func manualMetadataPreservesClientSecretBasicFlag() {
        let serverURL = URL(string: "https://mcp.example.com/mcp")!
        let config = MCPOAuthConfig(
            clientId: "cid",
            issuer: "https://auth.example.com",
            authorizationEndpoint: "https://auth.example.com/authorize",
            tokenEndpoint: "https://auth.example.com/token",
            clientSecretBasic: true
        )
        let pair = MCPOAuthService.manualMetadata(from: config, serverURL: serverURL)
        #expect(MCPOAuthService.usesClientSecretBasic(pair?.1.tokenEndpointAuthMethodsSupported) == true)
    }

    @Test func refreshFailsWhenNoRefreshTokenSaved() async {
        let provider = MCPProvider(
            name: "p",
            url: "https://mcp.example.com/mcp",
            authType: .oauth,
            oauth: MCPOAuthConfig(
                clientId: "client_abc",
                tokenEndpoint: "https://auth.example.com/token"
            )
        )
        let tokens = MCPOAuthTokens(
            accessToken: "AT",
            refreshToken: nil,
            expiresAt: Date(),
            scope: nil
        )
        await #expect(throws: MCPOAuthError.self) {
            _ = try await MCPOAuthService.refresh(provider: provider, tokens: tokens, persist: false)
        }
    }

    // MARK: - Errors inside a 2xx body (#3366)

    @Test func tokenErrorsInA200BodyAreReported() {
        for (body, code) in [
            (#"{"error":"invalid_grant","error_description":"Token expired"}"#, "invalid_grant"),
            (#"{"ok":false,"error":"invalid_code"}"#, "invalid_code"),
            (#"{"ok":false}"#, "unknown_error"),
        ] {
            do {
                _ = try MCPOAuthService.parseTokenResponse(Data(body.utf8))
                Issue.record("expected a token error for \(body)")
            } catch let MCPOAuthError.tokenError(error, description) {
                #expect(error == code)
                #expect(
                    MCPOAuthError.tokenError(error: error, description: description)
                        .errorDescription?.contains(code) == true)
            } catch {
                Issue.record("unexpected error \(error)")
            }
        }
        #expect(MCPOAuthService.isPermanentAuthFailure(MCPOAuthError.tokenError(error: "invalid_grant", description: nil)))
        #expect(!MCPOAuthService.isPermanentAuthFailure(MCPOAuthError.tokenError(error: "invalid_code", description: nil)))
    }

    @Test func statedExpiryIsKeptApartFromTheDefault() throws {
        let stated = try MCPOAuthService.parseTokenResponse(Data(#"{"access_token":"a","expires_in":120}"#.utf8))
        #expect(stated.expiresIn == 120)
        let unstated = try MCPOAuthService.parseTokenResponse(Data(#"{"ok":true,"access_token":"a"}"#.utf8))
        #expect(unstated.expiresIn == nil)
        #expect(unstated.expiresAt > Date().addingTimeInterval(3000))
    }

    @Test func tokenRequestIsFormEncodedUnlessJSONIsAsked() throws {
        let url = URL(string: "https://auth.example.com/token")!
        let form = MCPOAuthService.tokenURLRequest(url: url, form: ["grant_type": "refresh_token"])
        #expect(form.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(form.httpBody.map { String(decoding: $0, as: UTF8.self) } == "grant_type=refresh_token")
        let json = MCPOAuthService.tokenURLRequest(
            url: url, form: ["grant_type": "refresh_token"], basicCredentials: ("id", "secret"), json: true)
        #expect(json.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(json.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
        #expect(json.httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"grant_type":"refresh_token"}"#)
    }

    // MARK: - Helpers

    private func makePRM(scopes: [String]?) -> MCPProtectedResourceMetadata {
        let payload: [String: Any] = [
            "resource": "https://mcp.example.com/mcp",
            "authorization_servers": ["https://auth.example.com"],
            "scopes_supported": scopes ?? [],
        ]
        let data = try! JSONSerialization.data(withJSONObject: payload)
        return try! JSONDecoder().decode(MCPProtectedResourceMetadata.self, from: data)
    }

    private func makeASM(scopes: [String]?) -> MCPAuthorizationServerMetadata {
        var payload: [String: Any] = [
            "issuer": "https://auth.example.com",
            "authorization_endpoint": "https://auth.example.com/authorize",
            "token_endpoint": "https://auth.example.com/token",
        ]
        if let scopes { payload["scopes_supported"] = scopes }
        let data = try! JSONSerialization.data(withJSONObject: payload)
        return try! JSONDecoder().decode(MCPAuthorizationServerMetadata.self, from: data)
    }

    @Test func basicClientAuthKeepsSecretOutOfForm() async throws {
        let recorder = TokenFormRecorder()
        MCPOAuthService.tokenRequestOverride = { _, form in
            await recorder.record(form)
            return .init(accessToken: "at", refreshToken: nil, expiresAt: Date().addingTimeInterval(60), scope: nil)
        }
        defer { MCPOAuthService.tokenRequestOverride = nil }

        _ = try await MCPOAuthService.exchangeAuthorizationCode(
            tokenURL: URL(string: "https://auth.example.com/token")!,
            clientId: "id",
            clientSecret: "secret",
            clientSecretBasic: true,
            code: "c",
            verifier: "v",
            redirectURI: "http://127.0.0.1:33267/callback",
            resource: nil
        )
        let form = await recorder.forms.last
        #expect(form?["client_secret"] == nil)
        #expect(form?["client_id"] == "id")
    }
}

private actor TokenFormRecorder {
    var forms: [[String: String]] = []
    func record(_ form: [String: String]) { forms.append(form) }
}
