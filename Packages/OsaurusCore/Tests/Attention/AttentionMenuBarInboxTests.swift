// Copyright © 2026 osaurus.

import Foundation
import Testing

@testable import OsaurusCore

/// Upstream #3583 on Intel: the menu-bar popover as a notifications inbox.
/// Unit tests use private `AttentionCenter()` instances (no notification
/// center, clipboard, keychain or `~/.osaurus`); the one end-to-end question
/// test uses the shared center with its own item ids and cleans up.

@MainActor
private func makeCenter() -> AttentionCenter {
    let center = AttentionCenter(channels: [])
    center.preferences = { .default }
    return center
}

@MainActor
private func tool(
    _ name: String = "read_file", actions: [AttentionAction]? = nil, createdAt: Date = Date(), ordinary: Bool = true
) -> AttentionItem {
    AttentionItem(
        kind: .toolApproval, title: "Allow \(name)?", toolName: name, argumentsPreview: "{}",
        actions: actions, createdAt: createdAt, isOrdinaryToolCall: ordinary)
}

@Suite("Attention menu-bar inbox: lists and count")
@MainActor
struct AttentionMenuBarInboxListTests {
    @Test func countTextHidesZeroAndCapsAtNinetyNine() {
        #expect(MenuBarInboxPresentation.countText(0) == nil)
        #expect(MenuBarInboxPresentation.countText(1) == "1")
        #expect(MenuBarInboxPresentation.countText(99) == "99")
        #expect(MenuBarInboxPresentation.countText(100) == "99+")
    }

    @Test func requestsAreOldestFirstAndUpdatesNewestFirst() {
        let center = makeCenter()
        let base = Date()
        let approval = center.raise(tool(createdAt: base))
        let noticeOld = center.raise(AttentionItem(kind: .agentNotice, title: "n1", createdAt: base.addingTimeInterval(1)))
        let question = center.raise(AttentionItem(kind: .clarification, title: "q", createdAt: base.addingTimeInterval(2)))
        let noticeNew = center.raise(AttentionItem(kind: .agentNotice, title: "n2", createdAt: base.addingTimeInterval(3)))

        #expect(MenuBarInboxPresentation.waiting(in: center).map(\.id) == [approval, question])
        #expect(MenuBarInboxPresentation.updates(in: center).map(\.id) == [noticeNew, noticeOld])
    }

    @Test("the icon count is the Approvals tab's badge count")
    func badgeMatchesTheApprovalsCenter() {
        let center = makeCenter()
        center.raise(tool("a"))
        center.raise(AttentionItem(kind: .secretRequest, title: "secret"))
        center.raise(AttentionItem(kind: .agentNotice, title: "notice"))  // not blocking: no count

        let waiting = MenuBarInboxPresentation.waitingCount(in: center)
        #expect(waiting == 2)
        #expect(waiting == center.blockingCount)
        #expect(waiting == MenuBarInboxPresentation.waiting(in: center).count)

        let store = ManagementBadgeStore(center: center)
        #expect(store.snapshot.counts[.approvals] == waiting)
        #expect(store.snapshot.highlights.contains(.approvals))
        #expect(ManagementBadgeStore(center: makeCenter()).snapshot.counts[.approvals] == nil)
    }

    @Test func sourceNamesTheAgentAndChat() {
        let item = AttentionItem(kind: .clarification, title: "q", agentName: "Research Agent")
        #expect(MenuBarInboxPresentation.source(of: item, chatTitle: "Plan the site") == "Research Agent · Plan the site")
        #expect(MenuBarInboxPresentation.source(of: item, chatTitle: "New Chat") == "Research Agent")
        #expect(
            MenuBarInboxPresentation.source(of: AttentionItem(kind: .secretRequest, title: "s"), chatTitle: nil)
                == AttentionKind.secretRequest.displayName)
    }
}

@Suite("Attention menu-bar inbox: answer model")
@MainActor
struct AttentionAnswerModelTests {
    @Test func offersTheSameChoicesAsTheApprovalsTab() {
        let ordinary = AttentionAnswerModel(item: tool())
        #expect(ordinary.offersApproval && ordinary.offersDeny && ordinary.canOpen)
        #expect(!ordinary.offersReply && !ordinary.primaryOpens && !ordinary.offersAllowForTask)

        let lease = AttentionAnswerModel(item: tool(actions: [.approve, .allowForConversation, .deny, .open]))
        #expect(lease.offersAllowForTask)

        let config = AttentionAnswerModel(item: AttentionItem(kind: .configApproval, title: "plan"))
        #expect(!config.offersApproval && config.offersDeny && config.primaryOpens)

        let secret = AttentionAnswerModel(item: AttentionItem(kind: .secretRequest, title: "s"))
        #expect(secret.primaryOpens && !secret.offersApproval && !secret.offersReply && !secret.offersDeny)

        let notice = AttentionAnswerModel(item: AttentionItem(kind: .agentNotice, title: "n"))
        #expect(notice.offersDismiss && notice.canOpen)
    }

    @Test("an answer goes in as the Approvals tab's surface, never the producer's own card")
    func answersUseTheCenterSurface() {
        let center = makeCenter()
        var surfaces: [AttentionSurface] = []
        let item = tool()
        center.raise(item) { surfaces.append($0.surface) }
        #expect(AttentionAnswerModel(item: item, center: center).answer(.approved))
        #expect(surfaces == [.center])
    }

    @Test("an item that does not offer Allow cannot be allowed from the popover")
    func oversizedPayloadStaysOnItsCard() {
        let center = makeCenter()
        // What ToolPermissionPromptService raises for arguments too long to
        // show in full: no approve, no lease.
        let item = tool("write_file", actions: [.deny, .open])
        var ran = false
        center.raise(item) { _ in ran = true }
        let model = AttentionAnswerModel(item: item, center: center)

        #expect(!model.offersApproval)
        #expect(!model.answer(.approved))
        #expect(!model.answer(.allowedForConversation))
        #expect(!ran)
        #expect(center.pending.count == 1)
        #expect(model.answer(.denied))
    }

    @Test("secrets, forms and reviews can only be opened, never answered from the popover")
    func openOnlyKindsRefuseEveryAnswer() {
        for kind in [AttentionKind.secretRequest, .elicitation, .privacyReview] {
            let center = makeCenter()
            let item = AttentionItem(kind: kind, title: "x")
            var ran = false
            center.raise(item) { _ in ran = true }
            let model = AttentionAnswerModel(item: item, center: center)

            #expect(!model.answer(.approved))
            #expect(!model.answer(.denied))
            #expect(!model.answer(.allowedForConversation))
            #expect(!model.answer(.dismissed))
            #expect(!model.reply("hunter2"))
            model.dismiss()
            #expect(!ran)
            #expect(center.pending.map(\.id) == [item.id])
        }
    }

    @Test("a blocking request cannot be dismissed, a notice can")
    func dismissOnlyNotices() {
        let center = makeCenter()
        let blocking = tool(actions: [.approve, .deny, .dismiss])
        let notice = AttentionItem(kind: .agentNotice, title: "n")
        center.raise(blocking)
        center.raise(notice)

        AttentionAnswerModel(item: blocking, center: center).dismiss()
        AttentionAnswerModel(item: notice, center: center).dismiss()
        #expect(center.pending.map(\.id) == [blocking.id])
    }

    @Test("a billable or kept tool is not weaker from the popover than from a notification")
    func keptToolsRefuseNotificationApproval() {
        let center = makeCenter()
        let kept = tool("generate_image")
        center.raise(kept)
        #expect(AttentionBatch.keptReason(for: kept) != nil)
        // A notification (the weaker surface) can never approve it ...
        #expect(!center.resolve(id: kept.id, with: .init(outcome: .approved, surface: .desktop)))
        // ... and neither surface can run "Approve the Rest" over it.
        #expect(AttentionBatch.plan(from: center.pending).covered.isEmpty)
        #expect(center.approve(plan: AttentionBatch.plan(from: center.pending)) == 0)
        #expect(center.pending.count == 1)
    }
}

@Suite("Attention menu-bar inbox: replies")
@MainActor
struct AttentionReplyTests {
    @Test func replySendsTrimmedTextOnce() {
        let center = makeCenter()
        var replies: [String?] = []
        let item = AttentionItem(kind: .clarification, title: "q", actions: [.reply, .open])
        center.raise(item) { replies.append($0.replyText) }
        let model = AttentionAnswerModel(item: item, center: center)

        #expect(!model.reply("   "))
        #expect(model.reply("  A blog site \n"))
        #expect(!model.reply("Something else"))
        #expect(replies == ["A blog site"])
        #expect(center.pending.isEmpty)
        #expect(center.recent.first?.resolution?.outcome == .replied)
    }

    @Test func replyIsLimited() {
        let center = makeCenter()
        let item = AttentionItem(kind: .clarification, title: "q", actions: [.reply])
        center.raise(item)
        let model = AttentionAnswerModel(item: item, center: center)
        #expect(!AttentionAnswerModel.canReply(String(repeating: "x", count: AttentionLimits.textCharacters + 1)))
        #expect(!model.reply(String(repeating: "x", count: AttentionLimits.textCharacters + 1)))
        #expect(center.pending.count == 1)
        #expect(model.reply(String(repeating: "x", count: AttentionLimits.textCharacters)))
    }

    @Test("a notification can never reply, and only a question takes a reply")
    func replyIsAMacSurfaceAnswerForQuestionsOnly() {
        let center = makeCenter()
        let question = AttentionItem(kind: .clarification, title: "q", actions: [.reply])
        center.raise(question)
        let reply = AttentionResolution(outcome: .replied, surface: .desktop, replyText: "yes")
        #expect(!center.resolve(id: question.id, with: reply))
        #expect(!center.resolve(id: question.id, with: .init(outcome: .replied, surface: .center)))  // no text
        #expect(center.pending.count == 1)

        // A forged `.reply` on any other kind is dropped at construction.
        let forged = AttentionItem(kind: .toolApproval, title: "t", actions: [.approve, .reply])
        #expect(!forged.actions.contains(.reply))
        let forgedSecret = AttentionItem(
            kind: .secretRequest, title: "s", replyOptions: ["a"], actions: [.reply, .open])
        #expect(!forgedSecret.actions.contains(.reply) && forgedSecret.replyOptions.isEmpty)
        center.raise(forged)
        #expect(!center.resolve(id: forged.id, with: .init(outcome: .replied, surface: .center, replyText: "ok")))
    }

    @Test("the producer raises a question with its suggested answers and sends a reply to its card's entry")
    func producerCarriesReplyOptions() {
        let center = makeCenter()
        var sent: [String] = []
        let id = AttentionProducers.raisePrompt(
            kind: .clarification, title: "q", body: "What kind?", sessionId: nil, agentId: nil, agentName: nil,
            replyOptions: ["Landing page", "Blog"], allowsMultipleReplies: true,
            onReply: { sent.append($0) }, center: center)
        let item = center.item(id: id)
        #expect(item?.replyOptions == ["Landing page", "Blog"])
        #expect(item?.allowsMultipleReplies == true)
        #expect(item?.actions == [.reply, .open])

        let model = AttentionAnswerModel(item: item!, center: center)
        #expect(model.replyOptions == ["Landing page", "Blog"] && model.allowsMultipleReplies)
        #expect(model.reply("Landing page, Blog"))
        #expect(sent == ["Landing page, Blog"])
    }

    @Test("a secret prompt is raised open-only, with no reply path")
    func secretPromptHasNoReply() {
        let center = makeCenter()
        let id = AttentionProducers.raisePrompt(
            kind: .secretRequest, title: "s", body: "API_KEY", sessionId: nil, agentId: nil, agentName: nil,
            replyOptions: ["x"], onReply: { _ in Issue.record("a secret must not be answered from a list") },
            center: center)
        let item = center.item(id: id)
        #expect(item?.actions == [.open])
        #expect(item?.replyOptions.isEmpty == true)
        #expect(!AttentionAnswerModel(item: item!, center: center).reply("hunter2"))
    }

    @Test("answering from the list submits through the card's state and clears the card")
    func listAnswerReachesTheChatCard() throws {
        let queue = PromptQueue()
        var answers: [String] = []
        let state = ClarifyPromptState(
            question: "What kind of website?", options: ["Blog", "Landing page"], allowMultiple: false,
            onSubmit: { answers.append($0) })
        queue.enqueue(.clarify(state))
        let id = try #require(state.attentionId)
        defer { AttentionCenter.shared.retract(id: id) }

        let item = try #require(AttentionCenter.shared.item(id: id))
        #expect(item.actions.contains(.reply) && item.replyOptions == ["Blog", "Landing page"])
        #expect(queue.current != nil)

        #expect(AttentionAnswerModel(item: item).reply("Blog"))
        #expect(answers == ["Blog"])
        #expect(queue.current == nil)
        #expect(AttentionCenter.shared.item(id: id)?.resolution?.outcome == .replied)
        // The card's own entry is spent: a second answer from anywhere is a no-op.
        state.submit("Landing page")
        #expect(answers == ["Blog"])
    }
}
