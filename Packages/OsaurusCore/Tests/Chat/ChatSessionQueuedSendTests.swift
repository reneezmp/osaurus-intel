//
//  ChatSessionQueuedSendTests.swift
//  osaurusTests
//
//  Covers the Cursor-style "queue + interrupt" UX on `ChatSession`:
//
//  - `enqueueSend(_:attachments:)` captures the payload and clears the
//    bound input. Replacing semantics on a second call.
//  - `cancelQueuedSend()` drops the pending payload.
//  - Auto-flush in `completeRunCleanup` dispatches the queued send when
//    the run ends naturally, and is gated off when `stop()` is in-flight.
//  - `sendNowInterrupting()` cancels the active run and immediately
//    dispatches the queued payload as a new user turn.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ChatSessionQueuedSendTests {

    // MARK: - Pure state helpers (no streaming engine needed)

    @Test
    func enqueueSend_capturesPayloadAndClearsInput() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.input = "ignored — enqueueSend takes its arg explicitly"
            session.pendingAttachments = []
            session.pendingOneOffSkillId = nil

            session.enqueueSend("plan B please", attachments: [])

            #expect(session.queuedSend?.text == "plan B please")
            #expect(session.queuedSend?.attachments.isEmpty == true)
            #expect(session.queuedSend?.oneOffSkillId == nil)
            #expect(session.input == "")
            #expect(session.pendingAttachments.isEmpty)
        }
    }

    @Test
    func enqueueSend_trimsWhitespace() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.enqueueSend("   hi   ", attachments: [])
            #expect(session.queuedSend?.text == "hi")
        }
    }

    @Test
    func enqueueSend_emptyIsNoOp() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.enqueueSend("   ", attachments: [])
            #expect(session.queuedSend == nil)
        }
    }

    @Test
    func enqueueSend_replacesExistingQueue() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.enqueueSend("first queued", attachments: [])
            session.enqueueSend("second queued", attachments: [])
            #expect(session.queuedSend?.text == "second queued")
        }
    }

    @Test
    func enqueueSend_capturesPendingOneOffSkillId() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            let skillId = UUID()
            session.pendingOneOffSkillId = skillId

            session.enqueueSend("with skill", attachments: [])

            #expect(session.queuedSend?.oneOffSkillId == skillId)
            // Skill is consumed into the queue snapshot.
            #expect(session.pendingOneOffSkillId == nil)
        }
    }

    @Test
    func cancelQueuedSend_clearsQueue() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.enqueueSend("nevermind", attachments: [])
            #expect(session.queuedSend != nil)

            session.cancelQueuedSend()
            #expect(session.queuedSend == nil)
        }
    }

    // MARK: - Streaming integration

    /// Rosy build 98: Return during a run cleared the composer and the
    /// message was gone, because the view called `send` directly.
    @Test
    func composerSendDuringARunQueuesAndIsSentAfterwards() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.chatEngineFactory = { SlowFinishingChatEngine(delayMs: 60) }
            session.sendFromComposer("first")
            try await waitUntil(timeout: .seconds(1)) { session.isStreaming }

            session.sendFromComposer("typed while busy")
            #expect(session.queuedSend?.text == "typed while busy")

            try await waitUntil(timeout: .seconds(3)) { !session.isStreaming && session.queuedSend == nil }
            #expect(session.turns.filter { $0.role == .user }.map(\.content) == ["first", "typed while busy"])
        }
    }

    @Test
    func composerSendDuringARunKeepsAttachments() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.chatEngineFactory = { SlowFinishingChatEngine(delayMs: 500) }
            session.sendFromComposer("first")
            try await waitUntil(timeout: .seconds(1)) { session.isStreaming }

            session.pendingAttachments = [.document(filename: "a.txt", content: "x", fileSize: 1)]
            session.sendFromComposer("with a file")
            #expect(session.queuedSend?.attachments.count == 1)
            #expect(session.pendingAttachments.isEmpty)
            session.stop()
        }
    }

    /// The composer view must go through the queueing path and connect both
    /// queue buttons; it did neither until build 99.
    @Test
    func theComposerIsWiredToTheQueue() throws {
        let view = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Chat/ChatContentView.swift")
        let source = try String(contentsOf: view, encoding: .utf8)
        #expect(source.contains("sendFromComposer("))
        #expect(source.contains("onSendNow: {"))
        #expect(source.contains("onCancelQueued: {"))
        #expect(!source.contains("session.send(body"))
    }

    @Test
    func naturalCompletion_autoFlushesQueuedSend() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.chatEngineFactory = { SlowFinishingChatEngine(delayMs: 60) }

            session.send("first")
            // Wait for the streaming flag to flip so the queued send
            // genuinely lands during an active run.
            try await waitUntil(timeout: .seconds(1)) { session.isStreaming }

            session.enqueueSend("auto flush me", attachments: [])
            #expect(session.queuedSend?.text == "auto flush me")

            // First run drains, completeRunCleanup auto-flushes which
            // kicks off a second run. Wait for everything to settle.
            try await waitUntil(timeout: .seconds(3)) {
                !session.isStreaming && session.queuedSend == nil
            }

            let userTurns = session.turns.filter { $0.role == .user }
            #expect(userTurns.map(\.content) == ["first", "auto flush me"])
            #expect(session.queuedSend == nil)
        }
    }

    @Test
    func stop_doesNotAutoFlushAndLeavesQueueIntact() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.chatEngineFactory = { SlowFinishingChatEngine(delayMs: 500) }

            session.send("first")
            try await waitUntil(timeout: .seconds(1)) { session.isStreaming }

            session.enqueueSend("should not auto-send", attachments: [])
            session.stop()

            #expect(session.isStreaming == false)
            // Queue is preserved so the user can re-decide via the chip
            // or Send Now. The plain Stop path must not dispatch.
            #expect(session.queuedSend?.text == "should not auto-send")

            // Let any pending tasks settle and confirm no follow-up
            // run was dispatched.
            try await Task.sleep(for: .milliseconds(200))
            let userTurns = session.turns.filter { $0.role == .user }
            #expect(userTurns.map(\.content) == ["first"])
            #expect(session.queuedSend?.text == "should not auto-send")
        }
    }

    @Test
    func sendNowInterrupting_stopsAndDispatchesAsNewUserTurn() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.chatEngineFactory = { SlowFinishingChatEngine(delayMs: 500) }

            session.send("first")
            try await waitUntil(timeout: .seconds(1)) { session.isStreaming }

            session.enqueueSend("urgent follow-up", attachments: [])
            session.sendNowInterrupting()

            // Queue is consumed; the new turn is appended synchronously
            // inside send(...) (the assistant placeholder follows in the
            // task body).
            #expect(session.queuedSend == nil)
            let userTurns = session.turns.filter { $0.role == .user }
            #expect(userTurns.map(\.content) == ["first", "urgent follow-up"])

            // Let the second run finish so we leave a clean session.
            try await waitUntil(timeout: .seconds(3)) {
                !session.isStreaming
            }
        }
    }

    @Test
    func sendNowInterrupting_isNoOpWhenQueueEmpty() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            // Not streaming, no queue → no-op, no crash.
            session.sendNowInterrupting()

            #expect(session.queuedSend == nil)
            #expect(session.turns.isEmpty)
            #expect(session.isStreaming == false)
        }
    }
}

// MARK: - Test doubles

/// Mimics a real model: blocks briefly before yielding so callers can
/// observe `isStreaming == true` and enqueue a follow-up before the run
/// finishes. Yields one delta and finishes cleanly (so completeRunCleanup
/// path is the "natural" finish, not the cancel path).
private actor SlowFinishingChatEngine: ChatEngineProtocol {
    let delayMs: Int

    init(delayMs: Int) {
        self.delayMs = delayMs
    }

    func streamChat(request _: ChatCompletionRequest) async throws -> AsyncThrowingStream<String, Error> {
        let delay = delayMs
        return AsyncThrowingStream { continuation in
            Task {
                try? await Task.sleep(for: .milliseconds(delay))
                continuation.yield("ok")
                continuation.finish()
            }
        }
    }

    func completeChat(request _: ChatCompletionRequest) async throws -> ChatCompletionResponse {
        throw NSError(domain: "ChatSessionQueuedSendTests", code: 1)
    }
}

// MARK: - Local waitUntil (file-private to avoid colliding with other test files)

private func waitUntil(
    timeout: Duration,
    _ predicate: @MainActor @escaping () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await predicate() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    throw NSError(domain: "ChatSessionQueuedSendTests", code: 2)
}
