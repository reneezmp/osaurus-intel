//
//  MCPCallTimeoutTests.swift
//  OsaurusCLITests
//
//  The `tools/call` budget of `osaurus mcp` (upstream #3366). Pure logic:
//  no server, no subprocess.
//

import Foundation
import Testing

@testable import OsaurusCLICore

@Suite("MCP call timeout")
struct MCPCallTimeoutTests {

    /// Long tools run inside one call; the old fixed 30 seconds cut them off.
    @Test func callTimeoutAllowsLongRunsAndHonorsTheOverride() {
        #expect(MCPCommand.callTimeout(environment: [:]) == 900)
        #expect(MCPCommand.callTimeout(environment: [MCPCommand.callTimeoutEnvironmentKey: "45"]) == 45)
        for bad in ["0", "-3", "soon"] {
            #expect(MCPCommand.callTimeout(environment: [MCPCommand.callTimeoutEnvironmentKey: bad]) == 900)
        }
        #expect(MCPCommand.callTimeoutEnvironmentKey == "OSAURUS_MCP_CALL_TIMEOUT")
    }

    @Test func proxyRequestCarriesItsTimeout() throws {
        let url = try #require(URL(string: "http://127.0.0.1:1/mcp/call"))
        let request = MCPCommand.makeProxyRequest(
            url: url, method: "POST", timeout: 900, credential: nil, environment: [:])
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 900)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }
}
