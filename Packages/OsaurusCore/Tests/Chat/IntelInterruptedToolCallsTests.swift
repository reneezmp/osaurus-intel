import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct IntelInterruptedToolCallsTests {
    private func call(_ id: String, _ name: String = "db_query") -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: name, arguments: "{\"sql\":\"select 1\"}"))
    }

    @Test func unansweredCallGetsPairedCancelledResult() {
        let assistant = ChatTurn(role: .assistant, content: "")
        assistant.toolCalls = [call("c1")]
        var turns = [ChatTurn(role: .user, content: "run it"), assistant]

        let changed = ChatSession.closeUnfinishedToolCalls(in: &turns, cancelledByUser: true)

        #expect(changed)
        #expect(turns.count == 3)
        #expect(turns[2].role == .tool)
        #expect(turns[2].toolCallId == "c1")
        #expect(turns[2].content.contains("Cancelled by user"))
        #expect(assistant.toolResults["c1"] == turns[2].content)
        #expect(ToolEnvelope.isError(turns[2].content))
    }

    @Test func answeredCallsAreLeftAlone() {
        let assistant = ChatTurn(role: .assistant, content: "")
        assistant.toolCalls = [call("c1")]
        let result = ChatTurn(role: .tool, content: "ok")
        result.toolCallId = "c1"
        var turns = [ChatTurn(role: .user, content: "go"), assistant, result]

        #expect(ChatSession.closeUnfinishedToolCalls(in: &turns, cancelledByUser: true) == false)
        #expect(turns.count == 3)
    }

    @Test func onlyTheMissingCallOfABatchIsClosed() {
        let assistant = ChatTurn(role: .assistant, content: "")
        assistant.toolCalls = [call("c1"), call("c2")]
        let first = ChatTurn(role: .tool, content: "ok")
        first.toolCallId = "c1"
        var turns = [ChatTurn(role: .user, content: "go"), assistant, first]

        ChatSession.closeUnfinishedToolCalls(in: &turns, cancelledByUser: true)

        #expect(turns.map(\.role) == [.user, .assistant, .tool, .tool])
        #expect(turns[2].toolCallId == "c1")
        #expect(turns[3].toolCallId == "c2")
    }

    @Test func pendingChipBecomesACallWithItsArguments() {
        let assistant = ChatTurn(role: .assistant, content: "")
        assistant.pendingToolName = "db_query"
        assistant.appendToolArgFragment("{\"sql\":\"select 1\"}")
        var turns = [ChatTurn(role: .user, content: "go"), assistant]

        ChatSession.closeUnfinishedToolCalls(in: &turns, cancelledByUser: true)

        #expect(assistant.pendingToolName == nil)
        #expect(assistant.toolCalls?.count == 1)
        #expect(assistant.toolCalls?.first?.function.name == "db_query")
        #expect(assistant.toolCalls?.first?.function.arguments == "{\"sql\":\"select 1\"}")
        #expect(turns.last?.role == .tool)
    }

    @Test func truncatedPendingArgumentsFallBackToEmptyObject() {
        let assistant = ChatTurn(role: .assistant, content: "")
        assistant.pendingToolName = "db_query"
        assistant.appendToolArgFragment("{\"sql\":\"" + String(repeating: "x", count: 900))
        var turns = [ChatTurn(role: .user, content: "go"), assistant]

        ChatSession.closeUnfinishedToolCalls(in: &turns, cancelledByUser: true)

        #expect(assistant.toolCalls?.first?.function.arguments == "{}")
    }

    @Test func errorEndedRunUsesTheErrorMessage() {
        let assistant = ChatTurn(role: .assistant, content: "")
        assistant.toolCalls = [call("c1")]
        var turns = [ChatTurn(role: .user, content: "go"), assistant]

        ChatSession.closeUnfinishedToolCalls(in: &turns, cancelledByUser: false)

        #expect(turns[2].content.contains("ended with an error"))
        #expect(!turns[2].content.contains("Cancelled by user"))
    }
}
