//
//  EventManager.swift
//  osaurus
//
//  The one place automations live at run time (upstream's name and API; see
//  docs/AUTOMATIONS_INTEL.md for what Intel leaves out).
//
//  SKELETON: signatures only, so the sources and the views can be written
//  against them. The engine work item replaces the bodies.
//

import Foundation

extension Notification.Name {
    public static let eventsChanged = Notification.Name("osaurusEventsChanged")
}

@MainActor
public final class EventManager: ObservableObject {
    public static let shared = EventManager()

    // MARK: State the views observe

    @Published public private(set) var events: [OsaurusEvent] = []
    /// Agent -> number of automations that run it.
    @Published public private(set) var eventCountsByAgent: [UUID: Int] = [:]
    /// Automation -> runs in flight.
    @Published public private(set) var runningCounts: [UUID: Int] = [:]
    /// What each automation's source is doing, published by the adapters.
    @Published public private(set) var sourceStatus: [UUID: EventSourceStatus] = [:]
    /// Bumped whenever a ledger row changes, so views reload.
    @Published public private(set) var ledgerRevision = 0
    public private(set) var isStarted = false

    /// Poll loops for adapters that pull.
    private(set) lazy var runtime = SourceRuntimeSupervisor(host: .manager(self))

    init() {}

    // MARK: Lifecycle

    public func start() {}
    public func stop() {}
    public func reload() async {}

    // MARK: Queries

    public func event(for id: UUID) -> OsaurusEvent? { events.first { $0.id == id } }
    public func events(targeting agentId: UUID) -> [OsaurusEvent] { events.filter { $0.agentId == agentId } }
    public func isRunning(_ eventId: UUID) -> Bool { (runningCounts[eventId] ?? 0) > 0 }
    public func status(of eventId: UUID) -> EventSourceStatus { sourceStatus[eventId] ?? EventSourceStatus() }
    public func queuedCount(_ eventId: UUID) -> Int { 0 }
    public func runs(eventId: UUID, limit: Int = 100) async -> [EventRun] { [] }

    // MARK: CRUD

    @discardableResult
    public func create(_ event: OsaurusEvent) -> OsaurusEvent { event }
    public func update(_ event: OsaurusEvent) {}
    @discardableResult
    public func delete(id: UUID) -> Bool { false }
    public func setEnabled(_ id: UUID, enabled: Bool) {}

    // MARK: Running

    /// Runs the automation once by hand (Run Now).
    @discardableResult
    public func fireNow(_ id: UUID, samplePayload: JSONValue? = nil) async -> EventFireResult {
        EventFireResult(runId: UUID(), status: .suppressed, reason: "event_not_found")
    }
    /// Cancels queued fires and running turns.
    public func cancelRuns(eventId: UUID) {}

    // MARK: For the source adapters

    @discardableResult
    func submit(_ occurrence: EventOccurrence) -> EventFireResult {
        EventFireResult(runId: UUID(), status: .suppressed, reason: "event_not_found")
    }
    func submitAndWait(_ occurrence: EventOccurrence) async -> EventRun {
        EventRun(eventId: occurrence.eventId, eventName: "", sourceKind: .folder, actionKind: .agent)
    }
    func setSourceStatus(_ id: UUID, _ mutate: (inout EventSourceStatus) -> Void) {}
    /// Run bookkeeping that is not an edit (no `updatedAt` bump).
    func updateState(_ id: UUID, _ mutate: (inout OsaurusEvent) -> Void) {}
    func sourceState(scope: String) async -> JSONValue? { nil }
    func setSourceState(_ state: JSONValue?, scope: String) {}
}
