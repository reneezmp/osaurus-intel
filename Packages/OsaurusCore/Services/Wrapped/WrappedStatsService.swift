//
//  WrappedStatsService.swift
//  osaurus
//
//  Year-in-review ("Wrapped") aggregation. Reads the loaded chats (every
//  turn with its timestamp, tokens, speed and timing) and two side databases
//  (file history, memory) and folds them into one plain `WrappedStats`
//  value. Everything stays on this Mac; nothing is written or migrated.
//
//  Ported from upstream #3614 / #3633 / #3652 (final state of
//  `Services/Wrapped/WrappedStatsService.swift`). Intel differences:
//   - Chats come from `ChatSessionsManager` (Intel's per-session JSON,
//     loaded in memory). Upstream reads the 1.x sync store; Intel's compiled
//     `ChatHistoryDatabase` is only a facade over that manager, with no
//     SQLite behind it. The service reads a value copy of the sessions.
//   - Intel has no tasks, workflow-runs or config-history databases, does not
//     persist input/cached token counts, and has no "app internal"
//     conversation kind. Those stats stay at zero (fields are kept so the
//     upstream slides compile unchanged).
//
//  The activity log is deliberately not used: it keeps 30 days by
//  default, so it cannot describe a year.
//

import Foundation
import OsaurusSQLCipher
import os

/// One year of usage, already aggregated. Holds counts and model/tool
/// names only, never message text or chat titles.
public struct WrappedStats: Sendable {
    public struct Ranked: Sendable {
        public var name: String
        public var count: Int
    }

    public var year: Int

    // Chats
    public var chatsStarted = 0
    public var activeChats = 0
    public var importedChatsSkipped = 0
    public var delegatedChatsSkipped = 0
    public var messagesSent = 0
    public var assistantReplies = 0
    public var toolCalls = 0
    public var attachmentsShared = 0
    public var longestChatMessages = 0
    public var firstMessageAt: Date?
    public var chatsBySource: [Ranked] = []

    // Generation
    public var outputTokens = 0
    /// Not persisted on Intel; always 0.
    public var inputTokens = 0
    /// Not persisted on Intel; always 0.
    public var cachedInputTokens = 0
    /// Intel derives this from stored turn timing (tokens over the stream's
    /// wall-clock after the first token); upstream stores GPU-timed values.
    public var averageTokensPerSecond: Double = 0
    public var fastestTokensPerSecond: Double = 0
    public var averageTimeToFirstToken: Double = 0
    public var totalWorkSeconds: Double = 0
    public var longestTurnSeconds: Double = 0

    // Models
    public var topModels: [Ranked] = []
    public var localReplies = 0
    public var cloudReplies = 0

    // Tools and agents
    public var topTools: [Ranked] = []
    /// Not persisted on Intel; always 0.
    public var toolSeconds: Double = 0
    public var longestToolSeconds: Double = 0
    public var topAgentIds: [Ranked] = []

    // Time
    public var activeDays = 0
    public var longestStreakDays = 0
    public var busiestDay: Date?
    public var busiestDayMessages = 0
    /// Messages per hour of day, 0...23, local time.
    public var messagesByHour = [Int](repeating: 0, count: 24)
    /// Messages per weekday, 1 = Sunday ... 7 = Saturday (`Calendar` order).
    public var messagesByWeekday = [Int](repeating: 0, count: 8)
    /// Messages per month, 1...12.
    public var messagesByMonth = [Int](repeating: 0, count: 13)

    // Side databases
    /// No tasks database on Intel; always 0 / empty.
    public var tasksRun = 0
    public var tasksByOrigin: [Ranked] = []
    /// No workflow-runs database on Intel; always 0.
    public var workflowRuns = 0
    public var fileChangeSets = 0
    public var filesChanged = 0
    /// No config-history database on Intel; always 0.
    public var configChanges = 0
    public var memoriesSummarized = 0
    public var factsPinned = 0
    /// Topics from memory summaries. Derived from chat content, so the UI may
    /// show them to the user but they must never be logged or sent anywhere.
    public var topTopics: [Ranked] = []

    public var busiestHour: Int? {
        guard let max = messagesByHour.max(), max > 0 else { return nil }
        return messagesByHour.firstIndex(of: max)
    }

    /// Days with at least one message before a Wrapped is worth showing.
    public static let minimumActiveDays = 30

    /// False when there's too little history for a meaningful year in review.
    /// Only the explicit season opt-in (`WrappedSeason.isForced`) relaxes the
    /// minimum so the slides can be tested on any Mac. Upstream keys this off
    /// a DEBUG compile flag, but Intel's Rosy builds are Debug builds.
    public var isEligible: Bool {
        isEligible(forced: WrappedSeason.isForced)
    }

    /// Pure form of `isEligible`, for tests.
    public func isEligible(forced: Bool) -> Bool {
        forced ? activeDays > 0 : activeDays >= Self.minimumActiveDays
    }

    /// Tool calls for every message the user sent.
    public var toolCallsPerMessage: Double {
        messagesSent == 0 ? 0 : Double(toolCalls) / Double(messagesSent)
    }

    public var localShare: Double {
        let total = localReplies + cloudReplies
        return total == 0 ? 0 : Double(localReplies) / Double(total)
    }
}

/// The Wrapped season. Upstream keeps this in `WrappedWindow` (the view
/// file); it lives with the service here so it can be tested without UI.
public enum WrappedSeason {
    /// True from December 1 through January 2, in the given calendar's time
    /// zone. Pure: no override, for tests.
    public nonisolated static func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let today = calendar.dateComponents([.month, .day], from: date)
        return today.month == 12 || (today.month == 1 && (today.day ?? 99) <= 2)
    }

    /// Environment variable and hidden UserDefaults key that force the season
    /// on (and relax the 30-day minimum) for testing. Upstream uses
    /// a DEBUG compile flag; Intel's Rosy builds are Debug builds, so Wrapped would
    /// show all year there. Off unless set explicitly.
    public static let forceSeasonKey = "OSAURUS_WRAPPED_FORCE_SEASON"

    /// Pure: whether the given environment or defaults opt in.
    public nonisolated static func isForced(
        environment: [String: String],
        defaults: UserDefaults
    ) -> Bool {
        envFlag(environment) || defaults.bool(forKey: forceSeasonKey)
    }

    private nonisolated static func envFlag(_ environment: [String: String]) -> Bool {
        guard let value = environment[forceSeasonKey] else { return false }
        return ["1", "true", "yes"].contains(value.lowercased())
    }

    /// The environment cannot change while the app runs, so it is read once.
    private static let environmentForced = envFlag(ProcessInfo.processInfo.environment)

    public nonisolated static var isForced: Bool {
        environmentForced || UserDefaults.standard.bool(forKey: forceSeasonKey)
    }

    /// The season gates everything seasonal: the Help menu item, the greeting
    /// chip and the chat snow. Read from view bodies, so the date check is
    /// cached for a minute.
    public nonisolated static var isInSeason: Bool {
        if isForced { return true }
        return seasonCache.value { contains(Date()) }
    }

    private static let seasonCache = SeasonCache()

    private final class SeasonCache: @unchecked Sendable {
        private let lock = NSLock()
        private var checkedAt = Date.distantPast
        private var cached = false

        func value(_ compute: () -> Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let now = Date()
            if now.timeIntervalSince(checkedAt) >= 60 || now < checkedAt {
                cached = compute()
                checkedAt = now
            }
            return cached
        }
    }

    /// The year being reviewed: this year in December, last year on January 1 and 2.
    public nonisolated static func reviewYear(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let year = calendar.component(.year, from: now)
        return calendar.component(.month, from: now) == 1 ? year - 1 : year
    }
}

public enum WrappedStatsService {
    private static let log = Logger(subsystem: "ai.osaurus", category: "wrapped.stats")

    /// Builds the stats for `year` on a background thread, from the loaded
    /// chats (`ChatSessionsManager`) and the live side databases. Read-only.
    public static func compute(year: Int, calendar: Calendar = .current) async -> WrappedStats {
        // In-memory state that lives on the main actor: the loaded chats
        // (value copies, turns included) and the cloud provider list.
        // Everything else runs on a background thread.
        let (sessions, cloudPrefixes) = await MainActor.run {
            (Array(ChatSessionsManager.shared.sessions.values), cloudProviderPrefixes())
        }
        return await Task.detached(priority: .utility) {
            build(
                year: year,
                calendar: calendar,
                sessions: sessions,
                cloudPrefixes: cloudPrefixes,
                localModels: localModelKeys(),
                sideDatabases: .live()
            )
        }.value
    }

    /// Where the two side databases live. `nil` skips that source.
    struct SideDatabases {
        var fileHistory: URL?
        var memory: URL?

        static func live() -> SideDatabases {
            SideDatabases(
                fileHistory: OsaurusPaths.fileHistoryDatabaseFile(),
                memory: OsaurusPaths.memoryDatabaseFile()
            )
        }
    }

    static func build(
        year: Int,
        calendar: Calendar,
        sessions: [ChatSessionData],
        cloudPrefixes: Set<String>,
        localModels: Set<String>,
        sideDatabases: SideDatabases
    ) -> WrappedStats {
        var stats = WrappedStats(year: year)
        guard
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
            let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))
        else { return stats }

        let started = Date()
        addChatStats(
            into: &stats,
            sessions: sessions,
            start: start,
            end: end,
            calendar: calendar,
            cloudPrefixes: cloudPrefixes,
            localModels: localModels
        )
        addDatabaseStats(into: &stats, start: start, end: end, sideDatabases: sideDatabases)
        log.info("wrapped stats built in \(Date().timeIntervalSince(started), privacy: .public)s")
        return stats
    }

    // MARK: - Chats

    private static func addChatStats(
        into stats: inout WrappedStats,
        sessions: [ChatSessionData],
        start: Date,
        end: Date,
        calendar: Calendar,
        cloudPrefixes: Set<String>,
        localModels: Set<String>
    ) {
        var sources: [String: Int] = [:]
        var models: [String: Int] = [:]
        var tools: [String: Int] = [:]
        var agents: [String: Int] = [:]
        var messagesPerDay: [Date: Int] = [:]
        var speeds: [Double] = []
        var firstTokenTimes: [Double] = []

        for session in sessions {
            // Imported chats are history from other apps, not a year in Osaurus.
            if session.source == .imported {
                stats.importedChatsSkipped += 1
                continue
            }
            // Chats an agent opened for a subtask aren't the user's chats.
            if session.source == .delegation {
                stats.delegatedChatsSkipped += 1
                continue
            }

            let model = session.selectedModel.flatMap { $0.isEmpty ? nil : $0 }
            var toolNames: [String: String] = [:]
            var messagesInYear = 0

            for turn in session.turns {
                // Tool-call names come from the assistant turn that made the
                // call, which can precede the year the result is counted in.
                for call in turn.toolCalls ?? [] { toolNames[call.id] = call.function.name }
                guard turn.createdAt >= start, turn.createdAt < end else { continue }
                messagesInYear += 1
                let at = turn.createdAt

                switch turn.role {
                case .user:
                    stats.messagesSent += 1
                    stats.attachmentsShared += turn.attachments.count
                    messagesPerDay[calendar.startOfDay(for: at), default: 0] += 1
                    stats.messagesByHour[calendar.component(.hour, from: at)] += 1
                    stats.messagesByWeekday[calendar.component(.weekday, from: at)] += 1
                    stats.messagesByMonth[calendar.component(.month, from: at)] += 1
                    if stats.firstMessageAt.map({ at < $0 }) ?? true { stats.firstMessageAt = at }
                case .assistant:
                    // A turn that only carries tool calls is not a reply.
                    if turn.content.isEmpty, !(turn.toolCalls ?? []).isEmpty { break }
                    stats.assistantReplies += 1
                    if let model {
                        models[model, default: 0] += 1
                        if isLocal(model, installed: localModels, cloudPrefixes: cloudPrefixes) {
                            stats.localReplies += 1
                        } else {
                            stats.cloudReplies += 1
                        }
                    }
                    addTurn(turn, into: &stats, speeds: &speeds, firstTokenTimes: &firstTokenTimes)
                case .tool:
                    stats.toolCalls += 1
                    if let id = turn.toolCallId, let name = toolNames[id], !name.isEmpty {
                        tools[name, default: 0] += 1
                    }
                case .system:
                    break
                }
            }

            guard messagesInYear > 0 else { continue }
            stats.activeChats += 1
            if session.createdAt >= start, session.createdAt < end { stats.chatsStarted += 1 }
            stats.longestChatMessages = max(stats.longestChatMessages, messagesInYear)
            sources[session.source.rawValue, default: 0] += 1
            agents[session.agentId.uuidString, default: 0] += 1
        }

        stats.chatsBySource = ranked(sources)
        stats.topModels = ranked(models, limit: 5)
        stats.topTools = ranked(tools, limit: 10)
        stats.topAgentIds = ranked(agents, limit: 5)
        stats.averageTokensPerSecond = speeds.isEmpty ? 0 : speeds.reduce(0, +) / Double(speeds.count)
        stats.fastestTokensPerSecond = speeds.max() ?? 0
        stats.averageTimeToFirstToken =
            firstTokenTimes.isEmpty ? 0 : firstTokenTimes.reduce(0, +) / Double(firstTokenTimes.count)

        stats.activeDays = messagesPerDay.count
        stats.longestStreakDays = longestStreak(Set(messagesPerDay.keys), calendar: calendar)
        if let busiest = messagesPerDay.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }) {
            stats.busiestDay = busiest.key
            stats.busiestDayMessages = busiest.value
        }
    }

    private static func addTurn(
        _ turn: ChatTurnData,
        into stats: inout WrappedStats,
        speeds: inout [Double],
        firstTokenTimes: inout [Double]
    ) {
        stats.outputTokens += turn.generationTokenCount ?? 0
        // Intel stores no per-turn input/cached token counts.
        for seconds in turn.toolCallDurations.values where seconds > 0 && seconds < 3600 {
            stats.toolSeconds += seconds
            stats.longestToolSeconds = max(stats.longestToolSeconds, seconds)
        }
        if let speed = turn.generationTokensPerSecond, speed > 0, speed < 10_000 { speeds.append(speed) }
        if let ttft = turn.timeToFirstToken, ttft > 0, ttft < 600 { firstTokenTimes.append(ttft) }

        guard let completed = turn.completedAt else { return }
        let seconds = completed.timeIntervalSince(turn.createdAt)
        // Ignore clock skew and turns left open for hours.
        guard seconds > 0, seconds < 3 * 3600 else { return }
        stats.totalWorkSeconds += seconds
        stats.longestTurnSeconds = max(stats.longestTurnSeconds, seconds)
    }

    // MARK: - Local models

    /// Model id prefixes of the configured cloud providers, built the same way
    /// `RemoteProviderService` prefixes its model ids.
    @MainActor private static func cloudProviderPrefixes() -> Set<String> {
        Set(
            RemoteProviderManager.shared.configuration.providers.map {
                $0.name.lowercased()
                    .replacingOccurrences(of: " ", with: "-")
                    .replacingOccurrences(of: "/", with: "-")
            }
        )
    }

    /// Hugging Face orgs and markers that only ship on-device MLX weights.
    private static let localModelOrgs: Set<String> = ["osaurusai", "mlx-community", "lmstudio-community"]
    private static let localModelMarkers = ["mlx", "jang", "-4bit", "-6bit", "-8bit"]

    /// Lowercased ids and last path components of installed local models.
    static func localModelKeys() -> Set<String> {
        var keys: Set<String> = ["foundation"]
        for model in ModelManager.discoverLocalModels() {
            let id = model.id.lowercased()
            keys.insert(id)
            if let last = id.split(separator: "/").last { keys.insert(String(last)) }
        }
        return keys
    }

    /// Installed models are local. A model behind a configured cloud provider
    /// is cloud. For the rest (a removed local model, a deleted provider) the
    /// id decides: MLX orgs and quantization markers mean it ran on this Mac.
    static func isLocal(_ model: String, installed: Set<String>, cloudPrefixes: Set<String>) -> Bool {
        let id = model.lowercased()
        let parts = id.split(separator: "/").map(String.init)
        if installed.contains(id) { return true }
        // A cloud prefix wins over a bare-name match, so openrouter/qwen/qwen3-8b
        // is not counted as local just because mlx-community/qwen3-8b is installed.
        if parts.count > 1, cloudPrefixes.contains(parts[0]) { return false }
        if parts.last.map(installed.contains) == true { return true }
        if parts.count > 1, localModelOrgs.contains(parts[0]) { return true }
        return localModelMarkers.contains { id.contains($0) }
    }

    // MARK: - Side databases

    private static func addDatabaseStats(
        into stats: inout WrappedStats,
        start: Date,
        end: Date,
        sideDatabases: SideDatabases
    ) {
        let from = start.timeIntervalSince1970
        let to = end.timeIntervalSince1970
        let range: [WrappedSQLite.Bind] = [.double(from), .double(to)]
        let yearText = String(stats.year)

        // tasks, workflow runs and config history: no such stores on Intel.

        WrappedSQLite.read(sideDatabases.fileHistory) { db in
            stats.fileChangeSets = db.int(
                "SELECT COUNT(*) FROM file_change_sets WHERE created_at >= ?1 AND created_at < ?2",
                range
            )
            stats.filesChanged = db.int(
                """
                SELECT COUNT(DISTINCT e.path) FROM file_change_entries e
                JOIN file_change_sets s ON s.id = e.set_id
                WHERE s.created_at >= ?1 AND s.created_at < ?2
                """,
                range
            )
        }
        WrappedSQLite.read(sideDatabases.memory) { db in
            // Memory timestamps are text (ISO 8601 or SQLite datetime); both
            // start with the year.
            stats.memoriesSummarized = db.int(
                "SELECT COUNT(*) FROM episodes WHERE status = 'active' AND substr(conversation_at, 1, 4) = ?1",
                [.text(yearText)]
            )
            stats.factsPinned = db.int(
                "SELECT COUNT(*) FROM pinned_facts WHERE status = 'active' AND substr(created_at, 1, 4) = ?1",
                [.text(yearText)]
            )
            var topics: [String: Int] = [:]
            for csv in db.strings(
                "SELECT topics_csv FROM episodes WHERE status = 'active' AND substr(conversation_at, 1, 4) = ?1",
                [.text(yearText)]
            ) {
                for topic in csv.split(separator: ",") {
                    let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !trimmed.isEmpty { topics[trimmed, default: 0] += 1 }
                }
            }
            stats.topTopics = ranked(topics, limit: 5)
        }
    }

    // MARK: - Helpers

    private static func ranked(_ counts: [String: Int], limit: Int = .max) -> [WrappedStats.Ranked] {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map { WrappedStats.Ranked(name: $0.key, count: $0.value) }
    }

    private static func longestStreak(_ days: Set<Date>, calendar: Calendar) -> Int {
        var best = 0
        for day in days {
            // Only count from the first day of each run.
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day), !days.contains(previous) else {
                continue
            }
            var length = 1
            var cursor = day
            while let next = calendar.date(byAdding: .day, value: 1, to: cursor), days.contains(next) {
                length += 1
                cursor = next
            }
            best = max(best, length)
        }
        return best
    }
}

// MARK: - Read-only SQLite access

/// Opens one store read-only for a few aggregate queries, then closes it.
/// Used only for the side databases; chats are read from memory.
enum WrappedSQLite {
    enum Bind {
        case text(String)
        case double(Double)
    }

    final class Reader {
        let connection: OpaquePointer
        init(_ connection: OpaquePointer) { self.connection = connection }

        func int(_ sql: String, _ binds: [Bind] = []) -> Int {
            var value = 0
            run(sql, binds) { stmt in value = Int(sqlite3_column_int64(stmt, 0)) }
            return value
        }

        func strings(_ sql: String, _ binds: [Bind] = []) -> [String] {
            var values: [String] = []
            run(sql, binds) { stmt in
                if let text = sqlite3_column_text(stmt, 0) { values.append(String(cString: text)) }
            }
            return values
        }

        private func run(_ sql: String, _ binds: [Bind], row: (OpaquePointer) -> Void) {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
                return
            }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (index, bind) in binds.enumerated() {
                let position = Int32(index + 1)
                switch bind {
                case .text(let text): sqlite3_bind_text(stmt, position, text, -1, transient)
                case .double(let number): sqlite3_bind_double(stmt, position, number)
                }
            }
            while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
        }
    }

    /// Skips a missing or empty file, and never touches the keychain: it only
    /// uses a storage key the app has already unlocked (`hasCachedKey`), so
    /// this can never be the call that reads or creates one. Every Intel
    /// database is encrypted.
    static func read(_ url: URL?, _ body: (Reader) -> Void) {
        guard let url else { return }
        let path = url.path
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
        guard size > 0, StorageKeyManager.shared.hasCachedKey,
            let key = try? StorageKeyManager.shared.currentKey()
        else { return }
        guard
            let connection = try? EncryptedSQLiteOpener.open(
                path: path,
                key: key,
                applyPerfPragmas: false,
                applyForeignKeys: false
            )
        else { return }
        defer { sqlite3_close_v2(connection) }
        sqlite3_exec(connection, "PRAGMA query_only = ON", nil, nil, nil)
        body(Reader(connection))
    }
}
