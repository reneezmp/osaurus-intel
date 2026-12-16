//
//  BrowserRunQueueTests.swift
//  OsaurusCore — Native Browser Use
//
//  One run drives an agent's page at a time (upstream #3737): later runs
//  wait their turn in order, and a stopped run leaves the queue. Also the
//  reload-once rule for a page whose web process quit. No WebKit loads, no
//  network.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
@Suite(.serialized)
struct BrowserRunQueueTests {
    private final class Order: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []

        func append(_ item: String) {
            lock.lock()
            items.append(item)
            lock.unlock()
        }

        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    private final class Flag: @unchecked Sendable {
        var isOn = false
    }

    private func eventually(_ condition: () -> Bool) async {
        for _ in 0 ..< 100 where !condition() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @Test func runsOfOneAgentTakeTheBrowserInTheOrderTheyAsked() async throws {
        let manager = BrowserSessionManager.shared
        let agent = UUID()
        let order = Order()
        let first = try #require(await manager.acquireRun(for: agent))
        order.append("first")

        let queued = Flag()
        let second = Task { @MainActor in
            let lease = await manager.acquireRun(for: agent, onQueued: { queued.isOn = true })
            order.append("second")
            return lease
        }
        await eventually { queued.isOn }
        #expect(queued.isOn, "the second run is told it waits")
        let third = Task { @MainActor in
            let lease = await manager.acquireRun(for: agent)
            order.append("third")
            return lease
        }
        await eventually { manager.queuedRunCount(for: agent) == 2 }
        #expect(manager.queuedRunCount(for: agent) == 2)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(order.all == ["first"], "nothing else runs while the first has the browser")

        manager.releaseRun(first, for: agent)
        let secondLease = try #require(await second.value)
        #expect(order.all == ["first", "second"])
        manager.releaseRun(secondLease, for: agent)
        let thirdLease = try #require(await third.value)
        #expect(order.all == ["first", "second", "third"])
        manager.releaseRun(thirdLease, for: agent)
        #expect(manager.queuedRunCount(for: agent) == 0)
    }

    @Test func anotherAgentsRunDoesNotWait() async throws {
        let manager = BrowserSessionManager.shared
        let busyAgent = UUID()
        let busy = try #require(await manager.acquireRun(for: busyAgent))
        let other = UUID()
        let lease = try #require(await manager.acquireRun(for: other))
        manager.releaseRun(lease, for: other)
        manager.releaseRun(busy, for: busyAgent)
    }

    @Test func aRunStoppedWhileQueuedLeavesTheQueue() async throws {
        let manager = BrowserSessionManager.shared
        let agent = UUID()
        let holder = try #require(await manager.acquireRun(for: agent))
        let stop = Flag()
        let stopped = Task { @MainActor in
            await manager.acquireRun(for: agent, isInterrupted: { stop.isOn })
        }
        await eventually { manager.queuedRunCount(for: agent) == 1 }
        stop.isOn = true
        #expect(await stopped.value == nil)
        #expect(manager.queuedRunCount(for: agent) == 0)

        manager.releaseRun(holder, for: agent)
        let next = try #require(await manager.acquireRun(for: agent), "the browser is free again")
        manager.releaseRun(next, for: agent)
    }

    @Test func aCancelledQueuedRunLeavesTheQueue() async throws {
        let manager = BrowserSessionManager.shared
        let agent = UUID()
        let holder = try #require(await manager.acquireRun(for: agent))
        let waiting = Task { @MainActor in await manager.acquireRun(for: agent) }
        await eventually { manager.queuedRunCount(for: agent) == 1 }
        waiting.cancel()
        #expect(await waiting.value == nil)
        #expect(manager.queuedRunCount(for: agent) == 0)
        manager.releaseRun(holder, for: agent)
    }

    @Test func aReleasedLeaseIsReleasedOnce() async throws {
        let manager = BrowserSessionManager.shared
        let agent = UUID()
        let lease = try #require(await manager.acquireRun(for: agent))
        manager.releaseRun(lease, for: agent)
        manager.releaseRun(lease, for: agent)
        let next = try #require(await manager.acquireRun(for: agent))
        manager.releaseRun(next, for: agent)
    }

    @Test func aLeaseUnpinsTheSessionExactlyOnce() async throws {
        let manager = BrowserSessionManager.shared
        let agent = UUID()
        let lease = try #require(await manager.acquireRun(for: agent))
        manager.releaseRun(lease, for: agent)
        manager.releaseRun(lease, for: agent)
        manager.endRun(for: agent)  // no-op below zero, never a negative count
        let again = try #require(await manager.acquireRun(for: agent))
        manager.releaseRun(again, for: agent)
    }
}

// MARK: - Page process recovery

struct BrowserProcessRecoveryTests {
    private typealias Policy = BrowserSession.ProcessRecoveryPolicy

    @Test func aPageThatQuitIsReloadedOnce() {
        var policy = Policy()
        let now = Date()
        #expect(policy.decide(hasURL: true, now: now) == .reload)
    }

    @Test func aSecondCrashInsideTheIntervalIsLeftBlank() {
        var policy = Policy()
        let now = Date()
        #expect(policy.decide(hasURL: true, now: now) == .reload)
        #expect(policy.decide(hasURL: true, now: now.addingTimeInterval(5)) == .leaveBlank)
        #expect(policy.decide(hasURL: true, now: now.addingTimeInterval(29)) == .leaveBlank)
    }

    @Test func aCrashAfterTheIntervalIsReloadedAgain() {
        var policy = Policy()
        let now = Date()
        #expect(policy.decide(hasURL: true, now: now) == .reload)
        #expect(policy.decide(hasURL: true, now: now.addingTimeInterval(Policy.interval + 1)) == .reload)
    }

    @Test func aBlankPageHasNothingToReload() {
        var policy = Policy()
        #expect(policy.decide(hasURL: false, now: Date()) == .leaveBlank)
        // The refusal does not use up the one reload.
        #expect(policy.decide(hasURL: true, now: Date()) == .reload)
    }

    /// The session wires the policy to `reload` and tells the model; the
    /// reload closure stands in for the web view, and no page is loaded.
    @Test @MainActor func theSessionReloadsThroughTheSeamAndNotesTheCrash() throws {
        let session = BrowserSession(profileId: UUID())
        defer { session.tearDown() }
        var reloads = 0
        let now = Date()
        let first = session.recoverFromProcessTermination(hasURL: true, now: now) { reloads += 1 }
        #expect(first == .reload)
        #expect(reloads == 1)
        let note = try #require(session.lastDialog?["message"] as? String)
        #expect(note.contains("was reloaded"))

        let second = session.recoverFromProcessTermination(hasURL: true, now: now.addingTimeInterval(3)) {
            reloads += 1
        }
        #expect(second == .leaveBlank)
        #expect(reloads == 1, "a page that keeps crashing is not reloaded in a loop")
        #expect(session.lastDialog?["kind"] as? String == "web_process_terminated")
        #expect((session.lastDialog?["message"] as? String)?.contains("left blank") == true)
    }
}
