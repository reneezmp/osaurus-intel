//
//  ExecutionContext.swift
//  osaurus
//
//  Window-free execution primitive that owns a ChatSession and runs it
//  headlessly. Windows are created lazily only when needed for UI.
//
//  Used by:
//  - TaskDispatcher (scheduler / HTTP / plugin / watcher dispatch)
//  - BackgroundTaskManager.dispatchChat
//  - Future webhook handlers (headless, no UI)
//

import Foundation

/// Lightweight execution context that runs a chat task without requiring a window.
@MainActor
public final class ExecutionContext: ObservableObject {

    /// Unique identifier for this execution
    public let id: UUID

    /// Agent used for this execution
    public let agentId: UUID

    /// Display title for the execution
    public let title: String?

    let chatSession: ChatSession
    let folderBookmark: Data?
    /// Raw folder path. On the non-sandboxed Intel build there's no
    /// security-scoped bookmark (see the schedule editor's gated
    /// `selectFolder`), so the working directory is carried as a plain path
    /// and attached directly in `activateFolderContextIfNeeded`.
    let folderPath: String?

    /// Whether execution is currently in progress
    public var isExecuting: Bool { chatSession.isStreaming }

    // MARK: - Initialization

    public init(
        id: UUID = UUID(),
        agentId: UUID,
        title: String? = nil,
        folderBookmark: Data? = nil,
        folderPath: String? = nil,
        source: SessionSource = .chat,
        sourcePluginId: String? = nil,
        externalSessionKey: String? = nil,
        delegationBudget: DelegatedRunContract? = nil,
        delegationModel: String? = nil,
        inheritedFolderRestriction: InheritedFolderRestriction? = nil
    ) {
        self.id = id
        self.agentId = agentId
        self.title = title
        self.folderBookmark = folderBookmark
        self.folderPath = folderPath

        let session = ChatSession()
        session.agentId = agentId
        // Align persisted session id with the dispatch task id so plugins
        // and HTTP pollers can deep-link to the same row, and so
        // `serializeCompletedEvent`'s `session_id` field references the
        // actual saved session.
        session.sessionId = id
        session.source = source
        session.sourcePluginId = sourcePluginId
        session.externalSessionKey = externalSessionKey
        session.dispatchTaskId = id
        // Delegated runs (upstream `spawn_agent`): the enforced budget and the
        // admitted model ride the session; both are nil for every other source.
        session.delegationBudget = delegationBudget
        session.delegationModel = source == .delegation ? delegationModel : nil
        session.inheritedFolderRestriction = inheritedFolderRestriction
        session.applyInitialModelSelection()
        if let title { session.title = title }
        self.chatSession = session
    }

    /// Reattach to a previously-persisted session so a new dispatch appends
    /// turns to the same conversation row instead of starting fresh. Used by
    /// `BackgroundTaskManager.dispatchChat` when the request carries an
    /// `external_session_key` that maps to an existing session.
    ///
    /// `existing.id` is reused as the dispatch task id, so callers polling
    /// the original `task_id` continue to find a live entry. The persisted
    /// model is re-applied in `prepare()` once picker items load.
    public init(
        reattaching existing: ChatSessionData,
        folderBookmark: Data? = nil,
        folderPath: String? = nil,
        delegationBudget: DelegatedRunContract? = nil,
        delegationModel: String? = nil,
        inheritedFolderRestriction: InheritedFolderRestriction? = nil
    ) {
        self.id = existing.id
        self.agentId = existing.agentId ?? Agent.defaultId
        self.title = existing.title
        self.folderBookmark = folderBookmark
        self.folderPath = folderPath

        let session = ChatSession()
        session.agentId = existing.agentId
        // A resumed delegation (`spawn_agent` `continue`) re-applies the
        // launcher's enforced contract so the follow-up turn is clamped and
        // priced exactly like the first one (upstream).
        session.delegationBudget = delegationBudget
        session.delegationModel = existing.source == .delegation ? delegationModel : nil
        // Apply identity + history immediately so observers (e.g. the
        // BackgroundTaskState activity feed) see the existing turns from
        // the very first publish.
        session.load(from: existing)
        // A delegated follow-up states afresh whose folder it runs in; other
        // reattaches keep what the chat was saved with.
        if existing.source == .delegation {
            session.inheritedFolderRestriction = inheritedFolderRestriction
        }
        // `load(from:)` may have failed to restore the model if picker
        // items aren't loaded yet; `prepare()` re-applies after refresh.
        self.chatSession = session
        self.pendingReattachSession = existing
    }

    /// Set when this context was built via `init(reattaching:)`. Lets
    /// `prepare()` re-apply the persisted model once picker items load.
    private var pendingReattachSession: ChatSessionData?

    /// Wrap a live `ChatSession` that's already streaming in a UI window so
    /// `BackgroundTaskManager.detachChatWindow` can keep the in-flight
    /// stream alive after the user closes the window. Reuses the existing
    /// instance verbatim — no new session, no disk hydration — so all
    /// existing publishers (`isStreaming`, `turns`, `awaitingClarify`, …)
    /// keep firing uninterrupted.
    init(adopting session: ChatSession, folderBookmark: Data? = nil) {
        self.id = session.sessionId ?? UUID()
        self.agentId = session.agentId ?? Agent.defaultId
        self.title = session.title
        self.folderBookmark = folderBookmark
        self.folderPath = nil
        self.chatSession = session
    }

    // MARK: - Execution

    /// Load picker items. Call before `start(prompt:)`.
    public func prepare() async {
        await chatSession.refreshPickerItems()
        // For reattached sessions, re-apply the persisted model now that
        // picker items are populated — the load() call in init may have
        // fallen back to the agent default because the picker was empty.
        if let pending = pendingReattachSession {
            let restriction = chatSession.inheritedFolderRestriction
            chatSession.load(from: pending)
            chatSession.inheritedFolderRestriction = restriction
            pendingReattachSession = nil
        }
        // Headless dispatches follow the agent's current default model on
        // every turn; the persisted session model is only a fallback. No-op
        // for window chats (upstream #2232).
        chatSession.applyAgentDefaultModelForDispatch()
    }

    /// Begin execution with the given prompt.
    public func start(prompt: String) async {
        let folderFailure = await activateFolderContextIfNeeded()
        // The dispatch NAMED a folder and that folder cannot be read (#2628).
        // Proceeding silently produced the live Watcher failure: the run fell
        // back to another directory and reported "the monitored folder is
        // empty" over a folder full of files. The run still executes (the
        // result must reach the watcher log/UI), but the model is told the
        // truth up front so it reports the real problem.
        chatSession.send(folderFailure.map { $0 + "\n\n" + prompt } ?? prompt)
        // M13 Schedules follow-up (Renée 2026-06-04): persist the row now so it
        // appears in the chat sidebar the moment the run starts (the sidebar
        // observes `ChatSessionsManager.$sessions`). `send` only auto-saves
        // when it had to mint a sessionId, but dispatched sessions pre-assign
        // one in `init`, so that early save is skipped — we do it here. The
        // user turn is already appended synchronously by `send`, so `save`
        // (which guards on a non-empty turn list) persists it. Completion
        // re-saves with the full transcript.
        chatSession.save()
    }

    /// Resolve the stored bookmark and set the work folder context before execution.
    /// Returns nil on success (or when no folder was requested); on failure a
    /// prompt preamble stating which folder could not be read.
    private func activateFolderContextIfNeeded() async -> String? {
        #if OSAURUS_INTEL
        // Intel app is not sandboxed, so its durable authority is a raw path.
        // Mount it on THIS chat session rather than only in the process-global
        // FolderContextService: prompt composition and tool execution read the
        // session's `folderState`/TaskLocal root. A global-only mount made
        // schedule and watcher chats look folderless, and reattached sessions
        // dropped the path altogether.
        if let folderPath, !folderPath.isEmpty {
            let mounted = await chatSession.folderState.restoreAndWait(
                bookmark: nil,
                path: folderPath
            )
            if mounted == nil {
                print("[ExecutionContext] Dispatch folder is unavailable: \(folderPath)")
                return Self.folderUnreadablePreamble(path: folderPath)
            }
        }
        return nil
        #else
        guard let bookmark = folderBookmark else { return nil }
        do {
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            guard !isStale else {
                print("[ExecutionContext] Folder bookmark is stale, skipping")
                return nil
            }
            await FolderContextService.shared.setFolder(url)
        } catch {
            print("[ExecutionContext] Failed to resolve folder bookmark: \(error)")
        }
        return nil
        #endif
    }

    /// Fixed fragments of the folder-unreadable preamble (upstream #2628).
    nonisolated static let folderUnreadablePreamblePrefix = "IMPORTANT — the configured folder for this task, '"
    nonisolated static let folderUnreadablePreambleSuffix =
        "', could not "
        + "be read (it is missing, not a directory, or macOS denied access). "
        + "Do NOT inspect other directories in its place and do NOT report the "
        + "folder as empty. Report this access problem as the outcome and stop; "
        + "the user can restore access by re-picking the folder where it was "
        + "set (the Watcher or Schedule that owns it)."

    /// The preamble prepended to a dispatched prompt when its named folder
    /// could not be restored (see `activateFolderContextIfNeeded`).
    nonisolated static func folderUnreadablePreamble(path: String) -> String {
        folderUnreadablePreamblePrefix + path + folderUnreadablePreambleSuffix
    }

    /// Poll until execution completes or the task is cancelled.
    public func awaitCompletion() async -> DispatchResult {
        try? await Task.sleep(nanoseconds: 100_000_000)  // 100ms startup grace

        while isExecuting && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)  // 250ms poll
        }

        if Task.isCancelled { return .cancelled }

        // Persist so the "View" toast action can reload from disk
        chatSession.save()

        return .completed(sessionId: chatSession.sessionId)
    }

    /// Stop the running execution.
    public func cancel() { chatSession.stop() }
}
