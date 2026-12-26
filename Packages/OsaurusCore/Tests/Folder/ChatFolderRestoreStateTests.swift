//
//  ChatFolderRestoreStateTests.swift
//
//  Upstream #3795 (Intel-sized): the folder chip and folder tools must not
//  vanish while a chat's working folder is being re-scanned. Temp folders only.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct ChatFolderRestoreStateTests {
    private func makeTempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-folder-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try "hello".write(to: url.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        return url
    }

    @Test func sameRootRestoreKeepsContextWhileScanning() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = ChatFolderState()
        _ = await state.setFolder(dir)
        #expect(state.context != nil)

        state.restore(bookmark: nil, path: dir.standardizedFileURL.path)
        #expect(state.context != nil)
        #expect(state.hasActiveFolder)
        #expect(state.isRestoring)

        let restored = await state.pendingRestore?.value
        #expect(restored != nil)
        #expect(state.context != nil)
        #expect(!state.isRestoring)
    }

    @Test func differentRootRestoreClearsContextImmediately() async throws {
        let a = try makeTempFolder()
        let b = try makeTempFolder()
        defer {
            try? FileManager.default.removeItem(at: a)
            try? FileManager.default.removeItem(at: b)
        }
        let state = ChatFolderState()
        _ = await state.setFolder(a)
        state.restore(bookmark: nil, path: b.standardizedFileURL.path)
        #expect(state.context == nil)
        #expect(state.isRestoring)
        #expect(state.lastKnownPath == b.standardizedFileURL.path)
        _ = await state.pendingRestore?.value
        #expect(state.context?.rootPath.standardizedFileURL.path == b.standardizedFileURL.path)
        #expect(!state.isRestoring)
    }

    @Test func staleRestoreDoesNotClearNewerRestoreFlag() async throws {
        let a = try makeTempFolder()
        let b = try makeTempFolder()
        defer {
            try? FileManager.default.removeItem(at: a)
            try? FileManager.default.removeItem(at: b)
        }
        let state = ChatFolderState()
        state.restore(bookmark: nil, path: a.standardizedFileURL.path)
        let first = state.pendingRestore
        state.restore(bookmark: nil, path: b.standardizedFileURL.path)
        let second = state.pendingRestore
        #expect(state.isRestoring)

        _ = await first?.value  // the superseded restore finishes first
        #expect(state.isRestoring || second == nil || state.context != nil)
        _ = await second?.value
        #expect(!state.isRestoring)
        #expect(state.context?.rootPath.standardizedFileURL.path == b.standardizedFileURL.path)
    }

    @Test func missingFolderRestoreClearsKeptContextAndFlag() async throws {
        let dir = try makeTempFolder()
        let state = ChatFolderState()
        _ = await state.setFolder(dir)
        let path = dir.standardizedFileURL.path
        try FileManager.default.removeItem(at: dir)
        state.restore(bookmark: nil, path: path)
        #expect(state.context != nil)  // kept while checking
        _ = await state.pendingRestore?.value
        #expect(state.context == nil)
        #expect(!state.isRestoring)
    }

    @Test func clearFolderEndsRestoring() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = ChatFolderState()
        state.restore(bookmark: nil, path: dir.standardizedFileURL.path)
        #expect(state.isRestoring)
        state.clearFolder()
        #expect(!state.isRestoring)
        _ = await state.pendingRestore?.value
        #expect(state.context == nil)
    }

    /// #3814: switching the sandbox on mid-run keeps the run's folder until
    /// the run ends, and only clears it if the sandbox is still on then.
    @Test func sandboxClearWaitsForTheRun() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = ChatFolderState()

        await state.setFolder(dir)
        state.clearForSandbox(runInProgress: true)
        #expect(state.hasActiveFolder && state.hasPendingSandboxClear)
        state.applyPendingSandboxClear(sandboxEnabled: true)
        #expect(!state.hasActiveFolder && !state.hasPendingSandboxClear)

        await state.setFolder(dir)
        state.clearForSandbox(runInProgress: true)
        state.applyPendingSandboxClear(sandboxEnabled: false)
        #expect(state.hasActiveFolder && !state.hasPendingSandboxClear)

        state.clearForSandbox(runInProgress: true)
        await state.setFolder(dir)  // a newer pick supersedes the deferred clear
        #expect(!state.hasPendingSandboxClear)

        state.clearForSandbox(runInProgress: false)
        #expect(!state.hasActiveFolder)
    }
}
