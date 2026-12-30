//
//  MacAppEventSource.swift
//  osaurus
//
//  The "Mac App" automation: fires when the chosen app opens, quits, or
//  comes to or leaves the front, from `NSWorkspace`'s app notifications
//  (no permission needed; docs/APP_EVENTS.md). One set of observers serves
//  every automation and is registered only while an enabled one needs it.
//  Nothing is caught up: an app opened while Osaurus was closed fires
//  nothing. Intel: Osaurus itself never fires one.
//

import AppKit
import Foundation

@MainActor
final class MacAppEventSource: EventSourceAdapter {
    let kind: EventSourceKind = .macApp
    private let host: EventSourceHost
    private var observers: [NSObjectProtocol] = []
    /// Whether an app is installed here; tests substitute one.
    var appInstalled: (String) -> Bool = { MacAppLocator.isInstalled(bundleID: $0) }
    /// Where app notifications come from; tests post to their own center.
    var center: NotificationCenter = NSWorkspace.shared.notificationCenter
    /// This app, under either name; its own comings and goings fire nothing.
    var ownBundleID: String? = Bundle.main.bundleIdentifier
    var ownPID = Int(ProcessInfo.processInfo.processIdentifier)

    static let notifications: [(Notification.Name, MacAppEvent)] = [
        (NSWorkspace.didLaunchApplicationNotification, .launched),
        (NSWorkspace.didTerminateApplicationNotification, .quit),
        (NSWorkspace.didActivateApplicationNotification, .activated),
        (NSWorkspace.didDeactivateApplicationNotification, .deactivated),
    ]

    /// Which app a notification is about.
    struct AppFacts: Sendable {
        var bundleID: String?
        var name: String?
        var pid: Int?
        /// An app comes to the front just before it finishes launching.
        var launching: Bool = false
    }

    /// Tests substitute one, so no real app is read.
    var appFacts: @Sendable (Notification) -> AppFacts = { note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return AppFacts(
            bundleID: app?.bundleIdentifier, name: app?.localizedName,
            pid: app.map { Int($0.processIdentifier) }, launching: app.map { !$0.isFinishedLaunching } ?? false)
    }

    init(host: EventSourceHost) {
        self.host = host
    }

    convenience init(manager: EventManager) {
        self.init(host: .manager(manager))
    }

    var isObserving: Bool { !observers.isEmpty }

    func reconcile(_ events: [OsaurusEvent]) async {
        var needed = false
        for event in events {
            guard let config = event.source.macApp else { continue }
            let armed = event.isEnabled && !config.bundleID.isEmpty && !config.events.isEmpty
            needed = needed || armed
            let note: String? =
                armed && !appInstalled(config.bundleID)
                ? L("\(config.displayName) is not installed on this Mac, so this automation waits until it is.")
                : nil
            host.setStatus(event.id) { $0.note = note }
        }
        if needed { register() } else { unregister() }
    }

    func stop() { unregister() }

    func forget(_ eventId: UUID) {
        host.setStatus(eventId) { $0.note = nil }
    }

    func status(_ eventId: UUID) -> EventSourceStatus {
        host.status(eventId)
    }

    private func register() {
        guard observers.isEmpty else { return }
        let appFacts = self.appFacts
        for (name, what) in Self.notifications {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    let app = appFacts(note)
                    // Hop with a Task, not `assumeIsolated` (see FrontmostAppTracker).
                    Task { @MainActor in
                        self?.appDid(
                            what, bundleID: app.bundleID, name: app.name, pid: app.pid, launching: app.launching)
                    }
                }
            )
        }
    }

    private func unregister() {
        for observer in observers { center.removeObserver(observer) }
        observers = []
    }

    /// An app did `what`; fires every enabled automation watching for it.
    /// `launching` marks an app that has not finished launching: an
    /// automation that also watches `launched` waits for that event, so
    /// one opening fires once, as an opening.
    func appDid(_ what: MacAppEvent, bundleID: String?, name: String?, pid: Int?, launching: Bool = false) {
        guard let bundleID, pid != ownPID,
            ownBundleID.map({ $0.caseInsensitiveCompare(bundleID) != .orderedSame }) ?? true
        else { return }
        let now = Date()
        for event in host.events() where event.isEnabled {
            guard let config = event.source.macApp, config.fires(on: what, bundleID: bundleID) else { continue }
            if what == .activated, launching, config.events.contains(.launched) { continue }
            let payload = EventPayload.macApp(
                event: event,
                firedAt: now,
                what: what,
                name: name ?? config.displayName,
                bundleID: bundleID,
                pid: pid
            )
            _ = host.submit(
                EventOccurrence(
                    eventId: event.id,
                    firedAt: now,
                    payload: payload,
                    summary: Self.summary(payload)
                )
            )
        }
    }

    func fireNow(_ event: OsaurusEvent, sample: JSONValue?) async -> EventFireResult {
        let now = Date()
        let payload =
            sample.flatMap { $0.value(atPath: "mac_app") != nil ? $0 : nil }
            ?? EventTriggerValues.samplePayload(for: event, now: now)
        return host.submit(
            EventOccurrence(
                eventId: event.id,
                firedAt: now,
                payload: payload,
                trigger: .manual,
                summary: Self.summary(payload)
            )
        )
    }

    nonisolated static func summary(_ payload: JSONValue) -> [String: String] {
        var summary: [String: String] = [:]
        if let what = payload.value(atPath: "mac_app.event")?.stringValue { summary["mac_app_event"] = what }
        if let id = payload.value(atPath: "mac_app.bundle_id")?.stringValue { summary["bundle_id"] = id }
        return summary
    }
}
