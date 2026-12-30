//
//  EventMigration.swift
//  osaurus
//
//  First launch with automations: `schedules/*.json` and `watchers/*.json`
//  are copied into `events/` with the same ids, so their chats keep grouping,
//  and schedule run history goes into the run ledger.
//
//  The old files are only read, never moved, renamed or changed, so an older
//  build still finds them. An automation that already exists is never
//  overwritten. `events/migration.json` is written last and keeps the copy
//  from running twice.
//

import Foundation

enum EventMigration {
    static let markerFileName = "migration.json"

    struct Marker: Codable, Equatable {
        var version: Int
        var migratedAt: Date
        var schedules: Int
        var watchers: Int
        var importedRuns: Int
        var notes: [String]
    }

    static var markerURL: URL { OsaurusPaths.events().appendingPathComponent(markerFileName) }

    static func hasMigrated() -> Bool {
        FileManager.default.fileExists(atPath: markerURL.path)
    }

    static var legacySchedulesDirectory: URL {
        OsaurusPaths.resolvePath(new: OsaurusPaths.schedules(), legacy: "Schedules")
    }

    static var legacyWatchersDirectory: URL { OsaurusPaths.watchers() }

    /// Runs the copy unless the marker exists. Safe on every launch. Returns
    /// the marker it wrote; nil when there was nothing to do or a write failed
    /// (then the next launch tries again).
    @discardableResult
    static func runIfNeeded(ledger: EventRunDatabase) -> Marker? {
        guard !hasMigrated() else { return nil }
        OsaurusPaths.ensureExistsSilent(OsaurusPaths.events())
        var notes: [String] = []
        // A folder that is there but can't be listed is not an empty one: no
        // marker, so the next launch tries again.
        guard let schedules = loadLegacy(Schedule.self, from: legacySchedulesDirectory, notes: &notes),
            let watchers = loadLegacy(Watcher.self, from: legacyWatchersDirectory, notes: &notes)
        else { return nil }

        for event in schedules.map({ event(from: $0) }) + watchers.map({ event(from: $0) }) {
            let url = EventStore.fileURL(for: event.id)
            // Any file, readable here or not, is left alone.
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            EventStore.save(event)
            guard FileManager.default.fileExists(atPath: url.path) else {
                print("[Osaurus] Automation migration could not write \(url.lastPathComponent); will retry")
                return nil
            }
        }

        var importedRuns = 0
        if ledger.ensureOpen() {
            for schedule in schedules {
                for run in runs(from: schedule) where (try? ledger.run(id: run.id)) == nil {
                    if (try? ledger.upsert(run)) != nil { importedRuns += 1 }
                }
            }
        } else if schedules.contains(where: { !$0.runHistory.isEmpty }) {
            notes.append("Run history was not copied: the run ledger could not be opened.")
        }

        let marker = Marker(
            version: 1, migratedAt: Date(), schedules: schedules.count, watchers: watchers.count,
            importedRuns: importedRuns, notes: notes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try encoder.encode(marker).write(to: markerURL, options: [.atomic])
        } catch {
            print("[Osaurus] Automation migration marker not written: \(error)")
            return nil
        }
        if !schedules.isEmpty || !watchers.isEmpty {
            print("[Osaurus] Copied \(schedules.count) schedule(s) and \(watchers.count) watcher(s) to Automations")
        }
        return marker
    }

    private static func loadLegacy<T: Decodable>(_ type: T.Type, from directory: URL, notes: inout [String]) -> [T]? {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else {
            print("[Osaurus] Automation migration could not list \(directory.lastPathComponent); will retry")
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.compactMap { url in
            do {
                return try decoder.decode(T.self, from: Data(contentsOf: url))
            } catch {
                print("[Osaurus] Automation migration skipped unreadable \(url.lastPathComponent)")
                notes.append("Skipped unreadable \(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)")
                return nil
            }
        }
    }

    // MARK: - Schedules

    static func event(from schedule: Schedule) -> OsaurusEvent {
        OsaurusEvent(
            id: schedule.id,
            name: schedule.name,
            isEnabled: schedule.isEnabled,
            source: .schedule(ScheduleSourceConfig(frequency: schedule.frequency)),
            action: .agent(
                AgentEventAction(
                    target: schedule.target,
                    instructions: schedule.instructions,
                    folderPath: schedule.folderPath,
                    folderBookmark: schedule.folderBookmark,
                    freshSessionPerFire: true)),
            parameters: schedule.parameters,
            createdAt: schedule.createdAt,
            updatedAt: schedule.updatedAt,
            lastFiredAt: schedule.lastTriggeredAt,
            lastRunAt: schedule.lastRunAt,
            // History is stored newest first.
            lastStatus: schedule.runHistory.max { $0.startedAt < $1.startedAt }.map { status(from: $0.status) },
            lastSessionId: schedule.lastChatSessionId)
    }

    static func runs(from schedule: Schedule) -> [EventRun] {
        schedule.runHistory.map { entry in
            var status = status(from: entry.status)
            var reason: String?
            if entry.status == .running {
                status = .cancelled
                reason = "interrupted"
            }
            return EventRun(
                id: entry.id, eventId: schedule.id, eventName: schedule.name, sourceKind: .schedule,
                actionKind: .agent, firedAt: entry.startedAt, status: status, reason: reason,
                sessionId: entry.chatSessionId, startedAt: entry.startedAt,
                finishedAt: entry.endedAt ?? (status.isTerminal ? entry.startedAt : nil),
                error: entry.errorMessage, summary: ["imported": "schedule_history"])
        }
    }

    static func status(from status: ScheduleRunStatus) -> EventRunStatus {
        switch status {
        case .running: .running
        case .succeeded: .succeeded
        case .failed: .failed
        case .cancelled: .cancelled
        case .skipped: .suppressed
        }
    }

    // MARK: - Watchers

    static func event(from watcher: Watcher) -> OsaurusEvent {
        OsaurusEvent(
            id: watcher.id,
            name: watcher.name,
            isEnabled: watcher.isEnabled,
            source: .folder(
                FolderSourceConfig(
                    path: watcher.watchPath, bookmark: watcher.watchBookmark, recursive: watcher.recursive,
                    responsiveness: watcher.responsiveness, settleSeconds: watcher.settleSeconds)),
            action: .agent(
                AgentEventAction(
                    target: watcher.agentId.map(AgentDispatchTarget.local), instructions: watcher.instructions,
                    freshSessionPerFire: false)),
            parameters: watcher.parameters,
            createdAt: watcher.createdAt,
            updatedAt: watcher.updatedAt,
            lastFiredAt: watcher.lastTriggeredAt,
            lastSessionId: watcher.lastChatSessionId)
    }
}
