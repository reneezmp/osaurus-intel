//
//  NotificationPreferences.swift
//  osaurus
//
//  Which kinds of alert reach which place (`W-notification-routing`).
//  JSON at `~/.osaurus/config/notifications.json`, cached in memory so
//  routing never reads the disk. Upstream 1.x has two more channels (iPhone
//  and push, both over Sync); Intel has the in-app list and desktop.
//

import Foundation

public enum NotificationChannelID: String, Codable, Sendable, CaseIterable {
    case inApp = "in_app"
    case desktop

    public var displayName: String {
        switch self {
        case .inApp: return L("In the app")
        case .desktop: return L("Desktop")
        }
    }
}

/// The groups the Settings UI shows; each maps to a set of kinds.
public enum NotificationCategory: String, Codable, Sendable, CaseIterable {
    /// Tool approvals, config plans, Computer Use, secrets, MCP forms, privacy reviews.
    case approvals
    /// Clarifying questions from agents.
    case questions
    /// The agent `notify` tool.
    case agentNotices = "agent_notices"

    public init(kind: AttentionKind) {
        switch kind {
        case .toolApproval, .configApproval, .computerUse, .secretRequest, .elicitation, .privacyReview:
            self = .approvals
        case .clarification: self = .questions
        case .agentNotice: self = .agentNotices
        }
    }

    public var displayName: String {
        switch self {
        case .approvals: return L("Approvals")
        case .questions: return L("Questions from Agents")
        case .agentNotices: return L("Agent Notifications")
        }
    }
}

public struct NotificationPreferences: Codable, Equatable, Sendable {
    public var routes: [NotificationCategory: Set<NotificationChannelID>]
    /// Desktop notifications only while Osaurus is in the background (the
    /// cards already show what is needed when it is in front).
    public var desktopOnlyWhenInactive: Bool

    public static let `default` = NotificationPreferences(
        routes: [
            .approvals: [.inApp, .desktop],
            .questions: [.inApp, .desktop],
            .agentNotices: [.inApp, .desktop],
        ],
        desktopOnlyWhenInactive: true
    )

    public init(routes: [NotificationCategory: Set<NotificationChannelID>], desktopOnlyWhenInactive: Bool) {
        self.routes = routes
        self.desktopOnlyWhenInactive = desktopOnlyWhenInactive
    }

    public func allows(_ kind: AttentionKind, on channel: NotificationChannelID) -> Bool {
        isOn(NotificationCategory(kind: kind), channel)
    }

    public func isOn(_ category: NotificationCategory, _ channel: NotificationChannelID) -> Bool {
        (routes[category] ?? Self.default.routes[category] ?? []).contains(channel)
    }

    public mutating func set(_ category: NotificationCategory, _ channel: NotificationChannelID, _ on: Bool) {
        var set = routes[category] ?? Self.default.routes[category] ?? []
        if on { set.insert(channel) } else { set.remove(channel) }
        routes[category] = set
    }

    private enum CodingKeys: String, CodingKey { case routes, desktopOnlyWhenInactive }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([String: [String]].self, forKey: .routes) ?? [:]
        var routes = Self.default.routes
        for (key, channels) in raw {
            guard let category = NotificationCategory(rawValue: key) else { continue }
            routes[category] = Set(channels.compactMap(NotificationChannelID.init(rawValue:)))
        }
        self.routes = routes
        desktopOnlyWhenInactive = try c.decodeIfPresent(Bool.self, forKey: .desktopOnlyWhenInactive) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var raw: [String: [String]] = [:]
        for (category, channels) in routes { raw[category.rawValue] = channels.map(\.rawValue).sorted() }
        try c.encode(raw, forKey: .routes)
        try c.encode(desktopOnlyWhenInactive, forKey: .desktopOnlyWhenInactive)
    }
}

extension Notification.Name {
    static let notificationPreferencesChanged = Notification.Name("ai.osaurus.notificationPreferencesChanged")
}

public enum NotificationPreferencesStore {
    private nonisolated(unsafe) static var cached: NotificationPreferences?
    private nonisolated(unsafe) static var overrideURL: URL?
    private static let lock = NSLock()

    /// Test hook. Pass nil to restore the real path.
    public nonisolated static func setOverrideFileURL(_ url: URL?) {
        lock.withLock {
            overrideURL = url
            cached = nil
        }
    }

    public nonisolated static func snapshot() -> NotificationPreferences {
        if let cached = lock.withLock({ cached }) { return cached }
        let loaded = load() ?? .default
        lock.withLock { cached = loaded }
        return loaded
    }

    /// Nil when there is no file or it did not decode. An undecodable file is
    /// left where it is (the next save replaces it), never read as empty.
    nonisolated static func load() -> NotificationPreferences? {
        guard let data = try? Data(contentsOf: fileURL()) else { return nil }
        return try? JSONDecoder().decode(NotificationPreferences.self, from: data)
    }

    public nonisolated static func save(_ prefs: NotificationPreferences) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = fileURL()
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(prefs).write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            return
        }
        lock.withLock { cached = prefs }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .notificationPreferencesChanged, object: nil)
        }
    }

    private nonisolated static func fileURL() -> URL {
        lock.withLock { overrideURL } ?? OsaurusPaths.notificationPreferencesFile()
    }
}
