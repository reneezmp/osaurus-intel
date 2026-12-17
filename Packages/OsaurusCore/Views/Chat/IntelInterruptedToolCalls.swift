//
//  IntelInterruptedToolCalls.swift
//  osaurus
//
//  A Stop (or a failed stream) can end a run while a tool is still running.
//  Without a record, the next send's history shows the user's request with no
//  tool call and no result, so the model runs the same (often huge) call
//  again before the new message (Rosy build 92: Stop on a huge database
//  query, the next message re-ran it). Upstream's
//  `markUnfinishedToolCallsInterrupted` records a synthetic result; Intel
//  also has to insert the paired `.tool` turn because its request builder
//  reads those turns, and to turn the engine's still-pending call (it only
//  reports a call when it finishes) into a call.
//

import Foundation

extension ChatSession {
    /// Message the model reads for a call the user stopped.
    static let stoppedToolCallMessage =
        "Cancelled by user before this tool finished. It did not complete; do not run it again unless the user asks."
    static let failedToolCallMessage = "The run ended with an error before this tool finished."

    /// Give every unanswered tool call a result and a paired `.tool` turn.
    /// Returns true when anything changed. No-op on a clean run.
    @MainActor
    @discardableResult
    static func closeUnfinishedToolCalls(in turns: inout [ChatTurn], cancelledByUser: Bool) -> Bool {
        var changed = false
        var index = 0
        while index < turns.count {
            let turn = turns[index]
            guard turn.role == .assistant else {
                index += 1
                continue
            }
            // A call the model announced whose tool was still running: the
            // engine reports a call only when it finishes, so it exists only
            // as the pending chip. Make it a call.
            if let name = turn.pendingToolName, !name.isEmpty, name != ToolDisplayName.pendingToolSentinel {
                let size = turn.pendingToolArgSize
                var args = "{}"
                if let preview = turn.pendingToolArgPreview, preview.utf8.count == size,
                    let data = preview.data(using: .utf8),
                    (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
                {
                    args = preview
                }
                let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "")
                let call = ToolCall(
                    id: "call_" + String(raw.prefix(24)),
                    type: "function",
                    function: ToolCallFunction(name: name, arguments: args)
                )
                if turn.toolCalls == nil { turn.toolCalls = [] }
                turn.toolCalls!.append(call)
                turn.markToolCallStarted(call.id)
                changed = true
            }
            if turn.pendingToolName != nil {
                turn.pendingToolName = nil
                turn.clearPendingToolArgs()
                changed = true
            }
            guard let calls = turn.toolCalls, !calls.isEmpty else {
                index += 1
                continue
            }
            // The `.tool` turns directly after this assistant turn answer it.
            var end = index + 1
            var answered = Set<String>()
            while end < turns.count, turns[end].role == .tool {
                if let id = turns[end].toolCallId { answered.insert(id) }
                end += 1
            }
            var inserted = 0
            for call in calls where !answered.contains(call.id) {
                let result =
                    turn.toolResults[call.id]
                    ?? ToolEnvelope.failure(
                        kind: .executionError,
                        message: cancelledByUser ? stoppedToolCallMessage : failedToolCallMessage,
                        tool: call.function.name,
                        retryable: false,
                        metadata: cancelledByUser ? ["cancelled": true] : nil
                    )
                if turn.toolResults[call.id] == nil { turn.setToolResult(result, for: call.id) }
                let toolTurn = ChatTurn(role: .tool, content: result)
                toolTurn.toolCallId = call.id
                turns.insert(toolTurn, at: end + inserted)
                inserted += 1
                changed = true
            }
            index = end + inserted
        }
        return changed
    }
}
