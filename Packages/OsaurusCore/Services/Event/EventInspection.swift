//
//  EventInspection.swift
//  osaurus
//
//  Read-only projections of events and their run ledger for
//  `osaurus_inspect` (scope `automations`; the pre-rename `events` and the
//  legacy `schedules` / `watchers` scopes still answer, the last two
//  narrowed to schedule and folder automations).
//

import Foundation

@MainActor
enum EventInspection {
    /// Inspect scopes that list events, and the source kind each narrows to.
    static let scopeSourceKinds: [String: EventSourceKind?] = [
        "automations": nil,
        "events": nil,
        "schedules": .schedule,
        "watchers": .folder,
    ]

    static func statusSummary(_ events: [OsaurusEvent] = EventManager.shared.events) -> [String: Any] {
        var bySource: [String: Int] = [:]
        for event in events { bySource[event.sourceKind.rawValue, default: 0] += 1 }
        let failing = events.filter { $0.lastStatus == .failed }.map(\.name)
        return [
            "total": events.count,
            "enabled": events.filter(\.isEnabled).count,
            "by_source": bySource,
            "last_run_failed": failing,
        ]
    }

    /// Rows for a list scope. `filter`: enabled | disabled | failed | a
    /// source kind (`schedule`, `folder`, `rss`) |
    /// an action kind (`agent`, `prompt`).
    static func list(scope: String, filter: String?) -> [[String: Any]] {
        var events = EventManager.shared.events
        if let kind = scopeSourceKinds[scope] ?? nil {
            events = events.filter { $0.sourceKind == kind }
        }
        switch filter?.lowercased() {
        case "enabled": events = events.filter(\.isEnabled)
        case "disabled": events = events.filter { !$0.isEnabled }
        case "failed": events = events.filter { $0.lastStatus == .failed }
        case .some(let raw):
            if let kind = EventSourceKind(rawValue: raw) {
                events = events.filter { $0.sourceKind == kind }
            } else if let action = EventActionKind(rawValue: raw) {
                events = events.filter { $0.action.kind == action }
            }
        case .none:
            break
        }
        return events.map(listItem)
    }

    static func listItem(_ event: OsaurusEvent) -> [String: Any] {
        var item: [String: Any] = [
            "id": event.id.uuidString,
            "name": event.name,
            "enabled": event.isEnabled,
            "source": event.sourceKind.rawValue,
            "source_summary": event.sourceSummary,
            "action": event.action.kind.rawValue,
            "runs": actionLabel(event),
        ]
        if let status = event.lastStatus { item["last_status"] = status.rawValue }
        if let last = event.lastRunAt { item["last_run_at"] = EventPayload.iso8601(last) }
        if let next = event.nextFireDate() { item["next_fire_at"] = EventPayload.iso8601(next) }
        if let problem = targetProblem(event)?.reason ?? agentProblem(event) { item["problem"] = problem }
        return item
    }

    /// An agent that exists but may not run automations (the Default agent).
    private static func agentProblem(_ event: OsaurusEvent) -> String? {
        event.action.agent.flatMap { AutomationTurnWorker.agentRejection($0.target) }
    }

    static func find(_ idOrName: String, scope: String) -> OsaurusEvent? {
        let uuid = UUID(uuidString: idOrName)
        let kind = scopeSourceKinds[scope] ?? nil
        return EventManager.shared.events.first { event in
            (kind == nil || event.sourceKind == kind)
                && (event.id == uuid || event.name.caseInsensitiveCompare(idOrName) == .orderedSame)
        }
    }

    static func detail(_ event: OsaurusEvent, runs: [EventRun]) -> [String: Any] {
        var detail = listItem(event)
        switch event.source {
        case .schedule(let s):
            detail["frequency"] = s.frequency.displayDescription
            detail["missed_fire_policy"] = event.delivery.missedFirePolicy.rawValue
        case .folder(let f):
            detail["path"] = f.path ?? ""
            detail["recursive"] = f.recursive
            detail["responsiveness"] = f.responsiveness.rawValue
        case .rss(let r):
            detail["url"] = r.url
            detail["poll_interval_seconds"] = r.pollIntervalSeconds
            detail["catch_up"] = r.catchUp.rawValue
            detail["max_items_per_tick"] = r.maxItemsPerTick
        case .runFailed:
            break
        case .app(let a):
            detail["reasons"] = a.reasons.map(\.rawValue)
        case .macApp(let m):
            detail["bundle_id"] = m.bundleID
            detail["app_name"] = m.displayName
            detail["app_events"] = m.events.map(\.rawValue)
            detail["app_installed"] = !m.bundleID.isEmpty && MacAppLocator.isInstalled(bundleID: m.bundleID)
        }
        switch event.action {
        case .agent(let a):
            detail["instructions"] = a.instructions
            detail["fresh_session_per_fire"] = a.freshSessionPerFire
        case .prompt(let p):
            detail["instructions"] = p.instructions
            detail["model"] = PromptRunWorker.resolvedModel(p) ?? NSNull()
        }
        detail["delivery"] = [
            "mode": event.delivery.mode.rawValue,
            "max_concurrent": event.delivery.maxConcurrent,
            "max_queued": event.delivery.maxQueued,
            "dedupe": event.delivery.dedupe.mode.rawValue,
            "dedupe_window_seconds": Int(event.delivery.dedupeWindowSeconds),
        ]
        let status = EventManager.shared.status(of: event.id)
        if !status.isEmpty { detail["source_status"] = status.inspection }
        detail["running"] = EventManager.shared.isRunning(event.id)
        detail["queued"] = EventManager.shared.queuedCount(event.id)
        detail["recent_runs"] = runs.map(runItem)
        return detail
    }

    static func runItem(_ run: EventRun) -> [String: Any] {
        var item: [String: Any] = [
            "run_id": run.id.uuidString,
            "status": run.status.rawValue,
            "fired_at": EventPayload.iso8601(run.firedAt),
        ]
        if let reason = run.reason { item["reason"] = reason }
        if let error = run.error { item["error"] = error }
        if let session = run.sessionId { item["session_id"] = session.uuidString }
        if let seconds = run.durationSeconds { item["duration_seconds"] = (seconds * 10).rounded() / 10 }
        return item
    }

    static func actionLabel(_ event: OsaurusEvent) -> String {
        switch event.action {
        case .agent(let a):
            return targetName(a.target)
        case .prompt(let p):
            return p.model ?? L("Default model")
        }
    }

    /// What each run produces, for the list's When → Do → Result line.
    static func resultLabel(_ event: OsaurusEvent) -> String {
        switch event.action {
        case .agent(let a):
            return a.freshSessionPerFire ? L("New chat each run") : L("Continues one chat")
        case .prompt:
            return L("One answer, no tools")
        }
    }

    static func targetName(_ target: AgentDispatchTarget?) -> String {
        switch target {
        case .none: return L("No agent selected")
        case .local(let id): return AgentManager.shared.agent(for: id)?.name ?? L("Missing agent")
        // Workspace agents are not on Intel.
        case .workspace: return L("Missing agent")
        }
    }

    /// Something the automation points at that no longer exists, or nil.
    static func targetProblem(
        _ event: OsaurusEvent, lookup: EventTargetLookup = .live
    ) -> EventTargetProblem? {
        switch event.action {
        case .agent(let action):
            guard let target = action.target else { return .agentNotSelected }
            if case .local(let id) = target, !lookup.agentExists(id) { return .agentDeleted }
        case .prompt:
            break
        }
        return nil
    }
}

/// Something about the automation itself that stops every run until the
/// person fixes it. Each is recorded once, not on every fire.
enum EventTargetProblem: String, Sendable {
    case agentNotSelected = "agent_not_selected"
    case agentDeleted = "agent_deleted"

    var reason: String { rawValue }

    var message: String {
        switch self {
        case .agentNotSelected: L("This automation has no agent to run. Pick an agent.")
        case .agentDeleted: L("The agent this automation runs was deleted. Pick another agent.")
        }
    }
}

/// Existence checks behind `EventInspection.targetProblem`; injectable so
/// pipeline tests can use placeholder agents.
@MainActor
struct EventTargetLookup {
    var agentExists: @MainActor (UUID) -> Bool = { AgentManager.shared.agent(for: $0) != nil }
    static let live = EventTargetLookup()
}
