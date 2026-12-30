//
//  RunFailedEventSourceTests.swift
//  osaurusTests
//
//  The "Run failed" automation: which runs start it, the loop guard and the
//  payload. Intel has only automation runs to hear about.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct RunFailedEventSourceTests {
    private func handler(enabled: Bool = true) -> OsaurusEvent {
        var event = OsaurusEvent(
            name: "On failure", source: .runFailed(RunFailedSourceConfig()), action: FakeSourceHost.agentAction())
        event.isEnabled = enabled
        return event
    }

    private func automation() -> OsaurusEvent {
        OsaurusEvent(
            name: "Nightly", source: .schedule(ScheduleSourceConfig(frequency: .hourly(minute: 0))),
            action: FakeSourceHost.agentAction())
    }

    private func run(_ event: OsaurusEvent, _ status: EventRunStatus = .failed, error: String? = "The agent stopped.")
        -> EventRun
    {
        var run = EventRun(
            eventId: event.id, eventName: event.name, sourceKind: event.sourceKind, actionKind: .agent,
            firedAt: Date())
        run.status = status
        run.error = error
        return run
    }

    @Test func aFailedRunStartsEveryEnabledHandler() throws {
        let fake = FakeSourceHost()
        let first = handler(), second = handler(), automation = automation()
        fake.events = [first, handler(enabled: false), second, automation]
        let source = RunFailedEventSource(host: fake.host)
        let failed = run(automation)
        source.runDidFinish(automation, failed)

        #expect(fake.submitted.map(\.eventId) == [first.id, second.id])
        let occurrence = try #require(fake.submitted.first)
        #expect(occurrence.dedupeKey == "failure:" + failed.id.uuidString)
        #expect(!occurrence.isExternal)
        #expect(occurrence.summary["failed_run_id"] == failed.id.uuidString)
        let payload = occurrence.payload
        #expect(payload.value(atPath: "failure.kind")?.stringValue == "automation_run")
        #expect(payload.value(atPath: "failure.automation.name")?.stringValue == "Nightly")
        #expect(payload.value(atPath: "failure.run_id")?.stringValue == failed.id.uuidString)
        #expect(payload.value(atPath: "failure.error")?.stringValue == "The agent stopped.")
        #expect(payload.value(atPath: "text")?.stringValue == "The agent stopped.")
    }

    @Test func onlyFailuresCount() {
        let fake = FakeSourceHost()
        fake.events = [handler()]
        let source = RunFailedEventSource(host: fake.host)
        let automation = automation()
        for status in EventRunStatus.allCases where status != .failed {
            source.runDidFinish(automation, run(automation, status))
        }
        #expect(fake.submitted.isEmpty)
    }

    @Test func aHandlersOwnRunsNeverStartAHandler() {
        let fake = FakeSourceHost()
        let first = handler(), second = handler()
        fake.events = [first, second]
        let source = RunFailedEventSource(host: fake.host)
        source.runDidFinish(first, run(first))
        // Edited into another kind while its handler run was going.
        var edited = automation()
        edited.name = "Was a handler"
        source.runDidFinish(edited, run(first))
        // Or into a handler while an ordinary run was going.
        source.runDidFinish(second, run(edited))
        #expect(fake.submitted.isEmpty)
    }

    @Test func aRunWithNoErrorTextSaysWhy() {
        let fake = FakeSourceHost()
        fake.events = [handler()]
        let source = RunFailedEventSource(host: fake.host)
        let automation = automation()
        source.runDidFinish(automation, run(automation, error: nil))
        #expect(fake.submitted.first?.payload.value(atPath: "failure.error")?.stringValue?.isEmpty == false)
    }

    @Test func runNowSendsASample() async {
        let fake = FakeSourceHost()
        let result = await RunFailedEventSource(host: fake.host).fireNow(handler(), sample: nil)
        #expect(result.accepted)
        #expect(fake.submitted.first?.trigger == .manual)
        #expect(fake.submitted.first?.payload.value(atPath: "failure.error") != nil)
    }
}
