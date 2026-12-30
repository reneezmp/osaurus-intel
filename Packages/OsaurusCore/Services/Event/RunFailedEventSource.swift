//
//  RunFailedEventSource.swift
//  osaurus
//
//  The "Run failed" automation (n8n's Error Trigger): `EventManager` tells
//  it about every run that ended, and a failed one is handed to every
//  enabled run-failed automation. Intel has no workflows, so automation
//  runs are the only ones it hears about.
//
//  Never re-entrant: a run of a run-failed automation, and that
//  automation's own failure, fire nothing, so two handlers cannot keep
//  waking each other.
//

import Foundation

@MainActor
final class RunFailedEventSource: EventSourceAdapter {
    let kind: EventSourceKind = .runFailed
    private let host: EventSourceHost

    init(host: EventSourceHost) {
        self.host = host
    }

    convenience init(manager: EventManager) {
        self.init(host: .manager(manager))
    }

    func stop() {}
    func reconcile(_ events: [OsaurusEvent]) async {}

    func status(_ eventId: UUID) -> EventSourceStatus {
        host.status(eventId)
    }

    func fireNow(_ event: OsaurusEvent, sample: JSONValue?) async -> EventFireResult {
        let now = Date()
        let payload =
            sample.flatMap { $0.value(atPath: "failure") != nil ? $0 : nil }
            ?? EventTriggerValues.samplePayload(for: event, now: now)
        return host.submit(
            EventOccurrence(
                eventId: event.id, firedAt: now, payload: payload, trigger: .manual,
                summary: Self.summary(payload)))
    }

    // MARK: - Failures

    /// A run of `event` ended.
    func runDidFinish(_ event: OsaurusEvent, _ run: EventRun) {
        // Both kinds: the automation may have been edited while it ran.
        guard run.status == .failed, run.sourceKind != .runFailed, event.sourceKind != .runFailed else { return }
        let failure = EventPayload.Failure(
            runId: run.id, message: run.error ?? run.reason ?? L("The automation's run failed."),
            automation: (event.id, event.name), startedAt: run.startedAt, finishedAt: run.finishedAt)
        let now = Date()
        for handler in host.events() where handler.isEnabled && handler.source.runFailed != nil {
            let payload = EventPayload.failure(event: handler, firedAt: now, failure: failure)
            _ = host.submit(
                EventOccurrence(
                    eventId: handler.id, firedAt: now, payload: payload,
                    dedupeKey: "failure:" + run.id.uuidString, summary: Self.summary(payload)))
        }
    }

    nonisolated static func summary(_ payload: JSONValue) -> [String: String] {
        var summary: [String: String] = [:]
        if let kind = payload.value(atPath: "failure.kind")?.stringValue { summary["failure_kind"] = kind }
        if let run = payload.value(atPath: "failure.run_id")?.stringValue { summary["failed_run_id"] = run }
        return summary
    }
}
