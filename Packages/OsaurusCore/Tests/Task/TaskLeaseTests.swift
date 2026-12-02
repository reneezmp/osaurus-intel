//
//  TaskLeaseTests.swift
//  OsaurusCoreTests
//
//  `W-task-queue` leftovers (docs/UPSTREAM_SYNC.md, "Task queue, 2026-12-01"):
//  the editable "Max Concurrent Tasks" limit, task leases with the Stale
//  state, and the paused-queue behaviour across a restart.
//
//  In-memory `SchedulerDatabase`, a private UserDefaults suite and an
//  injected clock: no real scheduler database, no `~/.osaurus`, no keychain.
//

import Combine
import Foundation
import Testing

@testable import OsaurusCore

// MARK: - Helpers

private final class TestClock: @unchecked Sendable {
    var current = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { current = current.addingTimeInterval(seconds) }
}

private struct IdleEngine: ChatEngineProtocol {
    func streamChat(request: ChatCompletionRequest) async throws -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func completeChat(request: ChatCompletionRequest) async throws -> ChatCompletionResponse {
        throw CancellationError()
    }
}

@MainActor
private func makeDefaults() -> UserDefaults {
    let name = "ai.osaurus.tests.tasklease.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
private func makeStore(
    clock: TestClock, db: SchedulerDatabase? = nil, defaults: UserDefaults? = nil
) throws -> (TaskStore, SchedulerDatabase) {
    let database: SchedulerDatabase
    if let db {
        database = db
    } else {
        database = SchedulerDatabase()
        try database.openInMemory()
    }
    let store = TaskStore(
        database: database, defaults: defaults ?? makeDefaults(), opensDatabase: false,
        now: { clock.current })
    return (store, database)
}

@MainActor
private func makeState(title: String, status: BackgroundTaskStatus = .running) -> BackgroundTaskState {
    let agentId = UUID()
    let context = ExecutionContext(agentId: agentId)
    context.chatSession.chatEngineFactory = { IdleEngine() }
    return BackgroundTaskState(
        id: UUID(), taskTitle: title, agentId: agentId, chatSession: context.chatSession,
        executionContext: context, status: status, currentStep: nil, source: .schedule)
}

// MARK: - Max concurrent tasks

@Suite("Max concurrent tasks setting")
struct MaxConcurrentTasksSettingTests {
    @Test("the stepper range clamps to 1...50")
    func clamp() {
        #expect(ToastConfiguration.clampMaxConcurrentTasks(0) == 1)
        #expect(ToastConfiguration.clampMaxConcurrentTasks(-7) == 1)
        #expect(ToastConfiguration.clampMaxConcurrentTasks(8) == 8)
        #expect(ToastConfiguration.clampMaxConcurrentTasks(51) == 50)
        #expect(ToastConfiguration.maxConcurrentTasksRange == 1 ... 50)
    }

    @Test("withMaxConcurrentTasks changes only the limit and survives a JSON round trip")
    func persisted() throws {
        var base = ToastConfiguration()
        base.groupByAgent = false
        let updated = base.withMaxConcurrentTasks(3)
        #expect(updated.maxConcurrentTasks == 3)
        #expect(updated.groupByAgent == false && updated.position == base.position)
        #expect(base.withMaxConcurrentTasks(999).maxConcurrentTasks == 50)

        let data = try JSONEncoder().encode(updated)
        #expect(try JSONDecoder().decode(ToastConfiguration.self, from: data).maxConcurrentTasks == 3)
    }

    @Test("the Tasks tab and Settings are both reachable from search")
    func searchEntry() {
        let ids = SettingsSearchIndex.entries.map(\.id)
        #expect(ids.contains("tasks.maxConcurrent"))
        #expect(ids.contains("settings.notifications.maxConcurrentTasks"))
    }
}

// MARK: - Leases

@Suite("Task leases and stale tasks")
@MainActor
struct TaskLeaseTests {
    @Test("a running task gets a lease from the injected clock; a waiting one has none")
    func leaseOnRun() throws {
        let clock = TestClock()
        let (store, _) = try makeStore(clock: clock)
        let running = store.track(makeState(title: "r"))
        let waiting = store.track(makeState(title: "w", status: .queued))
        #expect(
            store.task(id: running)?.lease?.leaseExpiresAt
                == clock.current.addingTimeInterval(TaskLease.staleAfter))
        #expect(store.task(id: waiting)?.lease == nil)
    }

    @Test("a run the manager still holds is renewed and never stale")
    func aliveStaysFresh() throws {
        let clock = TestClock()
        let (store, _) = try makeStore(clock: clock)
        let id = store.track(makeState(title: "long quiet generation"))
        store.isRunAlive = { _ in true }
        for _ in 0 ..< 20 {
            clock.advance(TaskLease.heartbeatInterval)
            store.heartbeat()
        }
        #expect(store.staleIds.isEmpty)
        #expect(store.task(id: id)?.isStale(at: clock.current) == false)
    }

    @Test("a run nobody renews goes stale after the lease, flagged and journaled once")
    func goesStale() async throws {
        let clock = TestClock()
        let (store, db) = try makeStore(clock: clock)
        let id = store.track(makeState(title: "hung"))
        store.isRunAlive = { _ in false }
        clock.advance(TaskLease.staleAfter - 1)
        store.heartbeat()
        #expect(store.staleIds.isEmpty)
        clock.advance(2)
        store.heartbeat()
        store.heartbeat()
        #expect(store.staleIds == [id])
        #expect(store.task(id: id)?.state == .running, "stale is a flag; the state stays running")
        store.flush()
        let expired = try db.taskEvents(for: id).filter { $0.kind == .leaseExpired }
        #expect(expired.count == 1)
    }

    @Test("a stale task recovers if its owner shows up again")
    func recovers() throws {
        let clock = TestClock()
        let (store, _) = try makeStore(clock: clock)
        let id = store.track(makeState(title: "slow"))
        store.isRunAlive = { _ in false }
        clock.advance(120)
        store.heartbeat()
        #expect(store.staleIds == [id])
        store.isRunAlive = { _ in true }
        store.heartbeat()
        #expect(store.staleIds.isEmpty)
    }

    @Test("waiting on you has no lease clock; resuming takes a fresh lease")
    func waitingUserSuspends() throws {
        let clock = TestClock()
        let (store, _) = try makeStore(clock: clock)
        let state = makeState(title: "asks")
        let id = store.track(state)
        store.isRunAlive = { _ in false }
        state.status = .waitingForInput
        clock.advance(600)
        store.heartbeat()
        #expect(store.task(id: id)?.state == .waitingUser)
        #expect(store.staleIds.isEmpty)
        state.status = .running
        #expect(store.task(id: id)?.lease?.lastHeartbeatAt == clock.current)
        store.heartbeat()
        #expect(store.staleIds.isEmpty)
    }

    @Test("Mark as Failed closes a stale record only, with the user in the journal")
    func markFailed() async throws {
        let clock = TestClock()
        let (store, db) = try makeStore(clock: clock)
        let state = makeState(title: "hung")
        let id = store.track(state)
        store.isRunAlive = { _ in false }
        clock.advance(300)
        store.heartbeat()
        #expect(store.markStaleAsFailed(id))
        #expect(store.task(id: id)?.state == .failed)
        #expect(store.task(id: id)?.reason == "stale_closed")
        #expect(store.task(id: id)?.lease == nil && store.staleIds.isEmpty)

        // The run, if it still exists, cannot revive or change the record.
        state.status = .completed(summary: "late")
        #expect(store.task(id: id)?.state == .failed)

        store.flush()
        let last = try db.taskEvents(for: id).last
        #expect(last?.kind == .error && last?.actor?.kind == .user && last?.reason == "stale_closed")
        #expect(try db.task(id: id)?.state == .failed)
    }

    @Test("Mark as Failed refuses a task that is not stale")
    func markFailedRefusesFresh() throws {
        let clock = TestClock()
        let (store, _) = try makeStore(clock: clock)
        let id = store.track(makeState(title: "fine"))
        #expect(!store.markStaleAsFailed(id))
        #expect(store.task(id: id)?.state == .running)
        let queued = store.track(makeState(title: "waiting", status: .queued))
        clock.advance(600)
        #expect(!store.markStaleAsFailed(queued))
        #expect(store.task(id: queued)?.state == .queued)
    }

    @Test("launch still closes open tasks, whatever their lease says")
    func launchClosesOpen() async throws {
        let clock = TestClock()
        let (_, db) = try makeStore(clock: clock)
        var task = OsaurusTask(
            title: "was running", origin: .automation, createdBy: .system("schedule"),
            work: .agentTurn(AgentTurnWork(agentId: UUID(), source: .schedule)))
        task.transition(to: .running, at: clock.current)
        task.lease = TaskLease(owner: "osaurus-app", at: clock.current)
        try db.upsertTask(task)

        clock.advance(86_400)
        let (reborn, _) = try makeStore(clock: clock, db: db)
        await reborn.start()
        reborn.flush()
        #expect(reborn.task(id: task.id)?.state == .interrupted)
        #expect(reborn.task(id: task.id)?.lease == nil)
        #expect(reborn.staleIds.isEmpty)
    }

    @Test("a lease is stored with the record, so no schema change is needed")
    func leaseRoundTripsInTheDatabase() throws {
        let clock = TestClock()
        let (store, db) = try makeStore(clock: clock)
        let id = store.track(makeState(title: "r"))
        store.flush()
        let stored = try #require(try db.task(id: id))
        #expect(stored.lease?.owner == "osaurus-app")
        #expect(stored.lease?.leaseExpiresAt == clock.current.addingTimeInterval(TaskLease.staleAfter))
    }
}

// MARK: - Paused queue

@Suite("Paused queue across a restart")
@MainActor
struct PausedQueueRestartTests {
    @Test("a paused queue stays paused after a restart and after the store starts")
    func staysPaused() async throws {
        let clock = TestClock()
        let defaults = makeDefaults()
        let (store, db) = try makeStore(clock: clock, defaults: defaults)
        store.setPaused(true)

        let (reborn, _) = try makeStore(clock: clock, db: db, defaults: defaults)
        #expect(reborn.policy.paused, "honoured before the database has loaded")
        await reborn.start()
        #expect(reborn.policy.paused, "launch recovery never resumes the queue")
    }

    @Test("Resume clears the pause, persists it and tells the manager once")
    func resume() throws {
        let clock = TestClock()
        let defaults = makeDefaults()
        let (store, db) = try makeStore(clock: clock, defaults: defaults)
        store.setPaused(true)
        var changes: [Bool] = []
        let sink = store.policyChanged.sink { changes.append($0.paused) }
        store.setPaused(false)
        store.setPaused(false)
        #expect(changes == [false])
        let (reborn, _) = try makeStore(clock: clock, db: db, defaults: defaults)
        #expect(!reborn.policy.paused)
        sink.cancel()
    }
}
