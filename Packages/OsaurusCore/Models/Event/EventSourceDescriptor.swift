//
//  EventSourceDescriptor.swift
//  osaurus
//
//  Everything static the app knows about one source kind: how it is shown,
//  which payload block it fills, how its runs are labeled and queued, how
//  repeats are detected, and which values it hands to instructions and
//  workflow inputs. `EventSourceRegistry.descriptor(for:)` is the only
//  lookup; adding a kind means adding a descriptor here and an adapter in
//  `EventManager.adapters` (see docs/AUTOMATIONS.md, "Adding a source kind").
//
//  Config-dependent behavior (summaries, sample payloads, config
//  round-trip) stays on the closed `EventSource` enum so the compiler finds
//  every place a new kind must be handled.
//

import Foundation

/// How a kind's repeats are detected.
public enum EventDedupeMode: String, Codable, CaseIterable, Sendable {
    /// Every occurrence runs (folder passes, id-less streams).
    case none
    /// A repeated delivery id inside a time window is a duplicate
    /// (schedule slots, webhook idempotency keys, channel event ids).
    case window
    /// A delivery id is a duplicate forever (mail Message-ID, feed guid):
    /// survives relaunch, cursor resets and ledger pruning.
    case durable
}

/// Whether one source tick yields one occurrence per item or one per batch.
public enum EventEmitMode: String, Codable, CaseIterable, Sendable {
    case perItem = "per_item"
    case perBatch = "per_batch"
}

/// The filter clauses that mean something for a kind; the editor shows
/// only these and drops the rest on save.
public enum EventFilterClause: String, CaseIterable, Sendable {
    case senders
    case keywords
    case pathGlobs
    case conditions
}

protocol EventSourceDescriptor: Sendable {
    var kind: EventSourceKind { get }
    var displayName: String { get }
    var icon: String { get }
    /// One line under the title in "Add Automation".
    var subtitle: String { get }
    /// The kind in the Workflows screens' words ("At a set time"), where
    /// Settings says `displayName`.
    var friendlyTitle: String { get }
    /// One example line under `friendlyTitle`.
    var friendlyExample: String { get }
    /// Top-level payload key this kind fills (`schedule`, `webhook`, …).
    var payloadRoot: String { get }
    /// Runtime session source of the agent runs it starts — what tool and
    /// publish gates see. The session row persists `.automation` plus this
    /// kind (`SessionSource.runtimeSource(automationKind:)`).
    var sessionSource: SessionSource { get }
    /// Insights request source for its activity rows.
    var requestSource: RequestSource { get }
    var defaultDelivery: EventDeliveryPolicy { get }
    var defaultFreshSession: Bool { get }
    var dedupeMode: EventDedupeMode { get }
    var emitMode: EventEmitMode { get }
    /// Offered in the Add Automation picker. Channel rules are added from
    /// Channels instead.
    var isOfferedInPicker: Bool { get }
    /// Group title and subtitle on the Automations list (picker kinds only).
    var listTitle: String { get }
    var listSubtitle: String { get }
    /// Title of the Automations History chip; nil = no chip.
    var historyChipTitle: String? { get }
    var filterClauses: Set<EventFilterClause> { get }
    /// Label of the `{{text}}` trigger value.
    var textLabel: String { get }
    /// A caller-supplied conversation key picks the chat (webhook
    /// `X-Osaurus-Conversation`).
    var usesConversationSessions: Bool { get }
    /// Payload paths the Senders filter matches against.
    var senderPaths: [String] { get }
    /// Kind-specific trigger values (the common `text`, `fired_at` and
    /// `event.name` are appended by `EventTriggerValues.catalog`).
    func triggerValues(sample: JSONValue?) -> [EventTriggerValue]
    /// Content from outside the app that an agent prompt must carry as
    /// untrusted text, with the label the wrapper names; nil for kinds whose
    /// payload is app-authored.
    func untrustedContent(payload: JSONValue, eventName: String) -> (content: String, source: String)?
}

extension EventSourceDescriptor {
    var friendlyTitle: String { displayName }
    var friendlyExample: String { subtitle }
    var emitMode: EventEmitMode { .perItem }
    var isOfferedInPicker: Bool { true }
    var listTitle: String { displayName }
    var listSubtitle: String { subtitle }
    var historyChipTitle: String? { displayName }
    var usesConversationSessions: Bool { false }
    var senderPaths: [String] { [] }
    func untrustedContent(payload: JSONValue, eventName: String) -> (content: String, source: String)? { nil }
}

enum EventSourceRegistry {
    static func descriptor(for kind: EventSourceKind) -> any EventSourceDescriptor {
        switch kind {
        case .schedule: ScheduleSourceDescriptor()
        case .folder: FolderSourceDescriptor()
        case .rss: RSSSourceDescriptor()
        case .runFailed: RunFailedSourceDescriptor()
        case .app: AppEventsSourceDescriptor()
        case .macApp: MacAppSourceDescriptor()
        }
    }

    static var all: [any EventSourceDescriptor] {
        EventSourceKind.allCases.map(descriptor(for:))
    }

    /// Kinds offered in "Add Automation", in display order.
    static var pickerKinds: [EventSourceKind] {
        EventSourceKind.allCases.filter { descriptor(for: $0).isOfferedInPicker }
    }

    /// Groups in the Automations list: every kind, so a
    /// stored automation of a retired kind still shows (and says why).
    static var listKinds: [EventSourceKind] {
        EventSourceKind.allCases
    }

    /// Payload roots every occurrence has, before the kind's own block.
    static let commonPayloadRoots: Set<String> = ["event", "fired_at", "text"]

    static var payloadRoots: Set<String> {
        commonPayloadRoots.union(all.map(\.payloadRoot))
    }
}

// MARK: - Descriptors

struct ScheduleSourceDescriptor: EventSourceDescriptor {
    var kind: EventSourceKind { .schedule }
    var displayName: String { L("Schedule") }
    var icon: String { "calendar.badge.clock" }
    var subtitle: String { L("At set times or intervals") }
    var friendlyTitle: String { L("At a set time") }
    var friendlyExample: String { L("Every morning, every Friday, every hour.") }
    var listTitle: String { L("Schedules") }
    var listSubtitle: String { L("Run at set times or intervals.") }
    var payloadRoot: String { "schedule" }
    var sessionSource: SessionSource { .schedule }
    var requestSource: RequestSource { .schedule }
    /// A busy schedule skips its slot.
    var defaultDelivery: EventDeliveryPolicy { EventDeliveryPolicy(mode: .serial, maxQueued: 0) }
    var defaultFreshSession: Bool { true }
    var dedupeMode: EventDedupeMode { .window }
    var filterClauses: Set<EventFilterClause> { [] }
    var textLabel: String { L("Main text (empty for schedules)") }

    func triggerValues(sample: JSONValue?) -> [EventTriggerValue] {
        [.init(path: "schedule.scheduled_for", label: L("Scheduled time"))]
    }
}

struct FolderSourceDescriptor: EventSourceDescriptor {
    var kind: EventSourceKind { .folder }
    var displayName: String { L("Folder") }
    var icon: String { "folder.badge.gearshape" }
    var subtitle: String { L("When files in a folder change") }
    var friendlyTitle: String { L("When a file shows up") }
    var friendlyExample: String { L("Watch a folder like Downloads or Desktop.") }
    var listTitle: String { L("Folder watchers") }
    var listSubtitle: String { L("Run when files in a folder change.") }
    var payloadRoot: String { "folder" }
    var sessionSource: SessionSource { .watcher }
    var requestSource: RequestSource { .watcher }
    /// A folder converges in one loop; its passes are never repeats.
    var defaultDelivery: EventDeliveryPolicy {
        EventDeliveryPolicy(mode: .serial, maxQueued: 0, dedupe: EventDedupePolicy.none)
    }
    /// Follow-up passes build on the previous one's chat.
    var defaultFreshSession: Bool { false }
    var dedupeMode: EventDedupeMode { .none }
    var emitMode: EventEmitMode { .perBatch }
    var filterClauses: Set<EventFilterClause> { [.pathGlobs] }
    var textLabel: String { L("Main text (changed files, one per line)") }

    func triggerValues(sample: JSONValue?) -> [EventTriggerValue] {
        [
            .init(path: "folder.changed_paths", label: L("Changed files")),
            .init(path: "folder.path", label: L("Watched folder")),
        ]
    }
}

struct RSSSourceDescriptor: EventSourceDescriptor {
    var kind: EventSourceKind { .rss }
    var displayName: String { L("RSS Feed") }
    var icon: String { "dot.radiowaves.up.forward" }
    var subtitle: String { L("When a feed publishes a new item") }
    var friendlyTitle: String { L("When a site posts something new") }
    var friendlyExample: String { L("Follow a blog, a podcast, or a news feed.") }
    var listTitle: String { L("Feeds") }
    var listSubtitle: String { L("Run when an RSS, Atom or JSON feed has a new item.") }
    var payloadRoot: String { "feed" }
    var sessionSource: SessionSource { .automation }
    var requestSource: RequestSource { .automation }
    /// Items are worked through one at a time.
    var defaultDelivery: EventDeliveryPolicy { EventDeliveryPolicy(mode: .serial, maxQueued: 50, dedupe: .durable) }
    var defaultFreshSession: Bool { true }
    /// A feed item's guid never runs twice.
    var dedupeMode: EventDedupeMode { .durable }
    var filterClauses: Set<EventFilterClause> { [.keywords, .conditions] }
    var textLabel: String { L("Main text (title, then summary)") }

    func triggerValues(sample: JSONValue?) -> [EventTriggerValue] {
        [
            .init(path: "feed.item.title", label: L("Item title")),
            .init(path: "feed.item.link", label: L("Item link")),
            .init(path: "feed.item.summary", label: L("Item summary")),
            .init(path: "feed.item.content", label: L("Item content")),
            .init(path: "feed.item.published", label: L("Published")),
            .init(path: "feed.item.author", label: L("Author")),
            .init(path: "feed.item.categories", label: L("Categories")),
            .init(path: "feed.title", label: L("Feed title")),
            .init(path: "feed.url", label: L("Feed URL")),
        ]
    }

    func untrustedContent(payload: JSONValue, eventName: String) -> (content: String, source: String)? {
        let title = payload.value(atPath: "feed.item.title")?.stringValue ?? ""
        let summary = payload.value(atPath: "feed.item.summary")?.stringValue ?? ""
        let url = payload.value(atPath: "feed.url")?.stringValue ?? ""
        return (summary.isEmpty ? title : "\(title)\n\n\(summary)", "Feed item from \(url) for event \"\(eventName)\"")
    }
}

struct RunFailedSourceDescriptor: EventSourceDescriptor {
    var kind: EventSourceKind { .runFailed }
    var displayName: String { L("Run Failed") }
    var icon: String { "exclamationmark.triangle" }
    var subtitle: String { L("When another automation fails") }
    var friendlyTitle: String { L("When something goes wrong") }
    var friendlyExample: String { L("Run a follow-up when another automation fails.") }
    var listTitle: String { L("Failure handlers") }
    var listSubtitle: String { L("Run when another automation fails.") }
    var payloadRoot: String { "failure" }
    var sessionSource: SessionSource { .automation }
    var requestSource: RequestSource { .automation }
    var defaultDelivery: EventDeliveryPolicy { EventDeliveryPolicy(mode: .serial, maxQueued: 20) }
    var defaultFreshSession: Bool { true }
    var dedupeMode: EventDedupeMode { .window }
    var filterClauses: Set<EventFilterClause> { [.conditions] }
    var textLabel: String { L("Main text (the error)") }

    func triggerValues(sample: JSONValue?) -> [EventTriggerValue] {
        [
            .init(path: "failure.error", label: L("Error")),
            .init(path: "failure.automation.name", label: L("Automation that failed")),
            .init(path: "failure.run_id", label: L("Run ID")),
            .init(path: "failure.kind", label: L("What failed")),
            .init(path: "failure.caller", label: L("Started by")),
            .init(path: "failure.finished_at", label: L("Failed at")),
        ]
    }
}

struct AppEventsSourceDescriptor: EventSourceDescriptor {
    var kind: EventSourceKind { .app }
    var displayName: String { L("App Event") }
    var icon: String { "power" }
    var subtitle: String { L("When Osaurus starts, or this automation is turned on or changed") }
    var friendlyTitle: String { L("When Osaurus opens") }
    var friendlyExample: String { L("Start the day with something ready for you.") }
    var listTitle: String { L("App events") }
    var listSubtitle: String { L("Run when Osaurus starts, or the automation is turned on or changed.") }
    var payloadRoot: String { "app" }
    var sessionSource: SessionSource { .automation }
    var requestSource: RequestSource { .automation }
    /// A busy automation skips the event.
    var defaultDelivery: EventDeliveryPolicy {
        EventDeliveryPolicy(mode: .serial, maxQueued: 0, dedupe: EventDedupePolicy.none)
    }
    var defaultFreshSession: Bool { true }
    var dedupeMode: EventDedupeMode { .none }
    var filterClauses: Set<EventFilterClause> { [] }
    var textLabel: String { L("Main text (what happened)") }

    func triggerValues(sample: JSONValue?) -> [EventTriggerValue] {
        [
            .init(path: "app.reason", label: L("What happened")),
            .init(path: "app.app_version", label: L("App version")),
        ]
    }
}

struct MacAppSourceDescriptor: EventSourceDescriptor {
    var kind: EventSourceKind { .macApp }
    var displayName: String { L("Mac App") }
    var icon: String { "macwindow" }
    var subtitle: String { L("When an app opens, quits, or comes to the front") }
    var friendlyTitle: String { L("When an app opens") }
    var friendlyExample: String { L("Run something when you open Xcode, or quit Final Cut Pro.") }
    var listTitle: String { L("Mac apps") }
    var listSubtitle: String { L("Run when an app opens, quits, or comes to or leaves the front.") }
    var payloadRoot: String { "mac_app" }
    var sessionSource: SessionSource { .automation }
    var requestSource: RequestSource { .automation }
    /// Switching apps back and forth must not pile up runs: a busy
    /// automation skips the event.
    var defaultDelivery: EventDeliveryPolicy {
        EventDeliveryPolicy(mode: .serial, maxQueued: 0, dedupe: EventDedupePolicy.none)
    }
    var defaultFreshSession: Bool { true }
    var dedupeMode: EventDedupeMode { .none }
    var filterClauses: Set<EventFilterClause> { [] }
    var textLabel: String { L("Main text (what the app did)") }

    func triggerValues(sample: JSONValue?) -> [EventTriggerValue] {
        [
            .init(path: "mac_app.event", label: L("What the app did")),
            .init(path: "mac_app.name", label: L("App name")),
            .init(path: "mac_app.bundle_id", label: L("Bundle ID")),
            .init(path: "mac_app.pid", label: L("Process ID")),
        ]
    }
}
