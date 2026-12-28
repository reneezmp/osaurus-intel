//
//  ScheduleManager.swift
//  osaurus
//
//  Manages scheduled tasks with precise timer-based execution.
//  Uses efficient scheduling that only wakes when needed.
//

import Foundation

/// Notification posted when schedules change
extension Notification.Name {
    public static let schedulesChanged = Notification.Name("schedulesChanged")
    public static let scheduleExecutionCompleted = Notification.Name("scheduleExecutionCompleted")
}

/// Manages scheduled AI tasks with precise timer-based execution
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
    public static let shared = ScheduleManager()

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

    /// The task that waits for the next scheduled execution
    private nonisolated(unsafe) var timerTask: Task<Void, Never>?

    /// Active execution tasks
    private var executionTasks: [UUID: Task<Void, Never>] = [:]

    /// Observer for timezone changes
    private nonisolated(unsafe) var timezoneObserver: NSObjectProtocol?

    // MARK: - Initialization

    private init() {
        // Load schedules from disk
        refresh()

        // Check for missed schedules on startup
        checkForMissedSchedules()

        // Schedule the next timer
        scheduleNextTimer()

        // Listen for timezone changes
        timezoneObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleNextTimer()
            }
        }

        print("[Osaurus] ScheduleManager initialized with \(schedules.count) schedules")
    }

    deinit {
        if let observer = timezoneObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        timerTask?.cancel()
    }

    // MARK: - Public API

    /// Serial queue for every `ScheduleStore` write (upstream #2128): saves
    /// used to run synchronously on the main actor and showed up in hang
    /// reports. Mutations apply to `schedules` in memory first, then queue
    /// the write; one queue keeps the writes in order.
    private nonisolated static let ioQueue = DispatchQueue(
        label: "com.dinoki.osaurus.schedule-io", qos: .userInitiated)

    private nonisolated static func persist(_ work: @escaping @Sendable () -> Void) {
        ioQueue.async(execute: work)
    }

    /// Land queued schedule writes (app termination, tests).
    nonisolated static func flushPendingWrites() {
        ioQueue.sync {}
    }

    /// Reload schedules from disk. Intel keeps this synchronous (callers
    /// read `schedules` right after); the load runs on the I/O queue, so it
    /// sees every write queued before it.
    public func refresh() {
        schedules = Self.ioQueue.sync { ScheduleStore.loadAll() }
        recomputeAgentCounts()
    }

    /// Apply a created/updated schedule in memory (upstream), so the timer
    /// and the UI see it without waiting on disk.
    private func applyLocal(_ schedule: Schedule) {
        if let index = schedules.firstIndex(where: { $0.id == schedule.id }) {
            schedules[index] = schedule
        } else {
            schedules.append(schedule)
        }
        recomputeAgentCounts()
    }

    /// Number of schedules linked to the given agent.
    public func scheduleCount(forAgentId agentId: UUID) -> Int {
        scheduleCountsByAgent[agentId] ?? 0
    }

    private func recomputeAgentCounts() {
        var counts: [UUID: Int] = [:]
        for schedule in schedules {
            guard let agentId = schedule.agentId else { continue }
            counts[agentId, default: 0] += 1
        }
        scheduleCountsByAgent = counts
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

        applyLocal(schedule)
        Self.persist { ScheduleStore.save(schedule) }
        scheduleNextTimer()

        NotificationCenter.default.post(name: .schedulesChanged, object: nil)
        print("[Osaurus] Created schedule: \(schedule.name)")

        return schedule
    }

    /// Update an existing schedule
    public func update(_ schedule: Schedule) {
        var updated = schedule
        updated.updatedAt = Date()
        applyLocal(updated)
        Self.persist { [updated] in ScheduleStore.save(updated) }
        scheduleNextTimer()

        NotificationCenter.default.post(name: .schedulesChanged, object: nil)
        print("[Osaurus] Updated schedule: \(schedule.name)")
    }

    /// Delete a schedule
    @discardableResult
    public func delete(id: UUID) -> Bool {
        // Cancel any running execution
        if let task = executionTasks[id] {
            task.cancel()
            executionTasks.removeValue(forKey: id)
        }
        runningTasks.removeValue(forKey: id)

        guard schedules.contains(where: { $0.id == id }) else { return false }
        schedules.removeAll { $0.id == id }
        recomputeAgentCounts()
        Self.persist { _ = ScheduleStore.delete(id: id) }
        scheduleNextTimer()

        NotificationCenter.default.post(name: .schedulesChanged, object: nil)
        print("[Osaurus] Deleted schedule: \(id)")

        return true
    }

    /// Toggle a schedule's enabled state
    public func setEnabled(_ id: UUID, enabled: Bool) {
        guard var schedule = schedules.first(where: { $0.id == id }) else { return }
        schedule.isEnabled = enabled
        schedule.updatedAt = Date()
        applyLocal(schedule)
        Self.persist { [schedule] in ScheduleStore.save(schedule) }
        scheduleNextTimer()

        NotificationCenter.default.post(name: .schedulesChanged, object: nil)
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
        guard let schedule = schedules.first(where: { $0.id == scheduleId }) else {
            return .notFound
        }
        if isInFlight(schedule.id) { return .alreadyRunning }
        guard Agent.canRunAutomations(schedule.agentId) else { return .needsAgent }
        return executeSchedule(schedule) ? .started : .notFound
    }

    /// In flight from the moment of dispatch, not only once the dispatcher
    /// returns a handle — otherwise a second trigger during dispatch overlaps.
    private func isInFlight(_ scheduleId: UUID) -> Bool {
        runningTasks[scheduleId] != nil || executionTasks[scheduleId] != nil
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
        if let task = executionTasks[scheduleId] {
            task.cancel()
            executionTasks.removeValue(forKey: scheduleId)
        }

        runningTasks.removeValue(forKey: scheduleId)
    }

    // MARK: - Timer Management

    /// Cancel the current timer task
    private func cancelTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    /// Schedule the next timer based on all enabled schedules
    private func scheduleNextTimer() {
        cancelTimer()

        // Find the next schedule to run
        let enabledSchedules = schedules.filter { $0.isEnabled }
        guard !enabledSchedules.isEmpty else {
            print("[Osaurus] No enabled schedules, timer cancelled")
            return
        }

        // Find the soonest next run date
        let now = Date()
        var soonestDate: Date?
        var schedulesToRun: [Schedule] = []

        for schedule in enabledSchedules {
            guard let nextRun = schedule.nextRunDateAfterExecutionAnchor(asOf: now) else { continue }

            if soonestDate == nil || nextRun < soonestDate! {
                soonestDate = nextRun
                schedulesToRun = [schedule]
            } else if let soonest = soonestDate, abs(nextRun.timeIntervalSince(soonest)) < 1 {
                // Same time (within 1 second tolerance)
                schedulesToRun.append(schedule)
            }
        }

        guard let fireDate = soonestDate else {
            print("[Osaurus] No upcoming schedule runs")
            return
        }

        let delay = max(0, fireDate.timeIntervalSince(now))
        print(
            "[Osaurus] Next schedule timer in \(String(format: "%.1f", delay)) seconds (\(schedulesToRun.count) schedule(s))"
        )

        // Use Task with sleep - clean async/await approach that works with @MainActor
        timerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.timerFired()
            } catch {
                // Task was cancelled
            }
        }
    }

    /// Called when the timer fires
    private func timerFired() {
        let now = Date()

        // Find all schedules that should run now
        let schedulesToRun = schedules.filter { schedule in
            guard schedule.isEnabled else { return false }
            guard !isInFlight(schedule.id) else { return false }
            return schedule.shouldRunNow(asOf: now)
        }

        // Stamp each schedule with its own slot — the shared soonest
        // fireDate is only the wake time, not the identity of every due row.
        // An early Task.sleep wake must not stamp a second before the slot
        // (that re-armed the same slot and replayed it on launch).
        for schedule in schedulesToRun {
            executeSchedule(schedule, scheduledFireTime: schedule.scheduledFireTime(asOf: now))
        }

        // Schedule the next timer
        scheduleNextTimer()
    }

    /// Check for any schedules that were missed while app was closed
    private func checkForMissedSchedules() {
        let now = Date()

        for schedule in schedules where schedule.isEnabled {
            guard !isInFlight(schedule.id) else { continue }

            if case .once(let date) = schedule.frequency {
                if date <= now && schedule.executionAnchor == nil {
                    print("[Osaurus] Found missed once schedule: \(schedule.name)")
                    executeSchedule(schedule, scheduledFireTime: date)
                }
            } else if schedule.executionAnchor != nil,
                let slot = schedule.latestDueSlot(asOf: now)
            {
                // Catch up once, stamped with the latest due slot, so a long
                // absence does not replay one skipped slot per launch.
                print("[Osaurus] Found missed recurring schedule: \(schedule.name)")
                executeSchedule(schedule, scheduledFireTime: slot)
            }
        }
    }

    // MARK: - Execution

    /// Execute a schedule by dispatching to TaskDispatcher.
    /// `scheduledFireTime` is the slot the timer or missed path was armed
    /// for. `runNow` leaves it nil and stamps wall clock.
    @discardableResult
    private func executeSchedule(_ schedule: Schedule, scheduledFireTime: Date? = nil) -> Bool {
        if isInFlight(schedule.id) { return false }

        // Schedules MUST target an explicit custom agent (upstream
        // `BuiltInAgentGuard`). nil or built-in agentIds were previously
        // coerced to `Agent.defaultId`; the Schedules editor already offers
        // only custom agents, so this only stops records made another way.
        if let rejection = Agent.rejectBuiltInForExternalSurface(
            schedule.agentId,
            source: "schedule/executeSchedule"
        ) {
            print("[Osaurus] Skipping schedule '\(schedule.name)': \(rejection.message)")
            return false
        }

        var triggeredSchedule = schedule
        triggeredSchedule.lastTriggeredAt = scheduledFireTime ?? Date()
        applyLocal(triggeredSchedule)
        Self.persist { [triggeredSchedule] in ScheduleStore.save(triggeredSchedule) }

        runningTasks[triggeredSchedule.id] = ScheduleRunInfo(
            scheduleId: triggeredSchedule.id,
            scheduleName: triggeredSchedule.name,
            agentId: triggeredSchedule.agentId,
            chatSessionId: UUID()
        )

        let request = DispatchRequest(
            prompt: triggeredSchedule.instructions,
            agentId: triggeredSchedule.agentId,
            title: triggeredSchedule.name,
            parameters: triggeredSchedule.parameters,
            folderPath: triggeredSchedule.folderPath,
            folderBookmark: triggeredSchedule.folderBookmark,
            source: .schedule,
            // The key groups runs under this schedule in the sidebar; each
            // run still gets its own chat (upstream #3007).
            externalSessionKey: triggeredSchedule.id.uuidString,
            reattachSession: false
        )

        print("[Osaurus] Executing schedule: \(triggeredSchedule.name)")

        let task = Task { @MainActor in
            guard let result = await AutomationRunner.run(request) else {
                print("[Osaurus] Failed to dispatch schedule: \(triggeredSchedule.name)")
                self.executionTasks.removeValue(forKey: triggeredSchedule.id)
                self.runningTasks.removeValue(forKey: triggeredSchedule.id)
                return
            }

            self.handleResult(result, schedule: triggeredSchedule)
        }

        executionTasks[triggeredSchedule.id] = task
        return true
    }

    // MARK: - Result Handling

    /// Update schedule metadata after task completion.
    /// Result UI is handled by the NotchView.
    private func handleResult(_ result: DispatchResult, schedule: Schedule) {
        defer {
            executionTasks.removeValue(forKey: schedule.id)
            runningTasks.removeValue(forKey: schedule.id)
        }

        switch result {
        case .completed(let sessionId):
            let chatSessionId = sessionId ?? UUID()

            // Start from the live row (edits during the run survive) and never
            // record a completion earlier than the slot it consumed.
            var updatedSchedule = schedules.first(where: { $0.id == schedule.id }) ?? schedule
            let completionTime = Date()
            updatedSchedule.lastRunAt = max(completionTime, updatedSchedule.lastTriggeredAt ?? completionTime)
            updatedSchedule.lastChatSessionId = chatSessionId
            if case .once = schedule.frequency { updatedSchedule.isEnabled = false }

            applyLocal(updatedSchedule)
            Self.persist { [updatedSchedule] in ScheduleStore.save(updatedSchedule) }

            NotificationCenter.default.post(
                name: .scheduleExecutionCompleted,
                object: nil,
                userInfo: [
                    "scheduleId": schedule.id,
                    "sessionId": chatSessionId,
                    "agentId": schedule.agentId ?? Agent.defaultId,
                ]
            )
            print("[Osaurus] Schedule completed: \(schedule.name)")

        case .cancelled:
            print("[Osaurus] Schedule cancelled: \(schedule.name)")

        case .failed(let error):
            print("[Osaurus] Schedule failed: \(schedule.name) - \(error)")
        }
    }
}
