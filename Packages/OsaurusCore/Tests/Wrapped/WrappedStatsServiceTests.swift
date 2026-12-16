//
//  WrappedStatsServiceTests.swift
//  osaurusTests
//
//  Wrapped (#3614): the year-in-review aggregation over fixture chats, the
//  season window, and the read-only side-database queries. Chats are plain
//  `ChatSessionData` values (no store, no disk); the side-database test
//  builds encrypted fixtures under a temporary root.
//

import Foundation
import OsaurusSQLCipher
import Testing

@testable import OsaurusCore

struct WrappedStatsServiceTests {
    // MARK: - Fixtures

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10, _ min: Int = 0) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private static func user(_ at: Date, attachments: Int = 0) -> ChatTurnData {
        ChatTurnData(
            id: UUID(),
            role: .user,
            content: "hello",
            attachments: (0 ..< attachments).map { _ in .image(Data([1])) },
            createdAt: at
        )
    }

    private static func reply(_ at: Date, tokens: Int = 100, seconds: Double = 10, ttft: Double = 1) -> ChatTurnData {
        ChatTurnData(
            id: UUID(),
            role: .assistant,
            content: "hi",
            createdAt: at,
            completedAt: at.addingTimeInterval(seconds),
            generationTokenCount: tokens,
            timeToFirstToken: ttft,
            generationTokensPerSecond: 20
        )
    }

    private static func toolCallTurn(_ at: Date, callId: String, name: String) -> ChatTurnData {
        ChatTurnData(
            id: UUID(),
            role: .assistant,
            content: "",
            toolCalls: [ToolCall(id: callId, type: "function", function: ToolCallFunction(name: name))],
            createdAt: at
        )
    }

    private static func toolResult(_ at: Date, callId: String) -> ChatTurnData {
        ChatTurnData(id: UUID(), role: .tool, content: "ok", toolCallId: callId, createdAt: at)
    }

    private static func session(
        created: Date,
        model: String?,
        agent: UUID,
        source: SessionSource = .chat,
        turns: [ChatTurnData]
    ) -> ChatSessionData {
        ChatSessionData(
            createdAt: created,
            updatedAt: created,
            selectedModel: model,
            turns: turns,
            agentId: agent,
            source: source
        )
    }

    private static func build(_ sessions: [ChatSessionData], year: Int = 2026) -> WrappedStats {
        WrappedStatsService.build(
            year: year,
            calendar: utc,
            sessions: sessions,
            cloudPrefixes: ["openrouter"],
            localModels: ["foundation"],
            sideDatabases: .init(fileHistory: nil, memory: nil)
        )
    }

    // MARK: - Chats

    @Test func countsMessagesStreaksModelsAgentsAndTools() {
        let agentA = UUID()
        let agentB = UUID()
        let a = Self.session(
            created: Self.date(2026, 12, 1),
            model: "mlx-community/Qwen3-8B-4bit",
            agent: agentA,
            turns: [
                Self.user(Self.date(2026, 12, 1), attachments: 2), Self.reply(Self.date(2026, 12, 1, 10, 1)),
                Self.user(Self.date(2026, 12, 2)), Self.user(Self.date(2026, 12, 2, 15)),
                Self.reply(Self.date(2026, 12, 2, 15, 1)),
                Self.toolCallTurn(Self.date(2026, 12, 2, 15, 2), callId: "c1", name: "search"),
                Self.toolResult(Self.date(2026, 12, 2, 15, 3), callId: "c1"),
                Self.user(Self.date(2026, 12, 3)), Self.reply(Self.date(2026, 12, 3, 10, 1)),
                Self.user(Self.date(2026, 12, 10)), Self.reply(Self.date(2026, 12, 10, 10, 1)),
            ]
        )
        // Created last year, active this year; the 2025 turn and the turn on
        // 2027-01-01 00:00 (exclusive end) are outside 2026; 2026-01-01 00:00
        // (inclusive start) is inside.
        let b = Self.session(
            created: Self.date(2025, 12, 20),
            model: "openrouter/gpt-x",
            agent: agentB,
            turns: [
                Self.user(Self.date(2025, 12, 31, 23, 59)),
                Self.user(Self.date(2026, 1, 1, 0, 0)), Self.reply(Self.date(2026, 1, 1, 0, 1)),
                Self.reply(Self.date(2026, 1, 1, 0, 2)),
                Self.user(Self.date(2027, 1, 1, 0, 0)),
            ]
        )
        let imported = Self.session(
            created: Self.date(2026, 5, 1),
            model: "x",
            agent: agentA,
            source: .imported,
            turns: [Self.user(Self.date(2026, 5, 1))]
        )
        let delegated = Self.session(
            created: Self.date(2026, 5, 2),
            model: "x",
            agent: agentA,
            source: .delegation,
            turns: [Self.user(Self.date(2026, 5, 2))]
        )

        let stats = Self.build([a, b, imported, delegated])

        #expect(stats.importedChatsSkipped == 1)
        #expect(stats.delegatedChatsSkipped == 1)
        #expect(stats.activeChats == 2)
        #expect(stats.chatsStarted == 1)
        #expect(stats.messagesSent == 6)  // a: 5 users, b: 1 (Jan 1)
        #expect(stats.attachmentsShared == 2)
        #expect(stats.assistantReplies == 6)  // the tool-call-only turn is not a reply
        #expect(stats.toolCalls == 1)
        #expect(stats.topTools.map(\.name) == ["search"])
        #expect(stats.topModels.map(\.name) == ["mlx-community/Qwen3-8B-4bit", "openrouter/gpt-x"])
        #expect(stats.topModels.map(\.count) == [4, 2])
        #expect(stats.localReplies == 4)
        #expect(stats.cloudReplies == 2)
        #expect(stats.localShare == 4.0 / 6.0)
        #expect(Set(stats.topAgentIds.map(\.name)) == [agentA.uuidString, agentB.uuidString])
        #expect(stats.topAgentIds.allSatisfy { $0.count == 1 })
        #expect(stats.chatsBySource.map(\.name) == ["chat"])
        #expect(stats.chatsBySource.first?.count == 2)

        // Days: Dec 1, 2, 3, 10 and Jan 1. Streak is Dec 1-3.
        #expect(stats.activeDays == 5)
        #expect(stats.longestStreakDays == 3)
        #expect(stats.busiestDay == Self.date(2026, 12, 2, 0, 0))
        #expect(stats.busiestDayMessages == 2)
        #expect(stats.firstMessageAt == Self.date(2026, 1, 1, 0, 0))
        #expect(stats.messagesByMonth[12] == 5)
        #expect(stats.messagesByMonth[1] == 1)
        #expect(stats.messagesByHour[10] == 4)
        #expect(stats.messagesByHour[0] == 1)
        #expect(stats.messagesByHour[15] == 1)
        #expect(stats.busiestHour == 10)
        #expect(stats.longestChatMessages == 11)
        #expect(stats.toolCallsPerMessage == 1.0 / 6.0)
    }

    @Test func aggregatesGenerationTiming() {
        let at = Self.date(2026, 6, 1)
        let s = Self.session(
            created: at,
            model: "openrouter/gpt-x",
            agent: UUID(),
            turns: [
                Self.user(at), Self.reply(at.addingTimeInterval(1), tokens: 100, seconds: 10, ttft: 2),
                Self.user(at.addingTimeInterval(60)),
                Self.reply(at.addingTimeInterval(61), tokens: 50, seconds: 30, ttft: 4),
                // Clock skew and turns left open for hours are ignored.
                Self.reply(at.addingTimeInterval(120), tokens: 10, seconds: -5, ttft: 0),
                Self.reply(at.addingTimeInterval(180), tokens: 10, seconds: 4 * 3600, ttft: 0),
            ]
        )
        let stats = Self.build([s])
        #expect(stats.outputTokens == 170)
        #expect(stats.totalWorkSeconds == 40)
        #expect(stats.longestTurnSeconds == 30)
        #expect(stats.averageTimeToFirstToken == 3)
        #expect(stats.averageTokensPerSecond == 20)  // stored per-turn speed
        #expect(stats.fastestTokensPerSecond == 20)
        // Not stored on Intel.
        #expect(stats.inputTokens == 0)
        #expect(stats.cachedInputTokens == 0)
        #expect(stats.tasksRun == 0)
        #expect(stats.workflowRuns == 0)
        #expect(stats.configChanges == 0)
    }

    @Test func emptyAndOtherYearsYieldZeroStats() {
        let none = Self.build([])
        #expect(none.messagesSent == 0)
        #expect(none.activeDays == 0)
        #expect(none.busiestDay == nil)
        #expect(none.busiestHour == nil)
        #expect(none.localShare == 0)

        let other = Self.build(
            [
                Self.session(
                    created: Self.date(2024, 3, 1),
                    model: "m",
                    agent: UUID(),
                    turns: [Self.user(Self.date(2024, 3, 1))]
                )
            ]
        )
        #expect(other.activeChats == 0)
        #expect(other.messagesSent == 0)
    }

    @Test func eligibilityNeedsActiveDays() {
        var stats = WrappedStats(year: 2026)
        stats.activeDays = 0
        #expect(!stats.isEligible)
        stats.activeDays = WrappedStats.minimumActiveDays
        #expect(stats.isEligible)
    }

    @Test func localModelClassification() {
        let installed: Set<String> = ["foundation", "mlx-community/qwen3-8b", "qwen3-8b"]
        let cloud: Set<String> = ["openrouter", "deepseek"]
        #expect(WrappedStatsService.isLocal("foundation", installed: installed, cloudPrefixes: cloud))
        #expect(WrappedStatsService.isLocal("mlx-community/Qwen3-8B", installed: installed, cloudPrefixes: cloud))
        // A cloud prefix wins over a bare-name match.
        #expect(!WrappedStatsService.isLocal("openrouter/qwen/qwen3-8b", installed: installed, cloudPrefixes: cloud))
        // A removed local model is still recognised by its org or marker.
        #expect(WrappedStatsService.isLocal("mlx-community/other", installed: [], cloudPrefixes: cloud))
        #expect(WrappedStatsService.isLocal("some-model-4bit", installed: [], cloudPrefixes: cloud))
        #expect(!WrappedStatsService.isLocal("deepseek/deepseek-v4-flash", installed: installed, cloudPrefixes: cloud))
    }

    // MARK: - Season

    @Test func seasonRunsDecemberFirstThroughJanuarySecond() {
        let cal = Self.utc
        #expect(!WrappedSeason.contains(Self.date(2026, 11, 30, 23, 59), calendar: cal))
        #expect(WrappedSeason.contains(Self.date(2026, 12, 1, 0, 0), calendar: cal))
        #expect(WrappedSeason.contains(Self.date(2026, 12, 31, 23, 59), calendar: cal))
        #expect(WrappedSeason.contains(Self.date(2027, 1, 1, 0, 0), calendar: cal))
        #expect(WrappedSeason.contains(Self.date(2027, 1, 2, 23, 59), calendar: cal))
        #expect(!WrappedSeason.contains(Self.date(2027, 1, 3, 0, 0), calendar: cal))
        #expect(!WrappedSeason.contains(Self.date(2027, 6, 15), calendar: cal))
    }

    @Test func reviewYearIsLastYearInJanuary() {
        let cal = Self.utc
        #expect(WrappedSeason.reviewYear(now: Self.date(2026, 12, 1), calendar: cal) == 2026)
        #expect(WrappedSeason.reviewYear(now: Self.date(2026, 12, 31), calendar: cal) == 2026)
        #expect(WrappedSeason.reviewYear(now: Self.date(2027, 1, 1), calendar: cal) == 2026)
        #expect(WrappedSeason.reviewYear(now: Self.date(2027, 1, 2), calendar: cal) == 2026)
    }

    // MARK: - Side databases (read-only)

    private func makeDatabase(at url: URL, statements: [String]) throws {
        let key = try StorageKeyManager.shared.currentKey()
        let connection = try EncryptedSQLiteOpener.open(path: url.path, key: key)
        defer { sqlite3_close_v2(connection) }
        for sql in statements {
            #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
        }
    }

    private func bytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    @MainActor
    @Test func sideDatabasesAreReadWithoutChangingThem() async throws {
        try await ChatHistoryTestStorage.run {
            let root = OsaurusPaths.root()
            let memory = root.appendingPathComponent("wrapped-memory.sqlite")
            let files = root.appendingPathComponent("wrapped-files.sqlite")
            let missing = root.appendingPathComponent("wrapped-missing.sqlite")
            let y2026 = Self.date(2026, 3, 1).timeIntervalSince1970
            let y2025 = Self.date(2025, 3, 1).timeIntervalSince1970

            try self.makeDatabase(
                at: memory,
                statements: [
                    "CREATE TABLE episodes (id INTEGER PRIMARY KEY, status TEXT, conversation_at TEXT, topics_csv TEXT)",
                    "CREATE TABLE pinned_facts (id TEXT PRIMARY KEY, status TEXT, created_at TEXT)",
                    "INSERT INTO episodes (status, conversation_at, topics_csv) VALUES ('active', '2026-02-01T10:00:00Z', 'Swift, macOS')",
                    "INSERT INTO episodes (status, conversation_at, topics_csv) VALUES ('active', '2026-03-01 10:00:00', 'swift')",
                    "INSERT INTO episodes (status, conversation_at, topics_csv) VALUES ('archived', '2026-03-01 10:00:00', 'ignored')",
                    "INSERT INTO episodes (status, conversation_at, topics_csv) VALUES ('active', '2025-03-01 10:00:00', 'old')",
                    "INSERT INTO pinned_facts VALUES ('a', 'active', '2026-04-01 00:00:00')",
                    "INSERT INTO pinned_facts VALUES ('b', 'active', '2025-04-01 00:00:00')",
                ]
            )
            try self.makeDatabase(
                at: files,
                statements: [
                    "CREATE TABLE file_change_sets (id TEXT PRIMARY KEY, created_at REAL NOT NULL)",
                    "CREATE TABLE file_change_entries (id TEXT PRIMARY KEY, set_id TEXT, path TEXT)",
                    "INSERT INTO file_change_sets VALUES ('s1', \(y2026))",
                    "INSERT INTO file_change_sets VALUES ('s2', \(y2026 + 60))",
                    "INSERT INTO file_change_sets VALUES ('s3', \(y2025))",
                    "INSERT INTO file_change_entries VALUES ('e1', 's1', '/a')",
                    "INSERT INTO file_change_entries VALUES ('e2', 's2', '/a')",
                    "INSERT INTO file_change_entries VALUES ('e3', 's2', '/b')",
                    "INSERT INTO file_change_entries VALUES ('e4', 's3', '/c')",
                ]
            )
            let memoryBefore = try self.bytes(memory)
            let filesBefore = try self.bytes(files)

            let stats = WrappedStatsService.build(
                year: 2026,
                calendar: Self.utc,
                sessions: [],
                cloudPrefixes: [],
                localModels: [],
                sideDatabases: .init(fileHistory: files, memory: memory)
            )
            #expect(stats.memoriesSummarized == 2)
            #expect(stats.factsPinned == 1)
            #expect(stats.topTopics.map(\.name) == ["swift", "macos"])
            #expect(stats.topTopics.map(\.count) == [2, 1])
            #expect(stats.fileChangeSets == 2)
            #expect(stats.filesChanged == 2)

            // Read-only: the files are byte-identical afterwards.
            #expect(try self.bytes(memory) == memoryBefore)
            #expect(try self.bytes(files) == filesBefore)

            // A missing file reads as zero and is not created.
            let none = WrappedStatsService.build(
                year: 2026,
                calendar: Self.utc,
                sessions: [],
                cloudPrefixes: [],
                localModels: [],
                sideDatabases: .init(fileHistory: missing, memory: missing)
            )
            #expect(none.memoriesSummarized == 0)
            #expect(none.fileChangeSets == 0)
            #expect(!FileManager.default.fileExists(atPath: missing.path))
        }
    }
}
