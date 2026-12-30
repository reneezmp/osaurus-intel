//
//  EventMigrationIntelTests.swift
//  osaurusTests
//
//  Copying schedules and watchers into automations, and the older schedule
//  and watcher API being a view of them.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
@Suite(.serialized)
struct EventMigrationIntelTests {
    private let agent = UUID()

    private func schedule(
        frequency: ScheduleFrequency = .daily(hour: 9, minute: 30), enabled: Bool = true,
        lastTriggeredAt: Date? = nil, history: [ScheduleRunHistoryEntry] = [], id: UUID = UUID()
    ) -> Schedule {
        Schedule(
            id: id, name: "Old schedule", instructions: "Report", agentId: agent, parameters: ["pluginId": "p"],
            folderPath: "/tmp/work", folderBookmark: Data([1, 2]), frequency: frequency, isEnabled: enabled,
            lastRunAt: lastTriggeredAt, lastTriggeredAt: lastTriggeredAt, lastChatSessionId: UUID(),
            runHistory: history, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100))
    }

    private func watcher(path: String?) -> Watcher {
        Watcher(
            id: UUID(), name: "Old watcher", instructions: "Sort", agentId: agent, parameters: ["k": "v"],
            watchPath: path, watchBookmark: nil, isEnabled: false, recursive: true, responsiveness: .fast,
            settleSeconds: 7, lastTriggeredAt: Date(timeIntervalSince1970: 1_700_000_200),
            lastChatSessionId: UUID(), createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100))
    }

    private func oldFiles(_ root: URL) -> [String: Data] {
        var files: [String: Data] = [:]
        for folder in [OsaurusPaths.schedules(), OsaurusPaths.watchers()] {
            for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            {
                files[folder.lastPathComponent + "/" + url.lastPathComponent] = try? Data(contentsOf: url)
            }
        }
        return files
    }

    @Test func schedulesAndWatchersAreCopiedWithTheirIdsAndTheOldFilesStay() async throws {
        try await EngineFixtures.withRoot { root in
            let entry = ScheduleRunHistoryEntry(
                scheduleId: UUID(), agentId: agent, status: .succeeded, startedAt: Date().addingTimeInterval(-60),
                endedAt: Date(), chatSessionId: UUID())
            let open = ScheduleRunHistoryEntry(
                scheduleId: UUID(), agentId: agent, status: .running, startedAt: Date().addingTimeInterval(-30))
            let oldSchedule = schedule(enabled: false, lastTriggeredAt: Date(timeIntervalSince1970: 1_700_000_050),
                history: [open, entry])
            let oldWatcher = watcher(path: root.path)
            ScheduleStore.save(oldSchedule)
            WatcherStore.save(oldWatcher)
            let before = oldFiles(root)
            let ledger = try EngineFixtures.ledger()

            // The old store adds its own history rows on save; all are copied.
            let history = ScheduleStore.loadAll().flatMap(\.runHistory)

            let marker = try #require(EventMigration.runIfNeeded(ledger: ledger))
            #expect(marker.schedules == 1 && marker.watchers == 1 && marker.importedRuns == history.count)
            #expect(oldFiles(root) == before)

            let copied = try #require(EventStore.load(id: oldSchedule.id))
            #expect(!copied.isEnabled)
            #expect(copied.source.schedule?.frequency == oldSchedule.frequency)
            #expect(copied.agentId == agent)
            #expect(copied.parameters == oldSchedule.parameters)
            #expect(copied.action.agent?.folderPath == "/tmp/work")
            #expect(copied.action.agent?.folderBookmark == Data([1, 2]))
            #expect(copied.action.agent?.freshSessionPerFire == true)
            #expect(copied.lastFiredAt == oldSchedule.lastTriggeredAt)
            #expect(copied.lastSessionId == oldSchedule.lastChatSessionId)

            let folder = try #require(EventStore.load(id: oldWatcher.id))
            #expect(!folder.isEnabled)
            #expect(folder.action.agent?.freshSessionPerFire == false)
            let config = try #require(folder.source.folder)
            #expect(config.recursive && config.responsiveness == .fast && config.settleSeconds == 7)
            #expect(config.path == root.path)

            let runs = try ledger.runs(eventId: oldSchedule.id)
            #expect(Set(runs.map(\.id)) == Set(history.map(\.id)))
            #expect(Set(history.map(\.id)).isSuperset(of: [entry.id, open.id]))
            #expect(runs.first { $0.id == open.id }?.status == .cancelled)
            #expect(runs.first { $0.id == entry.id }?.status == .succeeded)
        }
    }

    @Test func itRunsOnceAndNeverOverwritesAnAutomation() async throws {
        try await EngineFixtures.withRoot { _ in
            let old = schedule()
            ScheduleStore.save(old)
            var existing = EventMigration.event(from: old)
            existing.name = "Edited since"
            EventStore.save(existing)
            let ledger = try EngineFixtures.ledger()
            #expect(EventMigration.runIfNeeded(ledger: ledger) != nil)
            #expect(EventStore.load(id: old.id)?.name == "Edited since")
            // The marker stops a second copy, so a deleted one stays deleted.
            EventStore.delete(id: old.id)
            #expect(EventMigration.runIfNeeded(ledger: ledger) == nil)
            #expect(EventStore.load(id: old.id) == nil)
        }
    }

    @Test func theMarkerIsWrittenLastSoAnInterruptedCopyRepeats() async throws {
        try await EngineFixtures.withRoot { _ in
            let old = schedule()
            ScheduleStore.save(old)
            OsaurusPaths.ensureExistsSilent(OsaurusPaths.events())
            // A file where the copy should go stands in for a failed write.
            let ledger = try EngineFixtures.ledger()
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o500], ofItemAtPath: OsaurusPaths.events().path)
            #expect(EventMigration.runIfNeeded(ledger: ledger) == nil)
            #expect(!EventMigration.hasMigrated())
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: OsaurusPaths.events().path)
            #expect(EventMigration.runIfNeeded(ledger: ledger) != nil)
            #expect(EventStore.load(id: old.id) != nil)
        }
    }

    @Test func anUnreadableOldFileIsSkippedNotedAndLeftAlone() async throws {
        try await EngineFixtures.withRoot { _ in
            ScheduleStore.save(schedule())
            let bad = OsaurusPaths.schedules().appendingPathComponent("broken.json")
            try Data("{ not json".utf8).write(to: bad)
            let marker = try #require(EventMigration.runIfNeeded(ledger: try EngineFixtures.ledger()))
            #expect(marker.schedules == 1)
            #expect(marker.notes.contains { $0.contains("broken.json") })
            #expect(try Data(contentsOf: bad) == Data("{ not json".utf8))
        }
    }

    @Test func usedSlotsDoNotRepeatAfterTheCopy() async throws {
        try await EngineFixtures.withRoot { _ in
            let past = Date().addingTimeInterval(-7200)
            ScheduleStore.save(schedule(frequency: .once(date: past), lastTriggeredAt: past))
            let parts = Calendar.current.dateComponents([.hour, .minute], from: past)
            ScheduleStore.save(
                schedule(frequency: .daily(hour: parts.hour!, minute: parts.minute!), lastTriggeredAt: Date()))
            let (manager, runner) = try EngineFixtures.manager(persists: true)
            manager.start()
            await manager.awaitStarted()
            try? await Task.sleep(nanoseconds: 300_000_000)
            #expect(manager.events.count == 2)
            #expect(runner.requests.isEmpty)
            manager.stop()
        }
    }

    @Test func aMissedScheduleFiresExactlyOnceWithTheOldFilesAndViewsPresent() async throws {
        try await EngineFixtures.withRoot { root in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: Date().addingTimeInterval(-3600))
            ScheduleStore.save(
                schedule(
                    frequency: .daily(hour: parts.hour!, minute: parts.minute!),
                    lastTriggeredAt: Date().addingTimeInterval(-3 * 86_400)))
            let before = oldFiles(root)
            let (manager, runner) = try EngineFixtures.manager(persists: true)
            manager.start()
            await manager.awaitStarted()
            let schedules = ScheduleManager(manager: manager)
            let watchers = WatcherManager(manager: manager)
            schedules.refresh()
            watchers.refresh()
            await runner.waitForRequests(1)
            try? await Task.sleep(nanoseconds: 500_000_000)
            #expect(runner.requests.count == 1)
            EventManager.flushPendingWrites()
            #expect(oldFiles(root) == before)
            manager.stop()

            let (again, second) = try EngineFixtures.manager(persists: true)
            again.start()
            await again.awaitStarted()
            try? await Task.sleep(nanoseconds: 300_000_000)
            #expect(second.requests.isEmpty)
            again.stop()
        }
    }

    @Test func editingThroughTheScheduleViewKeepsWhatItHasNoFieldFor() async throws {
        try await EngineFixtures.withRoot { _ in
            let (manager, runner) = try EngineFixtures.manager(persists: true)
            let view = ScheduleManager(manager: manager)
            let created = view.create(
                name: "New", instructions: "Do", agentId: agent, parameters: ["pluginId": "p"],
                folderPath: "/tmp/f", folderBookmark: Data([3]), frequency: .hourly(minute: 5))
            var event = try #require(manager.event(for: created.id))
            event.filter = EventFilter(keywordsAny: ["x"])
            event.delivery = EventDeliveryPolicy(maxQueued: 4, missedFirePolicy: .skip)
            manager.update(event)

            var edited = try #require(view.schedule(for: created.id))
            edited.name = "Renamed"
            view.update(edited)
            view.refresh()
            let after = try #require(manager.event(for: created.id))
            #expect(after.name == "Renamed")
            #expect(after.filter == event.filter)
            #expect(after.delivery == event.delivery)
            #expect(after.createdAt.timeIntervalSince(event.createdAt) < 1)
            let shown = try #require(view.schedule(for: created.id))
            #expect(shown.folderPath == "/tmp/f")
            #expect(shown.folderBookmark == Data([3]))
            #expect(shown.parameters == ["pluginId": "p"])
            #expect(view.scheduleCount(forAgentId: agent) == 1)
            #expect(view.schedules(forPluginId: "p").count == 1)

            // Run Now ignores the filter; the history comes from the ledger.
            runner.hold = true
            #expect(view.runNow(created.id) == .started)
            #expect(view.isRunning(created.id))
            #expect(view.runNow(created.id) == .alreadyRunning)
            await runner.waitForRequests(1)
            runner.release()
            await EngineFixtures.wait { !view.isRunning(created.id) }
            #expect(view.schedule(for: created.id)?.runHistory.first?.status == .succeeded)
            #expect(view.schedule(for: created.id)?.lastRunAt != nil)
            #expect(view.runNow(UUID()) == .notFound)
            let orphan = view.create(name: "No agent", instructions: "x", frequency: .hourly(minute: 1))
            #expect(view.runNow(orphan.id) == .needsAgent)
            #expect(view.deleteByPluginId("p") == 1)
            EventManager.flushPendingWrites()
            #expect(EventStore.load(id: created.id) == nil)
            let written = (try? FileManager.default.contentsOfDirectory(atPath: OsaurusPaths.schedules().path)) ?? []
            #expect(written.isEmpty)
        }
    }

    @Test func theWatcherViewRoundTripsEveryField() async throws {
        try await EngineFixtures.withRoot { root in
            let (manager, _) = try EngineFixtures.manager(persists: true)
            let view = WatcherManager(manager: manager)
            var announced = 0
            let token = NotificationCenter.default.addObserver(
                forName: .watchersChanged, object: nil, queue: nil
            ) { _ in MainActor.assumeIsolated { announced += 1 } }
            defer { NotificationCenter.default.removeObserver(token) }
            let created = view.create(
                name: "W", instructions: "Sort", agentId: agent, parameters: ["a": "b"], watchPath: root.path,
                watchBookmark: nil, isEnabled: false, recursive: true, responsiveness: .fast)
            #expect(announced == 1)
            view.refresh()
            #expect(announced == 1)
            var edited = try #require(view.watcher(for: created.id))
            #expect(edited.recursive && edited.responsiveness == .fast && edited.parameters == ["a": "b"])
            edited.settleSeconds = 9
            view.update(edited)
            #expect(announced == 2)
            #expect(manager.event(for: created.id)?.source.folder?.settleSeconds == 9)
            #expect(manager.event(for: created.id)?.action.agent?.freshSessionPerFire == false)
            #expect(view.watcherCount(forAgentId: agent) == 1)
            view.setEnabled(created.id, enabled: true)
            #expect(view.watcher(for: created.id)?.isEnabled == true)
            #expect(view.delete(id: created.id))
            #expect(view.watchers.isEmpty)
            #expect(!view.delete(id: created.id))
        }
    }
}
