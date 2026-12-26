//
//  MCPAuthFailureProbeEndpointTests.swift
//  osaurusTests
//
//  #3813: the `tools/list` follow-up probe (upstream adds these to
//  MCPAuthFailureProbeTests, which this tree doesn't have).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("MCP auth failure probe endpoint")
struct MCPAuthFailureProbeEndpointTests {
    @Test func probeEndpointFollowsUpWithListToolsWhenInitializeReturns200() async {
        // Mirrors Google Workspace MCP (drivemcp.googleapis.com): `initialize`
        // answers HTTP 200 even with an expired token, and `tools/list` returns
        // HTTP 401 with `WWW-Authenticate: Bearer ..., error="invalid_token"`.
        let endpoint = URL(string: "https://drivemcp.googleapis.com/mcp/v1")!
        let recorder = ProbeRequestRecorder()

        let result = await MCPAuthFailureProbe.probeEndpoint(
            endpoint: endpoint,
            headers: ["Authorization": "Bearer expired-token"]
        ) { request in
            await recorder.record(request)
            let method = (request.httpBody.flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            })?["method"] as? String
            if method == "initialize" {
                let response = HTTPURLResponse(
                    url: endpoint,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Mcp-Session-Id": "sess-123"]
                )!
                return (Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8), response)
            }
            let response = HTTPURLResponse(
                url: endpoint,
                statusCode: 401,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "WWW-Authenticate": #"Bearer realm="https://accounts.google.com/", error="invalid_token""#
                ]
            )!
            return (Data("{}".utf8), response)
        }

        let requests = await recorder.requests
        #expect(requests.count == 2)
        #expect(requests[1].value(forHTTPHeaderField: "Mcp-Session-Id") == "sess-123")
        #expect(result?.statusCode == 401)
        #expect(result?.challenge?.error == "invalid_token")
        #expect(result?.sentAuthorization == true)
    }

    @Test func probeEndpointStopsAfterInitialize401() async {
        let endpoint = URL(string: "https://mcp.example.com/mcp")!
        let recorder = ProbeRequestRecorder()

        let result = await MCPAuthFailureProbe.probeEndpoint(
            endpoint: endpoint,
            headers: [:]
        ) { request in
            await recorder.record(request)
            let response = HTTPURLResponse(
                url: endpoint,
                statusCode: 401,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (Data(), response)
        }

        let requests = await recorder.requests
        #expect(requests.count == 1)
        #expect(result?.statusCode == 401)
        #expect(result?.sentAuthorization == false)
    }
}

private actor ProbeRequestRecorder {
    var requests: [URLRequest] = []
    func record(_ request: URLRequest) { requests.append(request) }
}
