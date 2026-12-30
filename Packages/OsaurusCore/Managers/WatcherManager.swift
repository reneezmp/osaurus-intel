//
//  WatcherManager.swift
//  osaurus
//
//  The folder-watcher view of Automations. `EventManager` stores every watcher
//  and `FolderEventSource` runs it (FSEvents, fingerprint convergence); this
//  keeps the older API the Watchers screen, settings as text and
//  `osaurus_inspect` use, and the watcher prompt. It runs nothing and never
//  writes `watchers/`.
//

import Combine
import Foundation

/// Notification posted when watchers change
extension Notification.Name {
    public static let watchersChanged = Notification.Name("watchersChanged")
    public static let watcherExecutionCompleted = Notification.Name("watcherExecutionCompleted")
}

@MainActor
public final class WatcherManager: ObservableObject {
    public static let shared = WatcherManager(manager: .shared)

    // MARK: - Observable State

    /// All watchers
    @Published public private(set) var watchers: [Watcher] = []

    /// Per-agent watcher counts, kept in sync with `watchers`.
    /// Mirrors `ScheduleManager.scheduleCountsByAgent` so `AgentCard`
    /// can look up its count in O(1) instead of re-filtering.
    @Published public private(set) var watcherCountsByAgent: [UUID: Int] = [:]

    /// Currently running tasks (watcher ID -> run info)
    @Published public private(set) var runningTasks: [UUID: WatcherRunInfo] = [:]

    /// Current phase per watcher (for UI display)
    @Published public private(set) var phases: [UUID: WatcherPhase] = [:]

    // MARK: - Private State

    private let manager: EventManager
    private var observers: Set<AnyCancellable> = []
    private var definitions: [Definition] = []

    /// What a change to is worth announcing (run bookkeeping is not).
    private struct Definition: Equatable {
        var id: UUID
        var name: String
        var isEnabled: Bool
        var updatedAt: Date
    }

    // MARK: - Initialization

    init(manager: EventManager) {
        self.manager = manager
        manager.reloadNow()
        apply(manager.events, announce: false)
        manager.$events.dropFirst()
            .sink { [weak self] events in self?.apply(events, announce: true) }
            .store(in: &observers)
        manager.$runningCounts.dropFirst()
            .sink { [weak self] counts in self?.applyRunning(counts) }
            .store(in: &observers)
        manager.$sourceStatus.dropFirst()
            .sink { [weak self] status in self?.applyPhases(status) }
            .store(in: &observers)
    }

    // MARK: - Mapping

    private static func isWatcher(_ event: OsaurusEvent) -> Bool {
        event.sourceKind == .folder && event.action.kind == .agent
    }

    private static func watcher(from event: OsaurusEvent) -> Watcher? {
        guard let folder = event.source.folder, let action = event.action.agent else { return nil }
        return Watcher(
            id: event.id,
            name: event.name,
            instructions: action.instructions,
            agentId: action.target?.localId,
            parameters: event.parameters,
            watchPath: folder.path,
            watchBookmark: folder.bookmark,
            isEnabled: event.isEnabled,
            recursive: folder.recursive,
            responsiveness: folder.responsiveness,
            settleSeconds: folder.settleSeconds,
            lastTriggeredAt: event.lastFiredAt,
            lastChatSessionId: event.lastSessionId,
            createdAt: event.createdAt,
            updatedAt: event.updatedAt)
    }

    /// `watcher` written over `event`, keeping what a watcher has no field for
    /// (filter, delivery, chat per run, working folder, last status).
    private static func event(applying watcher: Watcher, to event: OsaurusEvent?) -> OsaurusEvent {
        var action = event?.action.agent ?? AgentEventAction(freshSessionPerFire: false)
        // A target a watcher can't express stays unless an agent is picked.
        if watcher.agentId != action.target?.localId {
            action.target = watcher.agentId.map(AgentDispatchTarget.local)
        }
        action.instructions = watcher.instructions
        let source = EventSource.folder(
            FolderSourceConfig(
                path: watcher.watchPath, bookmark: watcher.watchBookmark, recursive: watcher.recursive,
                responsiveness: watcher.responsiveness, settleSeconds: watcher.settleSeconds))
        var out =
            event
            ?? OsaurusEvent(
                id: watcher.id, name: watcher.name, source: source, action: .agent(action),
                createdAt: watcher.createdAt)
        out.name = watcher.name
        out.isEnabled = watcher.isEnabled
        out.source = source
        out.action = .agent(action)
        out.parameters = watcher.parameters
        out.lastFiredAt = watcher.lastTriggeredAt
        out.lastSessionId = watcher.lastChatSessionId
        return out
    }

    private func apply(_ events: [OsaurusEvent], announce: Bool) {
        let mine = events.filter(Self.isWatcher)
        watchers = mine.compactMap { Self.watcher(from: $0) }
        var counts: [UUID: Int] = [:]
        for watcher in watchers {
            guard let agentId = watcher.agentId else { continue }
            counts[agentId, default: 0] += 1
        }
        if counts != watcherCountsByAgent { watcherCountsByAgent = counts }
        let now = mine.map {
            Definition(id: $0.id, name: $0.name, isEnabled: $0.isEnabled, updatedAt: $0.updatedAt)
        }
        guard now != definitions else { return }
        definitions = now
        if announce { NotificationCenter.default.post(name: .watchersChanged, object: nil) }
    }

    private func applyRunning(_ counts: [UUID: Int]) {
        var next: [UUID: WatcherRunInfo] = [:]
        for watcher in watchers where (counts[watcher.id] ?? 0) > 0 {
            next[watcher.id] =
                runningTasks[watcher.id]
                ?? WatcherRunInfo(
                    watcherId: watcher.id, watcherName: watcher.name, agentId: watcher.agentId,
                    chatSessionId: manager.liveSessionId(eventId: watcher.id) ?? UUID(),
                    changeCount: manager.liveSummary(eventId: watcher.id)?["changed_paths"].flatMap(Int.init) ?? 0)
        }
        runningTasks = next
    }

    private func applyPhases(_ status: [UUID: EventSourceStatus]) {
        let next = status.compactMapValues { status in
            status.folderPhase.flatMap { $0 == .idle ? nil : $0 }
        }
        if next != phases { phases = next }
    }

    // MARK: - Public API

    /// Reload watchers from disk
    public func refresh() {
        manager.reloadNow()
        apply(manager.events, announce: false)
    }

    /// Number of watchers linked to the given agent.
    public func watcherCount(forAgentId agentId: UUID) -> Int {
        watcherCountsByAgent[agentId] ?? 0
    }

    /// Create a new watcher
    @discardableResult
    public func create(
        name: String,
        instructions: String,
        agentId: UUID? = nil,
        parameters: [String: String] = [:],
        watchPath: String? = nil,
        watchBookmark: Data? = nil,
        isEnabled: Bool = true,
        recursive: Bool = false,
        responsiveness: Responsiveness = .balanced
    ) -> Watcher {
        let watcher = Watcher(
            id: UUID(),
            name: name,
            instructions: instructions,
            agentId: agentId,
            parameters: parameters,
            watchPath: watchPath,
            watchBookmark: watchBookmark,
            isEnabled: isEnabled,
            recursive: recursive,
            responsiveness: responsiveness,
            createdAt: Date(),
            updatedAt: Date()
        )
        let created = manager.create(Self.event(applying: watcher, to: nil))
        print("[Osaurus] Created watcher: \(watcher.name)")
        return Self.watcher(from: created) ?? watcher
    }

    /// Update an existing watcher
    public func update(_ watcher: Watcher) {
        let existing = manager.event(for: watcher.id)
        if let existing, !Self.isWatcher(existing) { return }
        let event = Self.event(applying: watcher, to: existing)
        if existing == nil { manager.create(event) } else { manager.update(event) }
        print("[Osaurus] Updated watcher: \(watcher.name)")
    }

    /// Delete a watcher
    @discardableResult
    public func delete(id: UUID) -> Bool {
        guard watcher(for: id) != nil else { return false }
        return manager.delete(id: id)
    }

    /// Toggle a watcher's enabled state
    public func setEnabled(_ id: UUID, enabled: Bool) {
        guard watcher(for: id) != nil else { return }
        manager.setEnabled(id, enabled: enabled)
    }

    /// Get a watcher by ID
    public func watcher(for id: UUID) -> Watcher? {
        watchers.first { $0.id == id }
    }

    /// Check if a watcher is currently running (has an active execution task)
    public func isRunning(_ watcherId: UUID) -> Bool {
        let p = phases[watcherId] ?? .idle
        return p == .processing || p == .settling
    }

    /// Get the current phase for a watcher
    public func phase(for watcherId: UUID) -> WatcherPhase {
        phases[watcherId] ?? .idle
    }

    /// Manually trigger a watcher (full-folder run)
    public func runNow(_ watcherId: UUID) {
        guard let event = manager.event(for: watcherId), Self.isWatcher(event) else { return }
        let result = manager.runFolderNow(event)
        if result.status == .suppressed {
            print("[Osaurus] runNow skipped for \(event.name): \(result.reason ?? "")")
        }
    }

    /// Cancel a running watcher execution
    public func cancelExecution(_ watcherId: UUID) {
        manager.cancelRuns(eventId: watcherId)
    }

    // MARK: - Prompt Builder

    /// How many changed paths the dispatch prompt names before summarizing
    /// the remainder. Enough to make every ordinary event fully explicit;
    /// bounded so a bulk copy of thousands of files cannot flood the prompt.
    nonisolated static let dispatchPromptChangedPathCap = 20

    /// One changed-path line for the dispatch prompt. Filenames are
    /// untrusted external input (watched folders are commonly fed by other
    /// programs and people): APFS names may legally contain newlines and
    /// other control characters, which could otherwise terminate the list
    /// format and read as injected instructions. Control characters are
    /// stripped and the name is backtick-quoted as data.
    nonisolated static func promptLine(forChangedPath path: String) -> String {
        let cleaned = String(
            path.unicodeScalars.map { scalar in
                CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
            })
        return "- `\(cleaned)`\n"
    }

    /// Build the dispatch prompt (upstream #2628). The AI gets the full
    /// directory tree via FolderContext when the folder is set, but the
    /// prompt must still NAME the watched folder and the changed files. Live
    /// failure without the anchor: a watcher agent ran in an execution mode
    /// rooted elsewhere, read its own agent home, and reported "the monitored
    /// folder is empty" while the real watched folder held the files. The
    /// changed-path list also makes the Watchers guide's "receives the
    /// recently changed files" promise true.
    ///
    /// `resolvedWatchPath` is the RESOLVED path from the dispatch site (a
    /// bookmark-only GUI watcher has `watcher.watchPath == nil`; interpolating
    /// the optional shipped `Optional("...")` into the anchor upstream).
    /// Internal (not private) so the prompt-anchoring contract is unit-testable.
    func buildDispatchPrompt(
        for watcher: Watcher,
        iteration: Int = 1,
        resolvedWatchPath: String? = nil,
        changedPaths: [String] = []
    ) -> String {
        Self.buildDispatchPrompt(
            instructions: watcher.instructions, iteration: iteration,
            resolvedWatchPath: resolvedWatchPath ?? watcher.watchPath, changedPaths: changedPaths)
    }

    /// The same prompt for a folder automation (`FolderEventSource`).
    nonisolated static func buildDispatchPrompt(
        instructions: String,
        iteration: Int = 1,
        resolvedWatchPath: String?,
        changedPaths: [String] = []
    ) -> String {
        var prompt = instructions

        if let anchor = resolvedWatchPath, !anchor.isEmpty {
            prompt += "\n\n" + Self.watchedFolderLinePrefix + anchor + "\n"
        } else {
            prompt += "\n"
        }
        if !changedPaths.isEmpty {
            let shown = changedPaths.prefix(Self.dispatchPromptChangedPathCap)
            prompt += Self.changedSinceHeader + "\n"
            for path in shown {
                prompt += Self.promptLine(forChangedPath: path)
            }
            let overflow = changedPaths.count - shown.count
            if overflow > 0 {
                prompt += Self.changedPathOverflowPrefix + "\(overflow)" + Self.changedPathOverflowSuffix + "\n"
            }
        }

        if iteration == 1 {
            prompt += "\n" + Self.firstIterationGuidance + "\n"
        } else {
            prompt += "\n" + Self.followUpIterationGuidance + "\n"
        }

        prompt += "\n" + Self.alreadyOrganizedGuidance + "\n"

        return prompt
    }

    // MARK: - Dispatch prompt fragments

    /// Fixed fragments of the watcher dispatch prompt. Shared with
    /// `DispatchEnvelope`, which strips them for display, so the producer and
    /// the parser can never drift apart.
    nonisolated static let watchedFolderLinePrefix = "Watched folder (work HERE, not in any other directory): "
    nonisolated static let changedSinceHeader = "Changed since the last check:"
    nonisolated static let changedPathOverflowPrefix = "…and "
    nonisolated static let changedPathOverflowSuffix = " more changed file(s)."
    nonisolated static let firstIterationGuidance =
        "Changes were detected in the watched folder. Use `file_read` (which lists a directory when given one) and other file tools to inspect the current state of the directory and take action."
    nonisolated static let followUpIterationGuidance =
        "This is a follow-up check after a previous organizing pass. Quickly verify the directory state with a single `file_read` call on the folder. If everything looks organized, return immediately without further inspection. Only take action if you see clearly unorganized files."
    nonisolated static let alreadyOrganizedGuidance =
        "If all files are already properly organized, return without making changes. Do not re-organize files that are already in their correct location."
}
