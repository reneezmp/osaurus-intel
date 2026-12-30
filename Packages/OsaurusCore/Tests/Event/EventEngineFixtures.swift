//
//  EventEngineFixtures.swift
//  osaurusTests
//
//  A temp storage root, an in-memory ledger and a fake agent runner, so
//  engine tests never dispatch a real turn or touch real storage.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
final class FakeAgentRunner {
    var requests: [DispatchRequest] = []
    var stopped: [UUID] = []
    var hold = false
    var result: DispatchResult? = .completed(sessionId: nil)
    var onRun: (@MainActor (DispatchRequest) -> Void)?
    private var gate: [CheckedContinuation<Void, Never>] = []

    func install(on manager: EventManager) {
        manager.targetLookup = EventTargetLookup(agentExists: { _ in true })
        manager.stopTurn = { [self] in stopped.append($0) }
        manager.runAgent = { [self] request, onStarted in
            requests.append(request)
            onRun?(request)
            onStarted(request.id)
            if hold { await withCheckedContinuation { gate.append($0) } }
            return result
        }
    }

    func release() {
        hold = false
        let waiting = gate
        gate.removeAll()
        for waiter in waiting { waiter.resume() }
    }

    func waitForRequests(_ count: Int) async {
        await EngineFixtures.wait { self.requests.count >= count }
    }
}

@MainActor
enum EngineFixtures {
    static func withRoot(_ body: @escaping @Sendable @MainActor (URL) async throws -> Void) async throws {
        try await StoragePathsTestLock.shared.run {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "osaurus-automations-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let previous = OsaurusPaths.overrideRoot
            OsaurusPaths.overrideRoot = root
            defer {
                EventManager.flushPendingWrites()
                OsaurusPaths.overrideRoot = previous
                try? FileManager.default.removeItem(at: root)
            }
            try await body(root)
        }
    }

    static func ledger() throws -> EventRunDatabase {
        let ledger = EventRunDatabase()
        try ledger.openInMemory()
        return ledger
    }

    static func manager(persists: Bool = false, ledger: EventRunDatabase? = nil) throws -> (
        EventManager, FakeAgentRunner
    ) {
        let manager = EventManager(ledger: try ledger ?? self.ledger(), persistsToDisk: persists)
        let runner = FakeAgentRunner()
        runner.install(on: manager)
        return (manager, runner)
    }

    static func wait(_ condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 600 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    static func settled(_ manager: EventManager, _ runId: UUID) async -> EventRun? {
        for _ in 0 ..< 600 {
            if let run = await manager.run(id: runId), run.status.isTerminal { return run }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return await manager.run(id: runId)
    }

    static func action(_ target: AgentDispatchTarget? = .local(UUID()), fresh: Bool = true) -> EventAction {
        .agent(AgentEventAction(target: target, instructions: "Do the thing", freshSessionPerFire: fresh))
    }

    /// An automation whose source never fires on its own.
    static func manual(
        _ name: String = "Job", action: EventAction? = nil, delivery: EventDeliveryPolicy? = nil,
        filter: EventFilter = EventFilter()
    ) -> OsaurusEvent {
        OsaurusEvent(
            name: name,
            // Not a one-time schedule: that turns itself off once it succeeds.
            source: .schedule(
                ScheduleSourceConfig(frequency: .yearly(month: 1, day: 1, hour: 0, minute: 0))),
            filter: filter, action: action ?? self.action(), delivery: delivery)
    }

    static func occurrence(
        _ event: OsaurusEvent, key: String? = nil, conversation: String? = nil, text: String = "hello",
        trigger: EventOccurrence.Trigger = .source
    ) -> EventOccurrence {
        EventOccurrence(
            eventId: event.id, payload: .object(["event": .object(["text": .string(text)])]), trigger: trigger,
            dedupeKey: key, conversationKey: conversation)
    }
}
