//
//  FolderRestoreTimeoutTests.swift
//
//  Upstream #3590: the send path waits for an in-flight folder restore, but
//  only up to a deadline, so a folder on an unreachable volume cannot stall a
//  message. The restore keeps running and applies when done.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct FolderRestoreTimeoutTests {
    @Test func slowRestoreTimesOutWithoutContext() async {
        let slow = Task<FolderContext?, Never> {
            try? await Task.sleep(for: .seconds(5))
            return nil
        }
        defer { slow.cancel() }
        let started = Date()
        let result = await ChatFolderState.waitForRestore(slow, timeout: .milliseconds(100))
        #expect(result.timedOut)
        #expect(result.context == nil)
        #expect(Date().timeIntervalSince(started) < 3)
    }

    @Test func fastRestoreReportsNoTimeout() async {
        let fast = Task<FolderContext?, Never> { nil }
        let result = await ChatFolderState.waitForRestore(fast, timeout: .seconds(30))
        #expect(!result.timedOut)
        #expect(result.context == nil)
    }

    @Test func noPendingRestoreReturnsImmediately() async {
        let state = ChatFolderState()
        let result = await state.contextWaitingForRestore(timeout: .seconds(30))
        #expect(!result.timedOut)
        #expect(result.context == nil)
    }
}
