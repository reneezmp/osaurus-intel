// Copyright © 2026 osaurus.

import Foundation
import Testing
import UserNotifications

@testable import OsaurusCore

/// `W-attention-center` / `W-notification-routing`. Unit tests use their own
/// `AttentionCenter()` and recording channels: no notification center, no
/// clipboard, no keychain, no `~/.osaurus`.

@MainActor
private final class RecordingChannel: NotificationChannel {
    let id: NotificationChannelID
    private(set) var delivered: [UUID] = []
    private(set) var retracted: [UUID] = []
    init(_ id: NotificationChannelID) { self.id = id }
    func deliver(_ item: AttentionItem) { delivered.append(item.id) }
    func retract(_ item: AttentionItem) { retracted.append(item.id) }
}

@MainActor
private func makeCenter(
    _ channels: [RecordingChannel] = [],
    prefs: NotificationPreferences = .default
) -> AttentionCenter {
    let center = AttentionCenter(channels: channels)
    center.preferences = { prefs }
    return center
}

private func toolItem(
    _ name: String, ordinary: Bool = true, actions: [AttentionAction]? = nil, args: String? = "{}"
) -> AttentionItem {
    AttentionItem(
        kind: .toolApproval, title: "Allow \(name)?", toolName: name, argumentsPreview: args,
        actions: actions, isOrdinaryToolCall: ordinary)
}

@Suite("Attention center: answers")
@MainActor
struct AttentionCenterAnswerTests {
    @Test("the first answer wins and the resolver runs once")
    func firstAnswerWins() {
        let center = makeCenter()
        var calls: [AttentionResolution.Outcome] = []
        let item = toolItem("read_file")
        center.raise(item) { calls.append($0.outcome) }

        #expect(center.resolve(id: item.id, with: .init(outcome: .approved, surface: .center)))
        #expect(!center.resolve(id: item.id, with: .init(outcome: .denied, surface: .center)))
        #expect(calls == [.approved])
        #expect(center.pending.isEmpty)
        #expect(center.recent.first?.resolution?.outcome == .approved)
    }

    @Test("a producer settling its own card does not run the resolver")
    func settleFromProducerSkipsResolver() {
        let center = makeCenter()
        var ran = false
        let item = toolItem("read_file")
        center.raise(item) { _ in ran = true }
        #expect(center.settle(id: item.id, with: .init(outcome: .approved, surface: .inline)))
        #expect(!ran)
        #expect(center.pending.isEmpty)
    }

    @Test("a notification may only Allow an ordinary tool call, or Deny")
    func desktopAnswersAreNarrow() {
        let center = makeCenter()
        let ordinary = toolItem("read_file")
        let everyTime = toolItem("mail_send", ordinary: false)
        let billing = toolItem("image")
        let config = AttentionItem(kind: .configApproval, title: "plan")
        let computer = AttentionItem(kind: .computerUse, title: "click")
        let secret = AttentionItem(kind: .secretRequest, title: "key", actions: [.open])
        for item in [ordinary, everyTime, billing, config, computer, secret] { center.raise(item) { _ in } }

        let approve = AttentionResolution(outcome: .approved, surface: .desktop)
        #expect(center.resolve(id: ordinary.id, with: approve))
        for item in [everyTime, billing, config, computer, secret] {
            #expect(!center.resolve(id: item.id, with: approve), "\(item.title) must not approve from a notification")
        }
        // Refused answers leave the item pending.
        #expect(center.pending.count == 5)

        // Deny works where the item offers it, nowhere else.
        let deny = AttentionResolution(outcome: .denied, surface: .desktop)
        #expect(center.resolve(id: everyTime.id, with: deny))
        #expect(center.resolve(id: config.id, with: deny))
        #expect(!center.resolve(id: secret.id, with: deny))
    }

    @Test("a notification cannot grant a task lease or fake a timeout")
    func desktopCannotLeaseOrTimeOut() {
        let center = makeCenter()
        let item = toolItem("read_file", actions: [.approve, .allowForConversation, .deny, .open])
        center.raise(item) { _ in }
        for outcome in [AttentionResolution.Outcome.allowedForConversation, .timedOut, .abandoned, .dismissed] {
            #expect(!center.resolve(id: item.id, with: .init(outcome: outcome, surface: .desktop)))
        }
        #expect(center.resolve(id: item.id, with: .init(outcome: .allowedForConversation, surface: .center)))
    }

    @Test("the list never approves an item that does not offer approve")
    func centerRespectsOfferedActions() {
        let center = makeCenter()
        let config = AttentionItem(kind: .configApproval, title: "plan")
        var ran = false
        center.raise(config) { _ in ran = true }
        #expect(!center.resolve(id: config.id, with: .init(outcome: .approved, surface: .center)))
        #expect(!ran)
        #expect(center.pending.count == 1)
    }

    @Test("a blocking item times out as a refusal, a notice is withdrawn")
    func expiryFailsClosed() async {
        let center = makeCenter()
        var outcome: AttentionResolution.Outcome?
        var item = toolItem("read_file")
        item.expiresAt = Date().addingTimeInterval(0.05)
        center.raise(item) { outcome = $0.outcome }
        for _ in 0 ..< 200 where !center.pending.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(center.pending.isEmpty)
        #expect(center.recent.first?.resolution?.outcome == .timedOut)
        // The resolver hears a timeout (which every producer maps to "no").
        #expect(outcome == .timedOut)
    }

    @Test("retract withdraws without running the resolver")
    func retractSkipsResolver() {
        let center = makeCenter()
        var ran = false
        let item = AttentionItem(kind: .agentNotice, title: "done")
        center.raise(item) { _ in ran = true }
        center.retract(id: item.id)
        #expect(!ran)
        #expect(center.pending.isEmpty)
        #expect(center.recent.first?.state == .retracted)
    }

    @Test("only blocking items count toward the badge")
    func blockingCount() {
        let center = makeCenter()
        center.raise(toolItem("read_file"))
        center.raise(AttentionItem(kind: .agentNotice, title: "done"))
        #expect(center.pending.count == 2)
        #expect(center.blockingCount == 1)
    }
}

@Suite("Attention center: Approve the rest")
@MainActor
struct AttentionBatchTests {
    @Test("covers ordinary tool calls and keeps everything else, with the reason")
    func planSplitsCoveredAndKept() {
        let ordinary1 = toolItem("read_file")
        let ordinary2 = toolItem("list_directory")
        let everyTime = toolItem("calendar_delete_event", ordinary: false)
        let config = AttentionItem(kind: .configApproval, title: "plan")
        let computer = AttentionItem(kind: .computerUse, title: "click")
        let secret = AttentionItem(kind: .secretRequest, title: "key", actions: [.open])
        let privacy = AttentionItem(kind: .privacyReview, title: "review", actions: [.open])
        let question = AttentionItem(kind: .clarification, title: "q", actions: [.open])
        let plan = AttentionBatch.plan(
            from: [ordinary1, config, ordinary2, computer, secret, privacy, question, everyTime])

        #expect(plan.covered.map(\.id) == [ordinary1.id, ordinary2.id])
        let reasons = Dictionary(uniqueKeysWithValues: plan.kept.map { ($0.item.id, $0.reason) })
        #expect(reasons[config.id] == .configuration)
        #expect(reasons[computer.id] == .computerUse)
        #expect(reasons[secret.id] == .secret)
        #expect(reasons[privacy.id] == .needsOwnReview)
        #expect(reasons[question.id] == .needsOwnReview)
        #expect(reasons[everyTime.id] == .notOrdinaryToolCall)
    }

    @Test("tool names that suggest spend, secrets, config, network or driving the Mac stay with the person")
    func nameHeuristicFailsClosed() {
        let cases: [(String, AttentionKeptReason)] = [
            ("image", .spend), ("video", .spend), ("spawn_agent", .spend), ("stripe_checkout", .spend),
            ("sandbox_secret_set", .secret), ("get_api_key", .secret), ("keychain_read", .secret),
            ("osaurus_config", .configuration), ("change_settings", .configuration),
            ("expose_network", .networkExposure), ("start_relay", .networkExposure),
            ("computer_use", .computerUse), ("browser_click", .computerUse),
        ]
        for (name, reason) in cases {
            #expect(AttentionBatch.keptReason(for: toolItem(name)) == reason, "\(name)")
        }
        for name in ["read_file", "search_memory", "list_directory", "web_search"] {
            #expect(AttentionBatch.keptReason(for: toolItem(name)) == nil, "\(name)")
        }
    }

    @Test("an item that is not marked ordinary is never covered, whatever its name")
    func unmarkedIsKept() {
        #expect(AttentionBatch.keptReason(for: toolItem("read_file", ordinary: false)) == .notOrdinaryToolCall)
        // Only a tool approval can be ordinary: the flag is dropped for other kinds.
        let forged = AttentionItem(kind: .configApproval, title: "plan", isOrdinaryToolCall: true)
        #expect(!forged.isOrdinaryToolCall)
        #expect(!forged.notificationCanApprove)
    }

    @Test("a tool call whose arguments were too long to show offers no approve, so it is not covered")
    func hiddenArgumentsAreNotCovered() {
        let item = toolItem("read_file", actions: [.deny, .open])
        #expect(!item.notificationCanApprove)
        let center = makeCenter()
        center.raise(item)
        let plan = AttentionBatch.plan(from: center.pending)
        #expect(plan.covered.isEmpty)
        #expect(plan.kept.first?.reason == .notShownInFull)
        let forged = AttentionBatchPlan(covered: [item], kept: [])
        #expect(center.approve(plan: forged) == 0)
        #expect(center.pending.count == 1)
    }

    @Test("approve(plan:) answers exactly the planned items, once each, and nothing that arrived later")
    func approvesExactlyThePlan() {
        let center = makeCenter()
        var answers: [UUID: AttentionResolution] = [:]
        let a = toolItem("read_file")
        let b = toolItem("list_directory")
        let config = AttentionItem(kind: .configApproval, title: "plan")
        for item in [a, b, config] { center.raise(item) { answers[item.id] = $0 } }

        let plan = AttentionBatch.plan(from: center.pending)
        #expect(plan.covered.map(\.id) == [a.id, b.id])

        // A new request arrives after the plan was shown, and one planned item is answered meanwhile.
        let late = toolItem("write_file")
        center.raise(late) { answers[late.id] = $0 }
        center.resolve(id: b.id, with: .init(outcome: .denied, surface: .center))

        #expect(center.approve(plan: plan) == 1)
        #expect(answers[a.id]?.outcome == .approved)
        #expect(answers[a.id]?.surface == .center)
        #expect(answers[b.id]?.outcome == .denied)  // the person's own answer is not overridden
        #expect(answers[late.id] == nil)
        #expect(answers[config.id] == nil)
        #expect(Set(center.pending.map(\.id)) == [late.id, config.id])
    }

    @Test("a tampered plan cannot approve a config, Computer Use or secret item")
    func tamperedPlanIsRefused() {
        let center = makeCenter()
        let config = AttentionItem(kind: .configApproval, title: "plan")
        let computer = AttentionItem(kind: .computerUse, title: "click")
        let secret = AttentionItem(kind: .secretRequest, title: "key")
        let billing = toolItem("image")
        var ran = false
        for item in [config, computer, secret, billing] { center.raise(item) { _ in ran = true } }
        let forged = AttentionBatchPlan(covered: [config, computer, secret, billing], kept: [])
        #expect(center.approve(plan: forged) == 0)
        #expect(!ran)
        #expect(center.pending.count == 4)
    }
}

@Suite("Notification routing")
@MainActor
struct NotificationRoutingTests {
    @Test func toolApprovalSwitchesOnlyTheDesktopSurface() {
        let desktop = DesktopNotificationChannel()
        let phone = RecordingChannel(.inApp)
        let center = AttentionCenter(channels: [desktop, phone])
        center.preferences = {
            var prefs = NotificationPreferences.default
            prefs.desktopOnlyWhenInactive = false
            return prefs
        }
        var posted: [String] = []
        var removed: [String] = []
        desktop.poster = { posted.append($0.identifier) }
        desktop.remover = { removed += $0 }
        desktop.appIsActive = { false }
        let id = center.raise(AttentionItem(kind: .toolApproval, title: "Allow?"))
        let identifier = DesktopNotificationChannel.identifier(id)
        #expect(posted == [identifier])
        desktop.appIsActive = { true }
        center.refreshToolApprovalDesktop()
        center.refreshToolApprovalDesktop()
        #expect(removed == [identifier])
        #expect(center.item(id: id)?.isPending == true)
        desktop.appIsActive = { false }
        center.refreshToolApprovalDesktop()
        center.refreshToolApprovalDesktop()
        #expect(posted == [identifier, identifier])
        #expect(phone.delivered == [id])
    }

    @Test func onlyToolOpenBringsApprovalForward() throws {
        typealias Desktop = DesktopNotificationChannel
        let item = toolItem("read_file")
        let category = try #require(Desktop.categories().first { $0.identifier == Desktop.category(for: item).rawValue })
        let foreground = category.actions.filter { $0.options.contains(.foreground) }
        #expect(foreground.map(\.identifier) == [Desktop.Action.open.rawValue])
        let other = AttentionItem(kind: .secretRequest, title: "x")
        #expect(Desktop.category(for: other) == .open)
    }

    @Test("an item reaches only the channels its category is routed to")
    func routesByCategory() {
        let inApp = RecordingChannel(.inApp)
        let desktop = RecordingChannel(.desktop)
        var prefs = NotificationPreferences.default
        prefs.set(.approvals, .desktop, false)
        prefs.set(.agentNotices, .inApp, false)
        let center = makeCenter([inApp, desktop], prefs: prefs)

        let approval = toolItem("read_file")
        let notice = AttentionItem(kind: .agentNotice, title: "done")
        center.raise(approval)
        center.raise(notice)

        #expect(inApp.delivered == [approval.id])
        #expect(desktop.delivered == [notice.id])
        #expect(center.pending.first { $0.id == approval.id }?.deliveredTo == ["in_app"])

        center.resolve(id: approval.id, with: .init(outcome: .denied, surface: .center))
        #expect(inApp.retracted == [approval.id])
        #expect(desktop.retracted.isEmpty)
    }

    @Test("every category can be switched off everywhere and the item is still listed")
    func routedNowhereStillListed() {
        let desktop = RecordingChannel(.desktop)
        var prefs = NotificationPreferences.default
        for category in NotificationCategory.allCases {
            for channel in NotificationChannelID.allCases { prefs.set(category, channel, false) }
        }
        let center = makeCenter([desktop], prefs: prefs)
        center.raise(toolItem("read_file"))
        #expect(desktop.delivered.isEmpty)
        #expect(center.pending.count == 1)
    }

    @Test("every attention kind belongs to a category")
    func everyKindHasACategory() {
        for kind in AttentionKind.allCases {
            let category = NotificationCategory(kind: kind)
            #expect(NotificationCategory.allCases.contains(category))
        }
        #expect(NotificationCategory(kind: .clarification) == .questions)
        #expect(NotificationCategory(kind: .computerUse) == .approvals)
    }

    @Test("preferences round-trip through a temporary file and ignore unknown keys")
    func preferencesPersist() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-notif-\(UUID().uuidString)", isDirectory: true)
        let url = dir.appendingPathComponent("notifications.json")
        defer {
            NotificationPreferencesStore.setOverrideFileURL(nil)
            try? FileManager.default.removeItem(at: dir)
        }
        NotificationPreferencesStore.setOverrideFileURL(url)
        #expect(NotificationPreferencesStore.snapshot() == .default)

        var prefs = NotificationPreferences.default
        prefs.set(.questions, .desktop, false)
        prefs.desktopOnlyWhenInactive = false
        NotificationPreferencesStore.save(prefs)
        #expect(NotificationPreferencesStore.snapshot() == prefs)
        NotificationPreferencesStore.setOverrideFileURL(url)  // drops the cache: read the file back
        #expect(NotificationPreferencesStore.snapshot() == prefs)

        let odd = #"{"routes":{"approvals":["desktop","phone"],"mystery":["desktop"]},"extra":1}"#
        let decoded = try JSONDecoder().decode(NotificationPreferences.self, from: Data(odd.utf8))
        #expect(decoded.isOn(.approvals, .desktop))
        #expect(!decoded.isOn(.approvals, .inApp))
        #expect(decoded.isOn(.questions, .inApp))  // untouched categories keep their defaults
    }

    @Test("a notification names the tool but never carries its arguments, and offers Allow only when safe")
    func notificationContent() {
        let secretArgs = #"{"token":"sk-live-123"}"#
        let ordinary = toolItem("read_file", args: secretArgs)
        let request = DesktopNotificationChannel.request(for: ordinary)
        #expect(!request.content.title.contains("sk-live"))
        #expect(!request.content.body.contains("sk-live"))
        #expect(request.content.userInfo.values.allSatisfy { !"\($0)".contains("sk-live") })
        #expect(request.content.categoryIdentifier == DesktopNotificationChannel.Category.tool.rawValue)

        #expect(
            DesktopNotificationChannel.category(for: toolItem("image"))
                == .denyOnly)
        #expect(
            DesktopNotificationChannel.category(for: AttentionItem(kind: .computerUse, title: "x"))
                == .denyOnly)
        #expect(
            DesktopNotificationChannel.category(for: AttentionItem(kind: .secretRequest, title: "x"))
                == .open)
    }

    @Test("desktop notifications wait for the background unless the user turned that off")
    func desktopBackgroundGate() {
        let channel = DesktopNotificationChannel()
        channel.appIsActive = { true }
        let item = toolItem("read_file")
        defer { NotificationPreferencesStore.setOverrideFileURL(nil) }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-notif-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        NotificationPreferencesStore.setOverrideFileURL(dir.appendingPathComponent("notifications.json"))

        #expect(!channel.shouldDeliver(item))
        var prefs = NotificationPreferences.default
        prefs.desktopOnlyWhenInactive = false
        NotificationPreferencesStore.save(prefs)
        // The approval panel is the foreground alert, whatever the preference (#3792).
        #expect(!channel.shouldDeliver(item))
        channel.appIsActive = { false }
        prefs.desktopOnlyWhenInactive = true
        NotificationPreferencesStore.save(prefs)
        #expect(channel.shouldDeliver(item))
    }

    @Test("The Approvals page says when macOS keeps the banners from showing")
    func bannersOffNote() {
        #expect(NotificationService.bannersAreOff(status: .denied, style: .none))
        #expect(NotificationService.bannersAreOff(status: .authorized, style: .none))
        #expect(!NotificationService.bannersAreOff(status: .authorized, style: .banner))
        #expect(!NotificationService.bannersAreOff(status: .authorized, style: .alert))
        // Not asked yet: the first notification asks.
        #expect(!NotificationService.bannersAreOff(status: .notDetermined, style: .none))

        var prefs = NotificationPreferences.default
        #expect(ApprovalsView.showsBannersOffNote(bannersAreOff: true, preferences: prefs))
        #expect(!ApprovalsView.showsBannersOffNote(bannersAreOff: false, preferences: prefs))
        for category in NotificationCategory.allCases { prefs.set(category, .desktop, false) }
        #expect(!ApprovalsView.showsBannersOffNote(bannersAreOff: true, preferences: prefs))

        #expect(
            NotificationService.systemSettingsURL(bundleId: "com.example.app")?.absoluteString
                == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.app")
    }
}
