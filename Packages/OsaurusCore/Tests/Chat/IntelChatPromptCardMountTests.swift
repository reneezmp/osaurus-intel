//
//  IntelChatPromptCardMountTests.swift
//  osaurus
//
//  Rosy build 93, items BZ and AA: a clarify question (and the
//  configurator's) showed "Needs your input" in the sidebar and a toast, but
//  no card in the chat; it appeared only in Settings > Approvals.
//
//  Root cause: `ChatView.promptOverlayLayer` (the layer that mounts the
//  clarify, secret and Computer Use cards) was handed to Intel's
//  `ChatContentView` and never placed in its body, so the queued card had no
//  view. These tests pin the routing (the card is queued on the asking chat
//  and only its window hosts it) and that the layer is really mounted.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct IntelChatPromptCardMountTests {
    private let args = "{\"question\":\"Which table?\"}"

    /// The overlay layer must be placed in the chat body, not only declared
    /// and passed along. Reads the real source: a property that is never
    /// used is exactly how the card went missing.
    @Test func chatContentViewMountsThePromptOverlayLayer() throws {
        let tests = URL(fileURLWithPath: #filePath)
        let file =
            tests.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Chat/ChatContentView.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let uses = source.split(separator: "\n").filter {
            $0.contains("promptOverlayLayer") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                && !$0.contains("var promptOverlayLayer")
        }
        #expect(!uses.isEmpty, "ChatContentView receives promptOverlayLayer but never mounts it")
    }

    @Test func aQuestionIsQueuedOnTheAskingChatOnly() async throws {
        try await ChatHistoryTestStorage.run {
            let asking = ChatSession()
            let other = ChatSession()
            asking.handleRunEndingToolResult(name: "clarify", arguments: args, result: "{\"ok\":true}")
            guard case .clarify(let card)? = asking.promptQueue.current else {
                Issue.record("the question was not queued on the asking chat")
                return
            }
            #expect(card.question == "Which table?")
            #expect(other.promptQueue.current == nil)
        }
    }

    @Test func onlyTheWindowOfTheAskingChatHostsTheCard() {
        let asking = UUID()
        let elsewhere = UUID()
        let askWindow = UUID()
        let otherWindow = UUID()
        let windows = [
            PromptHostRouting.Window(id: otherWindow, activeSessionId: elsewhere, heldSessionIds: [elsewhere]),
            PromptHostRouting.Window(id: askWindow, activeSessionId: asking, heldSessionIds: [asking]),
        ]
        #expect(
            PromptHostRouting.hostWindowId(owner: asking, windows: windows, lastFocusedWindowId: otherWindow)
                == askWindow)
    }

    @Test func aRebuiltChatViewKeepsThePendingQuestion() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.handleRunEndingToolResult(name: "clarify", arguments: args, result: "{\"ok\":true}")
            guard case .clarify(let card)? = session.promptQueue.current else {
                Issue.record("no card")
                return
            }
            // The overlay's teardown asks this before cancelling: the chat
            // view is rebuilt on a tab switch and mounts the same question.
            #expect(session.promptQueue.holds(card))
            session.promptQueue.pruneResolved()
            #expect(session.promptQueue.current != nil)
        }
    }

    @Test func aResolvedCardIsNeverShownAgain() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.handleRunEndingToolResult(name: "clarify", arguments: args, result: "{\"ok\":true}")
            guard case .clarify(let card)? = session.promptQueue.current else {
                Issue.record("no card")
                return
            }
            card.cancel()
            #expect(card.isResolved)
            session.promptQueue.pruneResolved()
            #expect(session.promptQueue.current == nil)
            #expect(!session.promptQueue.holds(card))
        }
    }

    @Test func pruningKeepsALiveQuestionBehindADeadOne() {
        let queue = PromptQueue()
        let dead = ClarifyPromptState(question: "dead", onSubmit: { _ in })
        let live = ClarifyPromptState(question: "live", onSubmit: { _ in })
        queue.enqueue(.clarify(dead))
        queue.enqueue(.clarify(live))
        dead.cancel()
        queue.pruneResolved()
        guard case .clarify(let current)? = queue.current else {
            Issue.record("queue emptied")
            return
        }
        #expect(current === live)
    }
}
