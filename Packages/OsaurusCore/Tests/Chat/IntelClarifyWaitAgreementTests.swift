import Foundation
import Testing

@testable import OsaurusCore

/// The sidebar's "Needs your input" and the clarify card must agree
/// (Rosy build 92: the badge stayed with no card).
@Suite(.serialized)
@MainActor
struct IntelClarifyWaitAgreementTests {
    private let args = "{\"question\":\"Which table?\"}"

    private func askClarify(_ session: ChatSession) {
        session.handleRunEndingToolResult(name: "clarify", arguments: args, result: "{\"ok\":true}")
    }

    @Test func badgeFollowsTheCardNotTheFlag() {
        #expect(ChatSession.isWaitingOnVisibleCard(promptItem: nil) == false)
        let state = ClarifyPromptState(question: "q", onSubmit: { _ in })
        #expect(ChatSession.isWaitingOnVisibleCard(promptItem: .clarify(state)))
    }

    @Test func cancellingTheCardClearsTheWait() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            askClarify(session)
            #expect(session.awaitingClarify != nil)
            guard case .clarify(let card)? = session.promptQueue.current else {
                Issue.record("no clarify card")
                return
            }
            card.cancelByUser()
            #expect(session.awaitingClarify == nil)
        }
    }

    @Test func resetDropsBothCardAndWait() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            askClarify(session)
            session.reset()
            #expect(session.promptQueue.current == nil)
            #expect(session.awaitingClarify == nil)
        }
    }

    @Test func loadingAnotherChatDropsBothCardAndWait() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            askClarify(session)
            session.load(from: ChatSessionData(id: UUID(), title: "Other"))
            #expect(session.promptQueue.current == nil)
            #expect(session.awaitingClarify == nil)
        }
    }

    /// Rosy build 103: stopping a task that waits on an answer left the badge.
    @Test func stoppingTheRunDropsTheCardAndKeepsTheQuestion() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            askClarify(session)
            session.dismissPromptsForStop()
            #expect(session.promptQueue.current == nil)
            #expect(session.awaitingClarify == nil)
            #expect(session.turns.last?.content == "Which table?")
            let count = session.turns.count
            session.dismissPromptsForStop()  // nothing waiting: no second trace
            #expect(session.turns.count == count)
        }
    }

    /// Rosy build 104: Stop on the History row did nothing while a question waited.
    @Test func stopInHistoryDropsAWaitingQuestion() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            let id = UUID()
            session.load(from: ChatSessionData(id: id, title: "Waits"))
            askClarify(session)
            #expect(session.awaitingClarify != nil)
            SessionActivityMonitor.shared.stop(sessionId: id, shown: session)
            #expect(session.promptQueue.current == nil)
            #expect(session.awaitingClarify == nil)
            #expect(session.turns.last?.content == "Which table?")
        }
    }

    @Test func cancellingAWaitingTaskDropsTheCard() async throws {
        try await ChatHistoryTestStorage.run {
            let context = ExecutionContext(agentId: Agent.defaultId)
            let session = context.chatSession
            let state = BackgroundTaskState(
                id: UUID(), taskTitle: "waits", agentId: Agent.defaultId, chatSession: session,
                executionContext: context, status: .running, currentStep: "Running...")
            BackgroundTaskManager.shared.registerTaskForTesting(state)
            BackgroundTaskManager.shared.observeChatTask(state, session: session)
            defer { BackgroundTaskManager.shared.finalizeTask(state.id) }
            askClarify(session)
            #expect(state.status == .waitingForInput)
            BackgroundTaskManager.shared.cancelTask(state.id)
            #expect(state.status == .cancelled)
            #expect(session.promptQueue.current == nil)
            #expect(session.awaitingClarify == nil)
        }
    }
}
