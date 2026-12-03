import Foundation
import Testing

@testable import OsaurusCore

/// #3601: opt-in Thinking and Diagnostics for Markdown / PDF / Zip. Intel's
/// turn data keeps no prompt token counts or model load time, so diagnostics
/// cover stop reason, thinking and first-token latency, context exclusion and
/// tool call ids.
@MainActor
struct ChatSessionExporterDiagnosticsTests {
    private static let callId = "call_handoff_1"

    private static func session() -> ChatSessionData {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var assistant = ChatTurnData(
            id: UUID(),
            role: .assistant,
            content: "",
            toolCalls: [
                ToolCall(
                    id: callId,
                    type: "function",
                    function: ToolCallFunction(name: "architect_handoff", arguments: #"{"brief":"track prices"}"#)
                )
            ],
            thinking: "I'll route to architect_handoff.\n```json\n{\"unclosed\": true\n\n# Not a heading",
            createdAt: start.addingTimeInterval(1),
            timeToFirstToken: 0.8
        )
        assistant.thinkingDuration = 4.2
        assistant.terminalStopReason = "tool_calls"
        assistant.modelContextExcluded = true
        var last = ChatTurnData(id: UUID(), role: .assistant, content: "Set up and ready.", createdAt: start.addingTimeInterval(3))
        last.terminalStopReason = "stop"
        return ChatSessionData(
            title: "Price Tracker Setup",
            turns: [
                ChatTurnData(id: UUID(), role: .user, content: "Track prices for me.", createdAt: start),
                assistant,
                ChatTurnData(
                    id: UUID(), role: .tool, content: #"{"ok":true}"#, toolCallId: callId,
                    createdAt: start.addingTimeInterval(2)),
                last,
            ]
        )
    }

    private static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-export-diag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func defaultOptionsLeaveThinkingAndDiagnosticsOut() {
        let options = ChatExportOptions()
        #expect(!options.includeThinking)
        #expect(!options.includeDiagnostics)
        let md = ChatSessionExporter.markdown(for: Self.session())
        #expect(!md.contains("architect_handoff."))
        #expect(!md.contains("**Thinking"))
        #expect(!md.contains("_Diagnostics:_"))
        #expect(!md.contains(Self.callId))
        #expect(!md.contains("Result for"))
    }

    @Test func thinkingIsQuotedAboveTheTurn() throws {
        let md = ChatSessionExporter.markdown(
            for: Self.session(),
            options: ChatExportOptions(includeThinking: true)
        )
        #expect(md.contains("**Thinking (4.2s)**"))
        #expect(md.contains("> I'll route to architect_handoff."))
        // Every reasoning line stays inside the quote, so an unclosed fence
        // or a heading cannot change the rest of the document.
        #expect(md.contains("> ```json"))
        #expect(md.contains("> # Not a heading"))
        #expect(!md.contains("\n```json"))
        #expect(!md.contains("\n# Not a heading"))
        let thinkingIndex = try #require(md.range(of: "**Thinking (4.2s)**")).lowerBound
        let callIndex = try #require(md.range(of: "**Tool calls**")).lowerBound
        #expect(thinkingIndex < callIndex)
        #expect(!md.contains("_Diagnostics:_"))
        #expect(!md.contains(Self.callId))
    }

    @Test func diagnosticsPairToolResultsWithCalls() {
        let md = ChatSessionExporter.markdown(
            for: Self.session(),
            options: ChatExportOptions(includeDiagnostics: true)
        )
        #expect(md.contains("— id `\(Self.callId)`"))
        #expect(md.contains("Result for `\(Self.callId)`"))
        #expect(md.contains("stop reason: tool_calls"))
        #expect(md.contains("stop reason: stop"))
        #expect(md.contains("thinking: 4.2s"))
        #expect(md.contains("first token: 0.8s"))
        #expect(md.contains("excluded from model context"))
        #expect(!md.contains("> I'll route"))
        #expect(!md.contains("**Thinking**"))
    }

    @Test func pdfBodyCarriesTheSameContent() {
        let text = ChatSessionExporter.attributedMarkdown(
            for: Self.session(),
            options: ChatExportOptions(includeThinking: true, includeDiagnostics: true)
        ).string
        #expect(text.contains("Thinking (4.2s)"))
        #expect(text.contains("I'll route to architect_handoff."))
        #expect(text.contains("id=\(Self.callId)"))
        #expect(text.contains("Result for \(Self.callId)"))
        #expect(text.contains("Diagnostics: stop reason: tool_calls"))

        let plain = ChatSessionExporter.attributedMarkdown(for: Self.session(), options: ChatExportOptions()).string
        #expect(!plain.contains("I'll route"))
        #expect(!plain.contains("Diagnostics:"))
        #expect(!plain.contains(Self.callId))
    }

    @Test func fileWritersHonourTheToggles() async throws {
        let dir = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let on = ChatExportOptions(includeThinking: true, includeDiagnostics: true)

        let mdOn = dir.appendingPathComponent("on.md")
        try ChatSessionExporter.writeMarkdown(session: Self.session(), options: on, to: mdOn)
        let onText = try String(contentsOf: mdOn, encoding: .utf8)
        #expect(onText.contains("**Thinking (4.2s)**"))
        #expect(onText.contains(Self.callId))

        let mdOff = dir.appendingPathComponent("off.md")
        try ChatSessionExporter.writeMarkdown(session: Self.session(), to: mdOff)
        let offText = try String(contentsOf: mdOff, encoding: .utf8)
        #expect(!offText.contains("Thinking"))
        #expect(!offText.contains(Self.callId))

        let pdf = dir.appendingPathComponent("on.pdf")
        try ChatSessionExporter.writePDF(session: Self.session(), options: on, to: pdf)
        #expect(((try? Data(contentsOf: pdf))?.count ?? 0) > 100)

        let zip = dir.appendingPathComponent("on.zip")
        try await ChatSessionExporter.writeZip(session: Self.session(), options: on, to: zip)
        #expect(((try? Data(contentsOf: zip))?.count ?? 0) > 100)
    }

    @Test func legacySavedChoiceKeepsTimingFlags() throws {
        let legacy = #"{"includeTimestamps":true,"includeDeltas":false,"includeTokenUsage":true}"#
        let decoded = try JSONDecoder().decode(ChatExportOptions.self, from: Data(legacy.utf8))
        #expect(
            decoded
                == ChatExportOptions(includeTimestamps: true, includeDeltas: false, includeTokenUsage: true)
        )
        let roundTrip = try JSONDecoder().decode(
            ChatExportOptions.self,
            from: JSONEncoder().encode(ChatExportOptions(includeThinking: true, includeDiagnostics: true))
        )
        #expect(roundTrip.includeThinking)
        #expect(roundTrip.includeDiagnostics)
        #expect(!roundTrip.hasAnyTimingFlag)
    }

    @Test func hasAnyThinkingIgnoresWhitespace() {
        #expect(Self.session().hasAnyThinking)
        let blank = ChatSessionData(
            title: "No reasoning",
            turns: [ChatTurnData(id: UUID(), role: .assistant, content: "Hi", thinking: "  \n", createdAt: Date())]
        )
        #expect(!blank.hasAnyThinking)
    }

    @Test func availabilityUsesLoadedSessionForMetadataRows() async {
        let metadata = ChatSessionData(title: "Reasoning chat", turns: [])
        var full = metadata
        full.turns = [
            ChatTurnData(
                id: UUID(), role: .assistant, content: "Answer", thinking: "Route to the handoff.", createdAt: Date())
        ]
        let available = await ChatSessionExportCoordinator.exportAvailability(metadataSession: metadata) { _ in full }
        #expect(available.thinking)

        let missing = await ChatSessionExportCoordinator.exportAvailability(metadataSession: metadata) { _ in nil }
        #expect(missing == .init(timing: false, thinking: false))
    }
}
