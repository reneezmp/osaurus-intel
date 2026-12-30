//
//  ScheduleManager.swift
//  osaurus
//
//  The schedule view of Automations. `EventManager` stores and runs every
//  schedule (`ScheduleEventSource`); this keeps the older API the Schedules
//  screen, settings as text, `osaurus_inspect` and plugin import use. It runs
//  nothing and never writes `schedules/`.
//

import Combine
import Foundation

/// Notification posted when schedules change
extension Notification.Name {
    public static let schedulesChanged = Notification.Name("schedulesChanged")
    public static let scheduleExecutionCompleted = Notification.Name("scheduleExecutionCompleted")
}

/// Outcome of a manual `runNow` press (upstream `7666cc6ba`).
public enum ScheduleRunNowResult: Sendable, Equatable {
    case started
    case alreadyRunning
    case notFound
    /// Intel: no agent of the user's own is chosen, so it can never run.
    case needsAgent
}

@MainActor
public final class ScheduleManager: ObservableObject {
    public static let shared = ScheduleManager(manager: .shared)

    // MARK: - Observable State

    /// All schedules
    @Published public private(set) var schedules: [Schedule] = []

    /// Per-agent schedule counts, kept in sync with `schedules`.
    /// Lets `AgentCard` look up its count in O(1) instead of
    /// re-filtering the array on every render.
    @Published public private(set) var scheduleCountsByAgent: [UUID: Int] = [:]

    /// Currently running tasks (schedule ID -> run info)
    @Published public private(set) var runningTasks: [UUID: ScheduleRunInfo] = [:]

    // MARK: - Private State

    private let manager: EventManager
    private var observers: Set<AnyCancellable> = []
    private var definitions: [Definition] = []

    /// What a change to is worth announcing (run bookkeeping is not).
    private struct Definition: Equatable {
        var id: UUID
        var name: String
        var isEnabled: Bool
        var updatedAt: Date
    }

    // MARK: - Initialization

    init(manager: EventManager) {
        self.manager = manager
        manager.reloadNow()
        apply(manager.events, announce: false)
        manager.$events.dropFirst()
            .sink { [weak self] events in self?.apply(events, announce: true) }
            .store(in: &observers)
        manager.$runningCounts.dropFirst()
            .sink { [weak self] counts in self?.applyRunning(counts) }
            .store(in: &observers)
        manager.$ledgerRevision.dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.apply(self.manager.events, announce: false)
            }
            .store(in: &observers)
    }

    // MARK: - Mapping

    private static func isSchedule(_ event: OsaurusEvent) -> Bool {
        event.sourceKind == .schedule && event.action.kind == .agent
    }

    private func schedule(from event: OsaurusEvent) -> Schedule? {
        guard let config = event.source.schedule, let action = event.action.agent else { return nil }
        return Schedule(
            id: event.id,
            name: event.name,
            instructions: action.instructions,
            target: action.target,
            parameters: event.parameters,
            folderPath: action.folderPath,
            folderBookmark: action.folderBookmark,
            frequency: config.frequency,
            isEnabled: event.isEnabled,
            lastRunAt: event.lastRunAt,
            lastTriggeredAt: event.lastFiredAt,
            lastChatSessionId: event.lastSessionId,
            runHistory: manager.cachedRuns(eventId: event.id).compactMap { Self.historyEntry($0, of: event) },
            createdAt: event.createdAt,
            updatedAt: event.updatedAt)
    }

    private static func historyEntry(_ run: EventRun, of event: OsaurusEvent) -> ScheduleRunHistoryEntry? {
        let status: ScheduleRunStatus
        switch run.status {
        case .running, .awaitingUser: status = .running
        case .succeeded: status = .succeeded
        case .failed: status = .failed
        case .cancelled: status = .cancelled
        case .suppressed: status = .skipped
        case .received, .queued, .filtered, .duplicate: return nil
        }
        return ScheduleRunHistoryEntry(
            id: run.id, scheduleId: event.id, agentId: event.agentId, status: status,
            startedAt: run.startedAt ?? run.firedAt, endedAt: run.finishedAt, chatSessionId: run.sessionId,
            errorMessage: run.error)
    }

    /// `schedule` written over `event`, keeping what a schedule has no field
    /// for (filter, delivery, chat per run, last status).
    private static func event(applying schedule: Schedule, to event: OsaurusEvent?) -> OsaurusEvent {
        var action = event?.action.agent ?? AgentEventAction()
        action.target = schedule.target
        action.instructions = schedule.instructions
        action.folderPath = schedule.folderPath
        action.folderBookmark = schedule.folderBookmark
        var out =
            event
            ?? OsaurusEvent(
                id: schedule.id, name: schedule.name,
                source: .schedule(ScheduleSourceConfig(frequency: schedule.frequency)), action: .agent(action),
                createdAt: schedule.createdAt)
        out.name = schedule.name
        out.isEnabled = schedule.isEnabled
        out.source = .schedule(ScheduleSourceConfig(frequency: schedule.frequency))
        out.action = .agent(action)
        out.parameters = schedule.parameters
        out.lastFiredAt = schedule.lastTriggeredAt
        out.lastRunAt = schedule.lastRunAt
        out.lastSessionId = schedule.lastChatSessionId
        return out
    }

    private func apply(_ events: [OsaurusEvent], announce: Bool) {
        let mine = events.filter(Self.isSchedule)
        schedules = mine.compactMap { schedule(from: $0) }
        var counts: [UUID: Int] = [:]
        for schedule in schedules {
            guard let agentId = schedule.agentId else { continue }
            counts[agentId, default: 0] += 1
        }
        if counts != scheduleCountsByAgent { scheduleCountsByAgent = counts }
        let now = mine.map {
            Definition(id: $0.id, name: $0.name, isEnabled: $0.isEnabled, updatedAt: $0.updatedAt)
        }
        guard now != definitions else { return }
        definitions = now
        if announce { NotificationCenter.default.post(name: .schedulesChanged, object: nil) }
    }

    private func applyRunning(_ counts: [UUID: Int]) {
        var next: [UUID: ScheduleRunInfo] = [:]
        for schedule in schedules where (counts[schedule.id] ?? 0) > 0 {
            next[schedule.id] =
                runningTasks[schedule.id]
                ?? ScheduleRunInfo(
                    scheduleId: schedule.id, scheduleName: schedule.name, agentId: schedule.agentId,
                    chatSessionId: manager.liveSessionId(eventId: schedule.id) ?? UUID())
        }
        runningTasks = next
    }

    // MARK: - Public API

    /// Land queued writes (app termination, tests).
    nonisolated static func flushPendingWrites() {
        EventManager.flushPendingWrites()
    }

    /// Reload from disk. Synchronous: callers read `schedules` right after.
    public func refresh() {
        manager.reloadNow()
        apply(manager.events, announce: false)
    }

    /// Number of schedules linked to the given agent.
    public func scheduleCount(forAgentId agentId: UUID) -> Int {
        scheduleCountsByAgent[agentId] ?? 0
    }

    /// Create a new schedule
    @discardableResult
    public func create(
        name: String,
        instructions: String,
        agentId: UUID? = nil,
        target: AgentDispatchTarget? = nil,
        parameters: [String: String] = [:],
        folderPath: String? = nil,
        folderBookmark: Data? = nil,
        frequency: ScheduleFrequency,
        isEnabled: Bool = true
    ) -> Schedule {
        let schedule = Schedule(
            id: UUID(),
            name: name,
            instructions: instructions,
            agentId: agentId,
            target: target,
            parameters: parameters,
            folderPath: folderPath,
            folderBookmark: folderBookmark,
            frequency: frequency,
            isEnabled: isEnabled,
            createdAt: Date(),
            updatedAt: Date()
        )
        let created = manager.create(Self.event(applying: schedule, to: nil))
        print("[Osaurus] Created schedule: \(schedule.name)")
        return self.schedule(from: created) ?? schedule
    }

    /// Update an existing schedule
    public func update(_ schedule: Schedule) {
        let existing = manager.event(for: schedule.id)
        if let existing, !Self.isSchedule(existing) { return }
        let event = Self.event(applying: schedule, to: existing)
        if existing == nil { manager.create(event) } else { manager.update(event) }
        print("[Osaurus] Updated schedule: \(schedule.name)")
    }

    /// Delete a schedule
    @discardableResult
    public func delete(id: UUID) -> Bool {
        guard schedule(for: id) != nil else { return false }
        return manager.delete(id: id)
    }

    /// Toggle a schedule's enabled state. A run already going finishes.
    public func setEnabled(_ id: UUID, enabled: Bool) {
        guard var event = manager.event(for: id), Self.isSchedule(event) else { return }
        event.isEnabled = enabled
        manager.update(event)
    }

    /// Get a schedule by ID
    public func schedule(for id: UUID) -> Schedule? {
        schedules.first { $0.id == id }
    }

    /// Check if a schedule is currently running
    public func isRunning(_ scheduleId: UUID) -> Bool {
        runningTasks[scheduleId] != nil
    }

    /// Manually trigger a schedule to run now. Overlapping a scheduled run
    /// is a deliberate refuse — the UI should surface `.alreadyRunning`
    /// rather than start a second turn or toast a fake Started.
    @discardableResult
    public func runNow(_ scheduleId: UUID) -> ScheduleRunNowResult {
        guard let event = manager.event(for: scheduleId), Self.isSchedule(event) else { return .notFound }
        if manager.isRunning(scheduleId) || manager.queuedCount(scheduleId) > 0 { return .alreadyRunning }
        guard Agent.canRunAutomations(event.agentId) else { return .needsAgent }
        let result = manager.runScheduleNow(event)
        if result.accepted { return .started }
        if let reason = result.reason, EventManager.isTargetProblem(reason) { return .needsAgent }
        return .alreadyRunning
    }

    // MARK: - Plugin Grouping

    /// Key used in `Schedule.parameters` to group schedules by the plugin they
    /// were installed from. Set by the Claude plugin importer.
    nonisolated public static let pluginIdParameterKey = "pluginId"

    /// Returns all schedules associated with a plugin id.
    public func schedules(forPluginId pluginId: String) -> [Schedule] {
        schedules.filter { $0.parameters[Self.pluginIdParameterKey] == pluginId }
    }

    /// Delete every schedule installed by a plugin. Returns the number deleted.
    @discardableResult
    public func deleteByPluginId(_ pluginId: String) -> Int {
        let matches = schedules(forPluginId: pluginId)
        var count = 0
        for schedule in matches where delete(id: schedule.id) {
            count += 1
        }
        return count
    }

    /// Cancel a running schedule execution
    public func cancelExecution(_ scheduleId: UUID) {
        manager.cancelRuns(eventId: scheduleId)
    }
}
