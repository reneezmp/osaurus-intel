//
//  TaskLedgerTests.swift
//  OsaurusCoreTests
//
//  `W-task-queue` (docs/UPSTREAM_SYNC.md, "Task queue, 2026-12-01"): the task
//  ledger and the queue controls on Intel's `BackgroundTaskManager`.
//
//  Everything uses an in-memory `SchedulerDatabase`, a private UserDefaults
//  suite and isolated managers / `AttentionCenter` instances: no real
//  scheduler database, no `~/.osaurus`, no clipboard, no keychain.
//

import Foundation
import Testing

@testable import OsaurusCore

// MARK: - Helpers

@MainActor
private func makeDatabase() throws -> SchedulerDatabase {
    let db = SchedulerDatabase()
    try db.openInMemory()
    return db
}

@MainActor
private func makeDefaults() -> UserDefaults {
    let name = "ai.osaurus.tests.tasks.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
private func makeStore(
    _ db: SchedulerDatabase? = nil, defaults: UserDefaults? = nil
) throws -> (TaskStore, SchedulerDatabase, UserDefaults) {
    let database = try db ?? makeDatabase()
    let suite = defaults ?? makeDefaults()
    return (TaskStore(database: database, defaults: suite, opensDatabase: false), database, suite)
}

/// Never asked for anything: the tests drive status directly.
private struct LedgerTestEngine: ChatEngineProtocol {
    func streamChat(request: ChatCompletionRequest) async throws -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func completeChat(request: ChatCompletionRequest) async throws -> ChatCompletionResponse {
        throw CancellationError()
    }
}

@MainActor
private final class StartProbe {
    private(set) var started = false
    func makeStart() -> @MainActor () async -> Void {
        { self.started = true }
    }
}

@MainActor
private func makeState(
    agentId: UUID = UUID(), title: String, status: BackgroundTaskStatus = .running,
    source: SessionSource = .schedule
) -> BackgroundTaskState {
    let context = ExecutionContext(agentId: agentId)
    context.chatSession.chatEngineFactory = { LedgerTestEngine() }
    return BackgroundTaskState(
        id: UUID(), taskTitle: title, agentId: agentId, chatSession: context.chatSession,
        executionContext: context, status: status, currentStep: status == .running ? "Running..." : nil,
        source: source)
}

private func waitUntil(
    timeout: Duration = .seconds(3), _ predicate: @MainActor @escaping () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await predicate() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    throw NSError(domain: "TaskLedgerTests", code: 1)
}

// MARK: - Models

@Suite("Task models")
struct TaskModelsTests {
    @Test("terminal and active states")
    func states() {
        #expect(TaskState.queued.isTerminal == false)
        #expect(TaskState.waitingUser.isActive)
        #expect(TaskState.succeeded.didRun && TaskState.succeeded.isTerminal)
        #expect(TaskState.suppressed.isTerminal && !TaskState.suppressed.didRun)
        #expect(TaskState.interrupted.didRun)
    }

    @Test("a live run's status maps onto the ledger vocabulary")
    func statusMapping() {
        #expect(TaskState(.queued) == .queued)
        #expect(TaskState(.running) == .running)
        #expect(TaskState(.waitingForInput) == .waitingUser)
        #expect(TaskState(.completed(summary: "x")) == .succeeded)
        #expect(TaskState(.failed(summary: "x")) == .failed)
        #expect(TaskState(.cancelled) == .cancelled)
    }

    @Test("origin follows the session source")
    func origins() {
        #expect(TaskOrigin(source: .schedule) == .automation)
        #expect(TaskOrigin(source: .watcher) == .automation)
        #expect(TaskOrigin(source: .selfSchedule) == .selfSchedule)
        #expect(TaskOrigin(source: .delegation) == .spawn)
        #expect(TaskOrigin(source: .http) == .apiDispatch)
        #expect(TaskOrigin(source: .plugin) == .plugin)
    }

    @Test("transitions stamp times and a finished task drops its lease")
    func transitions() {
        var task = OsaurusTask(
            title: "t", origin: .manual, createdBy: .user,
            work: .agentTurn(AgentTurnWork(agentId: nil, source: .chat)))
        let t0 = Date(timeIntervalSince1970: 1_000)
        task.transition(to: .queued, at: t0)
        #expect(task.queuedAt == t0)
        task.waitReason = "paused"
        task.transition(to: .running, at: t0 + 5)
        #expect(task.startedAt == t0 + 5 && task.waitReason == nil)
        task.lease = TaskLease(owner: "w", at: t0)
        task.transition(to: .succeeded, at: t0 + 9)
        #expect(task.finishedAt == t0 + 9 && task.lease == nil)
    }

    @Test("a lease goes stale after a minute without a heartbeat")
    func lease() {
        let t0 = Date(timeIntervalSince1970: 0)
        var lease = TaskLease(owner: "w", at: t0)
        #expect(!lease.isStale(at: t0 + 59))
        #expect(lease.isStale(at: t0 + 61))
        lease.renew(at: t0 + 60)
        #expect(!lease.isStale(at: t0 + 100))
    }

    @Test("queue policy clamps and decodes old files")
    func policy() throws {
        let policy = TaskQueuePolicy(maxConcurrent: 500, maxPending: 99_999, paused: true)
        #expect(policy.maxConcurrent == TaskQueuePolicy.maxConcurrentCeiling)
        #expect(policy.maxPending == TaskQueuePolicy.maxPendingCeiling)
        let decoded = try JSONDecoder().decode(TaskQueuePolicy.self, from: Data("{}".utf8))
        #expect(decoded.paused == false && decoded.maxPending == nil)
        #expect(decoded.maxConcurrent == TaskQueuePolicy.defaultMaxConcurrent)
    }

    @Test("a task round-trips through JSON")
    func roundTrip() throws {
        var task = OsaurusTask(
            title: "Nightly", origin: .automation, createdBy: .system("schedule"),
            work: .agentTurn(AgentTurnWork(agentId: UUID(), source: .schedule, externalSessionKey: "k")))
        task.transition(to: .queued)
        let data = try JSONEncoder().encode(task)
        #expect(try JSONDecoder().decode(OsaurusTask.self, from: data) == task)
    }
}

// MARK: - Database

@Suite("Task ledger database")
@MainActor
struct TaskLedgerDatabaseTests {
    private func task(_ title: String, state: TaskState, at: Date = Date(), agent: UUID? = nil) -> OsaurusTask {
        var t = OsaurusTask(
            title: title, origin: .automation, createdBy: .system("schedule"),
            work: .agentTurn(AgentTurnWork(agentId: agent, source: .schedule)), createdAt: at)
        t.transition(to: state, at: at)
        return t
    }

    @Test("upsert, read back, newest first, filter by state")
    func upsertAndRead() throws {
        let db = try makeDatabase()
        let old = task("old", state: .succeeded, at: Date(timeIntervalSince1970: 1_000))
        var new = task("new", state: .queued, at: Date(timeIntervalSince1970: 2_000))
        try db.upsertTask(old)
        try db.upsertTask(new)
        #expect(try db.tasks().map(\.title) == ["new", "old"])
        #expect(try db.tasks(states: [.queued]).map(\.title) == ["new"])
        new.transition(to: .running)
        try db.upsertTask(new)
        #expect(try db.task(id: new.id)?.state == .running)
        #expect(try db.tasks().count == 2)
    }

    @Test("journal rows get a monotonic seq and read back in order")
    func journal() throws {
        let db = try makeDatabase()
        let t = task("t", state: .queued)
        try db.upsertTask(t)
        try db.appendTaskEvent(TaskEvent(taskId: t.id, kind: .enqueued))
        try db.appendTaskEvent(TaskEvent(taskId: t.id, kind: .started))
        try db.appendTaskEvent(TaskEvent(taskId: t.id, kind: .finished))
        let events = try db.taskEvents(for: t.id)
        #expect(events.map(\.seq) == [1, 2, 3])
        #expect(events.map(\.kind) == [.enqueued, .started, .finished])
    }

    @Test("prune drops old finished tasks and never an active one")
    func prune() throws {
        let db = try makeDatabase()
        let now = Date()
        let ancient = now.addingTimeInterval(-60 * 86_400)
        let oldDone = task("old-done", state: .succeeded, at: ancient)
        let oldQueued = task("old-queued", state: .queued, at: ancient)
        let fresh = task("fresh", state: .succeeded, at: now)
        for t in [oldDone, oldQueued, fresh] { try db.upsertTask(t) }
        try db.appendTaskEvent(TaskEvent(taskId: oldDone.id, kind: .finished))
        try db.pruneTasks(now: now)
        #expect(Set(try db.tasks().map(\.title)) == ["old-queued", "fresh"])
        #expect(try db.taskEvents(for: oldDone.id).isEmpty)
    }

    @Test("deleting an agent removes its tasks and journals")
    func deleteAgent() throws {
        let db = try makeDatabase()
        let agent = UUID()
        let mine = task("mine", state: .succeeded, agent: agent)
        let other = task("other", state: .succeeded, agent: UUID())
        try db.upsertTask(mine)
        try db.upsertTask(other)
        try db.appendTaskEvent(TaskEvent(taskId: mine.id, kind: .finished))
        try db.deleteAllForAgent(agent)
        #expect(try db.tasks().map(\.title) == ["other"])
        #expect(try db.taskEvents(for: mine.id).isEmpty)
    }
}

// MARK: - Store

@Suite("Task store")
@MainActor
struct TaskStoreTests {
    @Test("the Tasks tab badge counts active tasks and highlights ones waiting on you")
    func tabBadge() async throws {
        let (store, _, _) = try makeStore()
        let center = AttentionCenter(channels: [])
        defer { withExtendedLifetime(center) {} }  // the store holds it weakly
        let badges = ManagementBadgeStore(center: center, tasks: store)
        #expect(badges.snapshot.counts[.tasks] == nil)
        func settle(_ done: () -> Bool) async throws {
            for _ in 0 ..< 200 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        }

        let state = makeState(title: "asks", status: .running)
        _ = store.track(state)
        try await settle { badges.snapshot.counts[.tasks] == 1 }
        #expect(badges.snapshot.counts[.tasks] == 1)
        #expect(!badges.snapshot.highlights.contains(.tasks))

        state.status = .waitingForInput
        try await settle { badges.snapshot.highlights.contains(.tasks) }
        #expect(badges.snapshot.highlights.contains(.tasks))

        state.status = .completed(summary: "Done")
        try await settle { badges.snapshot.counts[.tasks] == nil }
        #expect(badges.snapshot.counts[.tasks] == nil)
        #expect(!badges.snapshot.highlights.contains(.tasks))
    }

    @Test("a run is recorded from queued to succeeded, with a journal")
    func lifecycle() async throws {
        let (store, db, _) = try makeStore()
        let state = makeState(title: "Nightly report", status: .queued)
        let id = store.track(state, waitReason: "slots_full")
        #expect(store.task(id: id)?.state == .queued)
        #expect(store.task(id: id)?.waitReason == "slots_full")
        #expect(store.waitingTasks.map(\.id) == [id])

        state.status = .running
        #expect(store.task(id: id)?.state == .running)
        #expect(store.task(id: id)?.waitReason == nil)
        state.status = .waitingForInput
        #expect(store.task(id: id)?.state == .waitingUser)
        state.status = .running
        state.status = .completed(summary: "Done")
        let done = try #require(store.task(id: id))
        #expect(done.state == .succeeded && done.result?.summary == "Done")
        #expect(done.finishedAt != nil)

        store.flush()
        let kinds = try db.taskEvents(for: id).map(\.kind)
        #expect(kinds == [.enqueued, .started, .waitingUser, .resumed, .finished])
        #expect(try db.task(id: id)?.state == .succeeded)
    }

    @Test("a failed run keeps its error; a finished task never revives")
    func failedAndFinal() throws {
        let (store, _, _) = try makeStore()
        let state = makeState(title: "t")
        let id = store.track(state)
        state.status = .failed(summary: "model offline")
        #expect(store.task(id: id)?.state == .failed)
        #expect(store.task(id: id)?.lastError == "model offline")
        state.status = .running
        #expect(store.task(id: id)?.state == .failed)
    }

    @Test("Stop from the tab is journaled as the user's")
    func stoppedByUser() async throws {
        let (store, db, _) = try makeStore()
        let state = makeState(title: "t", status: .queued)
        let id = store.track(state)
        store.noteStoppedByUser(sessionId: state.id)
        state.status = .cancelled
        #expect(store.task(id: id)?.reason == "stopped_by_user")
        store.flush()
        let last = try #require(try db.taskEvents(for: id).last)
        #expect(last.kind == .cancelled && last.actor?.kind == .user)
    }

    @Test("a refused dispatch is listed as skipped, never queued")
    func refused() throws {
        let (store, _, _) = try makeStore()
        store.recordRefused(title: "Hourly", agentId: UUID(), source: .schedule, reason: "queue_full")
        let task = try #require(store.tasks.first)
        #expect(task.state == .suppressed && task.reason == "queue_full")
        #expect(store.waitingTasks.isEmpty && store.activeCount == 0)
    }

    @Test("launch closes what the last launch left open and never re-runs it")
    func launchRecovery() async throws {
        let db = try makeDatabase()
        func seed(_ title: String, _ state: TaskState) throws -> OsaurusTask {
            var t = OsaurusTask(
                title: title, origin: .automation, createdBy: .system("schedule"),
                work: .agentTurn(AgentTurnWork(agentId: UUID(), source: .schedule)))
            t.transition(to: state)
            try db.upsertTask(t)
            return t
        }
        let waiting = try seed("was waiting", .queued)
        let running = try seed("was running", .running)
        let asking = try seed("was asking", .waitingUser)
        let finished = try seed("done", .succeeded)

        let (store, _, _) = try makeStore(db)
        // A run tracked this launch, before the store finished starting.
        let live = makeState(title: "live now", status: .queued)
        let liveId = store.track(live)
        await store.start()
        store.flush()

        #expect(store.task(id: waiting.id)?.state == .cancelled)
        #expect(store.task(id: waiting.id)?.reason == "interrupted")
        #expect(store.task(id: running.id)?.state == .interrupted)
        #expect(store.task(id: asking.id)?.state == .interrupted)
        #expect(store.task(id: finished.id)?.state == .succeeded)
        #expect(store.task(id: liveId)?.state == .queued, "this launch's tasks are not touched")
        #expect(store.waitingTasks.map(\.id) == [liveId])

        // Persisted: a second launch finds nothing left open from the first.
        #expect(try db.tasks(states: [.queued, .running, .waitingUser]).map(\.id) == [liveId])
        let again = try db.taskEvents(for: waiting.id)
        #expect(again.last?.kind == .cancelled && again.last?.actor?.id == "launch")
    }

    @Test("the queue policy survives a restart before the database opens")
    func policyPersists() throws {
        let defaults = makeDefaults()
        let (store, _, _) = try makeStore(defaults: defaults)
        store.setPaused(true)
        store.setMaxPending(7)
        let (reborn, _, _) = try makeStore(defaults: defaults)
        #expect(reborn.policy.paused && reborn.policy.maxPending == 7)
        reborn.setPaused(false)
        reborn.setMaxPending(nil)
        let (third, _, _) = try makeStore(defaults: defaults)
        #expect(!third.policy.paused && third.policy.maxPending == nil)
    }

    @Test("finished tasks leave memory when the agent is deleted")
    func forgetAgent() throws {
        let (store, _, _) = try makeStore()
        let agent = UUID()
        let state = makeState(agentId: agent, title: "t")
        _ = store.track(state)
        state.status = .completed(summary: "ok")
        store.forgetAgent(agent)
        #expect(store.tasks.isEmpty)
    }
}

// MARK: - Manager

@Suite("Task queue on the background manager", .serialized)
@MainActor
struct TaskQueueManagerTests {
    private func makeManager() throws -> (BackgroundTaskManager, TaskStore) {
        let (store, _, _) = try makeStore()
        return (BackgroundTaskManager.makeForTesting(ledger: store), store)
    }

    @Test("a paused queue admits nothing; resume starts only what was waiting")
    func pauseAndResume() async throws {
        let (mgr, store) = try makeManager()
        store.setPaused(true)

        let probe = StartProbe()
        let state = makeState(title: "held", status: .running)
        mgr.admitTaskForTesting(state, start: probe.makeStart())
        defer { mgr.finalizeTask(state.id) }

        #expect(state.status == .queued)
        #expect(store.waitingTasks.first?.waitReason == "paused")
        try await Task.sleep(for: .milliseconds(60))
        #expect(probe.started == false, "nothing starts while paused")

        store.setPaused(false)
        #expect(state.status == .running)
        try await waitUntil { probe.started }
    }

    @Test("a cancelled waiting task never starts, even after resume")
    func cancelledNeverRuns() async throws {
        let (mgr, store) = try makeManager()
        store.setPaused(true)
        let probe = StartProbe()
        let state = makeState(title: "to-cancel")
        mgr.admitTaskForTesting(state, start: probe.makeStart())

        mgr.cancelTask(state.id)
        store.setPaused(false)
        try await Task.sleep(for: .milliseconds(60))
        #expect(probe.started == false)
        #expect(store.tasks.first?.state == .cancelled)
        mgr.finalizeTask(state.id)
    }

    @Test("a full waiting list refuses instead of queueing")
    func maxPending() throws {
        let (mgr, store) = try makeManager()
        store.setPaused(true)
        store.setMaxPending(1)
        let agent = UUID()
        #expect(mgr.admissionRefusedForTesting(agentId: agent) == false)

        let first = makeState(agentId: agent, title: "first")
        mgr.admitTaskForTesting(first, start: {})
        defer { mgr.finalizeTask(first.id) }
        #expect(first.status == .queued)
        #expect(mgr.admissionRefusedForTesting(agentId: agent))

        store.setMaxPending(nil)
        #expect(mgr.admissionRefusedForTesting(agentId: agent) == false)
    }

    @Test("with room to run, the waiting limit never refuses")
    func maxPendingNeverBlocksFreeSlots() throws {
        let (mgr, store) = try makeManager()
        store.setMaxPending(0)
        #expect(mgr.admissionRefusedForTesting(agentId: UUID()) == false)
    }

    @Test("a run waiting for approval frees its slot and takes it back when answered")
    func waitingForApprovalFreesSlot() async throws {
        let (mgr, store) = try makeManager()
        let agent = UUID()
        let fillers = (0..<5).map { i -> BackgroundTaskState in
            let s = makeState(agentId: agent, title: "filler-\(i)")
            mgr.registerTaskForTesting(s)
            return s
        }
        let probe = StartProbe()
        let queued = makeState(agentId: agent, title: "queued")
        mgr.admitTaskForTesting(queued, start: probe.makeStart())
        defer {
            fillers.forEach { mgr.finalizeTask($0.id) }
            mgr.finalizeTask(queued.id)
        }
        #expect(queued.status == .queued)

        mgr.setAwaitingApproval(fillers[0].id, waiting: true, step: "Waiting for your approval")
        #expect(fillers[0].status == .waitingForInput)
        #expect(queued.status == .running, "the waiting run's slot went to the queue")
        try await waitUntil { probe.started }

        mgr.setAwaitingApproval(fillers[0].id, waiting: false, step: "Running...")
        #expect(fillers[0].status == .running)
        _ = store
    }

    @Test("waiting for approval is ignored for a run that is not running")
    func approvalWaitOnlyForRunning() throws {
        let (mgr, _) = try makeManager()
        let queued = makeState(title: "q", status: .queued)
        mgr.registerTaskForTesting(queued)
        defer { mgr.finalizeTask(queued.id) }
        mgr.setAwaitingApproval(queued.id, waiting: true, step: "x")
        #expect(queued.status == .queued)
        mgr.setAwaitingApproval(UUID(), waiting: true, step: "x")  // unknown id: no-op
    }

    @Test("removing a waiting run closes its ledger entry")
    func finalizeClosesLedger() throws {
        let (mgr, store) = try makeManager()
        store.setPaused(true)
        let state = makeState(title: "removed")
        mgr.admitTaskForTesting(state, start: {})
        #expect(store.waitingTasks.count == 1)
        mgr.finalizeTask(state.id)
        #expect(store.waitingTasks.isEmpty)
        #expect(store.tasks.first?.state == .cancelled)
    }
}

// MARK: - Attention

@Suite("Approvals free the task's slot")
@MainActor
struct TaskAttentionWaitingTests {
    private final class Waits {
        var calls: [(UUID, Bool)] = []
    }

    private func center(_ waits: Waits) -> AttentionCenter {
        let c = AttentionCenter(channels: [])
        c.preferences = { .default }
        c.taskWaiter = { id, waiting, _ in waits.calls.append((id, waiting)) }
        return c
    }

    private func item(_ task: UUID?, kind: AttentionKind = .toolApproval) -> AttentionItem {
        AttentionItem(kind: kind, title: "Allow x?", toolName: "x", backgroundId: task)
    }

    @Test("the run waits while a card is open and resumes when it is answered")
    func singleCard() {
        let waits = Waits()
        let c = center(waits)
        let task = UUID()
        let a = item(task)
        c.raise(a)
        #expect(waits.calls.count == 1 && waits.calls[0] == (task, true))
        c.resolve(id: a.id, with: .init(outcome: .denied, surface: .center))
        #expect(waits.calls.count == 2 && waits.calls[1] == (task, false))
    }

    @Test("the run resumes only once none of its cards is open")
    func twoCards() {
        let waits = Waits()
        let c = center(waits)
        let task = UUID()
        let a = item(task)
        let b = item(task, kind: .computerUse)
        c.raise(a)
        c.raise(b)
        c.settle(id: a.id, with: .init(outcome: .approved, surface: .inline))
        #expect(waits.calls.filter { !$0.1 }.isEmpty, "one card is still open")
        c.retract(id: b.id)
        #expect(waits.calls.last! == (task, false))
        #expect(waits.calls.filter { !$0.1 }.count == 1)
    }

    @Test("items without a task, and notices, never touch the queue")
    func unrelated() {
        let waits = Waits()
        let c = center(waits)
        let plain = item(nil)
        c.raise(plain)
        c.raise(item(UUID(), kind: .agentNotice))
        c.settle(id: plain.id, with: .init(outcome: .approved, surface: .inline))
        #expect(waits.calls.isEmpty)
    }

    @Test("a timed-out card also releases the wait")
    func timeout() {
        let waits = Waits()
        let c = center(waits)
        let task = UUID()
        let a = item(task)
        c.raise(a)
        c.settle(id: a.id, with: AttentionResolution(outcome: .timedOut, surface: .system))
        #expect(waits.calls.last! == (task, false))
    }
}
