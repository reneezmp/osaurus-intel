//
//  AutomationPresentation.swift
//  osaurus
//
//  What the list and detail views say about an automation: its state, its
//  steps, what search matches, and why a run didn't happen.
//

import Foundation

@MainActor
enum AutomationPresentation {
    /// What a row's badge says, strongest first.
    enum State: Equatable {
        case running(queued: Int)
        case needsAgent
        case off
        case next(String)
        case last(EventRunStatus)
        /// A one-time schedule whose time has passed.
        case completed
        case on
    }

    /// An agent automation whose agent is missing, or is one that can't run
    /// automations.
    static func needsAgent(_ event: OsaurusEvent, lookup: EventTargetLookup = .live) -> Bool {
        guard case .agent(let action) = event.action else { return false }
        guard let id = action.target?.localId, Agent.canRunAutomations(id) else { return true }
        return !lookup.agentExists(id)
    }

    static func state(
        _ event: OsaurusEvent, isRunning: Bool, queued: Int, lookup: EventTargetLookup = .live
    ) -> State {
        if isRunning { return .running(queued: queued) }
        if needsAgent(event, lookup: lookup) { return .needsAgent }
        if !event.isEnabled { return .off }
        if let next = event.nextRunDescription { return .next(next) }
        if let status = event.lastStatus { return .last(status) }
        if isOver(event) { return .completed }
        return .on
    }

    /// A one-time schedule whose time has passed.
    static func isOver(_ event: OsaurusEvent) -> Bool {
        event.sourceKind == .schedule && event.nextFireDate() == nil
    }

    static func label(_ state: State) -> String {
        switch state {
        case .running(let queued):
            queued > 0 ? String(format: L("Running, %d waiting"), queued) : L("Running")
        case .needsAgent: L("Needs an agent")
        case .off: L("Off")
        case .next(let when): when
        case .last(let status): status.displayName
        case .completed: L("Completed")
        case .on: L("On")
        }
    }

    /// When → Do → Result.
    static func flow(_ event: OsaurusEvent) -> String {
        [event.sourceSummary, EventInspection.actionLabel(event), EventInspection.resultLabel(event)]
            .joined(separator: " → ")
    }

    // MARK: - List

    /// Words someone might type for a kind, besides its name (the old
    /// Schedules and Watchers pages included).
    private static func searchWords(_ kind: EventSourceKind) -> String {
        let descriptor = kind.descriptor
        var words = [descriptor.displayName, descriptor.listTitle]
        switch kind {
        case .schedule: words += ["schedule", "scheduled"]
        case .folder: words += ["watcher", "watchers", "folder"]
        case .rss: words += ["feed", "rss"]
        case .runFailed, .app, .macApp: break
        }
        return words.joined(separator: " ")
    }

    static func matches(_ event: OsaurusEvent, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return [event.name, event.sourceSummary, EventInspection.actionLabel(event), searchWords(event.sourceKind)]
            .contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    /// The automations of the list, grouped by trigger in the registry's order.
    static func groups(_ events: [OsaurusEvent], query: String) -> [(kind: EventSourceKind, events: [OsaurusEvent])] {
        let found = events.filter { matches($0, query: query) }
        return EventSourceRegistry.listKinds.compactMap { kind in
            let mine = found.filter { $0.sourceKind == kind }
            return mine.isEmpty ? nil : (kind, mine)
        }
    }

    /// A copy that stays off until the person turns it on, so nothing runs
    /// twice by surprise. It no longer belongs to the plugin that made it.
    static func duplicate(_ event: OsaurusEvent, now: Date = Date()) -> OsaurusEvent {
        var parameters = event.parameters
        parameters[OsaurusEvent.pluginIdParameterKey] = nil
        return OsaurusEvent(
            name: String(format: L("%@ copy"), event.name),
            isEnabled: false,
            source: event.source,
            filter: event.filter,
            action: event.action,
            delivery: event.delivery,
            parameters: parameters,
            createdAt: now,
            updatedAt: now)
    }

    /// An automation from an exported file: a new one, off, without the run
    /// state or folder permission of the Mac it came from. nil when the file
    /// isn't an automation this app can run.
    static func imported(from data: Data, now: Date = Date()) -> OsaurusEvent? {
        guard var event = try? EventStore.decoder.decode(OsaurusEvent.self, from: data) else { return nil }
        // A bookmark opens a folder without asking, so only the path is
        // taken: the person sees it and turns the automation on themselves.
        if case .folder(var config) = event.source {
            config.bookmark = nil
            event.source = .folder(config)
        }
        if case .agent(var action) = event.action {
            action.folderBookmark = nil
            event.action = .agent(action)
        }
        event.name = event.name.replacingOccurrences(of: "\n", with: " ")
        var copy = duplicate(event, now: now)
        copy.name = event.name
        return copy
    }

    // MARK: - History

    /// Why a run did not happen, or how it ended; nil when the status says it all.
    static func explanation(_ run: EventRun) -> String? {
        let reason = run.reason ?? ""
        if reason.hasPrefix("filtered") { return L("It didn't match \"Only when\".") }
        if reason.hasPrefix("duplicate_of") { return L("This one was already handled.") }
        switch reason {
        case "busy": return L("It was still busy with the run before.")
        case "queue_full": return L("Too many were already waiting.")
        case "disabled": return L("It was turned off.")
        case "agent_not_selected", "agent_unavailable", "agent_deleted": return L("It needs an agent.")
        case "interrupted", "app_quit": return L("Osaurus quit before it finished.")
        case "cancelled", "event_deleted": return nil
        default: break
        }
        if let error = run.error, !error.isEmpty { return error }
        return nil
    }

    static func duration(_ seconds: TimeInterval) -> String {
        seconds < 60
            ? String(format: L("%d s"), Int(seconds.rounded()))
            : String(format: L("%d min"), Int((seconds / 60).rounded()))
    }

    /// The exported file is the same JSON the automation is stored as.
    static func exportData(_ event: OsaurusEvent) throws -> Data {
        try EventStore.encoder.encode(event)
    }
}
