//
//  IntelNotificationService.swift
//  osaurus
//
//  Intel's macOS notification service. Upstream's `NotificationService.swift`
//  is excluded (model-download and plugin-update notifications have no Intel
//  counterpart); this carries the part Intel needs: agent notifications from
//  the self-scheduling `notify` tool (docs/INTEL_MISSING_FEATURES_BACKLOG.md,
//  `W-self-scheduling`). Clicking one opens that agent in Agents.
//
//  Unlike upstream, permission is not requested at launch: it is asked the
//  first time an agent gets self-scheduling or posts a notification.
//

import AppKit
import Foundation
import UserNotifications

final class NotificationService: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationService()

    /// `UNUserNotificationCenter.current()` raises in processes without an app
    /// bundle (`swift test`); every entry point no-ops when this is nil.
    private lazy var center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier != nil && !RuntimeEnvironment.isUnderTests ? .current() : nil

    private override init() { super.init() }

    /// Launch hook: become the delegate so clicks route here. Does not prompt.
    func configureOnLaunch() {
        center?.delegate = self
        // `W-attention-center`: Allow / Deny buttons on approval notifications.
        center?.setNotificationCategories(Set(DesktopNotificationChannel.categories()))
    }

    /// Post a notification built by the attention center's desktop channel.
    /// The first one waits for the answer to macOS's permission prompt, and
    /// `isCurrent` is checked after it, so an item answered in the meantime
    /// isn't posted late (upstream).
    @MainActor
    func add(_ request: UNNotificationRequest, isCurrent: @escaping @MainActor () -> Bool = { true }) {
        guard let center else { return }
        Task { @MainActor in
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            guard isCurrent() else { return }
            center.add(request) { error in
                if let error { NSLog("[Osaurus] attention notification failed: \(error.localizedDescription)") }
            }
        }
    }

    /// True when macOS settings keep Osaurus's banners from showing. "Not asked
    /// yet" doesn't count: the first notification asks.
    func bannersAreOff() async -> Bool {
        guard let center else { return false }
        let settings = await center.notificationSettings()
        return Self.bannersAreOff(status: settings.authorizationStatus, style: settings.alertStyle)
    }

    static func bannersAreOff(status: UNAuthorizationStatus, style: UNAlertStyle) -> Bool {
        switch status {
        case .denied: return true
        case .notDetermined: return false
        default: return style == .none
        }
    }

    /// System Settings ▸ Notifications, on Osaurus's own page when macOS
    /// supports it (13 and later).
    static func systemSettingsURL(bundleId: String?) -> URL? {
        URL(
            string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
                + (bundleId.map { "?id=\($0)" } ?? ""))
    }

    /// Remove an attention notification (answered elsewhere, run ended).
    func removeDelivered(identifiers: [String]) {
        guard let center else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    /// Ask for permission (shows the macOS prompt once; later calls are no-ops).
    func requestAuthorizationIfNeeded() {
        guard let center else { return }
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    /// Post an agent notification (upstream signature, used by `notify`).
    /// Goes through the attention center (`W-attention-center`): it is listed
    /// in Approvals and reaches the desktop only if the user's routing for
    /// "Agent Notifications" includes it (on by default, as before).
    nonisolated func postAgentEvent(
        agentId: UUID,
        agentName: String,
        title: String,
        body: String,
        viewRef: String?
    ) {
        guard center != nil else { return }
        Task { @MainActor in
            AttentionCenter.shared.raise(
                AttentionItem(
                    kind: .agentNotice,
                    title: title,
                    body: body,
                    agentId: agentId,
                    agentName: agentName,
                    hasInlineCard: false
                )
            )
        }
    }

    /// Upstream's plugin-update notification (`PluginRepositoryService`,
    /// `W-plugin-reliability` stage 2g-3).
    func postPluginUpdatesAvailable(count: Int, pluginNames: [String]) {
        guard count > 0, let center else { return }

        let content = UNMutableNotificationContent()
        content.title = L("Plugin updates available")
        if count == 1 {
            content.body = L("\(pluginNames.first ?? "1 plugin") has an update available.")
        } else {
            content.body = L("\(count) plugins have updates available.")
        }
        content.userInfo = ["pluginCount": count]

        let request = UNNotificationRequest(
            identifier: "plugin-updates-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request, withCompletionHandler: nil)
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Foreground delivery: the app may have activated between submitting
        // a tool-approval notification and its delivery (#3792).
        let category = notification.request.content.categoryIdentifier
        if category == DesktopNotificationChannel.Category.tool.rawValue {
            completionHandler([])
        } else {
            completionHandler([.banner, .sound])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        let info = response.notification.request.content.userInfo
        if DesktopNotificationChannel.handle(actionIdentifier: response.actionIdentifier, userInfo: info) { return }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            (info["source"] as? String) == "agent",
            let raw = info["agentId"] as? String, let agentId = UUID(uuidString: raw)
        else { return }
        Task { @MainActor in
            AppDelegate.shared?.showManagementWindow(initialTab: .agents, deeplinkAgentId: agentId)
        }
    }
}
