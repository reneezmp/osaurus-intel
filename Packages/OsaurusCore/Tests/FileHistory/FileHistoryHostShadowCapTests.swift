//
//  FileHistoryHostShadowCapTests.swift
//  osaurusTests
//
//  Upstream #3522 (via #3752): a host folder over `maxHostShadowBytes` is
//  never cloned whole into `file-history/shadows`; file history can be turned
//  off; `pruneShadows(dropAllUnused:)` and `clearAllHistory()` reclaim shadow
//  clones. Temp directories only (`FileHistoryTestEnv`).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct FileHistoryHostShadowCapTests {

    private func shadowEntries(_ env: FileHistoryTestEnv) -> [String] {
        let dir = env.storeRoot.appendingPathComponent("shadows")
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    private func makeHost(_ env: FileHistoryTestEnv) throws -> (dir: URL, note: URL) {
        let fm = FileManager.default
        let hostDir = env.tmp.appendingPathComponent("host", isDirectory: true)
        try fm.createDirectory(at: hostDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4096).write(to: hostDir.appendingPathComponent("big.bin"))
        let note = hostDir.appendingPathComponent("note.txt")
        try Data("before".utf8).write(to: note)
        return (hostDir, note)
    }

    @Test func defaultHostShadowCapIs256MB() {
        #expect(FileChangeJournal.maxHostShadowBytes == 256 * 1024 * 1024)
    }

    @Test func oversizedHostFolderIsNotShadowedAndFallsBackToTargetedFiles() async throws {
        let env = try FileHistoryTestEnv.make()
        defer { env.cleanup() }
        let (hostDir, noteFile) = try makeHost(env)

        let journal = FileChangeJournal(
            database: env.db,
            storeRoot: env.storeRoot,
            hostRootProvider: { _, _ in hostDir },
            hostShadowByteLimit: 1024
        )
        let token = await journal.beginCapture(
            sessionId: "s1",
            toolName: "shell_run",
            targets: [.init(kind: .hostFolder, rootId: hostDir.path, declaredPaths: nil, fallbackPaths: ["note.txt"])]
        )
        #expect(token.isFullyTracked)
        #expect(shadowEntries(env).isEmpty, "Oversized host folder must never be cloned into shadows/")

        try Data("after".utf8).write(to: noteFile)
        let set = await journal.endCapture(token)
        #expect(set?.entries.count == 1)
        #expect(set?.entries.first?.pathKey.path == "note.txt")
    }

    @Test func hostFolderUnderTheCapStillGetsAShadow() async throws {
        let env = try FileHistoryTestEnv.make()
        defer { env.cleanup() }
        let (hostDir, _) = try makeHost(env)

        let journal = FileChangeJournal(
            database: env.db,
            storeRoot: env.storeRoot,
            hostRootProvider: { _, _ in hostDir },
            hostShadowByteLimit: 1 << 20
        )
        let token = await journal.beginCapture(
            sessionId: "s1",
            toolName: "shell_run",
            targets: [.init(kind: .hostFolder, rootId: hostDir.path, declaredPaths: nil, fallbackPaths: ["note.txt"])]
        )
        #expect(!shadowEntries(env).isEmpty)
        _ = await journal.endCapture(token)
    }

    @Test func disabledJournalSkipsAgentCapture() async throws {
        let env = try FileHistoryTestEnv.make()
        defer { env.cleanup() }
        let (hostDir, noteFile) = try makeHost(env)

        let disabled = FileChangeJournal(
            database: env.db,
            storeRoot: env.storeRoot,
            hostRootProvider: { _, _ in hostDir },
            isEnabledProvider: { false }
        )
        let token = await disabled.beginCapture(
            sessionId: "s2",
            toolName: "file_write",
            targets: [.init(kind: .hostFolder, rootId: hostDir.path, declaredPaths: ["note.txt"])]
        )
        try Data("after-disabled".utf8).write(to: noteFile)
        #expect(await disabled.endCapture(token) == nil)
        #expect(await disabled.changeSets(for: "s2").isEmpty)
    }

    @Test func legacyRetentionDecodesEnabledAndRoundTrips() throws {
        let legacy = try JSONDecoder().decode(FileHistoryRetention.self, from: Data("{}".utf8))
        #expect(legacy.enabled)
        #expect(legacy == .keepUntilChatDeleted)

        let older = try JSONDecoder().decode(
            FileHistoryRetention.self, from: Data(#"{"maxAgeDays":30,"maxBytes":5}"#.utf8))
        #expect(older.enabled)
        #expect(older.maxAgeDays == 30)

        let off = FileHistoryRetention(enabled: false, maxAgeDays: 90, maxBytes: nil)
        let back = try JSONDecoder().decode(FileHistoryRetention.self, from: JSONEncoder().encode(off))
        #expect(back == off)
        #expect(!back.enabled)
    }

    @Test func clearAllHistoryRemovesSetsObjectsAndShadows() async throws {
        let env = try FileHistoryTestEnv.make()
        defer { env.cleanup() }
        let (hostDir, noteFile) = try makeHost(env)

        let journal = FileChangeJournal(
            database: env.db,
            storeRoot: env.storeRoot,
            hostRootProvider: { _, _ in hostDir },
            hostShadowByteLimit: 1 << 20
        )
        let token = await journal.beginCapture(
            sessionId: "s1",
            toolName: "shell_run",
            targets: [.init(kind: .hostFolder, rootId: hostDir.path, declaredPaths: nil, fallbackPaths: ["note.txt"])]
        )
        try Data("after".utf8).write(to: noteFile)
        _ = await journal.endCapture(token)
        #expect(!shadowEntries(env).isEmpty)
        #expect(await journal.storedBytes() > 0)

        let cleared = await journal.clearAllHistory()
        #expect(cleared >= 1)
        #expect(shadowEntries(env).isEmpty)
        #expect(await journal.storedBytes() == 0)
        #expect(await journal.changeSets(for: "s1").isEmpty)
    }

    @Test func pruneShadowsDropAllUnusedKeepsShadowsHeldByActiveCaptures() async throws {
        let env = try FileHistoryTestEnv.make()
        defer { env.cleanup() }
        let (hostDir, _) = try makeHost(env)

        let journal = FileChangeJournal(
            database: env.db,
            storeRoot: env.storeRoot,
            hostRootProvider: { _, _ in hostDir },
            hostShadowByteLimit: 1 << 20
        )
        let token = await journal.beginCapture(
            sessionId: "s1",
            toolName: "shell_run",
            targets: [.init(kind: .hostFolder, rootId: hostDir.path, declaredPaths: nil, fallbackPaths: ["note.txt"])]
        )
        await journal.pruneShadows(dropAllUnused: true)
        #expect(!shadowEntries(env).isEmpty, "a shadow an in-flight capture relies on must survive")

        _ = await journal.endCapture(token)
        await journal.pruneShadows(dropAllUnused: true)
        #expect(shadowEntries(env).isEmpty)
    }

    @Test func maintenanceWithHistoryOffRemovesShadows() async throws {
        let env = try FileHistoryTestEnv.make()
        defer { env.cleanup() }
        let (hostDir, _) = try makeHost(env)

        let journal = FileChangeJournal(
            database: env.db,
            storeRoot: env.storeRoot,
            hostRootProvider: { _, _ in hostDir },
            hostShadowByteLimit: 1 << 20
        )
        let token = await journal.beginCapture(
            sessionId: "s1",
            toolName: "shell_run",
            targets: [.init(kind: .hostFolder, rootId: hostDir.path, declaredPaths: nil, fallbackPaths: ["note.txt"])]
        )
        _ = await journal.endCapture(token)
        #expect(!shadowEntries(env).isEmpty)

        await journal.performMaintenance(FileHistoryRetention(enabled: false))
        #expect(shadowEntries(env).isEmpty)
    }
}
