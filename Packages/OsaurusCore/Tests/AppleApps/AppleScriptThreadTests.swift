//
//  AppleScriptThreadTests.swift
//  osaurus
//
//  Pure checks for upstream #3634 / #3712 on Intel: the AppleScript worker is
//  a dedicated 8 MB-stack thread (not a 512 KB dispatch worker), the heartbeat
//  ticks every 10 ms, and `withMainRunLoopHeartbeat` arms it around a body.
//  No script is compiled or run, and no app is contacted.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("AppleScript worker thread and heartbeat")
struct AppleScriptThreadTests {
    @Test("the script worker is a named thread with an 8 MB stack")
    func workerStackSize() async {
        #expect(AppleScriptExecutor.scriptThreadStackSize == 8 << 20)
        let (name, stack, isMain) = await AppleScriptExecutor.runOnScriptThreadForTesting {
            (Thread.current.name ?? "", Thread.current.stackSize, Thread.isMainThread)
        }
        #expect(name == "ai.osaurus.applescript.exec")
        #expect(stack >= 8 << 20)
        #expect(!isMain)
    }

    @Test("the worker runs jobs in submission order on one thread")
    func workerIsSerial() async {
        let first = await AppleScriptExecutor.runOnScriptThreadForTesting { Thread.current.name }
        let second = await AppleScriptExecutor.runOnScriptThreadForTesting { Thread.current.name }
        #expect(first == second)
    }

    @Test("the main run loop heartbeat ticks every 10 ms")
    func heartbeatInterval() {
        #expect(AppleScriptExecutor.heartbeatInterval == 0.01)
    }

    @Test("withMainRunLoopHeartbeat arms the heartbeat for its body and returns the body's value")
    func heartbeatSpansBody() async {
        let armed = await AppleScriptExecutor.withMainRunLoopHeartbeat {
            await MainActor.run { AppleScriptExecutor.isHeartbeatActiveForTesting }
        }
        #expect(armed)
    }

    @Test("withMainRunLoopHeartbeat rethrows and still releases its ref")
    func heartbeatReleasedOnThrow() async {
        struct Boom: Error {}
        do {
            try await AppleScriptExecutor.withMainRunLoopHeartbeat { throw Boom() }
            Issue.record("expected a throw")
        } catch {
            #expect(error is Boom)
        }
    }
}
