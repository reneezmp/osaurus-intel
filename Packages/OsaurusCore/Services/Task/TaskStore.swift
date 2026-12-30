//
//  TaskStore.swift
//  osaurus
//
//  The task ledger's store: an in-memory, observable list of recent tasks
//  (queued, running, waiting, finished) backed by the `tasks` / `task_events`
//  tables of `SchedulerDatabase`, plus the Default queue's policy.
//
//  Intel port of the durable half of upstream 1.x `Services/Task/TaskStore`.
//  Differences: `ObservableObject` instead of `@Observable` (macOS 13);
//  SQLite writes go through one background queue so the main actor never
//  touches the database; the queue policy (paused, max waiting) lives in
//  UserDefaults so a paused queue is honoured from the first dispatch after
//  launch, before the database has opened.
//
//  Hard rules (docs/UPSTREAM_SYNC.md, "Task queue, 2026-12-01"):
//  - The ledger records. It never starts, resumes or re-queues anything: a
//    task's prompt is never stored, and at launch every task the last launch
//    left open is closed (waiting -> cancelled, running -> interrupted), as
//    upstream does. A queued task therefore never runs "later by surprise".
//  - A terminal task never changes state again.
//  - Leases (slice 3) only describe liveness. The store renews the lease of
//    a running task while its run is still held by the manager; when the
//    lease expires the task is shown as Stale, and "Mark as failed" edits the
//    record only: it never stops, retries or re-queues the run.
//

import Combine
import Foundation

@MainActor
public final class TaskStore: ObservableObject {
    public static let shared = TaskStore(database: .shared, defaults: .standard, opensDatabase: true)

    static let policyDefaultsKey = "ai.osaurus.tasks.queuePolicy.v1"
    /// Tasks kept in memory (newest first); the database keeps more.
    static let recentLimit = 300

    /// Newest first: active tasks of this launch plus recent history.
    @Published public private(set) var tasks: [OsaurusTask] = []
    /// The Default queue. Its `policy.paused` / `maxPending` are live.
    @Published public private(set) var queue: TaskQueue
    /// Fires when the policy changes, so the manager re-evaluates admission.
    public let policyChanged = PassthroughSubject<TaskQueuePolicy, Never>()
    /// Running tasks whose lease expired (shown as Stale). Refreshed by
    /// `heartbeat()`.
    @Published public private(set) var staleIds: Set<UUID> = []

    /// Lease length and renewal cadence come from `TaskLease`.
    static let leaseOwner = "osaurus-app"

    private let database: SchedulerDatabase
    private let opensDatabase: Bool
    private let defaults: UserDefaults
    private let writer = DispatchQueue(label: "ai.osaurus.tasks.writer", qos: .utility)
    /// Injectable clock (tests).
    private let now: () -> Date
    /// Whether the run in chat session `id` is still held by the manager;
    /// only such runs get their lease renewed.
    var isRunAlive: (UUID) -> Bool = { _ in true }
    private var heartbeatTask: Task<Void, Never>?

    private var started = false
    /// Status subscriptions of live runs, by ledger id.
    private var subscriptions: [UUID: AnyCancellable] = [:]
    /// Ledger id of the open task for a background run (its chat session id).
    private var openLedgerId: [UUID: UUID] = [:]
    /// Background runs the user stopped from the Tasks tab.
    private var stoppedByUser: Set<UUID> = []

    public var policy: TaskQueuePolicy { queue.policy }

    init(
        database: SchedulerDatabase, defaults: UserDefaults, opensDatabase: Bool,
        now: @escaping () -> Date = Date.init
    ) {
        self.now = now
        self.database = database
        self.defaults = defaults
        self.opensDatabase = opensDatabase
        var loaded = TaskQueue.makeDefault()
        if let data = defaults.data(forKey: Self.policyDefaultsKey),
            let policy = try? JSONDecoder().decode(TaskQueuePolicy.self, from: data)
        {
            loaded.policy = policy
        }
        self.queue = loaded
    }

    // MARK: - Launch

    /// Opens the store and closes whatever the last launch left open. Safe to
    /// call once at launch; nothing here starts a run.
    public func start() async {
        guard !started else { return }
        started = true
        let db = database
        let opens = opensDatabase
        let limit = Self.recentLimit
        let loaded: (open: [OsaurusTask], recent: [OsaurusTask])? = await withCheckedContinuation { continuation in
            writer.async {
                do {
                    if opens { try db.open() }
                    try? db.pruneTasks()
                    let recent = try db.tasks(limit: limit)
                    let open = try db.tasks(states: TaskState.allCases.filter { !$0.isTerminal }, limit: 1000)
                    continuation.resume(returning: (open, recent))
                } catch {
                    print("[TaskStore] open failed: \(error)")
                    continuation.resume(returning: nil)
                }
            }
        }
        guard let loaded else {
            // Memory-only for this launch; nothing is lost that could re-run.
            started = false
            return
        }
        let live = Set(tasks.map(\.id))
        let now = Date()
        var recovered: [UUID: OsaurusTask] = [:]
        for task in loaded.open where !live.contains(task.id) {
            let closed = Self.closedAtLaunch(task, at: now)
            recovered[task.id] = closed.task
            persist(closed.task, event: closed.event)
        }
        var merged = tasks
        for row in loaded.recent where !live.contains(row.id) {
            merged.append(recovered[row.id] ?? row)
        }
        merged.sort { $0.createdAt > $1.createdAt }
        tasks = Array(merged.prefix(Self.recentLimit))
        if opens { startHeartbeat() }
    }

    /// What the last launch left open becomes: a task still waiting is
    /// `cancelled`, one that had started is `interrupted`.
    static func closedAtLaunch(_ task: OsaurusTask, at now: Date) -> (task: OsaurusTask, event: TaskEvent) {
        var closed = task
        let wasWaiting = task.state == .queued || task.state == .received || task.state == .admitted
        closed.transition(to: wasWaiting ? .cancelled : .interrupted, at: now)
        closed.reason = "interrupted"
        closed.version += 1
        let event = TaskEvent(
            taskId: task.id, at: now, kind: wasWaiting ? .cancelled : .finished, actor: .system("launch"),
            reason: "interrupted")
        return (closed, event)
    }

    // MARK: - Queue policy

    public func setPaused(_ paused: Bool) {
        guard queue.policy.paused != paused else { return }
        queue.policy.paused = paused
        policyDidChange()
    }

    /// nil (or 0 is "no waiting allowed") limits waiting tasks; nil is unlimited.
    public func setMaxPending(_ value: Int?) {
        let clamped = value.map { min(max(0, $0), TaskQueuePolicy.maxPendingCeiling) }
        guard queue.policy.maxPending != clamped else { return }
        queue.policy.maxPending = clamped
        policyDidChange()
    }

    private func policyDidChange() {
        if let data = try? JSONEncoder().encode(queue.policy) {
            defaults.set(data, forKey: Self.policyDefaultsKey)
        }
        policyChanged.send(queue.policy)
    }

    // MARK: - Recording

    /// Starts recording a live background run. The run's status drives the
    /// task's state from here on; the ledger never drives the run. Returns the
    /// ledger id.
    @discardableResult
    func track(_ state: BackgroundTaskState, waitReason: String? = nil) -> UUID {
        // A reattached dispatch reuses the chat session id; its earlier task
        // can only still be open if it was abandoned.
        if let previous = openLedgerId[state.id] {
            finish(ledgerId: previous, as: .cancelled, reason: "replaced", error: nil, summary: nil)
        }
        let source = state.source
        let work: TaskWork =
            source == .delegation
            ? .subagent(SubagentWork(agentId: state.agentId, parentSessionId: nil, toolCallId: nil, model: nil))
            : .agentTurn(
                AgentTurnWork(agentId: state.agentId, source: source, externalSessionKey: state.externalSessionKey))
        let actor: TaskActor
        switch source {
        case .selfSchedule, .delegation: actor = .agent(state.agentId)
        case .chat, .imported: actor = .user
        case .plugin: actor = .system(state.sourcePluginId ?? "plugin")
        case .schedule, .watcher, .http, .automation: actor = .system(source.rawValue)
        }
        var task = OsaurusTask(
            title: state.taskTitle, queueId: queue.id, origin: TaskOrigin(source: source), createdBy: actor, work: work)
        task.sessionId = state.id
        task.transition(to: .queued)
        task.waitReason = waitReason
        let initial = TaskState(state.status)
        if initial != .queued { task.transition(to: initial) }
        if initial == .running {
            task.attemptCount = 1
            task.lease = TaskLease(owner: Self.leaseOwner, at: now())
        }
        task.version = 1
        upsertLocal(task)
        persist(
            task, event: TaskEvent(taskId: task.id, kind: .enqueued, actor: actor, reason: waitReason))
        if initial == .running { journal(task.id, .started) }
        openLedgerId[state.id] = task.id

        let ledgerId = task.id
        subscriptions[ledgerId] = state.$status
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] status in
                // `@Published` emits on the main actor (the status is only
                // written there); `assumeIsolated` is macOS 14+, so not used.
                self?.statusChanged(ledgerId: ledgerId, status: status)
            }
        return ledgerId
    }

    /// A task that was refused at the door (the waiting list was full): recorded
    /// as finished-without-running so the refusal is visible, never queued.
    func recordRefused(title: String, agentId: UUID?, source: SessionSource, reason: String) {
        let actor: TaskActor = agentId.map { .agent($0) } ?? .system(source.rawValue)
        var task = OsaurusTask(
            title: title, queueId: queue.id, origin: TaskOrigin(source: source), createdBy: actor,
            work: .agentTurn(AgentTurnWork(agentId: agentId, source: source)))
        task.transition(to: .suppressed)
        task.reason = reason
        task.version = 1
        upsertLocal(task)
        persist(task, event: TaskEvent(taskId: task.id, kind: .suppressed, actor: actor, reason: reason))
    }

    /// The user pressed Stop in the Tasks tab for the run in chat session
    /// `sessionId`; the journal then names them.
    func noteStoppedByUser(sessionId: UUID) {
        stoppedByUser.insert(sessionId)
    }

    /// The manager dropped a run from its registry while its task was still
    /// open: close it so nothing stays "Running" forever.
    func closeIfOpen(backgroundId: UUID) {
        guard let ledgerId = openLedgerId[backgroundId] else { return }
        finish(ledgerId: ledgerId, as: .cancelled, reason: "removed", error: nil, summary: nil)
    }

    func journal(_ taskId: UUID, _ kind: TaskEventKind, actor: TaskActor? = nil, reason: String? = nil) {
        guard let task = task(id: taskId) else { return }
        persist(nil, event: TaskEvent(taskId: task.id, kind: kind, actor: actor, reason: reason))
    }

    private func statusChanged(ledgerId: UUID, status: BackgroundTaskStatus) {
        guard let task = task(id: ledgerId), !task.state.isTerminal else { return }
        let next = TaskState(status)
        guard next != task.state else { return }
        switch status {
        case .completed(let summary):
            finish(ledgerId: ledgerId, as: .succeeded, reason: nil, error: nil, summary: summary)
        case .failed(let summary):
            finish(ledgerId: ledgerId, as: .failed, reason: "error", error: summary, summary: nil)
        case .cancelled:
            finish(ledgerId: ledgerId, as: .cancelled, reason: nil, error: nil, summary: nil)
        case .queued, .running, .waitingForInput:
            var updated = task
            let previous = task.state
            updated.transition(to: next, at: now())
            updated.version += 1
            if next == .running, previous == .queued { updated.attemptCount = max(1, updated.attemptCount) }
            // The run (re)started: its owner holds a fresh lease.
            if next == .running { updated.lease = TaskLease(owner: Self.leaseOwner, at: now()) }
            if next != .running { staleIds.remove(ledgerId) }
            upsertLocal(updated)
            let kind: TaskEventKind =
                next == .waitingUser ? .waitingUser : (previous == .waitingUser ? .resumed : .started)
            persist(updated, event: TaskEvent(taskId: ledgerId, kind: kind))
        }
    }

    private func finish(
        ledgerId: UUID, as final: TaskState, reason: String?, error: String?, summary: String?,
        actor: TaskActor? = nil
    ) {
        guard var task = task(id: ledgerId), !task.state.isTerminal else { return }
        let byUser = final == .cancelled && task.sessionId.map { stoppedByUser.remove($0) != nil } == true
        task.transition(to: final, at: now())
        task.version += 1
        task.reason = byUser ? "stopped_by_user" : reason
        task.lastError = error.map { Self.clip($0) }
        if let summary { task.result = TaskResult(summary: Self.clip(summary), producedIds: [task.sessionId?.uuidString].compactMap { $0 }) }
        upsertLocal(task)
        let kind: TaskEventKind =
            final == .cancelled ? .cancelled : (final == .failed ? .error : .finished)
        persist(
            task,
            event: TaskEvent(
                taskId: ledgerId, at: now(), kind: kind, actor: byUser ? .user : actor, reason: task.reason,
                data: task.lastError.map { ["error": $0] } ?? [:]))
        subscriptions.removeValue(forKey: ledgerId)?.cancel()
        staleIds.remove(ledgerId)
        if let sessionId = task.sessionId, openLedgerId[sessionId] == ledgerId {
            openLedgerId.removeValue(forKey: sessionId)
        }
    }

    private static func clip(_ text: String, limit: Int = 400) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    // MARK: - Leases (slice 3)

    /// Starts the periodic heartbeat (once). Started by `start()` for the
    /// real store; tests call `heartbeat()` with their own clock.
    func startHeartbeat() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(TaskLease.heartbeatInterval * 1_000_000_000))
                self?.heartbeat()
            }
        }
    }

    /// One heartbeat: renews the lease of every running task whose run is
    /// still held by the manager, then flags running tasks whose lease has
    /// expired as stale (journaled once). Records only; nothing is stopped.
    func heartbeat() {
        let at = now()
        for index in tasks.indices where tasks[index].state == .running {
            guard let sessionId = tasks[index].sessionId, isRunAlive(sessionId) else { continue }
            if tasks[index].lease == nil {
                tasks[index].lease = TaskLease(owner: Self.leaseOwner, at: at)
            } else {
                tasks[index].lease?.renew(at: at)
            }
        }
        let stale = Set(tasks.filter { $0.isStale(at: at) }.map(\.id))
        let fresh = stale.subtracting(staleIds)
        if stale != staleIds { staleIds = stale }
        for id in fresh {
            persist(nil, event: TaskEvent(taskId: id, at: at, kind: .leaseExpired, actor: .system("lease")))
        }
    }

    public func isStale(_ task: OsaurusTask) -> Bool { staleIds.contains(task.id) }

    /// "Mark as failed" on a stale task: closes the record as Failed. This
    /// edits the ledger only; the run itself (if it somehow still exists) is
    /// neither stopped nor retried, and its later status changes are ignored
    /// because a finished task never changes state again. Returns false if the
    /// task is not stale (nothing is edited).
    @discardableResult
    func markStaleAsFailed(_ taskId: UUID) -> Bool {
        guard let task = task(id: taskId), task.state == .running, task.isStale(at: now()) else { return false }
        finish(ledgerId: taskId, as: .failed, reason: "stale_closed", error: nil, summary: nil, actor: .user)
        return true
    }

    // MARK: - Reading

    public func task(id: UUID) -> OsaurusTask? {
        tasks.first { $0.id == id }
    }

    /// Tasks in the given states, newest first.
    public func tasks(in states: [TaskState]) -> [OsaurusTask] {
        tasks.filter { states.contains($0.state) }
    }

    /// Waiting tasks, oldest first (the order they will be admitted in).
    public var waitingTasks: [OsaurusTask] {
        tasks.filter { $0.state == .queued }.sorted { $0.createdAt < $1.createdAt }
    }

    public var runningTasks: [OsaurusTask] { tasks.filter { $0.state == .running || $0.state == .admitted } }
    public var waitingOnYouTasks: [OsaurusTask] { tasks.filter { $0.state == .waitingUser } }
    public func finishedTasks(limit: Int = 25) -> [OsaurusTask] {
        Array(tasks.filter { $0.state.isTerminal }.prefix(limit))
    }

    /// Waiting or running: the sidebar badge.
    public var activeCount: Int { tasks.filter { !$0.state.isTerminal }.count }

    /// A task's journal, oldest first.
    public func events(for taskId: UUID) async -> [TaskEvent] {
        let db = database
        return await withCheckedContinuation { continuation in
            writer.async { continuation.resume(returning: (try? db.taskEvents(for: taskId)) ?? []) }
        }
    }

    // MARK: - Persistence

    private func upsertLocal(_ task: OsaurusTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.insert(task, at: 0)
            if tasks.count > Self.recentLimit {
                // Only finished tasks fall out of memory; the database keeps them.
                if let drop = tasks.lastIndex(where: { $0.state.isTerminal }) { tasks.remove(at: drop) }
            }
        }
    }

    private func persist(_ task: OsaurusTask?, event: TaskEvent?) {
        let db = database
        let opens = opensDatabase
        writer.async {
            do {
                if opens { try db.open() }
                if let task { try db.upsertTask(task) }
                if let event { try db.appendTaskEvent(event) }
            } catch {
                print("[TaskStore] write failed: \(error)")
            }
        }
    }

    /// Blocks until queued writes have reached the database.
    nonisolated public func flush() {
        writer.sync {}
    }

    /// An agent was deleted: its finished tasks leave the list
    /// (`SchedulerDatabase.deleteAllForAgent` removes the stored rows).
    func forgetAgent(_ agentId: UUID) {
        tasks.removeAll { $0.agentId == agentId && $0.state.isTerminal }
    }

    #if DEBUG
        func resetForTesting() {
            subscriptions.values.forEach { $0.cancel() }
            subscriptions.removeAll()
            openLedgerId.removeAll()
            stoppedByUser.removeAll()
            tasks.removeAll()
            staleIds = []
            heartbeatTask?.cancel()
            heartbeatTask = nil
            started = false
            defaults.removeObject(forKey: Self.policyDefaultsKey)
            queue = TaskQueue.makeDefault()
        }
    #endif
}
