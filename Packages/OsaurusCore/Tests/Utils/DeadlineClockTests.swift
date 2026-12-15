//
//  DeadlineClockTests.swift
//  OsaurusCoreTests
//
//  Ported from upstream #3729 (`AsyncDeadlineTests`): a deadline stands
//  still while a person decides on an approval card.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite
struct DeadlineClockTests {

    @Test
    func pausedTime_isNotCounted_andNestedPausesResumeTogether() {
        let clock = DeadlineClock()
        let start = Date(timeIntervalSince1970: 1000)
        clock.pause(now: start.addingTimeInterval(2))
        clock.pause(now: start.addingTimeInterval(3))
        clock.resume(now: start.addingTimeInterval(4))
        #expect(clock.isPaused, "an inner resume leaves the outer pause open")
        #expect(!clock.hasElapsed(5, since: start, now: start.addingTimeInterval(60)))
        clock.resume(now: start.addingTimeInterval(12))
        #expect(!clock.isPaused)
        #expect(clock.pausedSeconds(now: start.addingTimeInterval(20)) == 10)
        #expect(clock.remaining(5, since: start, now: start.addingTimeInterval(14)) == 1)
        #expect(!clock.hasElapsed(5, since: start, now: start.addingTimeInterval(14)))
        #expect(clock.hasElapsed(5, since: start, now: start.addingTimeInterval(15)))
    }

    @Test
    func extraResume_isIgnored() {
        let clock = DeadlineClock()
        let start = Date(timeIntervalSince1970: 0)
        clock.resume(now: start)
        #expect(!clock.isPaused)
        #expect(clock.pausedSeconds(now: start.addingTimeInterval(5)) == 0)
    }

    @Test
    func observer_pausesItsClockAndForwardsToTheOuterOne() async {
        let outer = DeadlineClock()
        let inner = DeadlineClock()
        let observer = inner.observer(chainingTo: outer.observer(chainingTo: nil))
        await observer(true)
        #expect(inner.isPaused && outer.isPaused)
        await observer(false)
        #expect(!inner.isPaused && !outer.isPaused)
    }

    @Test
    func valueWithDeadline_doesNotFireWhilePaused_andCreditsThePause() async throws {
        let clock = DeadlineClock()
        let value = try await valueWithDeadline(seconds: 0.3, clock: clock, operationName: "approval step") {
            clock.pause()
            try await Task.sleep(nanoseconds: 1_200_000_000)
            clock.resume()
            try await Task.sleep(nanoseconds: 100_000_000)
            return 7
        }
        #expect(value == 7)
    }

    @Test
    func valueWithDeadline_stillFiresForUnpausedWork() async {
        let clock = DeadlineClock()
        let start = Date()
        do {
            _ = try await valueWithDeadline(seconds: 0.4, clock: clock, operationName: "slow step") {
                clock.pause()
                try await Task.sleep(nanoseconds: 300_000_000)
                clock.resume()
                try await Task.sleep(nanoseconds: 10_000_000_000)
                return 0
            }
            Issue.record("expected DeadlineExceededError")
        } catch is DeadlineExceededError {
            let elapsed = Date().timeIntervalSince(start)
            #expect(elapsed >= 0.6, "the paused 0.3s must be credited, fired after \(elapsed)s")
            #expect(elapsed < 3, "fired late: \(elapsed)s")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
