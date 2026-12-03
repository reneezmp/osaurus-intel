import Foundation
import XCTest

@testable import OsaurusCLICore

final class AgentCommandTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("agent-cli-\(UUID())")
        StubURLProtocol.requests = []
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func server(token: String? = nil) -> LocalServerClient {
        let store = CLITokenStore(fileURL: directory.appendingPathComponent("token"))
        if let token { try? store.save(token) }
        return LocalServerClient(
            port: 1337, accessKey: nil, commandLabel: "agent", tokenStore: store, interactive: false,
            session: StubURLProtocol.session())
    }

    private func sse(_ chunks: [Any]) -> Data {
        var text = ": ping\n\n"
        for chunk in chunks {
            let json = String(decoding: try! JSONSerialization.data(withJSONObject: chunk), as: UTF8.self)
            text += "data: \(json)\n\n"
        }
        return Data((text + "data: [DONE]\n\n").utf8)
    }

    nonisolated(unsafe) private static let agents: [String: Any] = [
        "agents": [
            ["id": "00000000-0000-0000-0000-000000000001", "name": "Osaurus", "is_built_in": true],
            [
                "id": "AAAAAAAA-0000-0000-0000-000000000002", "name": "Code Reviewer",
                "effective_model": "qwen3", "description": "Reviews diffs",
            ],
        ]
    ]

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    private func body(of request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody ?? request.httpBodyStream.map(Self.readAll))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Parsing

    func testParsesRun() throws {
        XCTAssertEqual(
            try AgentCommand.parse(["run", "Code Reviewer", "-p", "hi", "--session", "work-1", "--json"]),
            .run(.init(agent: "Code Reviewer", prompt: "hi", session: "work-1", json: true)))
        XCTAssertEqual(try AgentCommand.parse(["list", "--json"]), .list(json: true))
        XCTAssertEqual(try AgentCommand.parse(["--help"]), .help)
        XCTAssertThrowsError(try AgentCommand.parse(["run"]))
        XCTAssertThrowsError(try AgentCommand.parse(["run", "x", "unquoted", "prompt"]))
        XCTAssertThrowsError(try AgentCommand.parse(["run", "x", "--session", "../etc"]))
        XCTAssertThrowsError(try AgentCommand.parse(["list", "-p", "x"]))
    }

    func testPipedInputFollowsThePrompt() {
        XCTAssertEqual(AgentCommand.combinedPrompt("Review this", piped: "diff\n"), "Review this\n\ndiff")
        XCTAssertEqual(AgentCommand.combinedPrompt(nil, piped: "only stdin"), "only stdin")
        XCTAssertEqual(AgentCommand.combinedPrompt("just -p", piped: "  \n"), "just -p")
    }

    func testResolvesAgents() {
        let agents = (Self.agents["agents"] as! [[String: Any]]).compactMap(AgentSummary.init)
        for query in ["default", "osaurus", "code reviewer", "code-reviewer", "aaaaaaaa-0000-0000-0000-000000000002"] {
            guard case .found = AgentSummary.resolve(query, in: agents) else { return XCTFail(query) }
        }
        XCTAssertEqual(AgentSummary.resolve("nobody", in: agents), .notFound)
        XCTAssertEqual(agents[1].model, "qwen3")
    }

    func testListingMarksOnlyTheAgentThatDefaultPicks() {
        let osaurus = AgentSummary(["id": "1", "name": "Osaurus", "is_built_in": true])!
        let architect = AgentSummary(["id": "2", "name": "Architect", "is_built_in": true, "effective_model": "foundation"])!
        XCTAssertEqual(AgentCommand.describe(osaurus, isDefault: true), "Osaurus  (default)")
        XCTAssertEqual(AgentCommand.describe(architect, isDefault: false), "Architect  (built-in)  [foundation]")
    }

    // MARK: Stream

    func testStreamParserReadsTextToolsErrorsAndDone() {
        XCTAssertEqual(AgentStreamParser.parse(line: ": ping"), [])
        XCTAssertEqual(AgentStreamParser.parse(line: "data: [DONE]"), [.done])
        XCTAssertEqual(
            AgentStreamParser.parse(line: #"data: {"choices":[{"index":0,"delta":{"content":"Hi"}}]}"#), [.text("Hi")])
        XCTAssertEqual(
            AgentStreamParser.parse(line: #"data: {"choices":[{"index":0,"delta":{"reasoning_content":"hmm"}}]}"#), [])
        XCTAssertEqual(
            AgentStreamParser.parse(
                line: #"data: {"choices":[],"osaurus_agent_tool":{"phase":"started","name":"web_fetch","call_id":"1","label":"Fetch page"}}"#),
            [.toolStarted(name: "web_fetch", label: "Fetch page")])
        XCTAssertEqual(
            AgentStreamParser.parse(line: #"data: {"error":{"message":"Model unavailable","type":"x"}}"#),
            [.error("Model unavailable")])
        XCTAssertTrue(
            AgentStreamParser.isApprovalRefusal(
                "Tool 'web_fetch' requires interactive approval in the Osaurus app. Enable auto-approve…"))
        XCTAssertEqual(
            AgentStreamParser.errorMessage(#"{"ok":false,"message":"Not found"}"#), "Not found")
    }

    func testRunStreamsTheAnswerAndKeepsTheSession() async throws {
        let reviewerID = "AAAAAAAA-0000-0000-0000-000000000002"
        StubURLProtocol.handler = { request in
            if request.url!.path == "/agents" {
                return (200, try! JSONSerialization.data(withJSONObject: Self.agents))
            }
            return (
                200,
                self.sse([
                    ["choices": [["index": 0, "delta": ["role": "assistant", "content": ""]]]],
                    ["choices": [], "osaurus_agent_tool": ["phase": "started", "name": "web_fetch", "call_id": "1"]],
                    [
                        "choices": [],
                        "osaurus_agent_tool": [
                            "phase": "completed", "name": "web_fetch", "call_id": "1", "is_error": true,
                            "result": "Tool 'web_fetch' requires interactive approval in the Osaurus app.",
                        ],
                    ],
                    ["choices": [["index": 0, "delta": ["content": "Looks "]]]],
                    ["choices": [["index": 0, "delta": ["content": "good."]]]],
                ])
            )
        }
        let sessions = AgentSessionStore(directory: directory.appendingPathComponent("sessions"))
        let options = AgentCommand.RunOptions(agent: "code reviewer", prompt: "Review", session: "pr-9", json: true)
        let status = try await AgentCommand.run(options, server: server(), sessions: sessions)
        XCTAssertEqual(status, EXIT_SUCCESS)

        let run = try XCTUnwrap(StubURLProtocol.requests.first { $0.url!.path == "/agents/\(reviewerID)/run" })
        let sent = try body(of: run)
        XCTAssertEqual(sent["session_id"] as? String, "cli-pr-9")
        XCTAssertEqual((sent["messages"] as? [[String: Any]])?.last?["content"] as? String, "Review")
        XCTAssertNil(
            run.value(forHTTPHeaderField: "X-Osaurus-CLI-Approval-Session"),
            "terminal approvals are not on Intel: no approval session is ever sent")

        let saved = try XCTUnwrap(sessions.load("pr-9"))
        XCTAssertEqual(saved.agent, reviewerID)
        XCTAssertEqual(saved.messages.map(\.content), ["Review", "Looks good."])

        StubURLProtocol.requests = []
        let followUp = AgentCommand.RunOptions(agent: reviewerID, prompt: "And now?", session: "pr-9", json: true)
        _ = try await AgentCommand.run(followUp, server: server(), sessions: sessions)
        let second = try body(
            of: try XCTUnwrap(StubURLProtocol.requests.first { $0.url!.path.hasSuffix("/run") }))
        XCTAssertEqual(
            (second["messages"] as? [[String: Any]])?.compactMap { $0["content"] as? String },
            ["Review", "Looks good.", "And now?"])

        let other = AgentCommand.RunOptions(agent: "default", prompt: "x", session: "pr-9", json: true)
        do {
            _ = try await AgentCommand.run(other, server: server(), sessions: sessions)
            XCTFail("a session stays with its agent")
        } catch {}
    }

    func testAFailedRunExitsOneAndSavesNothing() async throws {
        StubURLProtocol.handler = { request in
            if request.url!.path == "/agents" {
                return (200, try! JSONSerialization.data(withJSONObject: Self.agents))
            }
            return (200, self.sse([["error": ["message": "No model is loaded.", "type": "x"]]]))
        }
        let sessions = AgentSessionStore(directory: directory.appendingPathComponent("sessions"))
        let options = AgentCommand.RunOptions(agent: "default", prompt: "hi", session: "s1", json: true)
        let status = try await AgentCommand.run(options, server: server(), sessions: sessions)
        XCTAssertEqual(status, EXIT_FAILURE)
        XCTAssertNil(sessions.load("s1"))
    }

    func testDeclinedNoteNamesTheToolsAndTheSetting() {
        let note = AgentCommand.declinedNote(["web_fetch", "web_fetch", "mail_send"])
        XCTAssertTrue(note.contains("mail_send, web_fetch"))
        XCTAssertTrue(note.contains("Tools & MCP → All Tools"))
    }

    func testIntelsRefusalWordingCountsAsDeclined() {
        XCTAssertTrue(
            AgentStreamParser.isApprovalRefusal(
                "it needs approval in the Osaurus app, which this caller can't give (set it to Auto in Tools to allow it)"
            ))
        XCTAssertFalse(AgentStreamParser.isApprovalRefusal("No such file"))
    }

    func testSessionIDs() {
        XCTAssertTrue(AgentSessionStore.isValidID("work-1.2_b"))
        XCTAssertFalse(AgentSessionStore.isValidID(".hidden"))
        XCTAssertFalse(AgentSessionStore.isValidID("a/b"))
        XCTAssertFalse(AgentSessionStore.isValidID(""))
    }
}
