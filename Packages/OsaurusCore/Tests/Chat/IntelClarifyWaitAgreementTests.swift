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
}
