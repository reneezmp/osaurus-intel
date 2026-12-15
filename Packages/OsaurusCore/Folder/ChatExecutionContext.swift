//
//  ChatExecutionContext.swift
//  osaurus
//
//  TaskLocal context populated by the chat engine before dispatching every
//  tool call so per-session state (the agent todo, file-operation undo
//  log, method telemetry, etc.) can be addressed by the active session.
//

import Foundation

/// TaskLocal storage carrying the active chat session / agent / batch ids
/// down through tool execution. The chat engine seeds these in
/// `ChatSession.send` (and equivalent headless paths) so any tool reading
/// them picks up the right scope without an explicit parameter.
/// Mutable marker shared by every tool execution in one canonical agent-loop
/// run. The visible Todo remains session-scoped, but terminal semantics must
/// not be: an unchecked checklist from a previous user turn cannot turn an
/// unrelated later `complete` call into a blocked completion.
///
/// Intel: `ChatSession` creates one scope per run and binds it around the
/// engine stream, so the tools `CloudChatEngine` executes inherit it. Task-group children inherit the TaskLocal
/// reference, and the lock makes simultaneous sibling calls safe.
final class AgentTodoRunScope: @unchecked Sendable {
    private let lock = NSLock()
    private var wroteTodo = false
    /// Tools other than the loop-control ones that have actually STARTED this
    /// run. The Todo tool reads this to tell real progress apart from a model
    /// simply asserting it: in osaurus#2439 a model went from 2/7 to 7/7
    /// checked with nothing but `todo` calls in between, and the tool echoed
    /// "Todo updated: 7/7 complete" back into context, where the model then
    /// cited it as evidence the writes had happened.
    private var substantiveToolCalls = 0
    /// `substantiveToolCalls` as of the previous accepted `todo` write.
    private var toolCallsAtLastTodo = 0

    /// Loop-control tools. Calling these is bookkeeping, never task progress,
    /// so they must not count as work toward a newly checked item.
    static let loopControlToolNames: Set<String> = [
        "todo", "complete", "clarify", "share_artifact", PromptWorkingFolderTool.toolName,
    ]

    var hasCurrentRunTodo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wroteTodo
    }

    func markTodoWritten() {
        lock.lock()
        wroteTodo = true
        lock.unlock()
    }

    func recordToolExecution(name: String) {
        guard !Self.loopControlToolNames.contains(name) else { return }
        lock.lock()
        substantiveToolCalls += 1
        lock.unlock()
    }

    /// Whether any non-loop-control tool has run since the previous `todo`
    /// write, snapshotting the counter for the next comparison. Called once
    /// per accepted `todo` write.
    func consumeToolWorkSinceLastTodo() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let didWork = substantiveToolCalls > toolCallsAtLastTodo
        toolCallsAtLastTodo = substantiveToolCalls
        return didWork
    }
}

public enum ChatExecutionContext {
    /// The current chat session id whose tool calls are running. Tools that
    /// need per-conversation state (todo store, file-op undo log, method
    /// telemetry) key off this.
    @TaskLocal public static var currentSessionId: String?

    /// Told `true` when this task starts waiting on a person's approval and
    /// `false` once it is answered, denied, or cancelled. A spawned worker
    /// binds it so its time budget stands still while the person decides
    /// (`DeadlineClock`, #3729). Intel: nothing publishes to it yet (the
    /// approval flow has no notify site), so a child's own wait is seen
    /// through its `waitingForInput` status instead.
    struct ApprovalWaitObserver: Sendable {
        let notify: @Sendable (_ waiting: Bool) async -> Void
    }

    /// Boxed rather than function-typed: binding a function-typed task-local
    /// with the synchronous `withValue` passes null type metadata to
    /// `swift_task_localValuePush` in optimized builds (Swift 6.3) and crashes.
    @TaskLocal static var approvalWait: ApprovalWaitObserver?

    static var approvalWaitObserver: (@Sendable (_ waiting: Bool) async -> Void)? {
        approvalWait?.notify
    }

    /// The current batch ID for grouped operations (nil for non-batch operations).
    @TaskLocal public static var currentBatchId: UUID?

    /// The agent ID whose context is active for the current execution.
    @TaskLocal public static var currentAgentId: UUID?

    /// Insights attribution: which surface owns the current unit of work.
    /// Bound by `HTTPHandler` around media / embedding / transcription
    /// handlers so the in-process emitters (`MediaActivityLogger`) skip
    /// their own row and let the inbound HTTP row stand alone.
    @TaskLocal static var currentRequestSource: RequestSource?

    /// The project that owns the active chat, when one is selected. Knowledge
    /// tools union this project's explicitly shared collections with the
    /// running agent's own grants.
    @TaskLocal public static var currentProjectId: UUID?

    /// Trusted host-folder root for the chat executing this turn. Folder
    /// tools resolve this value at call time, which keeps simultaneous chats
    /// with different folders from cross-routing filesystem operations.
    @TaskLocal public static var currentFolderRoot: URL?

    /// Intel: the Read Only switches that travel with a folder a delegated
    /// worker was handed (`ReadOnlyWorkingFolder`). Bound by `ChatSession`.
    @TaskLocal static var inheritedFolderRestriction: InheritedFolderRestriction?

    /// Knowledge authorization follows a spawned agent when a child run
    /// temporarily overrides the normal execution agent. The override is
    /// intentionally separate from `currentAgentId`, which remains the
    /// identity used by the surrounding chat/runtime bookkeeping.
    @TaskLocal static var knowledgeGrantAgentIdOverride: UUID?

    /// The agent identity used by Knowledge tools for grant resolution.
    static var knowledgeAgentId: UUID? {
        knowledgeGrantAgentIdOverride ?? currentAgentId
    }

    /// Assistant turn dispatching the current tool call. Used by `speak`
    /// to bind TTS playback to the right message bubble
    @TaskLocal public static var currentAssistantTurnId: UUID?

    /// Specific tool invocation id. Used by `speak` so the inline card
    /// can swap its check for a spinner while its audio plays
    @TaskLocal public static var currentToolCallId: String?

    /// Whether a `file_read` of an image may hand the picture itself to the
    /// model (upstream: the chat loop binds it for vision models). Intel's
    /// chat binds it around `engine.streamChat` since 2026-10-10.
    @TaskLocal public static var toolResultImagesEnabled: Bool = false

    /// Upstream #3336: an oversized tool result may be saved to disk and
    /// advertised to the model as an `osaurus-tool-result://` reference. True
    /// only while `file_read` is offered to the run (upstream checks its
    /// `toolExecutionScope`, which Intel lacks), so a reference is never
    /// handed to a model that cannot read it.
    @TaskLocal static var retainsOversizedToolResults: Bool = false

    /// Upstream's per-request `toolExecutionScope` (#2018), reduced to what
    /// folder tools read: the names of the tools this request offered. The
    /// cloud engine binds it around each tool call from its active schema, so
    /// `FolderTools` answers "was `file_edit` offered?" without a main-actor
    /// hop to `ToolRegistry`. `nil` means no schema was published (direct
    /// registry use: HTTP bridge, plugins); the tool then falls back to the
    /// registry, as before. Intel has no `ToolExecutionScope` class.
    @TaskLocal static var offeredToolNames: Set<String>?

    /// `file_read` is offered (#3336 retention).
    nonisolated static func offersFileRead(_ tools: [Tool]?) -> Bool {
        tools?.contains(where: { $0.function.name == "file_read" }) == true
    }

    /// Names of the offered tools; `nil` when no schema was published.
    nonisolated static func offeredNames(_ tools: [Tool]?) -> Set<String>? {
        tools.map { Set($0.map(\.function.name)) }
    }

    /// Intel: the run comes from the chat window, which supplies what
    /// upstream wires through chat-only `AgentLoopHooks`. The cloud engine
    /// then runs the grounded-claim checks (the chat splits an ungrounded
    /// answer from its corrected retry) and trims history to the model's
    /// window every round. Other callers (HTTP API, schedules) are unchanged.
    @TaskLocal public static var interactiveChatRun: Bool = false

    /// Intel: a headless agent run (HTTP `/agents/{id}/run`, plugin inference)
    /// gets what upstream's `AgentToolLoop.run` gives those surfaces: the
    /// empty-turn, reasoning-only and announce-only recovery, the bounded
    /// retry of a tool call cut by the output limit, and the per-round history
    /// trim. An exhausted recovery ends the run with
    /// `ChatEngine.AgentRunRecoveryExhausted` for the surface to map to its
    /// error event. Chat-only policies (grounded-claim checks, stopping after a
    /// denied call, status wrap-ups) stay on `interactiveChatRun`: upstream's
    /// HTTP / plugin policy is `stopOnToolRejection: false`.
    @TaskLocal public static var agentRunRecovery: Bool = false

    /// Intel: upstream's mid-run steering (#1433). Chat binds a closure that
    /// hands over a text-only message the user queued during the run;
    /// `CloudChatEngine` calls it at each tool-round boundary
    /// (`IntelMidRunSteer.swift`). Unbound for every other caller.
    @TaskLocal static var midRunSteer: (@Sendable () async -> String?)?

    /// Intel: upstream #3258's compaction between tool batches, opt-in
    /// (`autoCompactLongChats`, off by default). Bound by chat only when the
    /// setting is on and a compaction/chat model is resolvable;
    /// `CloudChatEngine` reads it at each tool-round boundary
    /// (`IntelRunCompaction.swift`). Unbound for every other caller.
    @TaskLocal static var autoCompaction: IntelRunCompaction.Config?

    /// Intel: the chat's execution mode (folder or none), bound by chat
    /// around the cloud engine so engine-run `share_artifact` calls resolve
    /// paths as upstream's chat loop does (`processShareArtifactResult`).
    @TaskLocal public static var currentExecutionMode: ExecutionMode?

    /// One logical agent run's interactive approval lease (upstream). Intel's
    /// cloud engine creates one per `streamChat` run.
    @TaskLocal static var toolPermissionRunScope: ToolPermissionRunScope?

    /// Upstream: the run came from the user's paired phone, which answers
    /// approval cards remotely. Intel has no paired phone yet
    /// (`W-identity-mobile`), so nothing binds it.
    @TaskLocal static var hasRemoteReviewer: Bool = false

    /// True when the current tool execution was initiated by an EXTERNAL
    /// surface (the `/mcp/call` bridge, later the HTTP agent-run loop)
    /// rather than the in-app chat (upstream; `W-server-api` stage 3). The
    /// registry refuses `ToolRegistry.externallyDeniedToolNames` under this
    /// flag, and `.ask` tools, whose approval card an external caller can't
    /// see. Module-internal so out-of-module callers cannot unbind it.
    @TaskLocal static var isExternalSurface: Bool = false

    /// Set by `/mcp/call` only after a live harness agent token resolved
    /// (upstream #3175): the agent the token speaks for.
    @TaskLocal static var harnessTokenAgentId: UUID?

    /// Headless auto-denial for `.ask`-gated tools (upstream): bound by
    /// callers with no approval UI (external MCP, eval lanes), so a tool
    /// that would ask is refused instead of hanging on a card nobody sees.
    @TaskLocal static var denyUnapprovedToolPrompts: Bool = false

    /// Upstream #1815/#2190: true when the run is an UNATTENDED, app-authored
    /// dispatch (a recurring schedule, a self-scheduled wake-up or a folder
    /// watcher) with no one present to answer an approval card. Bound by
    /// `BackgroundTaskManager.dispatchChat`, and only when the run is not an
    /// external surface. Owner policy (2026-11-26), on top of upstream: where
    /// upstream would show the card to nobody, a `.ask` call in an unattended
    /// run is REFUSED, never shown. The user's global auto-allow setting is
    /// still honoured, exactly as upstream (it is their explicit choice).
    @TaskLocal static var isUnattendedDispatch: Bool = false

    /// True when the current run has no approval UI at all: an external caller
    /// without the owner's phone, or a headless lane. `.ask` tools are refused.
    static var approvalCardUnanswerable: Bool {
        (isExternalSurface && !hasRemoteReviewer) || denyUnapprovedToolPrompts
    }

    /// Default idle-timeout (seconds) for `shell_run`, applied ONLY when the
    /// model passed no `timeout` argument. Bound by headless drivers
    /// (`AgentLoopEvaluator`) where no user [Terminate] button exists, so a
    /// hung command can't wedge a run forever. `nil` on the chat / HTTP /
    /// plugin surfaces, preserving run-to-completion semantics there.
    @TaskLocal public static var defaultShellIdleTimeout: TimeInterval?

    /// Upstream's combined sandbox + host-read mode scope; non-nil turns on
    /// the secret-file refusal in `FolderToolHelpers`. Intel has no sandbox
    /// VM (`INC-containers`), so it stays nil.
    @TaskLocal public static var hostReadOnlyScope: URL?

    /// Upstream: lets a session read secret files in combined mode.
    @TaskLocal public static var allowHostSecretReads: Bool = false

    /// File history change set recording the executing tool call (bound by
    /// the registry's journal capture). Tools report it as `operation_id`
    /// so `file_undo` can target exactly this call.
    @TaskLocal public static var currentChangeSetId: UUID?

    /// The current `agent_runs.id` row (`SchedulerDatabase`) so every
    /// mutation done by `db.*` tools or scheduling tools can stamp its
    /// originating run on the `_changelog` audit trail (spec §1.4,
    /// §8). Bound by `BackgroundTaskManager.dispatchChat` for any
    /// dispatched chat (chat / schedule / watcher / self-scheduled
    /// triggers). `nil` for paths that didn't go through dispatch
    /// (e.g. direct UI edits via `RowEditorSheet`) — the bridge
    /// stamps `_changelog.run_id` as NULL in that case but actor
    /// resolution is independent (see `currentRunActor`).
    @TaskLocal public static var currentRunId: UUID?

    /// String tag identifying who's "driving" the current execution.
    /// One of "agent" (an inference loop), "user" (UI edit), "system"
    /// (background job), or "migration" (migration runner). Used by
    /// `LocalAgentBridge` when stamping `_changelog.actor` on writes
    /// that go through the bridge. When `nil`, `LocalAgentBridge`
    /// falls back to `agent` — UI paths that want `user` stamping
    /// must bind this explicitly.
    @TaskLocal public static var currentRunActor: String?

    /// The current `BackgroundTaskState.id` for the running chat task,
    /// so streaming producers (chat engine, HTTP SSE relay, plugin
    /// host bridge) can forward token-usage deltas into
    /// `BackgroundTaskManager.recordUsage(...)` for mid-stream budget
    /// enforcement (spec §11.3). Bound by
    /// `BackgroundTaskManager.dispatchChat` alongside `currentRunId`.
    @TaskLocal public static var currentBackgroundId: UUID?

    /// The attended chat running this tool call, bound by `ChatSession` only
    /// when it offered `prompt_working_folder` (upstream #2918). Nil for
    /// background dispatches, delegated children and every other surface.
    @TaskLocal static var currentChatSessionBox: WeakChatSessionBox?

    // MARK: - Subagent scope (upstream, docs/SUBAGENTS_INTEL.md)

    /// Exact model selected for the parent turn that dispatched the current
    /// tool (upstream). Subagent kinds read it through `SubagentScope`.
    @TaskLocal public static var currentModelName: String?

    /// Explicit Thinking choice frozen for the logical parent turn (upstream).
    /// `nil` means the user made no explicit choice.
    @TaskLocal public static var currentEnableThinking: Bool?

    /// Explicit effort frozen alongside the toggle; nil keeps defaults.
    @TaskLocal public static var currentReasoningEffort: String?

    /// Exact user text that owns the scope of the current logical turn
    /// (upstream). Desktop subagents use it as their task when available.
    @TaskLocal public static var currentUserRequest: String?

    /// Which surface started this turn (upstream). `nil` means none published
    /// a source; source-gated capabilities treat that as not authorized.
    @TaskLocal static var currentSessionSource: SessionSource?

    /// Per-run todo bookkeeping (upstream): lets `todo` tell real progress
    /// from assertion and scopes `complete`'s unchecked-item check to the run.
    @TaskLocal static var agentTodoRunScope: AgentTodoRunScope?
}

/// User-granted approval lease scoped to one canonical agent-loop run.
/// A choice such as “Allow for this task” avoids repeated shell panels while
/// expiring automatically before the next user message. Upstream.
final class ToolPermissionRunScope: @unchecked Sendable {
    private let lock = NSLock()
    private var allowedToolNames: Set<String> = []

    func allows(_ toolName: String) -> Bool {
        lock.withLock { allowedToolNames.contains(toolName) }
    }

    func allow(_ toolName: String) {
        lock.withLock { _ = allowedToolNames.insert(toolName) }
    }
}

