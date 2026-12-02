//
//  IntelRunCompaction.swift
//  osaurus
//
//  Upstream Classic #3258 ("Compact growing chat tool chains between
//  completed batches"), adapted. Upstream's chat loop awaits an LLM
//  compaction between a fully drained model step and the next request once
//  the history reaches 85% of its budget, and dropped the "context nearly
//  full, wrap up" notice in favour of it.
//
//  Intel differences:
//   - OFF by default (owner decision, 2026-12-02): every compaction is one
//     extra request to the compaction model, paid when it is a cloud model.
//     Settings > Conversation > Advanced > Compact Long Chats Automatically
//     (`chat.json` `autoCompactLongChats`). When off nothing here runs.
//   - The tool rounds run inside `CloudChatEngine`, over OpenAI wire
//     dictionaries, so the engine compacts its own running wire history
//     (a `ChatExecutionContext.autoCompaction` binding supplies the model
//     and the summariser) and tells the chat what happened through a stream
//     hint, in order. The chat then records a `ConversationSummary` over the
//     matching transcript turns (so the marker shows and later sends reuse
//     it) and shows a toast naming the model.
//   - At most ONE attempt per run (`maxAttemptsPerRun`), success or not.
//     Upstream may compact again; Intel stays at one so a window that the
//     summary cannot shrink never turns into a loop of paid requests.
//   - Fails closed: no model, nothing safe to cut, a summary that is not
//     smaller, an error or a timeout all leave the history untouched and the
//     run continues (a failure toast is shown for errors).
//   - The wrap-up nudge (`ChatEngine.contextNearLimitNotice`) stays: it is the
//     only protection when the setting is off, and with the setting on it is
//     simply not reached after a successful compaction because the history
//     is then well under its 90% trigger.
//

import Foundation

enum IntelRunCompaction {
    /// Upstream `ContextCompactionService.autoCompactionUsageThreshold`.
    static let usageThreshold = 0.85
    /// Intel: one automatic attempt per run.
    static let maxAttemptsPerRun = 1

    /// Summarises the covered wire messages with `model`; returns the summary
    /// text. Injected so tests never reach a provider.
    typealias Summarize = @Sendable (_ covered: [ChatMessage], _ model: String) async throws -> String

    /// Bound by the chat (`ChatExecutionContext.autoCompaction`) only when the
    /// setting is on and a model is resolvable.
    struct Config: Sendable {
        let model: String
        let summarize: Summarize
    }

    /// What the engine did, for the chat to record and show.
    struct Report: Equatable, Sendable {
        enum Kind: String, Sendable { case start, done, skipped, failed }
        var kind: Kind
        var summaryText: String = ""
        var model: String = ""
        var savedTokens: Int = 0
        /// First tool-call id of the batch kept verbatim; nil when the whole
        /// transcript so far was covered (last-resort cut).
        var firstKeptToolCallId: String?
        var message: String = ""
    }

    /// Wire dictionaries are not `Sendable`; the engine hands them over for one
    /// awaited call and takes them back, never sharing them.
    struct WireBox: @unchecked Sendable {
        var wire: [[String: Any]]
    }

    struct Outcome: @unchecked Sendable {
        let wire: [[String: Any]]
        let report: Report
    }

    // MARK: Decision

    /// Upstream's gate: the history estimate has reached 85% of the budget.
    static func shouldCompact(historyTokens: Int, historyBudget: Int) -> Bool {
        historyBudget > 0 && Double(historyTokens) / Double(historyBudget) >= usageThreshold
    }

    /// The config the chat binds: nil when the setting is off, a harness
    /// agent keeps its own context, or no model is resolvable.
    static func makeConfig(
        enabled: Bool, configuredModel: String?, chatModel: String?, isHarness: Bool,
        summarize: @escaping Summarize = IntelRunCompaction.liveSummarize
    ) -> Config? {
        guard enabled, !isHarness,
            let model = IntelContextCompaction.effectiveModelIdentifier(
                configured: configuredModel, fallback: chatModel)
        else { return nil }
        return Config(model: model, summarize: summarize)
    }

    /// Upstream `completedToolBatchStart` + `compactionCutIndex(afterToolBatch:)`
    /// over the non-system wire tail. Returns the tail index such that
    /// `tail[0..<cut]` is summarised, never separating a call from its result.
    static func cutIndex(tail: [ChatMessage]) -> Int? {
        guard let batchStart = completedToolBatchStart(in: tail) else { return nil }
        let minimum = IntelContextCompaction.minimumCoveredTokens
        // Typed local: `Array(slice)` straight into `estimateTokens(for:)` binds the
        // `Any?` overload (always 0) on Intel's ContextBudgetManager.
        let beforeBatch: [ChatMessage] = Array(tail[0 ..< batchStart])
        if batchStart > 0, ContextBudgetManager.estimateTokens(for: beforeBatch) >= minimum {
            return batchStart
        }
        // A first bulk result can fill the window by itself: once every
        // result is recorded the whole batch is a safe last-resort cut.
        if ContextBudgetManager.estimateTokens(for: tail) >= minimum { return tail.count }
        return nil
    }

    /// The assistant call message index, only when every call of the trailing
    /// batch has exactly one result.
    static func completedToolBatchStart(in tail: [ChatMessage]) -> Int? {
        guard tail.last?.role == "tool",
            let start = tail.lastIndex(where: { $0.role != "tool" }),
            tail[start].role == "assistant",
            let calls = tail[start].tool_calls, !calls.isEmpty
        else { return nil }
        let callIds = calls.map(\.id)
        let resultIds = tail[(start + 1)...].compactMap(\.tool_call_id)
        guard Set(callIds).count == calls.count,
            resultIds.count == tail.count - start - 1,
            resultIds.count == calls.count,
            Set(resultIds) == Set(callIds)
        else { return nil }
        return start
    }

    // MARK: Run

    /// Compacts `wire` (system prefix untouched). Returns nil when there is
    /// nothing safe to compact; throws on summariser errors (callers fail
    /// closed). The latest user message always stays verbatim.
    static func compact(_ input: WireBox, config: Config) async throws -> Outcome? {
        let wire = input.wire
        let hasSystem = wire.first?["role"] as? String == "system"
        let prefix = hasSystem ? [wire[0]] : []
        let tail = hasSystem ? Array(wire.dropFirst()) : wire
        let messages = tail.map(IntelWireHistoryTrim.chatMessage)
        guard let cut = cutIndex(tail: messages), cut > 0 else { return nil }

        let covered = Array(messages[0 ..< cut])
        let text = try await config.summarize(covered, config.model)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        guard !text.isEmpty else { throw IntelContextCompaction.Failure.emptySummary }
        let draft = ConversationSummary(
            summaryText: text, coveredTurnIds: [], modelIdentifier: config.model, savedTokensEstimate: 0)
        let coveredTokens = ContextBudgetManager.estimateTokens(for: covered)
        let summaryTokens = ContextBudgetManager.estimateTokens(for: draft.contextMessageText)
        // #3249: a summary no smaller than what it replaces is refused.
        guard summaryTokens < coveredTokens else { throw IntelContextCompaction.Failure.summaryNotSmaller }

        var summaryContent = draft.contextMessageText
        var rebuilt: [[String: Any]] = []
        // The latest user message stays verbatim even when the cut covers it.
        if let lastUser = messages.lastIndex(where: { $0.role == "user" }), lastUser < cut {
            if let userText = tail[lastUser]["content"] as? String {
                summaryContent += "\n\n[Latest user request, verbatim]:\n" + userText
                rebuilt.append(["role": "user", "content": summaryContent])
            } else {
                rebuilt.append(["role": "user", "content": summaryContent])
                rebuilt.append(tail[lastUser])
            }
        } else {
            rebuilt.append(["role": "user", "content": summaryContent])
        }
        let kept = Array(tail[cut...])
        let firstKept = cut < messages.count ? messages[cut].tool_calls?.first?.id : nil
        let report = Report(
            kind: .done, summaryText: text, model: config.model,
            savedTokens: coveredTokens - summaryTokens, firstKeptToolCallId: firstKept)
        return Outcome(wire: prefix + rebuilt + kept, report: report)
    }

    // MARK: Production summariser

    /// Wire-space twin of `IntelContextCompaction.renderTranscript`.
    static func renderTranscript(_ covered: [ChatMessage], charBudget: Int) -> String {
        func clip(_ text: String, _ limit: Int) -> String {
            text.count > limit ? String(text.prefix(limit)) + "… [truncated]" : text
        }
        var lines: [String] = []
        for message in covered {
            let content = message.content ?? ""
            switch message.role {
            case "user":
                lines.append("[User]: \(clip(content, 4_000))")
            case "assistant":
                var parts: [String] = []
                if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parts.append("[Assistant]: \(clip(content, 4_000))")
                }
                for call in message.tool_calls ?? [] {
                    parts.append(
                        "[Assistant called tool `\(call.function.name)` with: \(clip(call.function.arguments, 400))]")
                }
                if !parts.isEmpty { lines.append(parts.joined(separator: "\n")) }
            case "tool":
                if let recovery = RetainedToolResultStore.compactionContext(content) {
                    lines.append("[Tool result recovery metadata]: \(recovery)")
                }
                lines.append("[Tool result]: \(clip(content, 1_200))")
            default:
                continue
            }
        }
        let transcript = lines.joined(separator: "\n\n")
        guard transcript.count > charBudget else { return transcript }
        let head = String(transcript.prefix(charBudget / 4))
        let tail = String(transcript.suffix(charBudget - charBudget / 4))
        return head + "\n\n[… middle of excerpt omitted for length …]\n\n" + tail
    }

    static let liveSummarize: Summarize = { covered, model in
        try await IntelContextCompaction.requestSummaryText(
            transcript: renderTranscript(covered, charBudget: 240_000), model: model)
    }
}

// MARK: - Stream hint

/// Engine to chat, in stream order (like `StreamingSteerHint`).
enum StreamingCompactionHint {
    private static let prefix = "\u{FFFE}compact:"

    private struct Payload: Codable {
        var kind: String
        var summaryText: String
        var model: String
        var savedTokens: Int
        var firstKeptToolCallId: String?
        var message: String
    }

    static func encode(_ report: IntelRunCompaction.Report) -> String {
        let payload = Payload(
            kind: report.kind.rawValue, summaryText: report.summaryText, model: report.model,
            savedTokens: report.savedTokens, firstKeptToolCallId: report.firstKeptToolCallId,
            message: report.message)
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        return prefix + String(decoding: data, as: UTF8.self)
    }

    static func decode(_ delta: String) -> IntelRunCompaction.Report? {
        guard delta.hasPrefix(prefix),
            let payload = try? JSONDecoder().decode(Payload.self, from: Data(delta.dropFirst(prefix.count).utf8)),
            let kind = IntelRunCompaction.Report.Kind(rawValue: payload.kind)
        else { return nil }
        return IntelRunCompaction.Report(
            kind: kind, summaryText: payload.summaryText, model: payload.model,
            savedTokens: payload.savedTokens, firstKeptToolCallId: payload.firstKeptToolCallId,
            message: payload.message)
    }
}
