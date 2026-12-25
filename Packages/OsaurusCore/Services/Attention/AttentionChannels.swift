//
//  AttentionChannels.swift
//  osaurus
//
//  The delivery side of `AttentionCenter`: one channel per place a person can
//  be reached. Intel has two (`NotificationChannelID`): the in-app toast plus
//  the Approvals tab, and macOS desktop notifications. Upstream 1.x also has
//  the iPhone feed and push over Sync.
//
//  Desktop notifications can answer an item in place, but only narrowly
//  (`AttentionCenter.accepts`): Deny, and Allow for an ordinary tool call
//  that "Approve the rest" would also cover. Everything else (config plans,
//  Computer Use, secrets, privacy reviews, MCP forms, questions, billable or
//  every-time tools) opens Osaurus instead. A notification carries the tool's
//  name, never its arguments.
//

import AppKit
import Foundation
import UserNotifications

@MainActor
protocol NotificationChannel: AnyObject {
    var id: NotificationChannelID { get }
    /// Static capability: which kinds this channel can carry at all.
    func supports(_ kind: AttentionKind) -> Bool
    /// Runtime gating (focus). Called after preferences.
    func shouldDeliver(_ item: AttentionItem) -> Bool
    func deliver(_ item: AttentionItem)
    func retract(_ item: AttentionItem)
}

extension NotificationChannel {
    func supports(_ kind: AttentionKind) -> Bool { true }
    func shouldDeliver(_ item: AttentionItem) -> Bool { true }
}

// MARK: - In-app

@MainActor
final class InAppAttentionChannel: NotificationChannel {
    static let shared = InAppAttentionChannel()

    let id = NotificationChannelID.inApp
    private var toasts: [UUID: UUID] = [:]

    func supports(_ kind: AttentionKind) -> Bool {
        // The tool permission panel is its own floating window, and a
        // notice has nothing to answer.
        kind != .toolApproval && kind != .agentNotice
    }

    func deliver(_ item: AttentionItem) {
        let toast = ToastManager.shared.action(
            item.title,
            message: item.body.isEmpty ? nil : item.body,
            action: .openSettings(tab: ManagementTab.approvals.rawValue),
            buttonTitle: L("Open Approvals"),
            timeout: 10
        )
        toasts[item.id] = toast
    }

    func retract(_ item: AttentionItem) {
        if let toast = toasts.removeValue(forKey: item.id) { ToastManager.shared.dismiss(id: toast) }
    }
}

// MARK: - Desktop

@MainActor
final class DesktopNotificationChannel: NotificationChannel {
    static let shared = DesktopNotificationChannel()

    let id = NotificationChannelID.desktop

    nonisolated static let userInfoKey = "attentionId"

    enum Category: String, CaseIterable {
        /// Allow / Deny: an ordinary tool call.
        case approval = "OSU_ATTENTION_APPROVAL"
        /// Allow / Deny / Open: an ordinary tool call whose card is a
        /// passive panel; Open is the explicit step that focuses it (#3792).
        case tool = "OSU_ATTENTION_TOOL"
        /// Deny only (the item cannot be allowed from a notification).
        case denyOnly = "OSU_ATTENTION_DENY_ONLY"
        case open = "OSU_ATTENTION_OPEN"
    }

    enum Action: String {
        case approve = "OSU_ATTENTION_APPROVE"
        case deny = "OSU_ATTENTION_DENY"
        case open = "OSU_ATTENTION_OPEN_TOOL"
    }

    /// Posts and removals; replaced in tests.
    lazy var poster: (UNNotificationRequest) -> Void = { [weak self] request in
        let attentionId = (request.content.userInfo[DesktopNotificationChannel.userInfoKey] as? String)
            .flatMap(UUID.init(uuidString:))
        NotificationService.shared.add(request) {
            guard let attentionId else { return true }
            guard let item = AttentionCenter.shared.item(id: attentionId), item.isPending else { return false }
            // The person may have come back while macOS was asking.
            return item.kind != .toolApproval || self?.shouldDeliver(item) == true
        }
    }
    var remover: ([String]) -> Void = { NotificationService.shared.removeDelivered(identifiers: $0) }
    /// Whether the app is frontmost; replaced in tests.
    var appIsActive: () -> Bool = { NSApp?.isActive ?? false }

    func shouldDeliver(_ item: AttentionItem) -> Bool {
        // The approval panel is itself the foreground alert, regardless of
        // the general preference for banners while Osaurus is active (#3792).
        if item.kind == .toolApproval { return !appIsActive() }
        let prefs = NotificationPreferencesStore.snapshot()
        if prefs.desktopOnlyWhenInactive, appIsActive(), item.hasInlineCard { return false }
        return true
    }

    func deliver(_ item: AttentionItem) {
        poster(Self.request(for: item))
    }

    func retract(_ item: AttentionItem) {
        remover([Self.identifier(item.id)])
    }

    static func identifier(_ id: UUID) -> String { "attention-\(id.uuidString)" }

    /// The notification for `item`. Title, tool name and a short note only.
    static func request(for item: AttentionItem) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        if item.kind == .agentNotice {
            content.title = [item.agentName, item.title].compactMap { $0 }.joined(separator: " · ")
            content.body = item.body
        } else {
            content.title = item.title
            content.body = item.body
        }
        content.userInfo = [userInfoKey: item.id.uuidString]
        content.categoryIdentifier = category(for: item).rawValue
        content.threadIdentifier = item.kind.rawValue
        if item.kind.isBlocking { content.interruptionLevel = .timeSensitive }
        return UNNotificationRequest(identifier: identifier(item.id), content: content, trigger: nil)
    }

    static func category(for item: AttentionItem) -> Category {
        if item.kind == .toolApproval, item.notificationCanApprove { return .tool }
        if item.notificationCanApprove { return .approval }
        if item.actions.contains(.deny) { return .denyOnly }
        return .open
    }

    /// Registered by `NotificationService.configureOnLaunch`.
    nonisolated static func categories() -> [UNNotificationCategory] {
        let approve = UNNotificationAction(identifier: Action.approve.rawValue, title: L("Allow"), options: [])
        let deny = UNNotificationAction(identifier: Action.deny.rawValue, title: L("Deny"), options: [.destructive])
        let open = UNNotificationAction(identifier: Action.open.rawValue, title: L("Open"), options: [.foreground])
        return [
            UNNotificationCategory(
                identifier: Category.tool.rawValue, actions: [approve, deny, open], intentIdentifiers: [],
                options: [.customDismissAction]),
            UNNotificationCategory(
                identifier: Category.approval.rawValue, actions: [approve, deny], intentIdentifiers: [],
                options: [.customDismissAction]),
            UNNotificationCategory(
                identifier: Category.denyOnly.rawValue, actions: [deny], intentIdentifiers: [],
                options: [.customDismissAction]),
            UNNotificationCategory(
                identifier: Category.open.rawValue, actions: [], intentIdentifiers: [],
                options: [.customDismissAction]),
        ]
    }

    /// Maps a notification response onto the center. Returns false when the
    /// notification is not an attention one.
    nonisolated static func handle(actionIdentifier: String, userInfo: [AnyHashable: Any]) -> Bool {
        guard let raw = userInfo[userInfoKey] as? String, let id = UUID(uuidString: raw) else { return false }
        Task { @MainActor in
            let center = AttentionCenter.shared
            if actionIdentifier == UNNotificationDismissActionIdentifier {
                // Swiping a notice away dismisses it; a blocking item stays
                // answerable in the app.
                if let item = center.item(id: id), item.isPending, !item.kind.isBlocking { center.retract(id: id) }
                return
            }
            guard let item = center.item(id: id), item.isPending else {
                shared.postEnded()
                return
            }
            switch Action(rawValue: actionIdentifier) {
            case .approve:
                // `accepts` refuses anything but an ordinary tool call.
                center.resolve(id: id, with: AttentionResolution(outcome: .approved, surface: .desktop))
            case .deny:
                center.resolve(id: id, with: AttentionResolution(outcome: .denied, surface: .desktop))
            case .open, nil:
                if item.kind == .toolApproval {
                    guard actionIdentifier.isEmpty || actionIdentifier == Action.open.rawValue
                        || actionIdentifier == UNNotificationDefaultActionIdentifier
                    else { return }
                    ToolPermissionPromptService.openFromNotification(id: id)
                    return
                }
                // Default click: open where the item lives. A notice is
                // dismissed by opening it.
                AttentionOpener.open(item)
                if !item.kind.isBlocking { center.retract(id: id) }
            }
        }
        return true
    }

    /// Tells the person an action landed on a request that no longer exists.
    func postEnded() {
        let content = UNMutableNotificationContent()
        content.title = L("This request has ended")
        content.body = L("It ended when Osaurus quit or the run stopped. Nothing was approved.")
        poster(UNNotificationRequest(identifier: "attention-ended-\(UUID().uuidString)", content: content, trigger: nil))
    }
}
