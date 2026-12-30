//
//  EventSourcesIntelTests.swift
//  osaurusTests
//
//  The schedule source's slots and missed-slot rules, and the folder source's
//  convergence loop.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
@Suite(.serialized)
struct ScheduleEventSourceIntelTests {
    private func daily(
        agent: UUID? = UUID(), anchor: Date?, policy: EventMissedFirePolicy = .runOnce, createdAt: Date = Date()
    ) -> OsaurusEvent {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date().addingTimeInterval(-3600))
        return OsaurusEvent(
            name: "Daily",
            source: .schedule(
                ScheduleSourceConfig(frequency: .daily(hour: parts.hour!, minute: parts.minute!))),
            action: EngineFixtures.action(agent.map(AgentDispatchTarget.local)),
            delivery: EventDeliveryPolicy(maxQueued: 10, missedFirePolicy: policy), createdAt: createdAt,
            lastFiredAt: anchor)
    }

    private func started(_ manager: EventManager) async {
        manager.start()
        await manager.awaitStarted()
    }

    @Test func aMissedSlotRunsOnceAtStartAndIsStamped() async throws {
        try await EngineFixtures.withRoot { _ in
            let (manager, runner) = try EngineFixtures.manager()
            let anchor = Date().addingTimeInterval(-5 * 86_400)
            let event = manager.create(daily(anchor: anchor))
            await started(manager)
            await runner.waitForRequests(1)
            try? await Task.sleep(nanoseconds: 200_000_000)
            #expect(runner.requests.count == 1)
            let slot = try #require(manager.event(for: event.id)?.lastFiredAt)
            #expect(slot > Date().addingTimeInterval(-2 * 86_400))
            manager.stop()
        }
    }

    @Test func aScheduleThatNeverRanIsNotReplayed() async throws {
        try await EngineFixtures.withRoot { _ in
            let (manager, runner) = try EngineFixtures.manager()
            let source = ScheduleEventSource(manager: manager)
            manager.create(daily(anchor: nil))
            source.fireMissed()
            #expect(runner.requests.isEmpty)
            #expect(manager.runningCounts.isEmpty)
            source.stop()
        }
    }

    @Test func skipRecordsTheMissAndCatchUpRunsEverySlot() async throws {
        try await EngineFixtures.withRoot { _ in
            let (manager, runner) = try EngineFixtures.manager()
            let anchor = Date().addingTimeInterval(-3 * 86_400)
            let skip = manager.create(daily(anchor: anchor, policy: .skip))
            let catchUp = manager.create(daily(anchor: anchor, policy: .runCatchup))
            let source = ScheduleEventSource(manager: manager)
            source.fireMissed()
            await EngineFixtures.wait { manager.runningCounts.isEmpty && manager.queuedCount(catchUp.id) == 0 }
            let skipped = await manager.runs(eventId: skip.id)
            #expect(skipped.map(\.reason) == ["missed_skipped"])
            #expect(try #require(manager.event(for: skip.id)?.lastFiredAt) > anchor)
            let caughtUp = await manager.runs(eventId: catchUp.id)
            #expect(caughtUp.count >= 2)
            #expect(runner.requests.count == caughtUp.count)
            source.stop()
        }
    }

    @Test func aFinishedOneTimeScheduleIsDisabledAndAFailedOneIsNot() async throws {
        try await EngineFixtures.withRoot { _ in
            for (answer, enabled) in [(DispatchResult.completed(sessionId: nil), false), (.failed("x"), true)] {
                let (manager, runner) = try EngineFixtures.manager()
                runner.result = answer
                let event = manager.create(
                    OsaurusEvent(
                        name: "Once",
                        source: .schedule(
                            ScheduleSourceConfig(frequency: .once(date: Date().addingTimeInterval(-60)))),
                        action: EngineFixtures.action()))
                let source = ScheduleEventSource(manager: manager)
                source.fireMissed()
                await runner.waitForRequests(1)
                await EngineFixtures.wait { manager.runningCounts.isEmpty }
                #expect(manager.event(for: event.id)?.isEnabled == enabled)
                #expect((manager.event(for: event.id)?.lastRunAt != nil) == !enabled)
                // Its slot is consumed either way.
                source.fireMissed()
                source.timerFired()
                #expect(runner.requests.count == 1)
                source.stop()
            }
        }
    }

    @Test func aDueSlotWithoutAnAgentIsNotConsumedAndDoesNotLoop() async throws {
        try await EngineFixtures.withRoot { _ in
            let (manager, runner) = try EngineFixtures.manager()
            let anchor = Date().addingTimeInterval(-2 * 86_400)
            let event = manager.create(daily(agent: nil, anchor: anchor))
            let source = ScheduleEventSource(manager: manager)
            source.timerFired()
            source.timerFired()
            #expect(runner.requests.isEmpty)
            #expect(manager.event(for: event.id)?.lastFiredAt == anchor)
            #expect(await manager.runs(eventId: event.id).count == 1)
            let stored = try #require(manager.event(for: event.id))
            let next = try #require(source.nextWake(for: stored, asOf: Date()))
            #expect(next > Date())
            source.stop()
        }
    }

    @Test func missedSlotsAreCappedAtTheNewest() {
        let timing = ScheduleTiming(
            frequency: .hourly(minute: 0), isEnabled: true,
            lastTriggeredAt: Date().addingTimeInterval(-10 * 86_400), lastRunAt: nil)
        let latest = timing.latestDueSlot()!
        let slots = ScheduleEventSource.missedSlots(timing, through: latest)
        #expect(slots.count == EventMissedFirePolicy.catchUpLimit)
        #expect(slots.last == latest)
        #expect(slots == slots.sorted())
    }
}

@MainActor
@Suite(.serialized)
struct FolderEventSourceIntelTests {
    private struct Setup {
        var manager: EventManager
        var runner: FakeAgentRunner
        var source: FolderEventSource
        var event: OsaurusEvent
        var folder: URL
    }

    /// A baselined folder automation whose stream is never needed: passes are
    /// started by hand.
    private func setup(_ root: URL, agent: UUID? = UUID()) async throws -> Setup {
        let folder = root.appendingPathComponent("watched")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("before.txt"))
        let (manager, runner) = try EngineFixtures.manager()
        let source = FolderEventSource(manager: manager)
        manager.makeAdapters = { _ in [source] }
        manager.start()
        await manager.awaitStarted()
        let event = manager.create(
            OsaurusEvent(
                name: "Watch",
                source: .folder(FolderSourceConfig(path: folder.path, settleSeconds: 0)),
                action: .agent(
                    AgentEventAction(
                        target: agent.map(AgentDispatchTarget.local), instructions: "Sort it",
                        freshSessionPerFire: false))))
        await source.reconcile(manager.events)
        return Setup(manager: manager, runner: runner, source: source, event: event, folder: folder)
    }

    private func pass(_ setup: Setup) async {
        setup.source.processCurrentState(for: setup.event, trigger: .source)
        // The pass is over when the source is idle and nothing runs.
        try? await Task.sleep(nanoseconds: 100_000_000)
        await EngineFixtures.wait {
            setup.source.phase(setup.event.id) == .idle && setup.manager.runningCounts.isEmpty
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func write(_ name: String, in folder: URL) {
        try? Data(name.utf8).write(to: folder.appendingPathComponent(name))
    }

    @Test func filesPresentAtStartRunNothingAndAChangeNamesItsPath() async throws {
        try await EngineFixtures.withRoot { root in
            let s = try await setup(root)
            await pass(s)
            #expect(s.runner.requests.isEmpty)
            write("new.txt", in: s.folder)
            await pass(s)
            #expect(s.runner.requests.count == 1)
            let request = try #require(s.runner.requests.first)
            #expect(request.prompt.hasPrefix("Sort it"))
            #expect(request.prompt.contains(WatcherManager.changedSinceHeader))
            #expect(request.prompt.contains("new.txt"))
            #expect(!request.prompt.contains("before.txt"))
            #expect(request.folderPath == s.folder.path)
            #expect(request.source == .watcher)
            #expect(request.externalSessionKey == s.event.id.uuidString)
            #expect(request.reattachSession)
            s.manager.stop()
        }
    }

    @Test func aRunThatChangesTheFolderIsFollowedUpUntilItConverges() async throws {
        try await EngineFixtures.withRoot { root in
            let s = try await setup(root)
            let folder = s.folder
            var runs = 0
            s.runner.onRun = { _ in
                runs += 1
                if runs == 1 { try? Data("x".utf8).write(to: folder.appendingPathComponent("made.txt")) }
            }
            write("new.txt", in: s.folder)
            await pass(s)
            #expect(s.runner.requests.count == 2)
            #expect(s.runner.requests.last?.prompt.contains(WatcherManager.followUpIterationGuidance) == true)
            s.manager.stop()
        }
    }

    @Test func aRunThatNeverSettlesStopsAtFivePasses() async throws {
        try await EngineFixtures.withRoot { root in
            let s = try await setup(root)
            let folder = s.folder
            s.runner.onRun = { _ in
                try? Data("x".utf8).write(to: folder.appendingPathComponent("\(UUID().uuidString).txt"))
            }
            write("new.txt", in: s.folder)
            await pass(s)
            #expect(s.runner.requests.count == FolderEventSource.maxIterations)
            s.manager.stop()
        }
    }

    @Test func changesStayNewUntilAnAgentIsChosen() async throws {
        try await EngineFixtures.withRoot { root in
            var s = try await setup(root, agent: nil)
            write("new.txt", in: s.folder)
            await pass(s)
            await pass(s)
            #expect(s.runner.requests.isEmpty)
            #expect(await s.manager.runs(eventId: s.event.id).count == 1)
            var event = try #require(s.manager.event(for: s.event.id))
            event.action = EngineFixtures.action()
            s.manager.update(event)
            s.event = event
            await pass(s)
            #expect(s.runner.requests.count == 1)
            #expect(s.runner.requests.first?.prompt.contains("new.txt") == true)
            s.manager.stop()
        }
    }

    @Test func runNowSeesTheWholeFolder() async throws {
        try await EngineFixtures.withRoot { root in
            let s = try await setup(root)
            let result = await s.manager.fireNow(s.event.id)
            #expect(result.status == .running)
            await s.runner.waitForRequests(1)
            await EngineFixtures.wait { s.source.phase(s.event.id) == .idle }
            #expect(s.runner.requests.count == 1)
            #expect(s.runner.requests.first?.prompt.contains(WatcherManager.firstIterationGuidance) == true)
            s.manager.stop()
        }
    }

    @Test func runNowRefusesAWatcherWithoutAFolder() async throws {
        try await EngineFixtures.withRoot { _ in
            let (manager, runner) = try EngineFixtures.manager()
            let event = manager.create(
                OsaurusEvent(
                    name: "No folder", source: .folder(FolderSourceConfig()), action: EngineFixtures.action()))
            let result = await manager.fireNow(event.id)
            #expect(result.status == .suppressed)
            #expect(result.reason == "folder_unavailable")
            #expect(runner.requests.isEmpty)
        }
    }

    @Test func aChangeOnDiskReachesTheSourceThroughFSEvents() async throws {
        try await EngineFixtures.withRoot { root in
            let s = try await setup(root)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            write("seen.txt", in: s.folder)
            for _ in 0 ..< 100 where s.runner.requests.isEmpty {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            #expect(s.runner.requests.count == 1)
            s.manager.stop()
        }
    }
}
