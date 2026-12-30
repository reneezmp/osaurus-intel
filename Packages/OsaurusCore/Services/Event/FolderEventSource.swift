//
//  FolderEventSource.swift
//  osaurus
//
//  Folder source, moved from Intel's `WatcherManager`. FSEvents are only a
//  "something changed" signal; the work is driven by directory fingerprint
//  diffs. After a run the folder is re-fingerprinted and the automation fires
//  again until two consecutive fingerprints match, so an idempotent agent on a
//  stable folder converges and a run reacting to its own writes cannot loop
//  (capped at 5 passes).
//
//  Intel keeps its own launch rule: the folder as it is when the app starts is
//  the baseline, so changes made while the app was closed run nothing
//  (upstream persists the baseline and fires for them).
//

import CoreServices
import Foundation

@MainActor
final class FolderEventSource: EventSourceAdapter {
    let kind: EventSourceKind = .folder
    private unowned let manager: EventManager

    /// One FSEvent stream for every enabled folder automation.
    private nonisolated(unsafe) var eventStream: FSEventStreamRef?
    private var streamPaths: [String] = []
    private var debouncers: [UUID: Task<Void, Never>] = [:]
    private var executionTasks: [UUID: Task<Void, Never>] = [:]
    /// Convergence anchor per automation.
    private var lastKnownFingerprints: [UUID: DirectoryFingerprint] = [:]
    /// Resolving a security-scoped bookmark is a synchronous IPC round-trip
    /// that can stall for seconds; resolve once per automation per session.
    private var resolvedPaths: [UUID: String] = [:]
    private var canonicalPaths: [UUID: String] = [:]
    private var phases: [UUID: WatcherPhase] = [:]
    private var stopped = false

    static let maxIterations = 5

    init(manager: EventManager) {
        self.manager = manager
    }

    deinit {
        if let stream = eventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    // MARK: - Lifecycle

    /// Freezes the source for app termination so a file change can't start a
    /// new run mid-teardown.
    func stop() {
        stopped = true
        stopEventStream()
        for task in debouncers.values { task.cancel() }
        debouncers.removeAll()
        for task in executionTasks.values { task.cancel() }
        executionTasks.removeAll()
        for id in phases.keys { manager.setFolderPhase(id, .idle) }
        phases.removeAll()
    }

    /// Takes a baseline fingerprint for newly enabled folders and rebuilds the
    /// stream over every enabled one.
    func reconcile(_ events: [OsaurusEvent]) async {
        guard !stopped, manager.isStarted else { return }
        let enabled = events.filter { $0.isEnabled && $0.sourceKind == .folder }
        let enabledIds = Set(enabled.map(\.id))
        // A disabled folder re-baselines when it is turned back on.
        for id in Array(lastKnownFingerprints.keys) where !enabledIds.contains(id) && executionTasks[id] == nil {
            lastKnownFingerprints.removeValue(forKey: id)
        }
        // Fingerprints before the stream, so launch-time state stays the
        // convergence anchor.
        for event in enabled where lastKnownFingerprints[event.id] == nil && executionTasks[event.id] == nil {
            guard let path = resolvePath(for: event),
                let fingerprint = await Self.captureFingerprint(
                    at: URL(fileURLWithPath: path), excluding: excludedSubpaths(for: event)),
                // A pass may have set one while this one was reading.
                lastKnownFingerprints[event.id] == nil, executionTasks[event.id] == nil
            else { continue }
            lastKnownFingerprints[event.id] = fingerprint
        }
        guard !stopped else { return }
        let paths = manager.events.filter { $0.isEnabled && $0.sourceKind == .folder }
            .compactMap { resolvePath(for: $0) }
        if Set(paths) != Set(streamPaths) || (eventStream == nil && !paths.isEmpty) {
            rebuildEventStream(paths: paths)
        }
    }

    /// Drops all runtime state (deleted, or the folder settings changed).
    func forget(_ id: UUID) {
        cancel(id)
        lastKnownFingerprints.removeValue(forKey: id)
        resolvedPaths.removeValue(forKey: id)
        canonicalPaths.removeValue(forKey: id)
    }

    func cancel(_ id: UUID) {
        debouncers[id]?.cancel()
        debouncers.removeValue(forKey: id)
        executionTasks[id]?.cancel()
        executionTasks.removeValue(forKey: id)
        setPhase(id, .idle)
    }

    func status(_ eventId: UUID) -> EventSourceStatus {
        manager.sourceStatus[eventId] ?? EventSourceStatus()
    }

    func phase(_ id: UUID) -> WatcherPhase { phases[id] ?? .idle }

    func fireNow(_ event: OsaurusEvent, sample: JSONValue?) async -> EventFireResult {
        runNow(event)
    }

    /// Runs the automation over the whole folder (no diff), then converges.
    func runNow(_ event: OsaurusEvent) -> EventFireResult {
        guard phase(event.id) == .idle, executionTasks[event.id] == nil else {
            return EventFireResult(runId: UUID(), status: .suppressed, reason: "busy")
        }
        guard resolvePath(for: event) != nil else {
            return EventFireResult(runId: UUID(), status: .suppressed, reason: "folder_unavailable")
        }
        debouncers[event.id]?.cancel()
        debouncers.removeValue(forKey: event.id)
        // Clear the anchor so the agent sees the full folder.
        lastKnownFingerprints.removeValue(forKey: event.id)
        processCurrentState(for: event, trigger: .manual)
        return EventFireResult(runId: UUID(), status: .running, reason: nil)
    }

    // MARK: - FSEvents

    private func rebuildEventStream(paths: [String]) {
        stopEventStream()
        streamPaths = paths
        guard !paths.isEmpty else { return }
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        var context = FSEventStreamContext(
            version: 0, info: pointer, retain: nil, release: nil, copyDescription: nil)
        // Directory-level signals only: the fingerprint finds the changes.
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard
            let stream = FSEventStreamCreate(
                nil, folderEventsCallback, &context, paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags)
        else {
            print("[Osaurus] Failed to create FSEvent stream")
            return
        }
        eventStream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
    }

    private func stopEventStream() {
        guard let stream = eventStream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        eventStream = nil
        streamPaths = []
    }

    /// idle → start debouncing; debouncing → reset the timer;
    /// processing/settling → ignore (self-caused, or caught after settling).
    fileprivate func handleFSEvent(paths: [String]) {
        // A callback queued before `stop()` can land after it.
        guard !stopped else { return }
        for event in manager.events where event.isEnabled && event.sourceKind == .folder {
            let phase = phase(event.id)
            guard phase == .idle || phase == .debouncing else { continue }
            guard let watchPath = canonicalPath(for: event) else { continue }
            guard paths.contains(where: { $0 == watchPath || $0.hasPrefix(watchPath + "/") }) else { continue }
            setPhase(event.id, .debouncing)
            signalDebouncer(for: event)
        }
    }

    private func signalDebouncer(for event: OsaurusEvent) {
        debouncers[event.id]?.cancel()
        let id = event.id
        let window = event.source.folder?.responsiveness.debounceWindow ?? 1.0
        debouncers[id] = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(window * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.debouncers.removeValue(forKey: id)
            guard let current = self.manager.event(for: id), current.isEnabled else {
                self.setPhase(id, .idle)
                return
            }
            self.processCurrentState(for: current, trigger: .source)
        }
    }

    // MARK: - Convergence loop

    func processCurrentState(for event: OsaurusEvent, trigger: EventOccurrence.Trigger) {
        let phase = phase(event.id)
        guard phase == .debouncing || phase == .idle, executionTasks[event.id] == nil else { return }
        let id = event.id
        // No usable agent: refuse before reading the folder, so the changes are
        // still new once an agent is chosen. `submit` records it once.
        if case .agent(let action) = event.action,
            AutomationTurnWorker.agentRejection(action.target) != nil
        {
            setPhase(id, .idle)
            let now = Date()
            manager.submit(
                EventOccurrence(
                    eventId: id, firedAt: now,
                    payload: EventPayload.folder(
                        event: event, firedAt: now, path: event.source.folder?.path, changedPaths: []),
                    trigger: trigger))
            return
        }
        guard let watchPath = resolvePath(for: event) else {
            setPhase(id, .idle)
            return
        }
        let watchURL = URL(fileURLWithPath: watchPath)
        let excluded = excludedSubpaths(for: event)

        // Fingerprinting stats every file, so it happens inside the task and
        // off the main actor; phantom events are caught by the first check.
        executionTasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // A cancelled pass may have been replaced already.
                if !Task.isCancelled {
                    self.executionTasks.removeValue(forKey: id)
                    self.setPhase(id, .idle)
                }
            }
            var iteration = 0
            while !Task.isCancelled {
                iteration += 1
                if iteration > Self.maxIterations {
                    print("[Osaurus] [\(event.name)] hit max iterations (\(Self.maxIterations)), forcing idle")
                    if let current = await Self.captureFingerprint(at: watchURL, excluding: excluded) {
                        self.lastKnownFingerprints[id] = current
                    }
                    break
                }
                guard let fingerprint = await Self.captureFingerprint(at: watchURL, excluding: excluded),
                    !Task.isCancelled
                else { break }
                // Converged, or a phantom event.
                let known = self.lastKnownFingerprints[id]
                if let known, !fingerprint.changed(from: known) { break }

                // The changed paths anchor the prompt and the payload (#2628):
                // a run told only "changes were detected" inspected the wrong
                // folder. Removed paths are marked so nothing tries to read a
                // file that no longer exists.
                let changedPaths: [String]
                let changeCount: Int
                if let known {
                    let diff = await Task.detached(priority: .userInitiated) { fingerprint.diff(from: known) }.value
                    changeCount = diff.totalCount
                    changedPaths =
                        (Array(diff.added.union(diff.modified)) + diff.removed.map { "\($0) (removed)" }).sorted()
                } else {
                    changeCount = fingerprint.entries.count
                    changedPaths = []
                }
                guard !Task.isCancelled, let current = self.manager.event(for: id) else { break }
                // The pre-run fingerprint is the anchor: changes made during or
                // after the run diff against it on the next pass.
                self.lastKnownFingerprints[id] = fingerprint
                self.setPhase(id, .processing)

                let now = Date()
                let payload = EventPayload.folder(
                    event: current, firedAt: now, path: watchPath, changedPaths: changedPaths)
                let prompt = current.action.agent.map {
                    WatcherManager.buildDispatchPrompt(
                        instructions: EventTemplate.render($0.instructions, payload: payload),
                        iteration: iteration, resolvedWatchPath: watchPath, changedPaths: changedPaths)
                }
                let run = await self.manager.submitAndWait(
                    EventOccurrence(
                        eventId: id, firedAt: now, payload: payload,
                        // Turning a watcher off stops its loop, so a paused one
                        // only gets here through Run Now.
                        trigger: trigger == .manual && (iteration == 1 || !current.isEnabled) ? .manual : .source,
                        agentPrompt: prompt,
                        // The watched folder and the chat must share one folder
                        // root, so the resolved path goes with the bookmark.
                        folderPath: watchPath,
                        folderBookmark: current.source.folder?.bookmark,
                        summary: ["iteration": String(iteration), "changed_paths": String(changeCount)]))
                // Nothing ran (skipped, or the turn was refused): the changes
                // stay new. A refused dispatch is not retried in this pass.
                if !run.status.didRun {
                    self.lastKnownFingerprints[id] = known
                    break
                }
                guard run.reason != "dispatch_unavailable", !Task.isCancelled else { break }

                // Let self-caused FSEvents flush before fingerprinting again.
                self.setPhase(id, .settling)
                let settle = current.source.folder?.settleSeconds ?? 2.0
                try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            }
        }
    }

    private func setPhase(_ id: UUID, _ phase: WatcherPhase) {
        if phase == .idle {
            phases.removeValue(forKey: id)
        } else {
            phases[id] = phase
        }
        // `stop()` already reset the manager; a cancelled pass can outlive it.
        guard !stopped else { return }
        manager.setFolderPhase(id, phase)
    }

    private static func captureFingerprint(at url: URL, excluding excluded: Set<URL>) async -> DirectoryFingerprint? {
        await Task.detached(priority: .userInitiated) {
            try? DirectoryFingerprint.capture(url, excludedSubpaths: excluded)
        }.value
    }

    // MARK: - Paths

    func resolvePath(for event: OsaurusEvent) -> String? {
        if let cached = resolvedPaths[event.id] { return cached }
        guard let folder = event.source.folder else { return nil }
        let resolved = Self.resolve(folder, name: event.name)
        if let resolved { resolvedPaths[event.id] = resolved }
        return resolved
    }

    /// The watch path with symlinks resolved: FSEvents reports canonical
    /// paths (`/tmp/x` arrives as `/private/tmp/x`).
    private func canonicalPath(for event: OsaurusEvent) -> String? {
        if let cached = canonicalPaths[event.id] { return cached }
        guard let path = resolvePath(for: event) else { return nil }
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        let canonical = String(cString: resolved)
        canonicalPaths[event.id] = canonical
        return canonical
    }

    private static func resolve(_ folder: FolderSourceConfig, name: String) -> String? {
        guard let bookmark = folder.bookmark else { return folder.path }
        do {
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil,
                bookmarkDataIsStale: &isStale)
            guard !isStale else {
                print("[Osaurus] Watch bookmark is stale for: \(name)")
                return folder.path
            }
            _ = url.startAccessingSecurityScopedResource()
            return url.path
        } catch {
            print("[Osaurus] Failed to resolve watch bookmark for \(name): \(error)")
            return folder.path
        }
    }

    /// Other watched folders nested inside this one are left to their own automations.
    private func excludedSubpaths(for event: OsaurusEvent) -> Set<URL> {
        guard let watchPath = resolvePath(for: event) else { return [] }
        return Set(
            manager.events
                .filter { $0.id != event.id && $0.isEnabled && $0.sourceKind == .folder }
                .compactMap { resolvePath(for: $0) }
                .filter { $0.hasPrefix(watchPath + "/") }
                .map { URL(fileURLWithPath: $0) })
    }
}

/// Global FSEvents callback (C-compatible, cannot be a method).
private func folderEventsCallback(
    streamRef: ConstFSEventStreamRef,
    clientCallBackInfo: UnsafeMutableRawPointer?,
    numEvents: Int,
    eventPaths: UnsafeMutableRawPointer,
    eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    eventIds: UnsafePointer<FSEventStreamEventId>
) {
    guard let info = clientCallBackInfo else { return }
    let source = Unmanaged<FolderEventSource>.fromOpaque(info).takeUnretainedValue()
    let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
    var paths: [String] = []
    for i in 0 ..< min(CFArrayGetCount(cfArray), numEvents) {
        if let raw = CFArrayGetValueAtIndex(cfArray, i) {
            paths.append(Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String)
        }
    }
    Task { @MainActor in source.handleFSEvent(paths: paths) }
}
