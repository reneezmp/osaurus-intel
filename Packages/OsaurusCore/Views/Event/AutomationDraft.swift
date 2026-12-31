//
//  AutomationDraft.swift
//  osaurus
//
//  Everything the automation editor holds, apart from the views: loading a
//  stored automation, saying why it can't be saved yet, and building what
//  Save writes. Only the settings the person actually changed are written
//  over the stored automation, so a setting the editor doesn't show (or one
//  the engine changed while the sheet was open) survives.
//

import Foundation

struct FolderSourceDraft: Equatable {
    var path: String?
    var bookmark: Data?
    var recursive = false
    var responsiveness: Responsiveness = .balanced
}

struct FeedSourceDraft: Equatable {
    var url = ""
    var pollMinutes = RSSSourceConfig.defaultPollIntervalSeconds / 60
    var catchUp: SourceCatchUpPolicy = .latestOnly
    var maxItems = RSSSourceConfig.defaultMaxItemsPerTick
}

struct MacAppSourceDraft: Equatable {
    var bundleID = ""
    var name = ""
    var events: Set<MacAppEvent> = [.launched]
}

struct AutomationDraft: Equatable {
    var kind: EventSourceKind
    var name = ""
    var isEnabled = true

    var schedule = ScheduleFrequencyDraft()
    var folder = FolderSourceDraft()
    var feed = FeedSourceDraft()
    var reasons: Set<AppEventReason> = [.appLaunched]
    var macApp = MacAppSourceDraft()

    var keywordsAny = ""
    var keywordsAll = ""
    var pathGlobs = ""
    var conditions = ""

    var actionKind: EventActionKind = .agent
    var target: AgentDispatchTarget?
    var instructions = ""
    var folderPath: String?
    var folderBookmark: Data?
    var freshSession = true
    var model: String?

    var allowsOverlap = false
    var maxQueued = 0
    var missedFire: EventMissedFirePolicy = .runOnce

    /// A new automation of `kind`, with that kind's usual queueing.
    init(kind: EventSourceKind) {
        self.kind = kind
        freshSession = AgentEventAction.defaultFreshSession(for: kind)
        load(delivery: .defaults(for: kind))
        if kind == .schedule {
            // An hour from now, on the minute, so a one-time pick starts valid.
            let soon = Date().addingTimeInterval(3600).timeIntervalSinceReferenceDate
            schedule.date = Date(timeIntervalSinceReferenceDate: (soon / 60).rounded(.up) * 60)
        }
    }

    init(event: OsaurusEvent) {
        self.init(kind: event.sourceKind)
        name = event.name
        isEnabled = event.isEnabled
        switch event.source {
        case .schedule(let config):
            schedule = ScheduleFrequencyDraft(config.frequency)
        case .folder(let config):
            folder = FolderSourceDraft(
                path: config.path, bookmark: config.bookmark, recursive: config.recursive,
                responsiveness: config.responsiveness)
        case .rss(let config):
            feed = FeedSourceDraft(
                url: config.url, pollMinutes: max(1, config.pollIntervalSeconds / 60), catchUp: config.catchUp,
                maxItems: config.maxItemsPerTick)
        case .runFailed:
            break
        case .app(let config):
            reasons = Set(config.reasons)
        case .macApp(let config):
            macApp = MacAppSourceDraft(bundleID: config.bundleID, name: config.name, events: Set(config.events))
        }
        keywordsAny = event.filter.keywordsAny.joined(separator: ", ")
        keywordsAll = event.filter.keywordsAll.joined(separator: ", ")
        pathGlobs = event.filter.pathGlobs.joined(separator: ", ")
        conditions = event.filter.conditions.map { "\($0.path) = \($0.equals)" }.joined(separator: "\n")
        actionKind = event.action.kind
        switch event.action {
        case .agent(let action):
            target = action.target
            instructions = action.instructions
            folderPath = action.folderPath
            folderBookmark = action.folderBookmark
            freshSession = action.freshSessionPerFire
        case .prompt(let action):
            instructions = action.instructions
            model = action.model
        }
        load(delivery: event.delivery)
    }

    private mutating func load(delivery: EventDeliveryPolicy) {
        allowsOverlap = delivery.allowsOverlappingRuns
        maxQueued = delivery.maxQueued
        missedFire = delivery.missedFirePolicy
    }

    // MARK: - What the editor shows

    var filterClauses: Set<EventFilterClause> { kind.descriptor.filterClauses }
    /// Feed items carry their own id and are never repeated.
    var dedupesForGood: Bool { kind.descriptor.dedupeMode == .durable }
    /// A folder is worked through by one loop, so it has no queue to set.
    var hasQueue: Bool { kind != .folder }
    /// Check intervals the editor offers, in minutes, and the stored one when
    /// it is another.
    var pollChoices: [Int] {
        let usual = [5, 15, 30, 60, 180, 360, 720, 1440]
        return usual.contains(feed.pollMinutes) ? usual : (usual + [feed.pollMinutes]).sorted()
    }

    static func pollTitle(minutes: Int) -> String {
        switch minutes {
        case 60: return L("Every hour")
        case 1440: return L("Once a day")
        case let m where m > 60 && m % 60 == 0: return String(format: L("Every %d hours"), m / 60)
        default: return String(format: L("Every %d minutes"), minutes)
        }
    }

    // MARK: - Validation

    /// Why this can't be saved yet, in words for the person; nil when it can.
    /// `loaded` is the draft as the editor opened it: a one-time schedule that
    /// is over can still be renamed.
    func problem(loaded: AutomationDraft? = nil, agentExists: (UUID) -> Bool, now: Date = Date()) -> String? {
        if trimmed(name).isEmpty { return L("Give it a name.") }
        switch kind {
        case .schedule:
            if schedule.type == .once, schedule.date <= now, schedule != loaded?.schedule { return L("Pick a time that is still to come.") }
            if schedule.type == .cron, CronParser(schedule.cron) == nil {
                return L("The cron expression isn't valid.")
            }
        case .folder:
            if folder.path == nil { return L("Choose a folder to watch.") }
        case .rss:
            if RSSSourceConfig(url: feed.url).feedURL == nil {
                return L("Enter the feed's address, starting with http or https.")
            }
        case .runFailed:
            break
        case .app:
            if reasons.isEmpty { return L("Pick at least one thing that happens in Osaurus.") }
        case .macApp:
            if macApp.bundleID.isEmpty { return L("Choose the app to watch.") }
            if macApp.events.isEmpty { return L("Pick at least one thing the app does.") }
        }
        if filterClauses.contains(.conditions), Self.conditionList(conditions) == nil {
            return L("Write each condition as path = value.")
        }
        if actionKind == .agent {
            guard let id = target?.localId, Agent.canRunAutomations(id), agentExists(id) else {
                return L("Choose an agent.")
            }
        }
        if trimmed(instructions).isEmpty { return L("Write what it should do.") }
        return nil
    }

    // MARK: - Building

    /// What Save writes. `loaded` is the draft as the editor opened it and
    /// `current` the automation as it is stored now; both nil for a new one.
    func build(loaded: AutomationDraft?, current: OsaurusEvent?, now: Date = Date()) -> OsaurusEvent {
        func changed<Value: Equatable>(_ keyPath: KeyPath<AutomationDraft, Value>) -> Bool {
            guard current != nil, let loaded else { return true }
            return self[keyPath: keyPath] != loaded[keyPath: keyPath]
        }

        var event =
            current
            ?? OsaurusEvent(
                name: trimmed(name), source: newSource(), action: newAction(),
                delivery: .defaults(for: kind), createdAt: now, updatedAt: now)
        if changed(\.name) { event.name = trimmed(name) }
        if changed(\.isEnabled) { event.isEnabled = isEnabled }

        // The source.
        switch event.source {
        case .schedule(var config):
            if changed(\.schedule) {
                let frequency = schedule.frequency
                if frequency != config.frequency {
                    config.frequency = frequency
                }
                event.source = .schedule(config)
            }
        case .folder(var config):
            if changed(\.folder.path) {
                config.path = folder.path
                config.bookmark = folder.bookmark
            }
            if changed(\.folder.recursive) { config.recursive = folder.recursive }
            if changed(\.folder.responsiveness) { config.responsiveness = folder.responsiveness }
            event.source = .folder(config)
        case .rss(var config):
            if changed(\.feed.url) { config.url = trimmed(feed.url) }
            if changed(\.feed.pollMinutes) { config.pollIntervalSeconds = feed.pollMinutes * 60 }
            if changed(\.feed.catchUp) { config.catchUp = feed.catchUp }
            if changed(\.feed.maxItems) { config.maxItemsPerTick = feed.maxItems }
            event.source = .rss(config)
        case .runFailed:
            break
        case .app:
            if changed(\.reasons) { event.source = .app(AppEventsSourceConfig(reasons: Array(reasons))) }
        case .macApp:
            if changed(\.macApp) {
                event.source = .macApp(
                    MacAppSourceConfig(bundleID: macApp.bundleID, name: macApp.name, events: Array(macApp.events)))
            }
        }

        // "Only when": clauses the editor doesn't show for this kind stay.
        var filter = event.filter
        if filterClauses.contains(.keywords) {
            if changed(\.keywordsAny) {
                filter.keywordsAny = EventFilter(keywordsAny: Self.list(keywordsAny)).keywordsAny
            }
            if changed(\.keywordsAll) {
                filter.keywordsAll = EventFilter(keywordsAll: Self.list(keywordsAll)).keywordsAll
            }
        }
        if filterClauses.contains(.pathGlobs), changed(\.pathGlobs) {
            filter.pathGlobs = EventFilter(pathGlobs: Self.list(pathGlobs)).pathGlobs
        }
        if filterClauses.contains(.conditions), changed(\.conditions) {
            filter.conditions = Self.conditionList(conditions) ?? filter.conditions
        }
        event.filter = filter

        // The action.
        if current != nil, changed(\.actionKind) {
            event.action = newAction()
        } else {
            switch event.action {
            case .agent(var action):
                if changed(\.target) { action.target = target }
                if changed(\.instructions) { action.instructions = trimmed(instructions) }
                // A folder automation works in the watched folder.
                if kind != .folder, changed(\.folderPath) {
                    action.folderPath = folderPath
                    action.folderBookmark = folderBookmark
                }
                if changed(\.freshSession) { action.freshSessionPerFire = freshSession }
                event.action = .agent(action)
            case .prompt(var action):
                if changed(\.instructions) { action.instructions = trimmed(instructions) }
                if changed(\.model) { action.model = model }
                event.action = .prompt(action)
            }
        }

        // Queueing.
        var delivery = event.delivery
        if changed(\.allowsOverlap) { delivery.allowsOverlappingRuns = allowsOverlap }
        if changed(\.maxQueued) {
            delivery.maxQueued = min(max(0, maxQueued), EventDeliveryPolicy.maxQueuedCeiling)
        }
        if kind == .schedule, changed(\.missedFire) { delivery.missedFirePolicy = missedFire }
        event.delivery = delivery
        return event
    }

    private func newSource() -> EventSource {
        switch kind {
        case .schedule: .schedule(ScheduleSourceConfig(frequency: schedule.frequency))
        case .folder:
            .folder(
                FolderSourceConfig(
                    path: folder.path, bookmark: folder.bookmark, recursive: folder.recursive,
                    responsiveness: folder.responsiveness))
        case .rss:
            .rss(
                RSSSourceConfig(
                    url: feed.url, pollIntervalSeconds: feed.pollMinutes * 60, catchUp: feed.catchUp,
                    maxItemsPerTick: feed.maxItems))
        case .runFailed: .runFailed(RunFailedSourceConfig())
        case .app: .app(AppEventsSourceConfig(reasons: Array(reasons)))
        case .macApp:
            .macApp(
                MacAppSourceConfig(bundleID: macApp.bundleID, name: macApp.name, events: Array(macApp.events)))
        }
    }

    private func newAction() -> EventAction {
        switch actionKind {
        case .agent:
            .agent(
                AgentEventAction(
                    target: target, instructions: trimmed(instructions),
                    folderPath: kind == .folder ? nil : folderPath,
                    folderBookmark: kind == .folder ? nil : folderBookmark,
                    freshSessionPerFire: freshSession))
        case .prompt:
            .prompt(PromptEventAction(instructions: trimmed(instructions), model: model))
        }
    }

    // MARK: - Text

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// nil when a line isn't `path = value`.
    static func conditionList(_ text: String) -> [EventCondition]? {
        var conditions: [EventCondition] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            conditions.append(EventCondition(path: parts[0], equals: parts[1]))
        }
        return conditions
    }
}

// MARK: - Editor request

/// What the editor sheet opens with.
struct AutomationEditorRequest: Identifiable {
    let id = UUID()
    var existing: OsaurusEvent?
    /// Pre-chosen source for a new automation; nil shows the picker.
    var kind: EventSourceKind?
    var name = ""
    var instructions = ""
    var initialAgentId: UUID?
    /// Presets for a ready-made idea.
    var frequency: ScheduleFrequency?
}
