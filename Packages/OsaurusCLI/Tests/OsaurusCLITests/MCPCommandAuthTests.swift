//
//  MCPCommandAuthTests.swift
//  osaurus
//
//  Tests the access-key plumbing used by the stdio MCP bridge before it
//  proxies to the local authenticated HTTP MCP endpoints.
//

import Foundation
import Testing

@testable import OsaurusCLICore

struct MCPCommandAuthTests {

    @Test func accessKeyFlagWinsOverEnvironment() {
        let credential = MCPCommand.resolvedAccessKey(
            args: ["--access-key", "osk-v1.flag.token"],
            environment: ["OSAURUS_MCP_ACCESS_KEY": "osk-v1.env.token"]
        )

        #expect(credential?.token == "osk-v1.flag.token")
        #expect(credential?.source == "--access-key")
    }

    @Test func inlineAccessKeyStripsBearerPrefix() {
        let credential = MCPCommand.resolvedAccessKey(
            args: ["--access-key=Bearer osk-v1.inline.token"],
            environment: [:]
        )

        #expect(credential?.token == "osk-v1.inline.token")
        #expect(credential?.source == "--access-key")
    }

    @Test func environmentAccessKeySupportsClaudeDesktopAuthorizationNames() {
        let credential = MCPCommand.resolvedAccessKey(
            args: [],
            environment: ["HTTP_AUTHORIZATION": "Bearer osk-v1.env.token"]
        )

        #expect(credential?.token == "osk-v1.env.token")
        #expect(credential?.source == "HTTP_AUTHORIZATION")
    }

    @Test func genericAuthorizationEnvironmentRequiresBearerValue() {
        let credential = MCPCommand.resolvedAccessKey(
            args: [],
            environment: ["AUTHORIZATION": "Basic not-an-osaurus-key"]
        )

        #expect(credential == nil)
    }

    @Test func proxyRequestAddsAuthorizationWhenCredentialExists() throws {
        let url = try #require(URL(string: "http://127.0.0.1:1337/mcp/tools"))
        let request = MCPCommand.makeProxyRequest(
            url: url,
            method: "GET",
            timeout: 5,
            credential: .init(token: "osk-v1.request.token", source: "test")
        )

        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer osk-v1.request.token")
    }

    @Test func proxyRequestLeavesAuthorizationEmptyWithoutCredential() throws {
        let url = try #require(URL(string: "http://127.0.0.1:1337/mcp/tools"))
        let request = MCPCommand.makeProxyRequest(
            url: url,
            method: "GET",
            timeout: 5,
            credential: nil
        )

        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    /// A chat turn's pass tells the server which agent is calling; without it
    /// the call runs unscoped. Literals match `HarnessGrantStore` in Core.
    @Test func proxyRequestForwardsTheBridgeGrant() throws {
        #expect(MCPCommand.bridgeGrantEnvironmentKey == "OSAURUS_MCP_BRIDGE_GRANT")
        #expect(MCPCommand.bridgeGrantHeaderName == "X-Osaurus-Bridge-Grant")
        let url = try #require(URL(string: "http://127.0.0.1:1337/mcp/call"))
        let granted = MCPCommand.makeProxyRequest(
            url: url, method: "POST", timeout: 5, credential: nil,
            environment: ["OSAURUS_MCP_BRIDGE_GRANT": "osh_test"])
        #expect(granted.value(forHTTPHeaderField: "X-Osaurus-Bridge-Grant") == "osh_test")
        for environment in [[:], ["OSAURUS_MCP_BRIDGE_GRANT": "  "]] as [[String: String]] {
            let plain = MCPCommand.makeProxyRequest(
                url: url, method: "POST", timeout: 5, credential: nil, environment: environment)
            #expect(plain.value(forHTTPHeaderField: "X-Osaurus-Bridge-Grant") == nil)
        }
    }
}
