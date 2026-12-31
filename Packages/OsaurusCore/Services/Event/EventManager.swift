//
//  EventManager.swift
//  osaurus
//
//  The one place automations live at run time (upstream's name and API; see
//  docs/AUTOMATIONS_INTEL.md for what Intel leaves out). Sources hand it
//  occurrences; it filters, de-duplicates, queues, runs and ledgers them.
//
//      source adapter → submit → admission → lane → agent turn | model
//                     → run ledger
//
//  Upstream's task queues are not on Intel: each automation has its own lanes
//  here, and Intel's background slots apply below them.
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
    /// `start()` has read the saved automations.
    private(set) var hasLoadedEvents = false

    /// Poll loops for adapters that pull.
    private(set) lazy var runtime = SourceRuntimeSupervisor(host: .manager(self))

    // MARK: What the engine runs things with

    /// One adapter per source kind. Set before `start()` to add more.
    var makeAdapters: @MainActor (EventManager) -> [any EventSourceAdapter] = {
        [ScheduleEventSource(manager: $0), FolderEventSource(manager: $0)]
    }
    /// Answers a prompt action; the app connects the model worker.
    var runPrompt:
        @MainActor (OsaurusEvent, PromptEventAction, EventOccurrence, @escaping (UUID) -> Void) async
            -> AutomationOutcome = { _, _, _, _ in
                AutomationOutcome(
                    status: .failed, error: L("Asking a model is not available."), reason: "prompt_unavailable")
            }
    /// Runs an agent turn to its end; tests substitute a fake.
    var runAgent: @MainActor (DispatchRequest, @escaping @MainActor (UUID) -> Void) async -> DispatchResult? = {
        await AutomationRunner.run($0, onStarted: $1)
    }
    /// Stops a started agent turn.
    var stopTurn: @MainActor (UUID) -> Void = { BackgroundTaskManager.shared.cancelTask($0) }
    /// Called after a run settles. Never for a "failed automation"
    /// automation's own runs, so two handlers cannot keep waking each other.
    var runDidFinish: ((OsaurusEvent, EventRun) -> Void)?
    /// Checks that an automation's agent still exists; tests substitute one.
    var targetLookup = EventTargetLookup.live

    let ledger: EventRunDatabase
    let persistsToDisk: Bool

    /// Serial queue for automation files and ledger writes; reads go through
    /// it too, so they see every write issued before them.
    nonisolated static let ioQueue = DispatchQueue(label: "com.dinoki.osaurus.events-io", qos: .userInitiated)

    /// Land queued writes (app termination, tests).
    nonisolated static func flushPendingWrites() {
        ioQueue.sync {}
    }

    private var adapterCache: [any EventSourceAdapter]?
    private var adapters: [any EventSourceAdapter] {
        if let adapterCache { return adapterCache }
        let made = makeAdapters(self)
        adapterCache = made
        return made
    }
    func adapter(for kind: EventSourceKind) -> (any EventSourceAdapter)? {
        adapters.first { $0.kind == kind }
    }

    /// Non-terminal runs, by run id.
    private var liveRuns: [UUID: EventRun] = [:]
    private struct Lane {
        var running: Set<UUID> = []
        var waiting: [UUID] = []
    }
    private var lanes: [String: Lane] = [:]
    private var runLanes: [UUID: String] = [:]
    private var waitingOccurrences: [UUID: EventOccurrence] = [:]
    private var actionTasks: [UUID: Task<Void, Never>] = [:]
    private var startedTurns: [UUID: UUID] = [:]
    /// Runs counted in `runningCounts`.
    private var countedRuns: Set<UUID> = []
    /// Occurrences recently accepted, by `eventId|dedupeKey`.
    private var recentDedupe: [String: (runId: UUID, at: Date)] = [:]
    /// The configuration problem each automation last recorded, until a fire
    /// is admitted again.
    private var recordedProblems: [UUID: String] = [:]
    private var waiters: [UUID: [CheckedContinuation<EventRun, Never>]] = [:]
    /// Newest runs of each schedule, for the Schedules views.
    private var history: [UUID: [EventRun]] = [:]
    static let cachedHistoryLimit = 50
    private var loadTask: Task<Void, Never>?

    init(ledger: EventRunDatabase = .shared, persistsToDisk: Bool = true) {
        self.ledger = ledger
        self.persistsToDisk = persistsToDisk
    }

    // MARK: Lifecycle

    /// Copies the old schedules and watchers over on first launch, loads the
    /// automations and arms their sources. Called once from app launch.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        let ledger = self.ledger
        let persists = persistsToDisk
        loadTask = Task { @MainActor [weak self] in
            // Opening waits for the storage migration and the key. Not on
            // `ioQueue`: the main actor reads the automation files through it.
            _ = await Task.detached(priority: .userInitiated) { ledger.ensureOpen() }.value
            let loaded: [OsaurusEvent]? = await withCheckedContinuation { continuation in
                Self.ioQueue.async {
                    if persists { EventMigration.runIfNeeded(ledger: ledger) }
                    continuation.resume(returning: persists ? EventStore.loadAll() : nil)
                }
            }
            guard let self, self.isStarted else { return }
            if let loaded {
                // One created while the files were being read stays.
                let known = Set(loaded.map(\.id))
                let created = self.events.filter { !known.contains($0.id) }
                self.events = (loaded + created).sorted { $0.createdAt > $1.createdAt }
            }
            self.hasLoadedEvents = true
            self.recomputeCounts()
            self.closeInterruptedRuns()
            self.loadHistory()
            for adapter in self.adapters {
                await adapter.reconcile(self.events)
                await adapter.start()
            }
            for adapter in self.adapters {
                await adapter.reconcileInstalled(self.events.filter { $0.sourceKind == adapter.kind })
            }
            NotificationCenter.default.post(name: .eventsChanged, object: nil)
            print("[Osaurus] EventManager started with \(self.events.count) automations")
        }
    }

    /// Waits until `start()` has loaded and armed everything.
    func awaitStarted() async {
        await loadTask?.value
    }

    /// Stops every source and drops queued fires so nothing new runs during
    /// quit. Running turns are left to `BackgroundTaskManager`'s teardown.
    public func stop() {
        for adapter in adapterCache ?? [] { adapter.stop() }
        let runtime = self.runtime
        Task { await runtime.stopAll() }
        for runId in lanes.values.flatMap(\.waiting) {
            settle(runId, status: .cancelled, reason: "app_quit")
        }
        adapterCache = nil
        isStarted = false
        hasLoadedEvents = false
    }

    /// Reloads from disk (after an outside edit).
    public func reload() async {
        reloadNow()
    }

    /// Synchronous reload, for callers that read right after.
    func reloadNow() {
        guard persistsToDisk else { return }
        // Files keep whole seconds: an automation that would be written the
        // same is unchanged, and keeps its in-memory dates.
        let loaded = Self.ioQueue.sync { EventStore.loadAll() }.map { stored in
            guard let current = event(for: stored.id),
                (try? EventStore.encoder.encode(current)) == (try? EventStore.encoder.encode(stored))
            else { return stored }
            return current
        }
        guard loaded != events else { return }
        events = loaded
        didChangeEvents()
    }

    /// Runs a crash or quit left open end as failed.
    private func closeInterruptedRuns() {
        let open = Self.ioQueue.sync { [ledger] in (try? ledger.openRuns()) ?? [] }
        for var run in open where liveRuns[run.id] == nil {
            run.status = .failed
            run.reason = "interrupted"
            run.finishedAt = run.finishedAt ?? Date()
            write(run)
        }
        Self.ioQueue.async { [ledger] in try? ledger.pruneAll() }
    }

    private func loadHistory() {
        for event in events where event.sourceKind == .schedule {
            let stored = Self.ioQueue.sync { [ledger] in
                (try? ledger.runs(eventId: event.id, limit: Self.cachedHistoryLimit)) ?? []
            }
            if !stored.isEmpty { history[event.id] = stored }
        }
        ledgerRevision &+= 1
    }

    // MARK: Queries

    public func event(for id: UUID) -> OsaurusEvent? { events.first { $0.id == id } }
    public func events(targeting agentId: UUID) -> [OsaurusEvent] { events.filter { $0.agentId == agentId } }
    public func events(forPluginId pluginId: String) -> [OsaurusEvent] {
        events.filter { $0.parameters[OsaurusEvent.pluginIdParameterKey] == pluginId }
    }

    public func isRunning(_ eventId: UUID) -> Bool {
        (runningCounts[eventId] ?? 0) > 0 || (sourceStatus[eventId]?.isActive ?? false)
    }

    public func status(of eventId: UUID) -> EventSourceStatus {
        guard let event = event(for: eventId), let adapter = adapter(for: event.sourceKind) else {
            return sourceStatus[eventId] ?? EventSourceStatus()
        }
        return adapter.status(eventId)
    }

    /// What an adapter last published. Adapters read this one: `status(of:)`
    /// asks the adapter, so an adapter asking it back would never return.
    func publishedStatus(of eventId: UUID) -> EventSourceStatus {
        sourceStatus[eventId] ?? EventSourceStatus()
    }

    public func queuedCount(_ eventId: UUID) -> Int {
        lanes.filter { $0.key.hasPrefix(eventId.uuidString) }.reduce(0) { $0 + $1.value.waiting.count }
    }

    public func runs(eventId: UUID, limit: Int = 100) async -> [EventRun] {
        let stored: [EventRun] = await withCheckedContinuation { continuation in
            Self.ioQueue.async { [ledger] in
                continuation.resume(returning: (try? ledger.runs(eventId: eventId, limit: limit)) ?? [])
            }
        }
        return merged(stored, live: liveRuns.values.filter { $0.eventId == eventId }, limit: limit)
    }

    /// Blocking read for synchronous callers (tool envelopes).
    func runsSnapshot(eventId: UUID, limit: Int) -> [EventRun] {
        let stored: [EventRun] = Self.ioQueue.sync { [ledger] in
            (try? ledger.runs(eventId: eventId, limit: limit)) ?? []
        }
        return merged(stored, live: liveRuns.values.filter { $0.eventId == eventId }, limit: limit)
    }

    public func run(id: UUID) async -> EventRun? {
        if let live = liveRuns[id] { return live }
        return await withCheckedContinuation { continuation in
            Self.ioQueue.async { [ledger] in continuation.resume(returning: try? ledger.run(id: id)) }
        }
    }

    /// Newest runs of a schedule, without touching the ledger.
    func cachedRuns(eventId: UUID) -> [EventRun] { history[eventId] ?? [] }

    /// Summary of the newest run in flight.
    func liveSummary(eventId: UUID) -> [String: String]? {
        liveRuns.values.filter { $0.eventId == eventId && $0.status == .running }
            .max { $0.firedAt < $1.firedAt }?.summary
    }

    /// The chat of the run in flight, once known.
    func liveSessionId(eventId: UUID) -> UUID? {
        liveRuns.values.first { $0.eventId == eventId && $0.sessionId != nil }?.sessionId
    }

    private func merged(_ stored: [EventRun], live: [EventRun], limit: Int) -> [EventRun] {
        var byId: [UUID: EventRun] = [:]
        for run in stored { byId[run.id] = run }
        for run in live { byId[run.id] = run }
        return Array(byId.values.sorted { $0.firedAt > $1.firedAt }.prefix(limit))
    }

    // MARK: CRUD

    @discardableResult
    public func create(_ event: OsaurusEvent) -> OsaurusEvent {
        var created = event
        created.updatedAt = Date()
        applyLocal(created)
        persist(created)
        didChangeEvents()
        if created.isEnabled { install(created) }
        adapter(for: created.sourceKind)?.eventDidChange(created, previous: nil)
        return created
    }

    public func update(_ event: OsaurusEvent) {
        var updated = event
        updated.updatedAt = Date()
        let previous = self.event(for: event.id)
        let resourced = previous.map { $0.source != updated.source } ?? false
        // A one-time schedule that already ran must be able to run at its new
        // time, whichever screen or file changed it.
        if resourced, case .once(let date)? = updated.source.schedule?.frequency, date > Date() {
            updated.lastFiredAt = nil
            updated.lastRunAt = nil
        }
        if let previous, resourced, let old = adapter(for: previous.sourceKind) {
            old.forget(event.id)
            sourceStatus.removeValue(forKey: event.id)
            Task { await old.uninstall(previous) }
        }
        recordedProblems[event.id] = nil
        applyLocal(updated)
        persist(updated)
        didChangeEvents()
        if let previous {
            if updated.isEnabled, resourced || !previous.isEnabled {
                install(updated)
            } else if !updated.isEnabled, previous.isEnabled, !resourced,
                let current = adapter(for: updated.sourceKind)
            {
                Task { await current.uninstall(updated) }
            }
        } else if updated.isEnabled {
            install(updated)
        }
        let samePrevious = previous?.sourceKind == updated.sourceKind ? previous : nil
        adapter(for: updated.sourceKind)?.eventDidChange(updated, previous: samePrevious)
    }

    private func install(_ event: OsaurusEvent) {
        guard let adapter = adapter(for: event.sourceKind) else { return }
        Task { [weak self] in
            do {
                try await adapter.install(event)
            } catch {
                self?.setSourceStatus(event.id) {
                    $0.installed = false
                    $0.lastError = error.localizedDescription
                }
            }
        }
    }

    @discardableResult
    public func delete(id: UUID) -> Bool {
        guard let existing = event(for: id) else { return false }
        cancelRuns(eventId: id)
        if let adapter = adapter(for: existing.sourceKind) {
            adapter.forget(id)
            if existing.isEnabled { Task { await adapter.uninstall(existing) } }
        }
        sourceStatus.removeValue(forKey: id)
        history.removeValue(forKey: id)
        recordedProblems.removeValue(forKey: id)
        events.removeAll { $0.id == id }
        let persists = persistsToDisk
        Self.ioQueue.async { [ledger] in
            if persists { _ = EventStore.delete(id: id) }
            try? ledger.deleteRuns(eventId: id)
        }
        didChangeEvents()
        return true
    }

    public func setEnabled(_ id: UUID, enabled: Bool) {
        guard var event = event(for: id), event.isEnabled != enabled else { return }
        event.isEnabled = enabled
        if !enabled { cancelRuns(eventId: id) }
        update(event)
    }

    /// Run bookkeeping that is not an edit (no `updatedAt` bump).
    func updateState(_ id: UUID, _ mutate: (inout OsaurusEvent) -> Void) {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        var event = events[index]
        mutate(&event)
        guard event != events[index] else { return }
        events[index] = event
        persist(event)
    }

    private func applyLocal(_ event: OsaurusEvent) {
        var next = events
        if let index = next.firstIndex(where: { $0.id == event.id }) {
            next[index] = event
        } else {
            next.append(event)
        }
        next.sort { $0.createdAt > $1.createdAt }
        events = next
    }

    private func persist(_ event: OsaurusEvent) {
        guard persistsToDisk else { return }
        Self.ioQueue.async { EventStore.save(event) }
    }

    private func didChangeEvents() {
        recomputeCounts()
        if hasLoadedEvents {
            let snapshot = events
            Task { @MainActor [weak self] in
                guard let self else { return }
                for adapter in self.adapters { await adapter.reconcile(snapshot) }
            }
        }
        NotificationCenter.default.post(name: .eventsChanged, object: nil)
    }

    private func recomputeCounts() {
        var counts: [UUID: Int] = [:]
        for event in events {
            guard let agentId = event.agentId else { continue }
            counts[agentId, default: 0] += 1
        }
        eventCountsByAgent = counts
    }

    // MARK: Source status and state

    func setSourceStatus(_ id: UUID, _ mutate: (inout EventSourceStatus) -> Void) {
        var status = sourceStatus[id] ?? EventSourceStatus()
        mutate(&status)
        guard status != sourceStatus[id] ?? EventSourceStatus() else { return }
        sourceStatus[id] = status.isEmpty ? nil : status
    }

    func setFolderPhase(_ id: UUID, _ phase: WatcherPhase) {
        setSourceStatus(id) { $0.phase = phase == .idle ? .idle : .folder(phase) }
    }

    /// Adapter state (cursors, provider registrations) by scope.
    func sourceState(scope: String) async -> JSONValue? {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async { [ledger] in
                continuation.resume(returning: try? ledger.sourceState(scope: scope))
            }
        }
    }

    /// Writes (or with nil, clears) adapter state.
    func setSourceState(_ state: JSONValue?, scope: String) {
        let now = Date()
        Self.ioQueue.async { [ledger] in
            if let state {
                try? ledger.setSourceState(state, scope: scope, at: now)
            } else {
                try? ledger.deleteSourceState(scope: scope)
            }
        }
    }

    // MARK: Running

    /// Runs the automation once by hand (Run Now).
    @discardableResult
    public func fireNow(_ id: UUID, samplePayload: JSONValue? = nil) async -> EventFireResult {
        guard let event = event(for: id) else {
            return EventFireResult(runId: UUID(), status: .suppressed, reason: "event_not_found")
        }
        guard let adapter = adapter(for: event.sourceKind) else {
            return EventFireResult(runId: UUID(), status: .suppressed, reason: "source_unavailable")
        }
        var sample = samplePayload
        if sample == nil { sample = await adapter.sample(for: event) }
        return await adapter.fireNow(event, sample: sample)
    }

    /// Cancels queued fires and running turns.
    public func cancelRuns(eventId: UUID) {
        let mine = lanes.filter { $0.key.hasPrefix(eventId.uuidString) }.map(\.value)
        // Queued first, so stopping a running one can't start them.
        for runId in mine.flatMap(\.waiting) {
            settle(runId, status: .cancelled, reason: "cancelled")
        }
        if let event = event(for: eventId) { adapter(for: event.sourceKind)?.cancel(eventId) }
        for runId in mine.flatMap(\.running) {
            actionTasks[runId]?.cancel()
            if let turn = startedTurns[runId] { stopTurn(turn) }
            settle(runId, status: .cancelled, reason: "cancelled")
        }
    }

    // MARK: Pipeline

    /// Filters, de-duplicates and queues one occurrence. Returns at once; the
    /// run settles later (see `submitAndWait`).
    @discardableResult
    func submit(_ occurrence: EventOccurrence) -> EventFireResult {
        guard let event = event(for: occurrence.eventId) else {
            return EventFireResult(runId: UUID(), status: .suppressed, reason: "event_not_found")
        }
        var run = EventRun(
            eventId: event.id, eventName: event.name, sourceKind: event.sourceKind, actionKind: event.action.kind,
            firedAt: occurrence.firedAt, dedupeKey: occurrence.dedupeKey,
            conversationKey: occurrence.conversationKey, summary: occurrence.summary)
        if occurrence.trigger == .manual { run.summary["trigger"] = "manual" }

        let rejection = admissionRejection(event: event, occurrence: occurrence)
        if occurrence.trigger == .source, let reason = rejection?.reason, Self.isTargetProblem(reason) {
            // The automation's state, not a run: the first refusal is on
            // record and the list says it needs attention until fixed.
            if recordedProblems[event.id] == reason {
                return EventFireResult(runId: UUID(), status: .suppressed, reason: reason)
            }
            recordedProblems[event.id] = reason
        } else if rejection == nil {
            recordedProblems[event.id] = nil
        }
        if let rejection {
            run.status = rejection.status
            run.reason = rejection.reason
            return settleNew(run)
        }

        let laneKey = Self.laneKey(event: event, occurrence: occurrence)
        var lane = lanes[laneKey] ?? Lane()
        let startsNow = lane.waiting.isEmpty && lane.running.count < Self.capacity(event.delivery)
        if !startsNow, lane.waiting.count >= event.delivery.maxQueued {
            run.status = .suppressed
            run.reason = event.delivery.maxQueued == 0 ? "busy" : "queue_full"
            return settleNew(run)
        }
        rememberDedupe(event: event, occurrence: occurrence, runId: run.id)
        runLanes[run.id] = laneKey
        if startsNow {
            lane.running.insert(run.id)
            lanes[laneKey] = lane
            liveRuns[run.id] = run
            startAction(run.id, occurrence: occurrence)
            return EventFireResult(runId: run.id, status: .running, reason: nil)
        }
        lane.waiting.append(run.id)
        lanes[laneKey] = lane
        waitingOccurrences[run.id] = occurrence
        run.status = .queued
        run.summary["queue_position"] = String(lane.waiting.count)
        write(run)
        return EventFireResult(runId: run.id, status: .queued, reason: nil)
    }

    /// `submit`, then waits for the run to settle (folder convergence).
    func submitAndWait(_ occurrence: EventOccurrence) async -> EventRun {
        let result = submit(occurrence)
        if liveRuns[result.runId] != nil {
            return await withCheckedContinuation { waiters[result.runId, default: []].append($0) }
        }
        return await run(id: result.runId)
            ?? EventRun(
                id: result.runId, eventId: occurrence.eventId, eventName: "", sourceKind: .folder,
                actionKind: .agent, status: result.status, reason: result.reason)
    }

    static func isTargetProblem(_ reason: String) -> Bool {
        EventTargetProblem(rawValue: reason) != nil || reason == "agent_unavailable"
    }

    /// Why an occurrence does not run, checked before it takes a lane. Run
    /// Now skips the on/off switch, the filter and the duplicate check.
    func admissionRejection(event: OsaurusEvent, occurrence: EventOccurrence) -> (
        status: EventRunStatus, reason: String
    )? {
        if occurrence.trigger == .source {
            if !event.isEnabled { return (.suppressed, "disabled") }
            if let filtered = EventMatcher.filterRejection(event.filter, payload: occurrence.payload) {
                return (.filtered, filtered)
            }
            if let original = duplicateOf(event: event, occurrence: occurrence) {
                return (.duplicate, "duplicate_of:\(original.uuidString)")
            }
        }
        if let problem = EventInspection.targetProblem(event, lookup: targetLookup) {
            return (.suppressed, problem.reason)
        }
        if case .agent(let action) = event.action,
            let rejection = AutomationTurnWorker.agentRejection(action.target)
        {
            return (.suppressed, rejection)
        }
        return nil
    }

    private static func laneKey(event: OsaurusEvent, occurrence: EventOccurrence) -> String {
        if event.delivery.mode == .perConversation, let conversation = occurrence.conversationKey {
            return "\(event.id.uuidString)|\(conversation)"
        }
        return event.id.uuidString
    }

    private static func capacity(_ delivery: EventDeliveryPolicy) -> Int {
        delivery.mode == .parallel ? max(1, delivery.maxConcurrent) : 1
    }

    private func dedupeKey(event: OsaurusEvent, occurrence: EventOccurrence) -> String? {
        guard occurrence.trigger == .source, event.delivery.dedupe != .none, let key = occurrence.dedupeKey
        else { return nil }
        return event.id.uuidString + "|" + key
    }

    private func duplicateOf(event: OsaurusEvent, occurrence: EventOccurrence) -> UUID? {
        guard let key = dedupeKey(event: event, occurrence: occurrence), let raw = occurrence.dedupeKey else {
            return nil
        }
        switch event.delivery.dedupe {
        case .none:
            return nil
        case .window(let seconds):
            let since = occurrence.firedAt.addingTimeInterval(-seconds)
            if let recent = recentDedupe[key], recent.at >= since { return recent.runId }
            return Self.ioQueue.sync { [ledger] in
                (try? ledger.firstOccurrence(eventId: event.id, dedupeKey: raw, since: since))?.id
            }
        case .durable:
            if let recent = recentDedupe[key] { return recent.runId }
            return Self.ioQueue.sync { [ledger] in
                (try? ledger.seenKey(eventId: event.id, dedupeKey: raw)) ?? nil
            }
        }
    }

    /// A durable key is written at admission, before the run settles, so a
    /// redelivery during the run or after a relaunch is a duplicate.
    private func rememberDedupe(event: OsaurusEvent, occurrence: EventOccurrence, runId: UUID) {
        guard let key = dedupeKey(event: event, occurrence: occurrence) else { return }
        if event.delivery.dedupe == .durable, let raw = occurrence.dedupeKey {
            let at = occurrence.firedAt
            Self.ioQueue.async { [ledger] in
                try? ledger.insertSeenKey(eventId: event.id, dedupeKey: raw, runId: runId, at: at)
            }
        }
        recentDedupe[key] = (runId, occurrence.firedAt)
        if recentDedupe.count > 2000 {
            let cutoff = Date().addingTimeInterval(-3600)
            recentDedupe = recentDedupe.filter { $0.value.at >= cutoff }
        }
    }

    /// Marks the run as running at once (so it counts as in flight before the
    /// caller returns), then runs its action.
    private func startAction(_ runId: UUID, occurrence: EventOccurrence) {
        guard var run = liveRuns[runId] else { return }
        guard let event = event(for: occurrence.eventId) else {
            settle(runId, status: .cancelled, reason: "event_deleted")
            return
        }
        if occurrence.trigger == .source, !event.isEnabled {
            settle(runId, status: .suppressed, reason: "disabled")
            return
        }
        run.status = .running
        run.startedAt = Date()
        write(run)
        countedRuns.insert(runId)
        runningCounts[event.id, default: 0] += 1
        // Schedules anchor on the slot, which their source stamps (one run by
        // hand anchors on now). A watcher records a fire once it succeeds.
        // Both as they always have here.
        switch event.sourceKind {
        case .schedule where occurrence.trigger != .manual, .folder:
            break
        default:
            updateState(event.id) { $0.lastFiredAt = occurrence.firedAt }
        }
        actionTasks[runId] = Task { @MainActor [weak self] in
            await self?.execute(runId: runId, occurrence: occurrence)
        }
    }

    private func execute(runId: UUID, occurrence: EventOccurrence) async {
        // Stopped before it began.
        guard liveRuns[runId] != nil, let event = event(for: occurrence.eventId) else { return }

        let outcome: AutomationOutcome
        switch event.action {
        case .agent(let action):
            outcome = await AutomationTurnWorker.run(
                event: event, action: action, occurrence: occurrence, dispatch: runAgent,
                onStarted: { [weak self] turn in self?.noteStarted(runId, turn: turn, session: turn) })
        case .prompt(let action):
            outcome = await runPrompt(event, action, occurrence) { [weak self] session in
                Task { @MainActor in self?.noteStarted(runId, turn: nil, session: session) }
            }
        }
        // Stopped runs were already settled.
        guard var finished = liveRuns[runId] else { return }
        finished.sessionId = outcome.sessionId ?? finished.sessionId
        finished.error = outcome.error
        finished.summary.merge(outcome.summary) { _, new in new }
        finished.reason = outcome.reason
        liveRuns[runId] = finished
        settle(runId, status: outcome.status.isTerminal ? outcome.status : .succeeded, reason: outcome.reason)
    }

    private func noteStarted(_ runId: UUID, turn: UUID?, session: UUID) {
        guard var live = liveRuns[runId] else {
            // Cancelled while the turn was being started.
            if let turn { stopTurn(turn) }
            return
        }
        if let turn { startedTurns[runId] = turn }
        live.sessionId = session
        write(live)
    }

    // MARK: Ledger

    /// Records a row; a non-terminal one stays live.
    private func write(_ run: EventRun) {
        if run.status.isTerminal {
            liveRuns.removeValue(forKey: run.id)
        } else {
            liveRuns[run.id] = run
        }
        if run.sourceKind == .schedule {
            var rows = history[run.eventId] ?? []
            if let index = rows.firstIndex(where: { $0.id == run.id }) {
                rows[index] = run
            } else {
                rows.insert(run, at: 0)
            }
            history[run.eventId] = Array(rows.prefix(Self.cachedHistoryLimit))
        }
        ledgerRevision &+= 1
        Self.ioQueue.async { [ledger] in try? ledger.upsert(run) }
    }

    /// A row that never took a lane (filtered, duplicate, rejected).
    @discardableResult
    private func settleNew(_ run: EventRun) -> EventFireResult {
        var settled = run
        settled.finishedAt = Date()
        finalize(settled)
        return EventFireResult(runId: settled.id, status: settled.status, reason: settled.reason)
    }

    /// Ends a live run.
    private func settle(_ runId: UUID, status: EventRunStatus, reason: String?) {
        guard var run = liveRuns[runId] else { return }
        run.status = status
        if let reason { run.reason = reason }
        run.finishedAt = Date()
        finalize(run)
    }

    /// Records an occurrence handled outside the queue (a skipped missed slot).
    func record(_ run: EventRun) {
        if run.status.isTerminal { finalize(run) } else { write(run) }
    }

    private func finalize(_ run: EventRun) {
        let wasCounted = countedRuns.remove(run.id) != nil
        actionTasks.removeValue(forKey: run.id)
        startedTurns.removeValue(forKey: run.id)
        waitingOccurrences.removeValue(forKey: run.id)
        if wasCounted {
            let remaining = (runningCounts[run.eventId] ?? 1) - 1
            runningCounts[run.eventId] = remaining > 0 ? remaining : nil
        }
        let event = event(for: run.eventId)
        // A deleted automation leaves no rows behind.
        if event != nil { write(run) } else { liveRuns.removeValue(forKey: run.id) }
        releaseLane(run.id)
        if run.status.didRun || run.status == .suppressed {
            apply(outcomeOf: run)
        }
        if run.status.didRun {
            Self.ioQueue.async { [ledger] in try? ledger.prune(eventId: run.eventId) }
        }
        if let event = self.event(for: run.eventId), event.sourceKind != .runFailed {
            runDidFinish?(event, run)
        }
        for waiter in waiters.removeValue(forKey: run.id) ?? [] {
            waiter.resume(returning: run)
        }
    }

    private func apply(outcomeOf run: EventRun) {
        updateState(run.eventId) { event in
            event.lastStatus = run.status
            guard run.status.didRun else { return }
            // Schedules and watchers record only a success, as before.
            if event.sourceKind == .schedule || event.sourceKind == .folder, run.status != .succeeded { return }
            let finished = run.finishedAt ?? Date()
            if event.sourceKind == .folder { event.lastFiredAt = finished }
            // Never record a completion earlier than the slot it consumed.
            event.lastRunAt = max(finished, event.lastFiredAt ?? finished)
            if let sessionId = run.sessionId { event.lastSessionId = sessionId }
            // A one-time schedule turns itself off once it has succeeded.
            if run.status == .succeeded, case .once? = event.source.schedule?.frequency {
                event.isEnabled = false
            }
        }
        guard run.status == .succeeded, run.actionKind == .agent, let event = event(for: run.eventId) else { return }
        let session = run.sessionId ?? UUID()
        var userInfo: [String: Any] = ["sessionId": session]
        if let agentId = event.agentId { userInfo["agentId"] = agentId }
        switch event.sourceKind {
        case .schedule:
            userInfo["scheduleId"] = event.id
            NotificationCenter.default.post(name: .scheduleExecutionCompleted, object: nil, userInfo: userInfo)
        case .folder:
            userInfo["watcherId"] = event.id
            NotificationCenter.default.post(name: .watcherExecutionCompleted, object: nil, userInfo: userInfo)
        default:
            break
        }
    }

    private func releaseLane(_ runId: UUID) {
        guard let key = runLanes.removeValue(forKey: runId), var lane = lanes[key] else { return }
        lane.running.remove(runId)
        lane.waiting.removeAll { $0 == runId }
        var starting: [(UUID, EventOccurrence)] = []
        if let next = lane.waiting.first, let occurrence = waitingOccurrences[next],
            let event = event(for: occurrence.eventId), lane.running.count < Self.capacity(event.delivery)
        {
            lane.waiting.removeFirst()
            lane.running.insert(next)
            waitingOccurrences.removeValue(forKey: next)
            starting.append((next, occurrence))
        }
        lanes[key] = lane.running.isEmpty && lane.waiting.isEmpty ? nil : lane
        for (next, occurrence) in starting { startAction(next, occurrence: occurrence) }
    }

    // MARK: Synchronous Run Now

    /// `fireNow` for the Schedules and Watchers facades, which answer at once.
    func runScheduleNow(_ event: OsaurusEvent) -> EventFireResult {
        submit(ScheduleEventSource.manualOccurrence(for: event))
    }

    func runFolderNow(_ event: OsaurusEvent) -> EventFireResult {
        guard let source = adapter(for: .folder) as? FolderEventSource else {
            return EventFireResult(runId: UUID(), status: .suppressed, reason: "source_unavailable")
        }
        return source.runNow(event)
    }
}

// MARK: - The app's engine

extension EventManager {
    /// Gives the engine every source and the model worker. Call before `start()`.
    func connectForApp() {
        makeAdapters = { manager in
            let runFailed = RunFailedEventSource(manager: manager)
            manager.runDidFinish = { [weak runFailed] event, run in runFailed?.runDidFinish(event, run) }
            return [
                ScheduleEventSource(manager: manager), FolderEventSource(manager: manager),
                RSSEventSource(manager: manager), MacAppEventSource(manager: manager),
                AppEventsSource(manager: manager), runFailed,
            ]
        }
        runPrompt = { event, action, occurrence, onStarted in
            await PromptRunWorker.run(event: event, action: action, occurrence: occurrence, onStarted: onStarted)
        }
    }
}
