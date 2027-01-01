//
//  ChatView.swift
//  osaurus
//
//  Created by Terence on 10/26/25.
//

import AppKit
import Combine
import LocalAuthentication
@preconcurrency import MLXLMCommon
import SwiftUI

/// Holds the derived, streaming-mutated `[ContentBlock]` list for the chat
/// thread. Kept as a separate `ObservableObject` so that per-token visibleBlocks
/// updates don't fire `ChatSession.objectWillChange` — that would force
/// `ChatView`'s entire body (and every sibling, notably `FloatingInputCard`
/// with its expensive glass/gradient chrome) to re-evaluate several times per
/// second during streaming. Only the message-thread subtree observes this
/// store, so streaming re-renders stay localized to the table.
@MainActor
final class VisibleBlocksStore: ObservableObject {
    @Published var blocks: [ContentBlock] = []
    @Published var groupHeaderMap: [UUID: UUID] = [:]
}

/// Snapshot of a pending user message that was authored while the agent
/// was still streaming. Captured at enqueue time so attachments and the
/// active one-off skill travel with the right turn. The view shows a chip
/// for this; `ChatSession` consumes it either via auto-flush on natural
/// completion or via `sendNowInterrupting()` when the user explicitly
/// interrupts.
struct QueuedSend: Equatable {
    var text: String
    var attachments: [Attachment]
    var oneOffSkillId: UUID?
}

@MainActor
final class ChatSession: ObservableObject {
    /// How long a send waits for an in-flight folder restore before it
    /// composes without the folder (upstream #3590). A large local tree takes
    /// about 10 s to scan, so the bound only catches stuck volumes.
    static let folderRestoreSendTimeout: Duration = .seconds(30)

    @Published var turns: [ChatTurn] = [] {
        didSet {
            invalidateTranscriptTokenTotals()
            // Upstream: this session's Router spend and prompt-cache totals,
            // summed from each turn's persisted `routerBilling`, for the
            // composer credits chip.
            _cachedRouterSpendMicro = turns.reduce(0) { sum, turn in
                guard let raw = turn.routerBilling?.costMicro else { return sum }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return sum + (Int(trimmed) ?? 0)
            }
            _cachedRouterCacheStats = turns.reduce((cachedInputTokens: 0, inputTokens: 0)) { acc, turn in
                guard let billing = turn.routerBilling else { return acc }
                return (
                    acc.cachedInputTokens + max(0, billing.cachedInputTokens),
                    acc.inputTokens + max(0, billing.inputTokens)
                )
            }
        }
    }

    private var _cachedRouterSpendMicro: Int = 0
    private var _cachedRouterCacheStats: (cachedInputTokens: Int, inputTokens: Int) = (0, 0)

    /// Upstream: micro-USD this session spent through the Osaurus Router.
    var sessionRouterSpendMicro: Int { _cachedRouterSpendMicro }

    /// Upstream: Router prompt-cache telemetry for this session.
    var sessionRouterCacheStats: (cachedInputTokens: Int, inputTokens: Int) { _cachedRouterCacheStats }

    // MARK: - Insufficient funds + post-top-up retry (upstream Classic, row 14)

    /// Set when an Osaurus Router send fails because the account is out of
    /// credits (HTTP 402 INSUFFICIENT_FUNDS). Drives the "out of credits"
    /// notice in `ChatContentView`. Cleared when the user dismisses it.
    @Published var insufficientFundsAlert = false

    /// The assistant turn blocked by an insufficient-funds failure, so a
    /// post-top-up retry regenerates exactly that turn. Nil: nothing to retry.
    var insufficientFundsTurnId: UUID?

    /// Balance (micro-USD) captured at the moment of the failure. A retry is
    /// offered only once the balance rises above it, so a stale refresh does
    /// not prompt.
    var balanceMicroAtInsufficientFunds: Int64?

    /// Set when the balance is restored while the blocked turn is still last.
    /// Drives the "Credits added" retry notice in `ChatContentView`.
    @Published var topUpRetryAlert = false

    /// Intel: injectable so tests never reach the Router (the live one
    /// refreshes through the account service). Returns the balance in micro-USD.
    var routerBalanceRefresh: @MainActor () async -> Int64 = {
        await OsaurusRouterAccountService.shared.refreshBalance()
        return OsaurusRouterAccountService.shared.balanceMicroValue
    }
    var routerBalanceMicro: @MainActor () -> Int64 = { OsaurusRouterAccountService.shared.balanceMicroValue }
    /// Intel: tests stand in for "the selected model is the Router".
    var isRouterBilledForInsufficientFunds: () -> Bool = { false }

    /// Upstream: the selected model is served by the Osaurus Router.
    var isOsaurusRouterSession: Bool {
        if case .remote(_, let providerId)? = selectedPickerItem?.source {
            return providerId == RemoteProviderManager.osaurusRouterProviderId
        }
        return false
    }
    /// Compaction summary for this chat (upstream #136) and its run state.
    @Published var conversationSummary: ConversationSummary? {
        didSet { invalidateTranscriptTokenTotals() }
    }

    /// Memoized conversation/output token totals for the transcript, read by
    /// `estimatedContextBreakdown` from the chat view body. Walking every turn
    /// on each SwiftUI render stalled the main thread on long conversations
    /// (upstream #3112, APPLE-MACOS-2NW). Keyed on the session's transcript
    /// revision (bumped when `turns` or `conversationSummary` change) plus
    /// `ChatTurn.tokenEstimateRevision` (bumped on in-place turn edits), so it
    /// never serves stale numbers.
    private struct TranscriptTokenTotals {
        let sessionRevision: UInt64
        let turnRevision: UInt64
        let outputTokens: Int
        let conversationTokens: Int
    }
    private var transcriptRevision: UInt64 = 0
    private var cachedTranscriptTokenTotals: TranscriptTokenTotals?

    private func invalidateTranscriptTokenTotals() {
        transcriptRevision &+= 1
        cachedTranscriptTokenTotals = nil
    }

    /// Output and conversation (non-output) token estimates. O(1) on a hit.
    func transcriptTokenTotals() -> (outputTokens: Int, conversationTokens: Int) {
        let turnRevision = ChatTurn.tokenEstimateRevision
        if let cached = cachedTranscriptTokenTotals,
            cached.sessionRevision == transcriptRevision,
            cached.turnRevision == turnRevision
        {
            return (cached.outputTokens, cached.conversationTokens)
        }
        let outputTokens = ContextBudgetManager.estimateOutputTokens(for: turns)
        let conversationTokens =
            IntelContextCompaction.conversationTokens(turns: turns, summary: conversationSummary) - outputTokens
        cachedTranscriptTokenTotals = TranscriptTokenTotals(
            sessionRevision: transcriptRevision,
            turnRevision: turnRevision,
            outputTokens: outputTokens,
            conversationTokens: conversationTokens
        )
        return (outputTokens, conversationTokens)
    }
    /// Live compaction progress (upstream), shown by the context popover,
    /// the composer notice and `CompactionDialogView`.
    @Published var compactionState: ContextCompactionUIState = .idle
    /// Presents `CompactionDialogView` (upstream). On Intel only when no
    /// model is known, to pick one: compaction is never automatic here.
    @Published var showCompactionDialog = false
    var isCompacting: Bool { compactionState.isRunning }
    /// In-flight run, cancelled by `reset()` / `load(from:)` (upstream).
    private var compactionTask: Task<Void, Never>?
    @Published var isStreaming: Bool = false {
        didSet {
            guard isStreaming != oldValue else { return }
            if isStreaming {
                ChatPerfTrace.shared.begin("stream-\(Int(Date().timeIntervalSince1970))")
                beginRunProgressMonitor()
            } else {
                ChatPerfTrace.shared.end()
                endRunProgressMonitor()
                // #3814: a sandbox switched on mid-run takes the folder now.
                folderState.applyPendingSandboxClear(
                    sandboxEnabled: AgentManager.shared.effectiveAutonomousExec(
                        for: agentId ?? Agent.defaultId)?.enabled == true)
            }
        }
    }
    @Published var lastStreamError: String?
    /// The last run ended on a provider failure that can pass, before the
    /// model wrote anything or called a tool, so running it again can't
    /// repeat a side effect. Read by schedules, watchers and delegation for
    /// their one retry (upstream `ProviderRetryPolicy`; Intel also requires
    /// that nothing was written).
    private(set) var providerFailedBeforeOutput = false
    /// Engine hints at the end of a run (`StreamingRunEndHint`), read by `send`
    /// once the stream is done: a refused tool call ended the run, or the run
    /// ended on incomplete work and wants one tool-free status step.
    private var runEndToolRejected = false
    private var runEndWrapUpNotice: String?

    // MARK: - Run progress (slow / stalled surfacing, upstream)

    let runProgress = RunProgressMonitor()
    nonisolated(unsafe) private var runProgressCancellable: AnyCancellable?

    func noteRunProgress(_ kind: RunProgressKind = .stream) {
        runProgress.note(kind)
    }

    private func beginRunProgressMonitor() {
        runProgress.start(
            toolCallIds: { [weak self] in self?.sessionToolCallIds ?? [] },
            sessionId: { [weak self] in self?.sessionId?.uuidString },
            agentId: { [weak self] in self?.agentId }
        )
    }

    private func endRunProgressMonitor() {
        runProgress.stop()
    }

    /// Tool call ids in this chat, so the monitor follows only its own
    /// live `shell_run` output.
    private var sessionToolCallIds: Set<String> {
        var ids = Set<String>()
        for turn in turns {
            for call in turn.toolCalls ?? [] { ids.insert(call.id) }
        }
        return ids
    }

    /// Single-slot FIFO queue for in-chat prompt overlays (secrets,
    /// clarify, …). Both prompt types share the same on-screen real
    /// estate (bottom-pinned card above the input bar), so they MUST be
    /// mutually exclusive — the queue ensures arrival order is honored
    /// without two cards stacking. See `PromptQueue.swift`.
    @Published var promptQueue: PromptQueue = PromptQueue()

    /// Set by the agent-loop `clarify` intercept when the chat is paused
    /// for a clarify question. Cleared by `send(...)` before the next
    /// user turn so the loop can resume cleanly. Observed by
    /// `BackgroundTaskManager.observeChatTask` to flip the task status to
    /// `.awaitingClarification`, emit the type-3 CLARIFICATION event with
    /// the parsed payload to the source plugin, and suppress the spurious
    /// COMPLETED that would otherwise fire when `isStreaming` goes false
    /// on the intercept.
    @Published var awaitingClarify: ClarifyPayload?

    /// Tracks expand/collapse state for tool calls, thinking blocks, etc.
    /// Lives on the session so state survives NSTableView cell reuse.
    let expandedBlocksStore = ExpandedBlocksStore()

    /// Where the reader was in this session's thread when its table last
    /// unmounted (tab switch), so the next mount restores it. `var` so a
    /// hibernated tab's stand-in can share the live session's store
    /// (upstream #2911).
    var scrollPositionStore = ThreadScrollPositionStore()
    @Published var input: String = ""
    /// Mirror of what the composer currently shows. The card keeps
    /// keystrokes local and only writes `input` on send, so this is the
    /// only place the unsent draft is visible to the session. Deliberately
    /// not `@Published`: a keystroke must not re-render the chat.
    /// Upstream `65cbb73e0` (#2708).
    private(set) var composerDraft: String = ""
    /// True once the composer has reported a keystroke since `input` was
    /// last assigned by the draft machinery.
    private var composerDraftIsAuthoritative = false
    @Published var pendingAttachments: [Attachment] = []
    @Published var selectedModel: String? = nil
    /// Options for a selected image/video model (aspect, resolution,
    /// duration, …), reset to the model's defaults on selection
    /// (upstream, `W-media-generation`).
    @Published var imageComposerSettings = ImageComposerSettings()
    /// The billing card and coordinator for chat-path media turns; tests
    /// replace it so nothing is billed or sent.
    var mediaServices: ChatMediaServices = .live
    /// The model the user picked in this chat. A manual pick outranks the
    /// agent default for as long as it remains a valid option, so model
    /// discovery finishing later can't swap it out (upstream ChatSession).
    private var lastManualModelSelection: String?
    /// A restored chat can hydrate before its saved model reaches the picker
    /// (provider models arrive later). Retain that choice across discovery
    /// without changing the agent default; a later manual pick or a different
    /// conversation replaces it (upstream #3200).
    private var restoredWindowModelSelection: String?
    @Published var pickerItems: [ModelPickerItem] = []
    @Published var activeModelOptions: [String: ModelOptionValue] = [:]
    @Published var hasAnyModel: Bool = false
    /// Thinking / reasoning-effort choices owned by this conversation, keyed by
    /// `ChatModelControls.key(for:)` (upstream #3355). Saved with the chat;
    /// never written to the per-model option store or the agent.
    @Published var modelControls: [String: ChatModelControls] = [:]

    /// Persist only this conversation's choices. A fresh empty chat stays
    /// unsaved until its first turn (`save()` skips a chat with no turns).
    func updateModelControls(_ values: [String: ChatModelControls]) {
        guard modelControls != values else { return }
        modelControls = values
        isDirty = true
        save()
    }

    /// The saved agent settings with this conversation's choices for the
    /// selected model applied on top (upstream #3355).
    func effectiveGenerationSettings(for agentId: UUID, model: String?) -> AgentGenerationSettings? {
        let saved = AgentManager.shared.effectiveGenerationSettings(for: agentId)
        let chat = model.flatMap { modelControls[ChatModelControls.key(for: $0)] }
        return chat?.applying(to: saved) ?? saved
    }

    @Published var isDiscoveringModels: Bool = true
    /// When true, voice input auto-restarts after AI responds (continuous conversation mode)
    @Published var isContinuousVoiceMode: Bool = false
    /// Active state of the voice input overlay
    @Published var voiceInputState: VoiceInputState = .idle
    /// Whether the voice input overlay is currently visible
    @Published var showVoiceOverlay: Bool = false
    /// The agent this session belongs to
    @Published var agentId: UUID?
    /// The project this chat is grouped under, if any. Mirrors
    /// `ChatSessionData.projectId`; feeds project instructions into
    /// `composeChatContext` at send time.
    @Published var projectId: UUID?
    /// Working-folder state owned by this conversation. Folder tools resolve
    /// this root through the turn's TaskLocal scope, so separate windows do
    /// not overwrite one another.
    let folderState = ChatFolderState()
    nonisolated(unsafe) private var folderStateCancellable: AnyCancellable?

    /// Skill ID to inject as one-off context for the next outgoing message.
    /// Set when the user selects a skill from the slash command popup; cleared after send.
    @Published var pendingOneOffSkillId: UUID?

    /// Single-slot queued send. Non-nil when the user has pressed Send while
    /// `isStreaming` is true. The chip in `FloatingInputCard` shows a preview
    /// and a × to cancel. Auto-flushed by `completeRunCleanup` when the run
    /// ends naturally; explicitly flushed by `sendNowInterrupting()` which
    /// stops the current run and dispatches the queued payload as a new
    /// user turn.
    @Published var queuedSend: QueuedSend?

    // MARK: - Persistence Properties
    @Published var sessionId: UUID? {
        didSet {
            // One harness process per open chat: the chat this session
            // showed before is resumed on its next send (upstream #3175).
            if let oldValue, oldValue != sessionId { closeHarnessSession(for: oldValue) }
        }
    }
    @Published var title: String = "New Chat"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// Origin of this session — populated by `ExecutionContext` for headless
    /// (plugin / HTTP / scheduler / watcher) runs, defaults to `.chat` for
    /// user-driven UI sessions.
    var source: SessionSource = .chat
    /// Enforced delegation budget for `.delegation`-dispatched sessions
    /// (upstream Classic; W-subagents stage 2): per-generation response-token
    /// cap, tool-loop attempt cap and context-position cap. Set once by
    /// `ExecutionContext` from the `DispatchRequest`; nil for every ordinary
    /// chat. Tighten-only: it can lower a limit, never raise one.
    var delegationBudget: DelegatedRunContract?
    /// The exact model the delegation was admitted with. Request-scoped; it
    /// is never an agent preference and wins over the agent's default.
    var delegationModel: String?
    /// Read Only switches that came with a folder handed to this delegated
    /// worker (`ReadOnlyWorkingFolder`). Saved with the chat.
    var inheritedFolderRestriction: InheritedFolderRestriction?

    /// Terminal tool rejection of the current run, for the delegation
    /// dispatcher (see `DelegatedToolFailureState`).
    var delegatedToolFailure = DelegatedToolFailureState()

    private var admittedDelegationModel: String? {
        guard source == .delegation else { return nil }
        return delegationModel
    }
    var sourcePluginId: String?
    var externalSessionKey: String?
    var dispatchTaskId: UUID?
    /// Mirrors `ChatSessionData.archived`. Required here so `toSessionData()`
    /// round-trips the flag instead of stamping `false` on every save.
    var archived: Bool = false
    /// Mirrors `ChatSessionData.pinned`, for the same round-trip reason as `archived`.
    var pinned: Bool = false

    /// Tracks if session has unsaved content changes
    var isDirty: Bool = false
    /// See `stop(preservesCancelledMarker:)`; reset by the trim.
    private var stopPreservesCancelledMarker = true

    // MARK: - Memoization Cache
    private let blockMemoizer = BlockMemoizer()
    private var cachedContext: ComposedContext?

    private var thinkingEnabledForCurrentModel: Bool {
        guard let selectedModel else {
            return activeModelOptions["disableThinking"]?.boolValue == false
        }
        return ModelProfileRegistry.thinkingEnabled(
            for: selectedModel,
            values: activeModelOptions
        ) ?? false
    }
    /// Estimated memory-section token cost for the next send. Populated by
    /// `refreshMemoryTokens` and surfaced through `estimatedContextBreakdown`
    /// so the Context Budget popover shows a "Memory" line even before the
    /// first send (when `cachedContext` is still nil).
    private var cachedMemoryTokens: Int = 0
    /// Opt-in per-agent screen context (W-computer-use stage 6): the frozen
    /// `[Screen Context]` block for this chat. Captured at most once, at the
    /// first allowed send (`ScreenContextGate`); never off a schedule or other
    /// unattended source.
    private let screenContextFreeze = ScreenContextFreeze()
    private let budgetTracker = ContextBudgetTracker()

    /// Per-session always-loaded + capabilities_load tool kit lives in the
    /// process-wide `SessionToolStateStore` so chat sessions and the
    /// HTTP/plugin path share one cache. Keyed by `sessionId.uuidString`.
    private var sessionStateKey: (UUID) -> String { { $0.uuidString } }

    // MARK: - Agent Loop State (Chat-as-Agent)

    /// The agent's current todo for this chat, mirrored from
    /// `AgentTodoStore` via `.agentTodoChanged`. Read-only from the UI's
    /// perspective — only the `todo` tool writes to it.
    @Published var currentTodo: AgentTodo?

    /// Last `complete(summary)` payload from the agent. Populated when
    /// the engine intercepts `complete` and breaks the loop. The chat
    /// view renders it as a "Completed" banner inline.
    @Published var lastCompletionSummary: String?
    /// True when `complete` closed a tracked task with unchecked todo items
    /// (upstream #2171): the banner reads "Blocked" instead of "Done".
    @Published var lastCompletionWasBlocked = false

    /// Notification observer for AgentTodoStore updates. Removed in deinit.
    nonisolated(unsafe) private var agentTodoObserver: NSObjectProtocol?

    /// Bridges `PromptQueue.objectWillChange` (a nested `ObservableObject`)
    /// up to `ChatSession.objectWillChange`. SwiftUI's `@ObservedObject`
    /// only re-renders on the outer object's emissions, so without this
    /// forward the prompt overlay wouldn't appear/disappear when the
    /// inner queue mutates `current`.
    nonisolated(unsafe) private var promptQueueCancellable: AnyCancellable?
    /// Mirrors live activity into `SessionActivityMonitor` (navigator rows,
    /// tab rings). Upstream #2263 / #2630.
    nonisolated(unsafe) private var activityMonitorCancellable: AnyCancellable?
    /// Session id whose activity was last pushed to `SessionActivityMonitor`,
    /// so a session switch/reset clears the stale entry. `nonisolated(unsafe)`
    /// so `deinit` can read it for the final cleanup hop.
    nonisolated(unsafe) private var lastReportedActivitySessionId: UUID?

    /// Callback when session needs to be saved (called after streaming completes)
    var onSessionChanged: (() -> Void)?

    /// When true, every assistant turn that finishes streaming in this session
    /// is auto-spoken via TTS. Per-session only — resets for new chats.
    @Published var autoSpeakAssistant: Bool = false
    /// Whether we've already shown the first-tap auto-speak prompt in this session.
    @Published var hasAskedAutoSpeak: Bool = false
    /// Set to the assistant turn id when a streaming run finalizes successfully.
    /// `ChatView` observes this to drive auto-speak. Not set on stop/error.
    @Published var lastCompletedAssistantTurnId: UUID?

    /// AI-suggested follow-up questions for the most recent completed turn,
    /// rendered as clickable rows beneath the assistant response when the
    /// `generateFollowUpSuggestions` setting is on. Transient (not persisted):
    /// cleared as soon as the user sends again or the run is cancelled/errors.
    /// `followUpTurnId` pins them to the turn they belong to. (Upstream.)
    @Published var followUpSuggestions: [String] = []
    @Published var followUpTurnId: UUID?
    /// Latches per completed turn so a re-entrant cleanup can't fire a second
    /// generation for the same turn. A failed attempt clears it.
    private var followUpGenerationStarted = false
    /// Bumped by every `clearFollowUpSuggestions()`. An in-flight follow-up
    /// generation captures the value it started under and drops its result
    /// when the value moved. See the INVARIANT notes in
    /// `maybeGenerateFollowUps`. (Upstream #3275.)
    private var followUpGeneration = 0

    /// Weak back-reference to the owning window state (set by ChatWindowState).
    weak var windowState: ChatWindowState?

    private var currentTask: Task<Void, Never>?
    var activeRunId: UUID?  // internal: the auto-compaction tests set it
    /// Tool-call ids of the `background: true` spawn workers the CURRENT run
    /// launched (upstream). They run in unstructured tasks, so cancelling
    /// `currentTask` cannot reach them; `stop()` trips their interrupt tokens
    /// (the same path as the Activity row's Stop) so a user Stop on the
    /// launching turn does not leave orphaned workers. Cleared when the run
    /// ends normally: workers then outlive the turn by design and report back
    /// later.
    private var backgroundSpawnCallIdsThisRun: [String] = []

    /// True when a host-authored follow-up (a background helper's report) can
    /// be sent now: no run, no stream, no pending clarify. `send` silently
    /// drops a message while a run is still winding down.
    var isIdleForHostSend: Bool {
        activeRunId == nil && !isStreaming && awaitingClarify == nil
    }

    /// Trip the interrupt token of every `background: true` worker the current
    /// run launched (`SubagentSession.dispatchInBackground` registers one per
    /// tool call id). Idempotent; the list is cleared either way.
    private func interruptBackgroundSpawnsOfCurrentRun() {
        let callIds = backgroundSpawnCallIdsThisRun
        backgroundSpawnCallIdsThisRun.removeAll()
        for callId in callIds {
            _ = SubagentInterruptCenter.shared.interrupt(callId)
        }
    }
    private var activeRunContext: RunContext?
    /// Set to true at the start of `stop()` so `completeRunCleanup` knows the
    /// run was cancelled by the user (or by `sendNowInterrupting`) and must
    /// not auto-flush a queued send. Reset to false at the top of `send(...)`.
    private(set) var stopRequested: Bool = false
    /// Set by the `prompt_working_folder` intercept after a mid-run pick;
    /// `completeRunCleanup` then continues with `send("")`. Cleared by every
    /// fresh send and by stop, so it can never continue an unrelated run.
    private var pendingWorkingFolderContinuation = false
    /// Guards one-shot LLM title generation (Intel). Set true once we attempt
    /// a model-generated title for a session so we don't regenerate each turn.
    private var llmTitleAttempted: Bool = false
    var chatEngineFactory: @MainActor () -> ChatEngineProtocol = {
        ChatEngine(source: .chatUI)
    }
    // nonisolated(unsafe) allows deinit to access these for cleanup
    nonisolated(unsafe) private var remoteModelsObserver: NSObjectProtocol?
    /// Lock Model can change while the chat is open (upstream #3423).
    nonisolated(unsafe) private var modelLockObserver: NSObjectProtocol?
    /// Osaurus Cloud media catalog loads (or empties) after launch;
    /// re-list the picker when it does (`W-media-generation`).
    nonisolated(unsafe) private var cloudMediaObserver: NSObjectProtocol?
    nonisolated(unsafe) private var modelSelectionCancellable: AnyCancellable?
    nonisolated(unsafe) private var agentAutoSpeakCancellable: AnyCancellable?
    /// Flag to prevent auto-persist during initial load or programmatic resets
    private var isLoadingModel: Bool = false

    nonisolated(unsafe) private var localModelsObserver: NSObjectProtocol?
    /// Observer for `.modelOptionsChanged`: the paired phone stored a model
    /// option (`PUT /models/options`), so reload the options when it's this
    /// window's model (upstream). Removed in deinit.
    nonisolated(unsafe) private var modelOptionsObserver: NSObjectProtocol?
    /// Observer for `.privacyFilterRedactionsApproved` (`W-privacy-filter`
    /// stage 3, upstream ChatView). Folds every approved (original,
    /// placeholder) pair into `sessionRedactions` so user and assistant
    /// bubbles inline-highlight the matching spans. Filtered by this
    /// session's id so two open chats never share placeholders.
    nonisolated(unsafe) private var privacyRedactionsObserver: NSObjectProtocol?
    /// Accumulated original -> placeholder map for THIS session, populated by
    /// the privacy filter notification. FIFO-capped (`maxSessionRedactions`)
    /// so a long chat never grows it without bound.
    @Published private(set) var sessionRedactions: [String: String] = [:]
    private var sessionRedactionOrder: [String] = []
    private static let maxSessionRedactions = 500
    /// Keeps this live session's `projectId` in sync when the chat is moved
    /// between projects (or its project is deleted) from another window —
    /// otherwise the next send would keep injecting a stale project's
    /// instructions. Removed in deinit.
    nonisolated(unsafe) private var projectMembershipObserver: NSObjectProtocol?
    /// Rebuilds the transcript when the activity roll-up toggle flips
    /// (upstream). Removed in deinit.
    nonisolated(unsafe) private var activityRollupObserver: NSObjectProtocol?

    /// Thinking ids already auto-expanded once for a completed
    /// reasoning-only turn, so a later collapse sticks (upstream).
    private var autoExpandedReasoningBlockIds: Set<String> = []
    /// Ids auto-expanded while their turn streamed reasoning ("Expand
    /// Thinking While Streaming"): expanded at most once, collapsed once
    /// when the thinking phase ends (upstream).
    private var streamingAutoExpandedThinkingBlockIds: Set<String> = []

    init() {
        let cache = ModelPickerItemCache.shared
        if cache.isLoaded {
            pickerItems = cache.items
            hasAnyModel = !cache.items.isEmpty
            isDiscoveringModels = false
        } else {
            pickerItems = []
            hasAnyModel = false
        }

        // `W-attention-center`: the Approvals tab names the chat a prompt waits in.
        promptQueue.attentionContext = { [weak self] in
            (sessionId: self?.sessionId, agentId: self?.agentId)
        }

        // Forward nested PromptQueue changes up so SwiftUI re-renders
        // when the queue mounts or advances. See the property comment
        // for why the explicit bridge is needed.
        promptQueueCancellable = promptQueue.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        runProgressCancellable = runProgress.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }

        // Mirror live activity into the shared sidebar monitor. `@Published`
        // publishers emit the NEW value on willSet, so the closure computes
        // from the emitted values (the properties themselves are still stale
        // at this point). Intel has no pre-send warm-up handshake.
        activityMonitorCancellable = Publishers.CombineLatest4(
            $isStreaming,
            $sessionId,
            $awaitingClarify,
            promptQueue.$current
        )
        .sink { [weak self] isStreaming, sessionId, clarify, promptItem in
            // The sidebar's "Needs your input" must agree with the card the
            // person can answer: a clarify flag with no card mounted (the
            // card was cancelled or its chat was replaced) is not a wait.
            _ = clarify
            self?.publishActivityState(
                sessionId: sessionId,
                working: isStreaming,
                waiting: Self.isWaitingOnVisibleCard(promptItem: promptItem)
            )
        }

        folderStateCancellable = folderState.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
        folderState.onFolderMutated = { [weak self] in
            guard let self, !self.turns.isEmpty else { return }
            self.isDirty = true
            self.save()
        }

        modelLockObserver = NotificationCenter.default.addObserver(
            forName: .agentUpdated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applyModelLockChange() }
        }

        remoteModelsObserver = NotificationCenter.default.addObserver(
            forName: .remoteProviderModelsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshPickerItems() }
        }

        cloudMediaObserver = NotificationCenter.default.addObserver(
            forName: .cloudMediaCatalogChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshPickerItems() }
        }

        localModelsObserver = NotificationCenter.default.addObserver(
            forName: .localModelsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshPickerItems() }
        }

        modelOptionsObserver = NotificationCenter.default.addObserver(
            forName: .modelOptionsChanged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let model = notification.object as? String
            Task { @MainActor in
                guard let self, model == self.selectedModel else { return }
                self.loadActiveModelOptions(for: model)
            }
        }

        privacyRedactionsObserver = NotificationCenter.default.addObserver(
            forName: .privacyFilterRedactionsApproved,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard
                let sid = note.userInfo?["sessionId"] as? String,
                let pairs = note.userInfo?["redactions"] as? [[String: String]],
                !pairs.isEmpty
            else { return }
            Task { @MainActor in
                guard let self, self.sessionId?.uuidString == sid else { return }
                var next = self.sessionRedactions
                var order = self.sessionRedactionOrder
                for pair in pairs {
                    guard let original = pair["original"], let placeholder = pair["placeholder"],
                        !original.isEmpty
                    else { continue }
                    if next[original] == placeholder { continue }
                    if next[original] == nil { order.append(original) }
                    next[original] = placeholder
                }
                while order.count > Self.maxSessionRedactions {
                    next.removeValue(forKey: order.removeFirst())
                }
                guard next != self.sessionRedactions else { return }
                self.sessionRedactionOrder = order
                self.sessionRedactions = next
            }
        }

        // Regroup open transcripts live when the roll-up toggle flips; the
        // memoizer re-reads the flag on each rebuild (upstream).
        activityRollupObserver = NotificationCenter.default.addObserver(
            forName: ContentBlock.activityRollupSettingChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.rebuildVisibleBlocks() }
        }

        // Mirror AgentTodoStore -> currentTodo so the inline UI block
        // updates whenever the agent calls `todo`. Filter by this window's
        // current sessionId so cross-window writes don't leak across.
        agentTodoObserver = NotificationCenter.default.addObserver(
            forName: .agentTodoChanged,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let sid = note.userInfo?["sessionId"] as? String else { return }
            Task { @MainActor in
                guard let self, sid == self.expectedTodoSessionId else { return }
                self.currentTodo = await AgentTodoStore.shared.todo(for: sid)
            }
        }

        projectMembershipObserver = NotificationCenter.default.addObserver(
            forName: .chatSessionProjectDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            if let sid = note.userInfo?["sessionId"] as? UUID, sid == self.sessionId {
                self.projectId = note.userInfo?["projectId"] as? UUID
            } else if let cleared = note.userInfo?["clearedProjectId"] as? UUID,
                cleared == self.projectId
            {
                self.projectId = nil
            }
        }

        // when the active agent opts into auto-speak, force the per-session
        // toggle on and suppress the first-tap prompt. agents that haven't
        // opted in leave the per-chat toggle alone.
        agentAutoSpeakCancellable =
            $agentId
            .sink { [weak self] newAgentId in
                guard let self else { return }
                let id = newAgentId ?? Agent.defaultId
                let agent = AgentManager.shared.agent(for: id)
                if agent?.autoSpeak == true {
                    self.autoSpeakAssistant = true
                    self.hasAskedAutoSpeak = true
                }
            }

        // A chat's model picker is session-local. Persisting this selection into
        // AgentManager rewrote the agent's configured default every time a user
        // tried a different model in one conversation (Rosy Ventura acceptance,
        // 2026-09-13). ChatSessionData already stores `selectedModel`; the agent
        // default changes only from Agent Settings.
        modelSelectionCancellable =
            $selectedModel
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newModel in
                guard let self = self, !self.isLoadingModel, let model = newModel else { return }
                // Lock Model (upstream #3423): the locked agent's model changes
                // only in its settings; snap back from any other pick.
                if let locked = Self.lockedModelSelection(for: self.agentId, in: self.pickerItems),
                    self.admittedDelegationModel == nil, model != locked
                {
                    self.applyAgentDefaultModelForDispatch()
                    return
                }
                self.lastManualModelSelection = model
                self.restoredWindowModelSelection = nil
                self.loadActiveModelOptions(for: model)
                self.applyImageModelDefaults(for: model)

                // Clear pending image attachments when switching to a non-VLM model
                let newModelSupportsImages: Bool = {
                    if model.lowercased() == "foundation" { return false }
                    guard let option = self.pickerItems.first(where: { $0.id == model }) else { return false }
                    if case .remote = option.source { return true }
                    return option.isVLM
                }()
                if !newModelSupportsImages {
                    self.pendingAttachments = []
                }

                Task { @MainActor in
                    let active = ChatWindowManager.shared.activeLocalModelNames()
                    await ModelRuntime.shared.unloadModelsNotIn(active)
                }
            }

        // Always reconcile on init: the cache may already be loaded with a
        // snapshot taken before remote providers finished connecting (or
        // before this window's notification observer was registered, in
        // which case we'd otherwise miss the .remoteProviderModelsChanged
        // notification entirely). `refreshPickerItems` short-circuits when
        // nothing changed, so this is cheap on the happy path.
        Task { [weak self] in
            // Memory estimates do not depend on model discovery. The Intel
            // window can start on the welcome screen before any model is cached.
            await self?.refreshContextEstimates()
            await self?.refreshPickerItems()
        }

        if MockChatData.isEnabled {
            rebuildVisibleBlocks()
        }
    }

    deinit {
        print("[ChatSession] deinit")
        currentTask?.cancel()
        if let observer = remoteModelsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = modelLockObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = cloudMediaObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = localModelsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = modelOptionsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = privacyRedactionsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = agentTodoObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = projectMembershipObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = activityRollupObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        modelSelectionCancellable = nil
        agentAutoSpeakCancellable = nil
        promptQueueCancellable = nil
        activityMonitorCancellable = nil
        // Belt-and-suspenders: a session shouldn't dealloc while marked
        // active, but a stale sidebar indicator with no live session to
        // clear it would be permanent, so drop the entry on the way out.
        if let staleId = lastReportedActivitySessionId {
            Task { @MainActor in
                SessionActivityMonitor.shared.reportSession(staleId, status: nil)
            }
        }
    }

    /// Push this session's live activity into the shared monitor keyed by
    /// persisted session id. Waiting (a mounted clarify/secret card or a
    /// pending clarify answer) outranks working; neither means the entry is
    /// removed. Upstream `publishActivityState`.
    /// The sidebar badge's rule: waiting means a prompt card is queued.
    static func isWaitingOnVisibleCard(promptItem: PromptItem?) -> Bool {
        promptItem != nil
    }

    private func publishActivityState(sessionId: UUID?, working: Bool, waiting: Bool) {
        let status: SessionActivityMonitor.Status? =
            waiting ? .waitingForInput : (working ? .working : nil)
        if let previous = lastReportedActivitySessionId, previous != sessionId {
            SessionActivityMonitor.shared.reportSession(previous, status: nil)
        }
        if let sessionId {
            SessionActivityMonitor.shared.reportSession(sessionId, status: status)
        }
        lastReportedActivitySessionId = sessionId
    }

    private func loadActiveModelOptions(for model: String?) {
        guard let model else {
            activeModelOptions = [:]
            return
        }

        // Load persisted options through the active profile so stale
        // per-model toggles do not leak into families whose option surface
        // changed. This runs for both user-picked and programmatic model
        // selection paths.
        activeModelOptions = ModelProfileRegistry.normalizedOptions(
            for: model,
            persisted: ModelOptionsStore.shared.loadOptions(for: model)
        )
    }

    /// Stable session id used as the AgentTodoStore key. Falls back to a
    /// per-window sentinel when no session has been created yet so brand-new
    /// chats still have a place to write their todo.
    var expectedTodoSessionId: String {
        sessionId?.uuidString ?? "chatwindow-\(ObjectIdentifier(self).hashValue)"
    }

    /// Whether a successful `complete` result closed a tracked task with
    /// unchecked todo items (`CompleteTool` reports `outcome: blocked` only
    /// for a todo written in this run). Upstream reads the session todo
    /// directly; the tool's run-scoped answer is the same truth.
    nonisolated static func completionWasBlocked(result: String) -> Bool {
        guard let payload = ToolEnvelope.successPayload(result) as? [String: Any] else { return false }
        return payload["outcome"] as? String == "blocked"
    }

    /// Pull `summary` out of a `complete(...)` tool call's JSON body.
    /// Returns nil when the JSON is malformed; the caller falls back to
    /// the raw tool result string.
    static func parseCompleteSummary(from json: String) -> String? {
        guard let data = json.data(using: .utf8),
            let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let summary = dict["summary"] as? String
        else { return nil }
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Parse a `clarify(...)` tool call into a structured payload
    /// (question + optional options + allowMultiple). Delegated to
    /// `ClarifyTool.parse` so the schema lives in one place.
    static func parseClarifyPayload(from json: String) -> ClarifyPayload? {
        ClarifyTool.parse(argumentsJSON: json)
    }

    /// Intel: `CloudChatEngine` executes tools inside its own loop and stops
    /// after a round in which a run-ending tool succeeded (`AgentLoopRunEnd`);
    /// the chat applies that tool's effect from its result card here: the
    /// completion banner, the clarify prompt (the answer continues the chat),
    /// or the `prompt_working_folder` continuation.
    func handleRunEndingToolResult(name: String, arguments: String, result: String) {
        guard AgentLoopRunEnd.endsRun(toolName: name, result: result) else { return }
        switch name {
        case "complete":
            lastCompletionWasBlocked = Self.completionWasBlocked(result: result)
            lastCompletionSummary = Self.parseCompleteSummary(from: arguments) ?? result
            promptQueue.drainAll()
        case "clarify":
            guard let payload = Self.parseClarifyPayload(from: arguments) else { return }
            awaitingClarify = payload
            lastCompletionSummary = nil
            lastCompletionWasBlocked = false
            promptQueue.enqueue(
                .clarify(
                    ClarifyPromptState(
                        question: payload.question,
                        options: payload.options,
                        allowMultiple: payload.allowMultiple,
                        onSubmit: { [weak self] answer in self?.send(answer) },
                        onUserCancel: { [weak self] in
                            self?.appendClarifyQuestionTrace(payload)
                            // The card is gone; so is the wait (Rosy build 92).
                            self?.awaitingClarify = nil
                        }
                    )
                )
            )
        case PromptWorkingFolderTool.toolName:
            pendingWorkingFolderContinuation = true
        default:
            break
        }
    }

    /// Apply initial model selection after agentId is set (for cached picker items)
    func applyInitialModelSelection() {
        guard selectedModel == nil, !pickerItems.isEmpty else { return }
        applyEffectiveModel(for: agentId)
        Task { [weak self] in await self?.refreshContextEstimates() }
    }

    /// Pick the picker item that best matches the agent's preferred model
    /// (falling back to the first chat-capable item). Wrapped in
    /// `isLoadingModel = true` so the auto-persist sink in `init()` does
    /// not write the selection back to the agent's settings as if the
    /// user had manually changed it.
    private func applyEffectiveModel(for agentId: UUID?) {
        isLoadingModel = true
        let effectiveModel = AgentManager.shared.effectiveModel(for: agentId ?? Agent.defaultId)
        if let locked = Self.lockedModelSelection(for: agentId, in: pickerItems) {
            // Lock Model (upstream #3423): never a fallback pick.
            selectedModel = locked
        } else if let model = effectiveModel, let resolved = Self.resolvePickerModel(model, among: pickerItems) {
            selectedModel = resolved
        } else {
            selectedModel = pickerItems.firstChatCapable?.id
        }
        loadActiveModelOptions(for: selectedModel)
        applyImageModelDefaults(for: selectedModel)
        isLoadingModel = false
    }

    /// For headless dispatched runs (schedule / HTTP / plugin / watcher),
    /// make the agent's CURRENT default model win over whatever the session
    /// had persisted. Reattached conversations otherwise pin the model that
    /// was selected when the session was first created, so changing an
    /// agent's default model never took effect on ongoing conversations —
    /// and a cold-start fallback pick became permanent. The persisted model
    /// stays as the fallback when the agent's default isn't available yet
    /// (remote catalog still loading, model uninstalled). Never touches
    /// window chats (`source == .chat`), where a manual pick must survive.
    /// Upstream #2232; a delegation's admitted model wins (`W-subagents`
    /// stage 2), and Intel's `resolvePickerModel` stands in for `resolvePickerModelId`.
    func applyAgentDefaultModelForDispatch() {
        // Lock Model (upstream #3423): a locked agent's chats, window chats
        // included, always run on its model.
        if admittedDelegationModel == nil, let locked = Self.lockedModelSelection(for: agentId, in: pickerItems) {
            guard selectedModel != locked else { return }
            isLoadingModel = true
            selectedModel = locked
            loadActiveModelOptions(for: locked)
            applyImageModelDefaults(for: locked)
            isLoadingModel = false
            return
        }
        guard source != .chat else { return }
        if let admitted = admittedDelegationModel {
            // A delegation runs on exactly the model admission approved (on
            // Intel: Gate 4's admitted cloud model). An unavailable target is
            // preserved for the runtime's ordinary error, never swapped for
            // another model (upstream Classic).
            isLoadingModel = true
            selectedModel = Self.resolvePickerModel(admitted, among: pickerItems) ?? admitted
            loadActiveModelOptions(for: selectedModel)
            applyImageModelDefaults(for: selectedModel)
            isLoadingModel = false
            return
        }
        guard
            let configured = AgentManager.shared.effectiveModel(for: agentId ?? Agent.defaultId),
            let model = Self.resolvePickerModel(configured, among: pickerItems),
            selectedModel != model
        else { return }
        isLoadingModel = true
        selectedModel = model
        loadActiveModelOptions(for: model)
        applyImageModelDefaults(for: model)
        isLoadingModel = false
    }

    /// What a locked agent's session selects: the picker's id for the locked
    /// model, or the locked id itself when the picker lacks it, so the turn
    /// fails instead of running on another model. Nil when not locked
    /// (upstream #3423).
    static func lockedModelSelection(for agentId: UUID?, in items: [ModelPickerItem]) -> String? {
        guard let locked = AgentManager.shared.lockedModel(for: agentId) else { return nil }
        return resolvePickerModel(locked, among: items) ?? locked
    }

    /// The locked model when this session's agent is locked to a model that
    /// is not available now. Nil while models are still being discovered, when
    /// it cannot be told yet.
    var lockedModelUnavailable: String? {
        guard admittedDelegationModel == nil, let locked = AgentManager.shared.lockedModel(for: agentId),
            Self.resolvePickerModel(locked, among: pickerItems) == nil,
            !isDiscoveringModels, ModelPickerItemCache.shared.isLoaded
        else { return nil }
        return locked
    }

    /// Follow Lock Model changes made while the chat is open: the session
    /// moves onto the locked model, and the composer re-renders.
    func applyModelLockChange() {
        if AgentManager.shared.lockedModel(for: agentId) != nil, !isStreaming {
            applyAgentDefaultModelForDispatch()
        }
        objectWillChange.send()
    }

    func refreshPickerItems() async {
        let newOptions = await ModelPickerItemCache.shared.buildModelPickerItems()
        let newOptionIds = newOptions.map { $0.id }
        let optionsChanged = pickerItems.map({ $0.id }) != newOptionIds

        isDiscoveringModels = false

        guard optionsChanged else { return }

        // Options changed (e.g., remote models loaded) - re-check agent's preferred model.
        // This corrects the initial fallback to "foundation" when remote models weren't yet available.
        let effectiveModel = AgentManager.shared.effectiveModel(for: agentId ?? Agent.defaultId)
        let newSelected: String?
        if let admitted = admittedDelegationModel {
            // Admitted delegation model wins over every other selection.
            newSelected = Self.resolvePickerModel(admitted, among: newOptions) ?? admitted
        } else if let locked = Self.lockedModelSelection(for: agentId, in: newOptions) {
            newSelected = locked
        } else {
            newSelected = Self.modelAfterDiscovery(
                manual: lastManualModelSelection,
                restored: source == .chat ? restoredWindowModelSelection : nil,
                agentDefault: effectiveModel,
                previous: selectedModel,
                among: newOptions
            )
        }

        pickerItems = newOptions
        isLoadingModel = true
        selectedModel = newSelected
        loadActiveModelOptions(for: selectedModel)
        applyImageModelDefaults(for: selectedModel)
        isLoadingModel = false
        hasAnyModel = !newOptions.isEmpty
    }

    /// The selection once discovery replaces the picker items: the user's pick
    /// in this chat, then a restored chat's saved model, then the agent
    /// default, then the previous selection, then the first chat model
    /// (upstream ChatSession's order, #3200).
    static func modelAfterDiscovery(
        manual: String?,
        restored: String?,
        agentDefault: String?,
        previous: String?,
        among items: [ModelPickerItem]
    ) -> String? {
        for candidate in [manual, restored, agentDefault, previous] {
            if let candidate, let resolved = resolvePickerModel(candidate, among: items) {
                return resolved
            }
        }
        return items.firstChatCapable?.id
    }

    /// Preserve provider ownership in picker ids while accepting old sessions
    /// that stored a bare model id. A bare id is only upgraded when exactly one
    /// provider owns it; ambiguous ids must never silently route elsewhere.
    static func resolvePickerModel(_ preferred: String, among items: [ModelPickerItem]) -> String? {
        if items.contains(where: { $0.id == preferred }) { return preferred }
        guard !preferred.contains("/") else { return nil }
        let suffix = "/\(preferred)"
        let matches = items.map(\.id).filter { $0.hasSuffix(suffix) }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Check if the currently selected model supports images (VLM)
    var selectedModelSupportsImages: Bool {
        guard let model = selectedModel else { return false }
        if model.lowercased() == "foundation" { return false }
        if ModelMediaCapabilities.from(modelId: model).supportsImage { return true }
        guard let option = pickerItems.first(where: { $0.id == model }) else { return false }
        if case .remote = option.source { return true }
        return option.isVLM
    }

    var selectedModelSupportsAudio: Bool {
        guard let model = selectedModel else { return false }
        return ModelMediaCapabilities.from(modelId: model).supportsAudio
    }

    var selectedModelSupportsVideo: Bool {
        guard let model = selectedModel else { return false }
        return ModelMediaCapabilities.from(modelId: model).supportsVideo
    }

    /// Get the currently selected ModelPickerItem
    // MARK: - Media models (upstream `W-media-generation`)

    var selectedImagePickerItem: ModelPickerItem? {
        guard let model = selectedModel else { return nil }
        return pickerItems.first { $0.id == model && $0.mediaModel?.kind == .image }
    }

    var selectedVideoPickerItem: ModelPickerItem? {
        guard let model = selectedModel else { return nil }
        return pickerItems.first { $0.id == model && $0.mediaModel?.kind.isVideo == true }
    }

    /// The selected model when it is a chat model, else nil. Titles,
    /// follow-up suggestions use it, so a selected image or video model is
    /// never sent to the chat engine.
    var auxiliaryChatModel: String? {
        // A harness agent has no built-in model: titles and follow-ups use the
        // core model or nothing, never the picker's last selection (upstream
        // #3175 `fallbackModel`).
        guard !isHarnessAgentActive, let model = selectedModel else { return nil }
        return pickerItems.first(where: { $0.id == model })?.isMediaGeneration == true ? nil : model
    }

    private func applyImageModelDefaults(for model: String?) {
        guard let model,
            let media = pickerItems.first(where: { $0.id == model })?.mediaModel
        else { return }
        var settings = imageComposerSettings
        settings.applyMediaDefaults(media.constraints)
        imageComposerSettings = settings
    }

    var selectedPickerItem: ModelPickerItem? {
        guard let model = selectedModel else { return nil }
        return pickerItems.first { $0.id == model }
    }

    /// Backing store for the streaming-mutated `visibleBlocks` / group-header map.
    /// Deliberately NOT `@Published` — mutations go through the store's own
    /// `objectWillChange`, not the session's, so ChatView's body + every sibling
    /// view stay static during streaming. The message thread subtree observes
    /// this store directly.
    let visibleBlocksStore = VisibleBlocksStore()

    /// Flattened content blocks for NSTableView rendering.
    /// Read-through to `visibleBlocksStore.blocks` so existing call sites
    /// (helpers, checks that don't need to drive re-renders) keep working.
    var visibleBlocks: [ContentBlock] { visibleBlocksStore.blocks }

    /// Precomputed group header map. Read-through to the store.
    var visibleBlocksGroupHeaderMap: [UUID: UUID] { visibleBlocksStore.groupHeaderMap }

    /// Whether the message thread has content (includes USE_MOCK_CHAT_DATA stress data).
    var hasVisibleThreadMessages: Bool {
        if MockChatData.isEnabled {
            return !visibleBlocks.isEmpty
        }
        return !turns.isEmpty
    }

    /// Last assistant turn for hover/regen chrome; respects mock thread when enabled.
    var lastAssistantTurnIdForThread: UUID? {
        if MockChatData.isEnabled {
            return visibleBlocks.last { $0.role == .assistant }?.turnId
        }
        return turns.last { $0.role == .assistant }?.id
    }

    /// Rebuild `visibleBlocks` and `visibleBlocksGroupHeaderMap` from current turns.
    /// Cheap to call repeatedly — BlockMemoizer fast-paths when nothing changed.
    /// Append turns a paired phone's run added to this chat (upstream
    /// `appendHostedTurns`, `W-identity-mobile` stage 3b). The caller saves.
    func appendHostedTurns(_ data: [ChatTurnData]) {
        guard !data.isEmpty else { return }
        turns.append(contentsOf: data.map { ChatTurn(from: $0) })
        isDirty = true
        rebuildVisibleBlocks()
    }

    /// Drop `turnId` and every turn after it, for a paired phone retrying a
    /// reply (`POST /sessions/{id}/truncate`; upstream). Returns how many
    /// turns went, or nil when the turn is not in this transcript. The
    /// caller saves.
    func truncateHostedTurns(fromTurnId turnId: UUID) -> Int? {
        guard let index = turns.firstIndex(where: { $0.id == turnId }) else { return nil }
        let removed = turns.count - index
        turns = Array(turns.prefix(index))
        isDirty = true
        rebuildVisibleBlocks()
        return removed
    }

    /// Append the clarify question as a visible assistant turn when the
    /// user dismisses the prompt card without answering. The card was
    /// the only readable surface for the question (the recorded tool
    /// envelope renders as collapsed chrome), so without this the
    /// question vanishes and the user is left with a silently paused
    /// agent. With the trace in the transcript they can answer from the
    /// main composer whenever they're ready (upstream #1468).
    /// The run was stopped while a question card was up: take the card and the
    /// wait down (or the sidebar keeps "Needs your input", Rosy build 103) and
    /// keep the question in the transcript, as dismissing the card does.
    func dismissPromptsForStop() {
        guard promptQueue.current != nil || awaitingClarify != nil else { return }
        let question = awaitingClarify
        promptQueue.drainAll()
        awaitingClarify = nil
        if let question {
            appendClarifyQuestionTrace(question)
            save()
        }
    }

    func appendClarifyQuestionTrace(_ payload: ClarifyPayload) {
        var text = payload.question
        if !payload.options.isEmpty {
            let bullets = payload.options.map { "- \($0)" }.joined(separator: "\n")
            text += "\n\n\(bullets)"
        }
        let turn = ChatTurn(role: .assistant, content: text)
        turns.append(turn)
        isDirty = true
        rebuildVisibleBlocks()
    }

    func rebuildVisibleBlocks() {
        ChatPerfTrace.shared.count("rebuildVisibleBlocks")
        ChatPerfTrace.shared.time("rebuildVisibleBlocks.total") {
            rebuildVisibleBlocksImpl()
        }
    }

    private func rebuildVisibleBlocksImpl() {
        let agent = AgentManager.shared.agent(for: agentId ?? Agent.defaultId)
        let displayName = agent?.isBuiltIn == true ? L("Assistant") : (agent?.name ?? L("Assistant"))
        let streamingTurnId = isStreaming ? turns.last?.id : nil

        if MockChatData.isEnabled {
            let mockTurns = MockChatData.mockTurnsForPerformanceTest()
            let newBlocks = blockMemoizer.blocks(
                from: mockTurns,
                streamingTurnId: nil,
                agentName: displayName,
                thinkingEnabled: thinkingEnabledForCurrentModel
            )
            let newHeaderMap = blockMemoizer.groupHeaderMap
            withAnimation(.none) {
                visibleBlocksStore.blocks = newBlocks
                visibleBlocksStore.groupHeaderMap = newHeaderMap
            }
            return
        }

        seedAutoExpandedReasoningBlocks(streamingTurnId: streamingTurnId)

        // Display-time only: the follow-up row never enters the memoizer
        // cache (upstream `insertFollowUpSuggestionsIfNeeded`).
        let newBlocks = insertFollowUpSuggestionsIfNeeded(
            into: insertCompactionMarkerIfNeeded(
                into: blockMemoizer.blocks(
                    from: turns,
                    streamingTurnId: streamingTurnId,
                    agentName: displayName,
                    thinkingEnabled: thinkingEnabledForCurrentModel,
                    sessionSource: source
                )
            )
        )
        let newHeaderMap = blockMemoizer.groupHeaderMap

        // After block generation, so the roll-up holding the live thinking
        // block is in the fresh array (upstream).
        updateStreamingThinkingExpansion(streamingTurnId: streamingTurnId, in: newBlocks)

        // use withAnimation(.none) to suppress the warning about publishing during view updates
        // this wraps the changes in a proper SwiftUI transaction
        withAnimation(.none) {
            visibleBlocksStore.blocks = newBlocks
            visibleBlocksStore.groupHeaderMap = newHeaderMap
        }
    }

    /// Expand the thinking block of a completed reasoning-only turn once, so
    /// reasoning the user paid for isn't hidden behind a click; the user can
    /// collapse it afterwards (upstream).
    private func seedAutoExpandedReasoningBlocks(streamingTurnId: UUID?) {
        for turn in turns where turn.role == .assistant {
            // Cheap checks first: this runs for every assistant turn on every
            // streaming sync, and already-seeded turns must not re-scan text.
            guard turn.id != streamingTurnId,
                (turn.toolCalls ?? []).isEmpty
            else { continue }
            let blockId = ContentBlock.thinkingBlockId(turnId: turn.id)
            guard !autoExpandedReasoningBlockIds.contains(blockId),
                turn.hasRenderableThinking,
                turn.contentIsBlank
            else { continue }
            autoExpandedReasoningBlockIds.insert(blockId)
            expandedBlocksStore.expand(blockId)
        }
    }

    /// While the streaming turn is still only reasoning, keep its thinking
    /// block (and the roll-up around it) open, then fold both when the
    /// phase ends. Opt-in: Settings › Conversation › Advanced › Expand
    /// Thinking While Streaming (upstream, default off).
    private func updateStreamingThinkingExpansion(streamingTurnId: UUID?, in blocks: [ContentBlock]) {
        let activeThinkingBlockId: String? = {
            guard
                UserDefaults.standard.bool(forKey: Self.expandThinkingWhileStreamingKey),
                let streamingTurnId,
                let turn = turns.last, turn.id == streamingTurnId,
                turn.role == .assistant,
                turn.hasRenderableThinking,
                turn.contentIsBlank,
                (turn.toolCalls ?? []).isEmpty
            else { return nil }
            return ContentBlock.thinkingBlockId(turnId: streamingTurnId)
        }()

        var activeIds: Set<String> = []
        if let activeThinkingBlockId {
            activeIds.insert(activeThinkingBlockId)
            if let groupId = ContentBlock.enclosingActivityGroupId(forChildId: activeThinkingBlockId, in: blocks) {
                activeIds.insert(groupId)
            }
        }

        for blockId in streamingAutoExpandedThinkingBlockIds where !activeIds.contains(blockId) {
            streamingAutoExpandedThinkingBlockIds.remove(blockId)
            if !autoExpandedReasoningBlockIds.contains(blockId) {
                expandedBlocksStore.collapse(blockId)
            }
        }
        // Expand at most once per block so a manual collapse mid-stream
        // isn't fought on the next delta.
        for blockId in activeIds where !streamingAutoExpandedThinkingBlockIds.contains(blockId) {
            streamingAutoExpandedThinkingBlockIds.insert(blockId)
            expandedBlocksStore.expand(blockId)
        }
    }

    /// Upstream's `@AppStorage` key for Expand Thinking While Streaming.
    nonisolated static let expandThinkingWhileStreamingKey = "chatExpandThinkingWhileStreamingEnabled"

    /// Inject the compaction-boundary divider right after the last block of
    /// the last summary-covered turn (upstream). No-op without a valid
    /// summary or when the covered span isn't in the block list.
    private func insertCompactionMarkerIfNeeded(into blocks: [ContentBlock]) -> [ContentBlock] {
        guard let summary = conversationSummary,
            IntelContextCompaction.summaryIsValid(summary, for: turns),
            let lastCoveredId = summary.coveredTurnIds.last
        else { return blocks }
        let covered = Set(summary.coveredTurnIds)
        guard let lastIndex = blocks.lastIndex(where: { covered.contains($0.turnId) }) else {
            return blocks
        }
        var result = blocks
        result.insert(.compactionMarker(summary: summary, afterTurnId: lastCoveredId), at: lastIndex + 1)
        return result
    }

    /// Inject the follow-up suggestions row right after the last block of the
    /// turn the suggestions belong to (its `assistantActions` footer), so they
    /// read as the tail of that assistant message and scroll with it. (Upstream.)
    private func insertFollowUpSuggestionsIfNeeded(into blocks: [ContentBlock]) -> [ContentBlock] {
        guard !followUpSuggestions.isEmpty, let turnId = followUpTurnId,
            let lastIndex = blocks.lastIndex(where: { $0.turnId == turnId })
        else { return blocks }
        var result = blocks
        result.insert(
            ContentBlock(
                id: "followups-\(turnId.uuidString)",
                turnId: turnId,
                kind: .followUpSuggestions(turnId: turnId, suggestions: followUpSuggestions)
            ),
            at: lastIndex + 1
        )
        return result
    }

    // MARK: - Follow-Up Suggestions (upstream)

    /// Clear any rendered follow-up suggestions and reset the per-turn latch.
    private func clearFollowUpSuggestions() {
        followUpGenerationStarted = false
        // Invalidate any generation still in flight. Resetting the latch alone
        // is not enough: the background Task started by the previous
        // completion keeps running and would otherwise inject its result into
        // the turn that is starting now. Do not remove.
        followUpGeneration &+= 1
        followUpTurnId = nil
        let hadSuggestions = !followUpSuggestions.isEmpty
        if hadSuggestions { followUpSuggestions = [] }
        if hadSuggestions { rebuildVisibleBlocks() }
    }

    /// Kick off a background follow-up suggestion generation after a clean run
    /// completion, when the setting is on. Fire-and-forget; any failure leaves
    /// no suggestions rendered. Latches per turn; a failed attempt re-arms.
    private func maybeGenerateFollowUps() {
        guard
            !followUpGenerationStarted,
            ChatConfiguration.shared.generateFollowUpSuggestions,
            source == .chat,
            // A cancelled or errored run isn't a representative exchange.
            !stopRequested,
            lastStreamError == nil,
            let sid = sessionId
        else { return }

        func isAnswered(_ turn: ChatTurn) -> Bool {
            turn.role == .assistant && !turn.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard let assistantTurn = turns.last(where: isAnswered),
            let userTurn = turns.last(where: { $0.role == .user })
        else { return }

        followUpGenerationStarted = true
        let generation = followUpGeneration
        let userText = userTurn.content
        let assistantText = assistantTurn.content
        let liveAssistantId = assistantTurn.id
        let fallbackModel = auxiliaryChatModel
        Task { [weak self] in
            let suggestions = await IntelPrivacyWire.asHelper(ofChat: sid) {
                await FollowUpSuggestionService.shared.generateSuggestions(
                    userMessage: userText,
                    assistantResponse: assistantText,
                    fallbackModel: fallbackModel
                )
            }
            guard let self, self.sessionId == sid else { return }
            // INVARIANT: never inject suggestions while a run is in progress.
            // Generation takes seconds, and in that window a new run can start
            // (user send, queued send, working-folder continuation). Those
            // paths clear suggestions and bump `followUpGeneration`, but they
            // cannot cancel this Task. The "still the last assistant message"
            // check further down does NOT cover this case: a new run that is
            // only thinking or calling tools has no visible content yet, so the
            // old turn still looks current. Keep all three conditions.
            guard generation == self.followUpGeneration,
                !self.isStreaming, self.activeRunId == nil
            else { return }
            guard !suggestions.isEmpty else {
                self.followUpGenerationStarted = false
                return
            }
            // Drop the result if the conversation moved on meanwhile.
            guard self.turns.last(where: isAnswered)?.id == liveAssistantId, !self.isStreaming else { return }
            self.followUpTurnId = liveAssistantId
            self.followUpSuggestions = suggestions
            self.rebuildVisibleBlocks()
        }
    }

    /// Submit a tapped follow-up suggestion as the next user turn.
    func sendFollowUp(_ suggestion: String) {
        let trimmed = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming, activeRunId == nil else { return }
        send(trimmed)
    }

    /// Estimated token count for current session context (~4 chars per token).
    /// Throttled to at most once per 500ms during streaming.
    var estimatedContextTokens: Int {
        estimatedContextBreakdown.total
    }

    /// Per-category breakdown of estimated context tokens.
    /// During streaming, returns the active snapshot with live output tokens.
    /// Otherwise derives from the cached `ComposedContext` or a preview manifest.
    var estimatedContextBreakdown: ContextBreakdown {
        if let active = budgetTracker.activeBreakdown(
            isActive: isStreaming,
            outputTurn: turns.last
        ) {
            return active
        }

        let effectiveId = agentId ?? Agent.defaultId
        let executionMode = estimatedChatExecutionMode(agentId: effectiveId)

        let (outputTokens, conversationTokens) = transcriptTokenTotals()
        var inputTokens = 0
        if !input.isEmpty { inputTokens += ContextBudgetManager.estimateTokens(for: input) }
        for attachment in pendingAttachments { inputTokens += attachment.estimatedTokens }

        if let ctx = cachedContext {
            return .from(
                context: ctx,
                screenContextTokens: screenContextFreeze.tokens,
                conversationTokens: conversationTokens,
                inputTokens: inputTokens,
                outputTokens: outputTokens
            )
        }

        #if OSAURUS_INTEL
        // No cached context yet (the welcome screen, or a session restored
        // after launch that hasn't sent this run): price what the next send
        // would compose. Stage 5b slice 5: `composePreviewContext` runs the
        // same section and tool gates as `composeChatContext` (persona,
        // folder, discipline, manifest, tools), without memory recall and
        // without opening the agent database (upstream #2306/#2323).
        let preview = SystemPromptComposer.composePreviewContext(
            agentId: effectiveId,
            model: selectedModel,
            // Upstream #2505: tool availability belongs to the active agent.
            toolsDisabled: false,
            projectId: projectId,
            folderContext: folderState.context,
            offerFolderPrompt: canPromptForWorkingFolder
        )
        return .from(
            context: preview,
            screenContextTokens: screenContextFreeze.tokens,
            conversationTokens: conversationTokens,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            fallbackMemoryTokens: cachedMemoryTokens
        )
        #else
        // Mirror what `composeChatContext` will emit on the next send so
        // the welcome-screen popover lists the same sections (Agent Loop,
        // Capability Discovery, Skills, model family, …) instead of the
        // base+sandbox-only stub. Preflight tool delta and Plugin
        // Companions are query-dependent and stay deferred — the
        // auto-mode `Tools` row can under-count by that delta on turn 1.
        let preview = SystemPromptComposer.composePreviewContext(
            agentId: effectiveId,
            executionMode: executionMode,
            model: selectedModel
        )
        return .from(
            manifest: preview.manifest,
            toolTokens: preview.toolTokens,
            memoryTokens: cachedMemoryTokens,
            conversationTokens: conversationTokens,
            inputTokens: inputTokens,
            outputTokens: outputTokens
        )
        #endif
    }

    /// Builds the full user message text, prepending any attached document contents wrapped in XML tags.
    ///
    /// Filenames are reduced to their basename and both the name and the body are
    /// XML-entity-escaped so that a hostile document cannot forge a closing
    /// `</attached_document>` tag or inject bracketed pseudo-tool markers that
    /// would otherwise reach the model as control text.
    static func buildUserMessageText(content: String, attachments: [Attachment]) -> String {
        let docs = attachments.filter(\.isDocument)
        guard !docs.isEmpty else { return content }

        var parts: [String] = []
        for doc in docs {
            if let name = doc.filename, let text = doc.loadDocumentContent() {
                let attributes = attachedDocumentAttributes(for: doc, rawName: name)
                let safeText = xmlEscape(text)
                parts.append("<attached_document \(attributes)>\n\(safeText)\n</attached_document>")
            }
        }

        if !content.isEmpty {
            parts.append(content)
        }

        return parts.joined(separator: "\n\n")
    }

    /// Prepend a user turn's frozen memory / time prefix to its rendered
    /// message (upstream #1798). The prefix already carries its trailing
    /// separator, so this is a pure byte concatenation. Intel difference
    /// (kept from Intel's injector): a message with image or audio parts gets
    /// the block as a leading text part; upstream leaves it without one.
    static func applyingFrozenInjectedPrefix(
        _ prefix: String?,
        to message: ChatMessage
    ) -> ChatMessage {
        guard let prefix, !prefix.isEmpty else { return message }
        return ChatMessage(
            role: message.role,
            content: prefix + (message.content ?? ""),
            tool_calls: message.tool_calls,
            tool_call_id: message.tool_call_id,
            reasoning_content: message.reasoning_content,
            contentParts: message.contentParts.map { [.text(prefix)] + $0 }
        )
    }

    /// Freeze this run's memory and time blocks onto the latest user turn,
    /// once, at send time (upstream #1798, with #2173's time block). From
    /// then on the turn replays the same bytes on every request, in this run
    /// and in later ones, so the provider's prompt cache keeps the whole
    /// earlier exchange (the block used to move to whichever user message
    /// was newest and vanish from the one before). A regenerated turn keeps
    /// its original bytes.
    func freezeInjectedContextOntoLatestUserTurn(
        memorySection: String?, screenContext: String? = nil, automationContext: String? = nil,
        now: Date = Date()
    ) {
        guard let turn = turns.last(where: { $0.role == .user }) else { return }
        guard turn.injectedContextPrefix == nil else { return }
        guard
            let prefix = SystemPromptComposer.composeInjectedUserPrefix(
                memorySection: memorySection,
                screenContext: screenContext,
                automationContext: automationContext,
                timeContext: SystemPromptTemplates.timeContext(now: now, timeZone: .current)
            )
        else { return }
        turn.injectedContextPrefix = prefix
        isDirty = true
    }

    static func buildUserChatMessage(
        content: String,
        attachments: [Attachment],
        supportsImages: Bool,
        supportsAudio: Bool,
        supportsVideo: Bool
    ) -> ChatMessage {
        let messageText = buildUserMessageText(content: content, attachments: attachments)
        let imageData = supportsImages ? attachments.images : []
        let audioPayloads =
            supportsAudio
            ? attachments.compactMap(audioPayload)
            : []
        let audios = audioPayloads.map { (data: $0.data, format: $0.format) }
        let localAudioSamples = audioPayloads.map(\.localSamples)
        let videos: [(data: Data, mimeSubtype: String)] =
            supportsVideo
            ? attachments.compactMap(videoPayload)
            : []

        if !imageData.isEmpty || !audios.isEmpty || !videos.isEmpty {
            return ChatMessage(
                role: "user",
                text: messageText,
                imageData: imageData,
                audios: audios,
                localAudioSamples: localAudioSamples,
                videos: videos
            )
        }

        return ChatMessage(role: "user", content: messageText)
    }

    private static func audioPayload(from attachment: Attachment) -> (
        data: Data,
        format: String,
        localSamples: LocalAudioSamples?
    )? {
        guard attachment.isAudio, let data = attachment.loadAudioData() else { return nil }
        let format = attachment.audioFormat?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return (
            data,
            (format?.isEmpty == false) ? format! : "wav",
            LiveVoiceAudioInputRegistry.shared.samples(for: attachment.id)
        )
    }

    private static func videoPayload(from attachment: Attachment) -> (data: Data, mimeSubtype: String)? {
        guard attachment.isVideo, let data = attachment.loadVideoData() else { return nil }
        return (data, videoMimeSubtype(for: attachment.filename))
    }

    private static func videoMimeSubtype(for filename: String?) -> String {
        let ext = ((filename ?? "") as NSString).pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch ext {
        case "mov", "qt", "quicktime":
            return "quicktime"
        case "m4v":
            return "mp4"
        case "":
            return "mp4"
        default:
            return ext
        }
    }

    private static func escapeAttachmentName(_ raw: String) -> String {
        xmlEscape(normalizedAttachmentName(raw))
    }

    private static func normalizedAttachmentName(_ raw: String) -> String {
        let basename = (raw as NSString).lastPathComponent
        let trimmed = basename.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "attachment" : trimmed
    }

    private static func attachedDocumentAttributes(for attachment: Attachment, rawName: String) -> String {
        var attributes: [(name: String, value: String)] = [
            ("name", normalizedAttachmentName(rawName))
        ]
        if attachment.structuredDocumentMetadata != nil {
            if let summary = attachment.businessDocumentSummary {
                attributes.append(contentsOf: summary.contextAttributes)
            }
        }
        return
            attributes
            .map { "\($0.name)=\"\(xmlEscape($0.value))\"" }
            .joined(separator: " ")
    }

    private static func xmlEscape(_ s: String) -> String {
        s
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Format token count for display (e.g., "1.2K", "15K")
    static func formatTokenCount(_ tokens: Int) -> String {
        if tokens < 1000 {
            return "\(tokens)"
        } else if tokens < 10000 {
            let k = Double(tokens) / 1000.0
            return String(format: "%.1fK", k)
        } else {
            let k = tokens / 1000
            return "\(k)K"
        }
    }

    #if OSAURUS_INTEL
    /// Ask the configured core model (falling back to the active chat model)
    /// for a short title summarizing the first exchange, then apply it. Runs
    /// off the send path; any failure leaves the first-line fallback title.
    private func generateLLMTitle(userText: String, assistantText: String, sessionId: UUID) {
        // A harness agent has no built-in model; without a core model the
        // first-line title stays, and the chat text is not sent to Intel's
        // hard-coded fallback model (upstream #3175 `fallbackModel`).
        if isHarnessAgentActive, ChatConfiguration.shared.coreModelRequestId == nil { return }
        let titleModel =
            ChatConfiguration.shared.coreModelRequestId ?? auxiliaryChatModel ?? "deepseek-flash"
        let engine = chatEngineFactory()
        let req = Self.titleRequest(model: titleModel, userText: userText, assistantText: assistantText)
        print("[ChatSession] generating title via core model '\(titleModel)' for session \(sessionId)")
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await IntelPrivacyWire.asHelper(ofChat: sessionId) {
                    try await ChatEngine.$activityPurpose.withValue("chat_title") {
                        try await engine.completeChat(request: req)
                    }
                }
                let raw = resp.choices.first?.message?.content ?? ""
                let finish = resp.choices.first?.finish_reason ?? "nil"
                // Nil for reasoning, a cut reply or anything else that isn't a
                // title: the first-message title stays.
                let generated = ChatTitleService.title(from: resp)
                print("[ChatSession] title raw='\(raw.prefix(60))' finish=\(finish) cleaned='\(generated ?? "")'")
                // Only apply if we're still on the same session and got a title.
                guard let cleaned = generated, self.sessionId == sessionId else { return }
                self.title = cleaned
                self.save()
                self.onSessionChanged?()
                print("[ChatSession] title applied: '\(cleaned)'")
            } catch {
                print("[ChatSession] LLM title generation failed: \(error.localizedDescription)")
            }
        }
    }

    /// Generate an AI title on demand from the `/title` slash command
    /// (Intel port of upstream 3580502c). Reuses the same CloudChatEngine
    /// call as the automatic path in `generateLLMTitle`, but ignores
    /// `autoGenerateChatTitles` — the user explicitly asked for a rename —
    /// and surfaces the result (or failure) as a toast instead of failing
    /// silently, since the user is waiting on it.
    func generateTitleFromSlashCommand() {
        guard let sid = sessionId,
            let userTurn = turns.first(where: {
                $0.role == .user
                    && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            })
        else {
            ToastManager.shared.infoLocalized(
                "Chat Title",
                message: "Send a message first, then use /title to name the chat."
            )
            return
        }
        let assistantText =
            turns.first(where: {
                $0.role == .assistant
                    && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            })?.content ?? ""
        // Latch so a later clean run completion doesn't auto-title over the
        // name the user just asked for.
        llmTitleAttempted = true

        let titleModel =
            ChatConfiguration.shared.coreModelRequestId ?? auxiliaryChatModel ?? "deepseek-flash"
        let engine = chatEngineFactory()
        let req = Self.titleRequest(
            model: titleModel, userText: userTurn.content, assistantText: assistantText)
        // Loading toast while the model thinks, updated in place to the
        // success/error outcome.
        let toastId = ToastManager.shared.loadingLocalized("Generating Title…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await IntelPrivacyWire.asHelper(ofChat: sid) {
                    try await ChatEngine.$activityPurpose.withValue("chat_title") {
                        try await engine.completeChat(request: req)
                    }
                }
                guard let cleaned = ChatTitleService.title(from: resp) else {
                    ToastManager.shared.update(
                        id: toastId,
                        type: .error,
                        title: L("Chat Title"),
                        message: L("Couldn't generate a title. Check that a model is available and try again.")
                    )
                    return
                }
                ChatSessionsManager.shared.rename(id: sid, title: cleaned)
                if self.sessionId == sid { self.title = cleaned }
                self.onSessionChanged?()
                ToastManager.shared.update(
                    id: toastId,
                    type: .success,
                    title: L("Chat Renamed"),
                    message: cleaned
                )
            } catch {
                ToastManager.shared.update(
                    id: toastId,
                    type: .error,
                    title: L("Chat Title"),
                    message: L("Couldn't generate a title. Check that a model is available and try again.")
                )
            }
        }
    }

    /// A title is a handful of words, but the budget must survive a model that
    /// reasons before answering. Upstream raised it from 24 to 96; the Osaurus
    /// Router hides that reasoning and Intel can't switch it off there (Rosy:
    /// `deepseek-v4-1-flash` spent all 24 tokens and returned no text), so
    /// Intel allows what follow-up suggestions use. It is a cap, not a spend.
    static let titleMaxTokens = 256

    /// The one-shot title request, shared by the automatic path and `/title`.
    /// Thinking is switched off for models that have the option, as upstream.
    static func titleRequest(model: String, userText: String, assistantText: String)
        -> ChatCompletionRequest
    {
        let sys = ChatMessage(
            role: "system",
            content:
                "You write very short chat titles. Reply with ONLY a 3–6 word title in Title "
                + "Case — no quotes, no trailing punctuation, no preamble.")
        let usr = ChatMessage(
            role: "user",
            content:
                "First user message:\n\(userText)\n\nAssistant reply:\n"
                + "\(String(assistantText.prefix(800)))\n\nTitle:")
        var request = ChatCompletionRequest(
            model: model,
            messages: [sys, usr],
            temperature: 0.3,
            max_tokens: titleMaxTokens,
            stream: false,
            top_p: nil,
            frequency_penalty: nil,
            presence_penalty: nil,
            stop: nil,
            n: nil,
            tools: nil,
            tool_choice: nil,
            session_id: nil
        )
        if let stored = ModelProfileRegistry.thinkingStoredOption(for: model, enabled: false) {
            request.modelOptions = [stored.id: stored.value]
        }
        return request
    }
    #endif

    func sendCurrent() {
        guard !isStreaming else { return }
        // The phone is replying in this chat: held until its turns are in
        // (`sendHeldForPhone`), so the two never interleave (upstream).
        if let sessionId, RemoteSessionContinuation.isPhoneReplying(sessionId) {
            enqueueSend(input, attachments: pendingAttachments)
            return
        }
        let text = input
        let attachments = pendingAttachments
        input = ""
        pendingAttachments = []
        send(text, attachments: attachments)
    }

    /// `preservesCancelledMarker` (upstream #2392) distinguishes the user's
    /// Stop, which must leave a record that a run was cancelled, from
    /// programmatic stops (a plugin's soft interrupt) that keep the clean
    /// trim, so no ghost "cancelled" row appears.
    func stop(preservesCancelledMarker: Bool = true) {
        #if OSAURUS_INTEL
        print(
            "[ChatSession] stop() called — isStreaming=\(isStreaming) "
                + "activeRunId=\(String(describing: activeRunId)) sessionId=\(String(describing: sessionId))"
        )
        #endif
        // An automatic compaction cut short by Stop leaves nothing running.
        if compactionTask == nil, compactionState.isRunning { compactionState = .idle }
        stopPreservesCancelledMarker = preservesCancelledMarker
        // Whether a send was in flight, captured before cleanup resets it.
        let hadActiveSend = isStreaming || activeRunId != nil || currentTask != nil
        stopRequested = true
        pendingWorkingFolderContinuation = false
        // Background workers this run launched sit outside the task tree:
        // stop them explicitly before the run's own cancellation.
        interruptBackgroundSpawnsOfCurrentRun()
        // W-computer-use stage 5: Stop ends this chat's Computer Use run at once.
        ComputerUseTeardown.interruptRuns(
            ownedBy: [sessionId?.uuidString, expectedTodoSessionId].compactMap { $0 }
        )
        let task = currentTask
        task?.cancel()
        if let runId = activeRunId {
            finalizeRun(runId: runId, persistConversationArtifacts: false)
        } else {
            completeRunCleanup()
        }
        // A Stop that beats the run's own assistant turn leaves the
        // transcript ending on the user row with no record that a run
        // happened (upstream #2392). Append the cancelled marker after
        // cleanup so the trim can't drop it.
        if preservesCancelledMarker, hadActiveSend, let last = turns.last, last.role == .user {
            let cancelledTurn = ChatTurn(role: .assistant, content: "")
            cancelledTurn.terminalStopReason = "cancelled"
            turns.append(cancelledTurn)
            isDirty = true
            rebuildVisibleBlocks()
        }
    }

    // MARK: - Queued Send (Cursor-style interrupt UX)

    /// Capture the current `input` + `pendingAttachments` + `pendingOneOffSkillId`
    /// into a single-slot pending send and clear the input. No-op if the
    /// payload is empty. Replacing semantics: a second call while a queue
    /// is already pending overwrites it. The transcript is NOT touched at
    /// enqueue time — a text-only payload is injected as a `user` turn at
    /// the next loop iteration boundary (`takeQueuedSteerIfEligible`),
    /// while payloads carrying attachments or a one-off skill materialize
    /// when the run finishes (auto-flush) or via `sendNowInterrupting()`.
    func enqueueSend(_ text: String, attachments: [Attachment]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasContent = !trimmed.isEmpty || !attachments.isEmpty
        guard hasContent else { return }
        queuedSend = QueuedSend(
            text: trimmed,
            attachments: attachments,
            oneOffSkillId: pendingOneOffSkillId
        )
        input = ""
        pendingAttachments = []
        pendingOneOffSkillId = nil
    }

    /// The composer's Send, button or Return. During a run the message is
    /// queued (upstream's composer wiring); `send` refuses while a run is
    /// active, and the composer has already cleared its text by then, so
    /// calling it directly lost the message (Rosy build 98).
    func sendFromComposer(_ text: String) {
        if isStreaming || activeRunId != nil {
            enqueueSend(text, attachments: pendingAttachments)
            return
        }
        let attachments = pendingAttachments
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else { return }
        pendingAttachments = []
        send(text, attachments: attachments)
    }

    /// A message that could not be sent goes back to the composer, which
    /// cleared its text before calling `send`. Deferred so the composer sees
    /// the clear first; anything typed since is kept.
    private func returnToComposer(_ text: String, attachments: [Attachment]) {
        guard !text.isEmpty || !attachments.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.unsentComposerText.isEmpty { self.input = text }
            if self.pendingAttachments.isEmpty { self.pendingAttachments = attachments }
        }
    }

    /// Drop the queued send without dispatching it.
    func cancelQueuedSend() {
        queuedSend = nil
    }

    /// Mid-run steering (upstream `injectQueuedSteerIfEligible`, #1433):
    /// dequeue an eligible queued send so the next tool round carries it, no
    /// Stop required. Only text-only payloads are eligible: attachments and
    /// one-off skills need the full `send(...)` path, so they stay queued for
    /// the run-end flush or Send Now. Intel splits upstream's function: the
    /// engine asks for the text at a round boundary, and the user turn is
    /// recorded when its sentinel arrives (`appendMidRunUserTurn`), after
    /// the round's tool results. Remote steers wait for `W-channels`.
    func takeQueuedSteerIfEligible() -> String? {
        guard let pending = queuedSend,
            pending.attachments.isEmpty,
            pending.oneOffSkillId == nil,
            !pending.text.isEmpty
        else { return nil }
        queuedSend = nil
        return pending.text
    }

    /// Append the queued steer's user turn at an iteration boundary. The tool
    /// loop appends the NEXT iteration's
    /// empty assistant placeholder right after each tool result — before the
    /// driver's `buildMessages` hook injects the steer — so a plain
    /// `turns.append` lands the user turn after that placeholder. The model
    /// then fills the placeholder with its call and the call's result is
    /// appended after the steer, persisting `[assistant(call), user(steer),
    /// tool(result)]` for the rest of the session: the user's instruction
    /// reads as arriving after the model's own call, with the result after
    /// it, on every later iteration and turn. Insert before a trailing empty
    /// placeholder instead; the placeholder object keeps its identity so the
    /// stream still lands in it. Only the iteration-boundary steer uses this:
    /// there the trailing placeholder is guaranteed fresh (no delta has
    /// streamed into it yet). `appendInterruptMessage` stops the run right
    /// after appending and keeps its own shape.
    func appendMidRunUserTurn(_ turn: ChatTurn) {
        if let last = turns.last, Self.isEmptyAssistantPlaceholder(last) {
            turns.insert(turn, at: turns.count - 1)
        } else {
            turns.append(turn)
        }
        isDirty = true
        rebuildVisibleBlocks()
    }

    static func isEmptyAssistantPlaceholder(_ turn: ChatTurn) -> Bool {
        turn.role == .assistant
            && turn.contentIsEmpty
            && turn.thinkingIsEmpty
            && (turn.toolCalls ?? []).isEmpty
    }

    /// Stop the currently streaming run and immediately dispatch the queued
    /// send as a fresh user turn. No-op if nothing is queued. The active
    /// run is finalized synchronously (`stop()` runs through
    /// `finalizeRun → completeRunCleanup`, flipping `isStreaming` to false)
    /// so the follow-up `send(...)` passes the `!isStreaming` guard. The
    /// stored `oneOffSkillId` is re-applied to `pendingOneOffSkillId` so
    /// the skill context attaches to the new turn.
    func sendNowInterrupting() {
        guard let pending = queuedSend else { return }
        queuedSend = nil
        if isStreaming || activeRunId != nil {
            stop()
        }
        if let skillId = pending.oneOffSkillId {
            pendingOneOffSkillId = skillId
        }
        send(pending.text, attachments: pending.attachments)
    }

    /// Appends a `user`-role turn carrying a plugin-supplied interrupt
    /// message. Called by `BackgroundTaskManager.interruptTask` when a
    /// plugin invokes `dispatch_interrupt(taskId, message)` with a
    /// non-empty `message`. The turn lands in the persisted transcript
    /// so the model picks it up on the next completion round.
    func appendInterruptMessage(_ message: String) {
        let turn = ChatTurn(role: .user, content: message)
        turns.append(turn)
        isDirty = true
        rebuildVisibleBlocks()
    }

    func reset() {
        stashDraft()
        stop()
        modelControls = [:]
        lastManualModelSelection = nil
        restoredWindowModelSelection = nil
        turns.removeAll()
        sessionRedactions = [:]
        sessionRedactionOrder = []
        input = ""
        pendingAttachments = []
        pendingOneOffSkillId = nil
        queuedSend = nil
        voiceInputState = .idle
        showVoiceOverlay = false
        // Clear session identity for new chat
        if let prev = sessionId {
            let key = sessionStateKey(prev)
            Task { await SessionToolStateStore.shared.invalidate(key) }
        }
        sessionId = nil
        title = "New Chat"
        llmTitleAttempted = false
        clearFollowUpSuggestions()
        createdAt = Date()
        updatedAt = Date()
        source = .chat
        sourcePluginId = nil
        externalSessionKey = nil
        dispatchTaskId = nil
        archived = false
        pinned = false
        projectId = nil
        conversationSummary = nil
        resetCompactionState()
        screenContextFreeze.reset()
        folderState.clearFolder()
        inheritedFolderRestriction = nil
        applyAgentDefaultFolder()
        isDirty = false

        // Reset agent-loop UI state.
        currentTodo = nil
        lastCompletionSummary = nil
        lastCompletionWasBlocked = false
        promptQueue.drainAll()
        awaitingClarify = nil
        let oldSid = expectedTodoSessionId
        Task { await AgentTodoStore.shared.clear(for: oldSid) }
        // Keep current agentId - don't reset when creating new chat within same agent

        // Clear caches
        blockMemoizer.clear()
        cachedContext = nil
        visibleBlocksStore.blocks = []
        visibleBlocksStore.groupHeaderMap = [:]

        applyEffectiveModel(for: agentId)
        rebuildVisibleBlocks()
        restoreDraft()
    }

    /// Reset for a specific agent
    func reset(for newAgentId: UUID?) {
        // Reset under the OLD agentId so any save() triggered inside
        // stop() → completeRunCleanup() preserves the current session's
        // identity instead of stamping the new agent on it. See #1005.
        reset()
        // reset() brought back the OLD agent's new-chat draft; put it back
        // and pick up the one typed under the incoming agent instead.
        stashDraft()
        input = ""
        agentId = newAgentId
        restoreDraft()
        // reset() opened the OLD agent's default folder; use the new one's.
        applyAgentDefaultFolder()
        // reset() picked a model for the OLD agent; re-resolve for the
        // new one now that turns/sessionId are cleared.
        applyEffectiveModel(for: newAgentId)
        Task { [weak self] in await self?.refreshContextEstimates() }
    }

    /// A fresh, project-less chat opens in its agent's default working
    /// folder (upstream #25). A project's own folder takes over in
    /// `ChatWindowState.startNewChat(in:)`.
    func applyAgentDefaultFolder() {
        guard sessionId == nil, turns.isEmpty, projectId == nil else { return }
        folderState.clearFolder()
        inheritedFolderRestriction = nil
        guard let id = agentId, id != Agent.defaultId,
            let path = AgentManager.shared.agent(for: id)?.workingFolderPath, !path.isEmpty
        else { return }
        folderState.restore(bookmark: nil, path: path)
    }

    // MARK: - Screenshot (upstream /screenshot)

    /// Capture a screenshot from the local `/screenshot` slash command and
    /// append it through the existing artifact-card renderer. This is a
    /// user-initiated UI action, not a model-callable tool surface.
    @MainActor
    func captureScreenshotFromSlashCommand() {
        guard !isStreaming else {
            ToastManager.shared.infoLocalized(
                "Screenshot Deferred",
                message: "Stop the current response before capturing a screenshot."
            )
            return
        }

        if sessionId == nil {
            sessionId = UUID()
            createdAt = Date()
            isDirty = true
        }
        guard let contextId = sessionId?.uuidString else {
            ToastManager.shared.errorLocalized(
                "Screenshot Failed",
                message: "No active chat session is available for storing the screenshot."
            )
            return
        }

        Task { [weak self] in
            do {
                let captured = try await ScreenshotCaptureService.shared.capture(
                    options: ScreenshotCaptureOptions(
                        contextId: contextId,
                        description: "Screenshot captured from chat"
                    )
                )
                await MainActor.run {
                    self?.appendCapturedScreenshotArtifact(captured)
                    ToastManager.shared.successLocalized(
                        "Screenshot Captured",
                        message: "Added the screenshot to this chat."
                    )
                }
            } catch let error as ScreenshotCaptureError {
                await MainActor.run {
                    self?.showScreenshotCaptureError(error)
                }
            } catch {
                await MainActor.run {
                    _ = ToastManager.shared.errorLocalized(
                        "Screenshot Failed",
                        message: "Screenshot capture failed."
                    )
                }
            }
        }
    }

    @MainActor
    private func appendCapturedScreenshotArtifact(_ captured: CapturedScreenshotArtifact) {
        let turn = ChatTurn(role: .assistant, content: "")
        turn.sharedArtifacts = [captured.artifact]
        turn.completedAt = Date()
        turns.append(turn)
        isDirty = true
        rebuildVisibleBlocks()
        save()
    }

    @MainActor
    private func showScreenshotCaptureError(_ error: ScreenshotCaptureError) {
        switch error {
        case .missingScreenRecordingPermission:
            ToastManager.shared.errorLocalized(
                "Screen Recording Required",
                message: "Grant Screen Recording in macOS Privacy & Security, then retry /screenshot."
            )
        case .missingSession:
            ToastManager.shared.errorLocalized(
                "Screenshot Failed",
                message: "No active chat session is available for storing the screenshot."
            )
        case .noDisplay:
            ToastManager.shared.errorLocalized(
                "Screenshot Failed",
                message: "No capturable display is available."
            )
        case .pngEncodingFailed:
            ToastManager.shared.errorLocalized(
                "Screenshot Failed",
                message: "PNG encoding failed."
            )
        case .writeFailed:
            ToastManager.shared.errorLocalized(
                "Screenshot Failed",
                message: "The screenshot was captured but could not be written."
            )
        }
    }

    // MARK: - Context compaction (upstream #136)

    /// Summarize the oldest turns so later requests send the summary instead.
    /// Only on request (a paid cloud call); the visible chat never changes.
    /// Upstream `requestManualCompaction`: runs inline (progress in the
    /// popover and composer) unless no model is known, which opens the
    /// model-picking dialog.
    func compactConversation() {
        // A harness keeps (and compacts) its own context (upstream #3175).
        guard !isHarnessAgentActive, !isStreaming, !compactionState.isRunning else { return }
        guard IntelContextCompaction.effectiveModelIdentifier(fallback: selectedModel) != nil else {
            compactionState = .needsModelSelection
            showCompactionDialog = true
            return
        }
        runCompaction()
    }

    /// Dialog: persist the chosen model, then run (upstream).
    func chooseCompactionModelAndRun(_ identifier: String) {
        IntelContextCompaction.saveConfiguredModel(identifier: identifier)
        runCompaction()
    }

    /// Dialog Retry after a failure (upstream).
    func retryCompaction() {
        guard !compactionState.isRunning else { return }
        runCompaction()
    }

    /// Dialog dismissed. A run in flight keeps going (upstream).
    func cancelCompactionDialog() {
        showCompactionDialog = false
        guard !compactionState.isRunning else { return }
        switch compactionState {
        case .needsModelSelection, .failed: compactionState = .idle
        default: break
        }
    }

    /// Upstream stashes an auto-triggered send behind compaction; Intel
    /// never compacts automatically, so nothing is ever waiting.
    var hasPendingSendAfterCompaction: Bool { false }

    private func resetCompactionState() {
        compactionTask?.cancel()
        compactionTask = nil
        compactionState = .idle
        showCompactionDialog = false
    }

    private func runCompaction() {
        guard !compactionState.isRunning else { return }
        compactionTask?.cancel()
        let snapshot = turns
        let existing = conversationSummary
        let model = IntelContextCompaction.effectiveModelIdentifier(fallback: selectedModel)
        compactionState = .running(.preparing)
        compactionTask = Task { @MainActor [weak self] in
            do {
                let summary = try await IntelContextCompaction.summarize(
                    turns: snapshot, existingSummary: existing, model: model,
                    onPhase: { [weak self] phase in self?.compactionState = .running(phase) })
                guard let self else { return }
                guard !Task.isCancelled else { return }
                // The chat may have changed while the model worked.
                guard IntelContextCompaction.summaryIsValid(summary, for: self.turns) else {
                    self.compactionState = .idle
                    _ = ToastManager.shared.info(
                        L("Compaction skipped"), message: L("The conversation changed while it was being summarized."))
                    return
                }
                self.conversationSummary = summary
                self.isDirty = true
                self.save()
                self.rebuildVisibleBlocks()
                self.compactionState = .completed(savedTokens: summary.savedTokensEstimate)
                // The dialog, when open, reports the outcome itself.
                if !self.showCompactionDialog {
                    _ = ToastManager.shared.success(
                        L("Compacted \(summary.coveredTurnIds.count) earlier messages"),
                        message: L("About \(summary.savedTokensEstimate) tokens freed. The full chat stays visible."))
                }
                await self.refreshContextEstimates()
                self.settleCompactionState()
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.compactionState = .failed(message: error.localizedDescription)
                if !self.showCompactionDialog {
                    _ = ToastManager.shared.error(
                        L("Couldn't compact this chat"), message: error.localizedDescription)
                }
                self.settleCompactionState()
            }
        }
    }

    /// Upstream #3258 (opt-in): the cloud engine compacted its running
    /// history between tool batches. Record a `ConversationSummary` over the
    /// transcript turns before the batch it kept, so the marker shows and
    /// later sends reuse it, and say which model summarised.
    func handleAutoCompaction(_ report: IntelRunCompaction.Report, runId: UUID) {
        guard isRunActive(runId) else { return }
        switch report.kind {
        case .start:
            compactionState = .running(.summarizing)
        case .skipped:
            compactionState = .idle
        case .failed:
            compactionState = .idle
            _ = ToastManager.shared.error(
                L("Automatic compaction failed"),
                message: L("Continuing without compacting: \(report.message)"))
        case .done:
            compactionState = .idle
            let modelName = report.model
            let notice = L("Summarized by \(modelName). About \(report.savedTokens) tokens freed.")
            guard let coveredCount = autoCompactionCoveredCount(report) else {
                // The run's request was compacted but the transcript layout did
                // not line up, so nothing is stored for later sends.
                _ = ToastManager.shared.info(L("Compacted older messages for this run"), message: notice)
                return
            }
            let summary = ConversationSummary(
                summaryText: report.summaryText, coveredTurnIds: turns.prefix(coveredCount).map(\.id),
                modelIdentifier: report.model, savedTokensEstimate: report.savedTokens)
            conversationSummary = summary
            isDirty = true
            save()
            rebuildVisibleBlocks()
            compactionState = .completed(savedTokens: report.savedTokens)
            _ = ToastManager.shared.success(
                L("Compacted \(coveredCount) earlier messages automatically"), message: notice)
            settleCompactionState()
        }
    }

    /// How many leading turns the engine's summary stands in for: those before
    /// the first kept tool batch (or before the trailing placeholder for a
    /// whole-chain cut). Nil when it cannot be matched safely.
    func autoCompactionCoveredCount(_ report: IntelRunCompaction.Report) -> Int? {
        let already = IntelContextCompaction.activeSummary(conversationSummary, for: turns)?.coveredTurnIds.count ?? 0
        let count: Int
        if let keptId = report.firstKeptToolCallId {
            guard let index = turns.firstIndex(where: { turn in
                turn.role == .assistant && turn.toolCalls?.contains { $0.id == keptId } == true
            }) else { return nil }
            count = index
        } else {
            guard let last = turns.last, last.role == .assistant, last.contentIsBlank,
                last.toolCalls?.isEmpty != false
            else { return nil }
            count = turns.count - 1
        }
        guard count > already, count > 0 else { return nil }
        return count
    }

    /// Let transient completed/failed states settle back to idle (upstream),
    /// leaving a failure the dialog is still showing alone.
    private func settleCompactionState() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard let self else { return }
            switch self.compactionState {
            case .completed: self.compactionState = .idle
            case .failed where !self.showCompactionDialog: self.compactionState = .idle
            default: break
            }
        }
    }

    /// Context window used for the compaction suggestion: the model
    /// catalog's value, else Settings › General › Chat › Context Length.
    var compactionContextWindow: Int? {
        // Upstream #3550: lowered by the tighter of the global Context Window
        // Cap and this agent's own cap.
        let agentCap = IntelContextBudget.storedAgentContextLengthCap(for: agentId ?? Agent.defaultId)
        let caps = { (tokens: Int) -> Int in
            IntelContextBudget.applyingContextCaps(
                .init(tokens: tokens, source: .modelCatalog),
                globalCap: ChatConfiguration.shared.contextLengthCap, agentCap: agentCap
            ).tokens
        }
        if let model = selectedModel, let ctx = ModelInfo.load(modelId: model)?.model.contextLength {
            return caps(ctx)
        }
        return ChatConfiguration.shared.contextLength.map(caps)
    }

    /// An older span of the chat can be summarized: the context popover's
    /// "Compact conversation" (upstream `canCompactConversation`).
    var canCompactConversation: Bool {
        guard turns.count >= 2 else { return false }
        return IntelContextCompaction.compactionCutIndex(
            turns: turns,
            existingSummary: IntelContextCompaction.activeSummary(conversationSummary, for: turns)
        ) != nil
    }

    var shouldSuggestCompaction: Bool {
        guard !isStreaming, !isCompacting, turns.count >= 2 else { return false }
        return IntelContextCompaction.shouldSuggest(
            conversationTokens: IntelContextCompaction.conversationTokens(turns: turns, summary: conversationSummary),
            contextWindow: compactionContextWindow,
            turns: turns,
            summary: conversationSummary)
    }

    // MARK: - Composer Drafts

    /// Key under which this session's unsent composer text is remembered
    /// while another chat or agent is shown in its place.
    var draftKey: ChatDraftStore.Key {
        if let sessionId { return .session(sessionId) }
        return .newChat(agentId: agentId)
    }

    /// Remember the current composer text for `draftKey` so it can come
    /// back when the user returns to this chat.
    func stashDraft() {
        ChatDraftStore.shared.stash(unsentComposerText, for: draftKey)
        composerDraft = ""
        composerDraftIsAuthoritative = false
    }

    /// The text the composer currently shows: the keystroke mirror once the
    /// card has typed into it, otherwise the published `input` (including a
    /// programmatic clear).
    var unsentComposerText: String {
        composerDraftIsAuthoritative ? composerDraft : input
    }

    /// Composer callback: record the card's current text without touching
    /// `input`, so a keystroke never re-renders the chat.
    func noteComposerDraft(_ text: String) {
        composerDraft = text
        composerDraftIsAuthoritative = true
    }

    /// Bring `input` up to date with the keystroke mirror so a composer that
    /// remounts rehydrates with the current unsent text.
    func promoteComposerDraft() {
        let text = unsentComposerText
        guard input != text else { return }
        input = text
        composerDraft = text
        composerDraftIsAuthoritative = false
    }

    /// Bring back the composer text remembered for `draftKey`, if any.
    /// Never overwrites text the user has already typed.
    func restoreDraft() {
        guard unsentComposerText.isEmpty,
            let draft = ChatDraftStore.shared.take(for: draftKey)
        else { return }
        input = draft
        composerDraft = draft
        composerDraftIsAuthoritative = false
    }

    /// Invalidate the token cache (called when tools/skills change)
    func invalidateTokenCache() {
        cachedContext = nil
        budgetTracker.clear()
        objectWillChange.send()
    }

    // MARK: - Persistence Methods

    /// Convert current state to persistable data
    func toSessionData() -> ChatSessionData {
        let turnData = turns.map { ChatTurnData(from: $0) }
        return ChatSessionData(
            id: sessionId ?? UUID(),
            title: title,
            createdAt: createdAt,
            updatedAt: updatedAt,
            selectedModel: selectedModel,
            turns: turnData,
            agentId: agentId,
            source: source,
            sourcePluginId: sourcePluginId,
            externalSessionKey: externalSessionKey,
            dispatchTaskId: dispatchTaskId,
            archived: archived,
            pinned: pinned,
            capabilities: SessionCapability.derive(from: turnData),
            folderBookmark: folderState.persistedBookmark,
            folderPath: folderState.persistedPath,
            projectId: projectId,
            conversationSummary: conversationSummary,
            inheritedFolderRestriction: inheritedFolderRestriction,
            modelControls: modelControls.isEmpty ? nil : modelControls
        )
    }

    /// Save current session state
    func save() {
        // Only save if there are turns
        guard !turns.isEmpty else { return }

        // Create session ID if this is a new session
        if sessionId == nil {
            sessionId = UUID()
            createdAt = Date()
            isDirty = true
        }

        // Only update timestamp if content actually changed
        if isDirty {
            updatedAt = Date()
            isDirty = false
        }

        // Auto-generate title from first user message if still default
        if title == "New Chat" {
            let turnData = turns.map { ChatTurnData(from: $0) }
            title = ChatSessionData.generateTitle(from: turnData)
        }

        let data = toSessionData()
        // Persist off the main actor (upstream #1948): serializing a long
        // conversation synchronously here (run teardown calls this) could
        // block past the app-hang watchdog. The session list updates now.
        ChatSessionsManager.shared.saveAsync(data)
        onSessionChanged?()
    }

    /// Load session from persisted data
    func load(from data: ChatSessionData) {
        stashDraft()
        stop()
        // A question card (and its waiting flag) belongs to the chat it was
        // asked in; loading another chat into this session must not carry
        // either over, or the sidebar shows "Needs your input" for a chat
        // with no card (Rosy build 92). Reloading the same chat keeps them.
        if sessionId != data.id {
            promptQueue.drainAll()
            awaitingClarify = nil
        }
        sessionId = data.id
        title = data.title
        // Existing session already has a title — don't regenerate one.
        llmTitleAttempted = true
        // Follow-ups are transient and per-turn; a loaded session starts with none.
        clearFollowUpSuggestions()
        createdAt = data.createdAt
        updatedAt = data.updatedAt
        agentId = data.agentId
        source = data.source
        sourcePluginId = data.sourcePluginId
        externalSessionKey = data.externalSessionKey
        dispatchTaskId = data.dispatchTaskId
        archived = data.archived
        pinned = data.pinned
        projectId = data.projectId
        conversationSummary = data.conversationSummary
        resetCompactionState()
        screenContextFreeze.reset()
        folderState.restore(bookmark: data.folderBookmark, path: data.folderPath)
        inheritedFolderRestriction = data.inheritedFolderRestriction
        modelControls = data.modelControls ?? [:]

        // Restore the persisted model when it's still valid; otherwise
        // fall back to the agent's preferred model. `isLoadingModel`
        // suppresses the auto-persist sink so a load doesn't look like
        // the user just picked a model.
        lastManualModelSelection = nil
        restoredWindowModelSelection = source == .chat ? data.selectedModel : nil
        if let savedModel = data.selectedModel,
            AgentManager.shared.lockedModel(for: data.agentId) == nil,
            pickerItems.contains(where: { $0.id == savedModel })
        {
            isLoadingModel = true
            selectedModel = savedModel
            loadActiveModelOptions(for: selectedModel)
            applyImageModelDefaults(for: selectedModel)
            isLoadingModel = false
        } else {
            applyEffectiveModel(for: data.agentId)
        }

        turns = data.turns.map { ChatTurn(from: $0) }
        voiceInputState = .idle
        showVoiceOverlay = false
        input = ""
        restoreDraft()
        pendingAttachments = []
        isDirty = false  // Fresh load, not dirty
        // Clear caches to force a clean block rebuild for the new session
        blockMemoizer.clear()
        cachedContext = nil
        rebuildVisibleBlocks()

        Task { [weak self] in await self?.refreshContextEstimates() }
    }


    private func refreshMemoryTokens() async {
        let effectiveAgentId = agentId ?? Agent.defaultId
        guard !AgentManager.shared.effectiveMemoryDisabled(for: effectiveAgentId) else {
            if cachedMemoryTokens != 0 {
                cachedMemoryTokens = 0
                objectWillChange.send()
            }
            return
        }
        let context = await MemoryContextAssembler.assembleContext(
            agentId: effectiveAgentId.uuidString,
            config: MemoryConfigurationStore.load()
        )
        let newTokens = ContextBudgetManager.estimateTokens(for: context)
        guard newTokens != cachedMemoryTokens else { return }
        cachedMemoryTokens = newTokens
        objectWillChange.send()
    }

    /// Re-resolve every async input the welcome-screen preview composer
    /// needs. Currently only memory tokens, but kept as a single entry
    /// point so future async preview inputs land in one place instead of
    /// being scattered across the trigger sites (agent change, session
    /// reset, session load, capability config update).
    private func refreshContextEstimates() async {
        await refreshMemoryTokens()
    }

    /// Edit a user message and regenerate from that point
    func editAndRegenerate(turnId: UUID, newContent: String) {
        guard !isPhoneReplyingHere else { return }
        guard let index = turns.firstIndex(where: { $0.id == turnId }) else { return }
        guard turns[index].role == .user else { return }

        // Update the content
        turns[index].content = newContent

        // Remove all turns after this one
        turns = Array(turns.prefix(index + 1))

        // Mark as dirty and save
        isDirty = true
        rebuildVisibleBlocks()
        save()
        send("")  // Empty send to trigger regeneration with existing history
    }

    /// Delete a turn and all subsequent turns
    func deleteTurn(id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns = Array(turns.prefix(index))
        isDirty = true
        rebuildVisibleBlocks()
        save()
    }

    /// Remove a single assistant turn (and the tool turns that belong to it)
    /// while keeping every other turn in the conversation intact. Upstream
    /// c4d9d140.
    ///
    /// Unlike `deleteTurn(id:)`, which truncates from the given turn onward,
    /// this excises just one response. When the assistant turn issued tool
    /// calls, the following `.tool` turns carrying their results are orphaned
    /// the moment the assistant message goes away — a `tool` message with no
    /// preceding `tool_calls` is an invalid request shape that providers
    /// reject — so we drop those paired result turns together. Dropping the
    /// turn from `turns` is enough for both model requests and the context
    /// token estimate to stop counting it, since both derive from `turns`.
    func removeTurn(id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        let turn = turns[index]

        var indicesToRemove = IndexSet(integer: index)

        // Assistant turns that made tool calls own the `.tool` result turns that
        // immediately follow them; those results reference the call ids and must
        // leave with the assistant message so the remaining sequence stays valid.
        if turn.role == .assistant, let calls = turn.toolCalls, !calls.isEmpty {
            let callIds = Set(calls.map { $0.id })
            var cursor = index + 1
            while cursor < turns.count, turns[cursor].role == .tool {
                if let toolCallId = turns[cursor].toolCallId, callIds.contains(toolCallId) {
                    indicesToRemove.insert(cursor)
                }
                cursor += 1
            }
        }

        turns.remove(atOffsets: indicesToRemove)
        isDirty = true
        rebuildVisibleBlocks()
        save()
    }

    /// Remove the whole exchange an assistant turn belongs to: the user turn
    /// that prompted it plus every assistant/tool turn that answered that
    /// prompt. Upstream c4d9d140.
    ///
    /// Deleting an assistant reply on its own strands the user message (the
    /// next request would show an unanswered question the model just
    /// re-answers), so this is the coherent "drop this Q&A and keep the rest"
    /// operation. The exchange is the contiguous run from the nearest preceding
    /// `user` turn up to (but not including) the next `user` turn, which keeps
    /// tool-call/result pairings inside the block intact.
    func removeExchange(anchoredAt id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }

        // Walk back to the user turn that opened this exchange. If there's no
        // preceding user turn (e.g. an unprompted opening assistant message),
        // anchor the block at the turn itself.
        var start = index
        var back = index
        while back >= 0 {
            if turns[back].role == .user {
                start = back
                break
            }
            back -= 1
        }

        // Walk forward to just before the next user turn; everything in between
        // is part of answering the same prompt.
        var end = turns.count - 1
        var forward = index + 1
        while forward < turns.count {
            if turns[forward].role == .user {
                end = forward - 1
                break
            }
            forward += 1
        }

        turns.removeSubrange(start...end)
        isDirty = true
        rebuildVisibleBlocks()
        save()
    }

    /// Regenerate an assistant response (removes it and regenerates)
    func regenerate(turnId: UUID) {
        guard !isPhoneReplyingHere else { return }
        guard let index = turns.firstIndex(where: { $0.id == turnId }) else { return }
        guard turns[index].role == .assistant else { return }

        // Remove this turn and all subsequent turns
        turns = Array(turns.prefix(index))
        isDirty = true
        rebuildVisibleBlocks()

        // Regenerate
        send("")
    }

    // MARK: - Share Artifact Processing

    /// Process share_artifact tool results in chat context.
    /// Uses the shared processing pipeline to copy files, persist to DB,
    /// and enrich the result metadata for ContentBlock display.
    ///
    /// `toolResult` is the new `ToolEnvelope.success` shape whose
    /// `result.text` carries the marker-delimited artifact blob. We
    /// extract the text, run the marker pipeline, and re-wrap the
    /// enriched marker block back into a success envelope. When marker
    /// parsing or file resolution fails we surface a structured
    /// `ToolEnvelope.failure(...)` so the model is told the truth instead
    /// of seeing a bogus "success" envelope.
    private func processShareArtifactResult(
        toolResult: String,
        executionMode: ExecutionMode
    ) -> String {
        Self.processShareArtifactResult(
            toolResult: toolResult, sessionId: sessionId, agentId: agentId, executionMode: executionMode)
    }

    /// Static form for Intel's cloud engine, which runs `share_artifact`
    /// itself (W-tools-misc, 2026-10-11). Same upstream logic.
    static func processShareArtifactResult(
        toolResult: String,
        sessionId: UUID?,
        agentId: UUID?,
        executionMode: ExecutionMode
    ) -> String {
        guard let sessionId else { return toolResult }
        let agentName = SandboxAgentProvisioner.linuxName(
            for: (agentId ?? Agent.defaultId).uuidString
        )

        // Extract the marker block from the envelope. Older shapes (raw
        // marker-only string from before the envelope migration) are
        // accepted too so plugin authors who emit raw markers keep working.
        let markerText: String
        if let payload = ToolEnvelope.successPayload(toolResult) as? [String: Any],
            let text = payload["text"] as? String
        {
            markerText = text
        } else {
            markerText = toolResult
        }

        let outcome = SharedArtifact.processToolResultDetailed(
            markerText,
            contextId: sessionId.uuidString,
            contextType: .chat,
            executionMode: executionMode,
            sandboxAgentName: agentName
        )
        switch outcome {
        case .success(let processed):
            return ToolEnvelope.success(tool: "share_artifact", text: processed.enrichedToolResult)

        case .failure(let reason):
            // Surface a model-readable error per failure mode. Without
            // this differentiation the model just retries the same path
            // (the previous "could not resolve or copy" string was the
            // same envelope for "path rejected", "file missing", and
            // "copy failed" — three very different fixes).
            return Self.shareArtifactFailureEnvelope(
                reason: reason,
                executionMode: executionMode
            )
        }
    }

    /// Translate a `SharedArtifact.ResolutionFailure` into a
    /// `ToolEnvelope.failure` whose `message` tells the model exactly
    /// what went wrong AND what to try next. The "next" hint is keyed on
    /// `executionMode` so sandbox agents get a `sandbox_search_files`
    /// suggestion while folder agents get `file_tree`/`file_search`.
    private static func shareArtifactFailureEnvelope(
        reason: SharedArtifact.ResolutionFailure,
        executionMode: ExecutionMode
    ) -> String {
        let toolName = "share_artifact"
        let listingHint: String
        switch executionMode {
        case .sandbox:
            listingHint =
                "Verify the file with `sandbox_search_files(target=\"files\", pattern=\"<name>\")`, "
                + "or pass `content`+`filename` for inline data."
        case .hostFolder:
            listingHint =
                "Verify the file with `file_tree`/`file_search`, or pass `content`+`filename` "
                + "for inline data."
        case .none:
            listingHint =
                "Pass `content`+`filename` for inline data, or attach a working folder/sandbox first."
        }

        // Local helpers prefix every message with `share_artifact failed: `
        // and fill in the always-the-same `tool` / `retryable` fields, so
        // the per-case branches read at the level of the actual diagnostic.
        func fail(
            _ kind: ToolEnvelope.Kind,
            _ message: String,
            field: String? = nil,
            expected: String? = nil
        ) -> String {
            ToolEnvelope.failure(
                kind: kind,
                message: "share_artifact failed: \(message)",
                field: field,
                expected: expected,
                tool: toolName,
                retryable: true
            )
        }

        switch reason {
        case .markersMissing:
            return fail(
                .executionError,
                "marker block missing from tool result. This is a tool-runtime bug — "
                    + "retry once; if it persists, share the content inline."
            )
        case .noContentOrPath:
            return fail(
                .invalidArgs,
                "neither `path` nor `content` was provided. Pass an existing file path, "
                    + "or `content`+`filename` for inline text."
            )
        case .destinationRejected(let filename):
            return fail(
                .invalidArgs,
                "filename `\(filename)` was rejected (would escape the artifacts directory). "
                    + "Pass a plain basename like `report.md`.",
                field: "filename",
                expected: "single-segment filename without `..` or absolute path"
            )
        case .pathRejected(let path):
            return fail(
                .invalidArgs,
                "path `\(path)` was rejected (escapes the trusted root, is an unrelated absolute "
                    + "path, or contains traversal). \(listingHint)",
                field: "path",
                expected: "path under the agent home / working folder"
            )
        case .fileNotFound(let path, let searchedLocations):
            let searchedSummary =
                searchedLocations.isEmpty
                ? "(no candidates resolved)"
                : searchedLocations.joined(separator: ", ")
            return fail(
                .executionError,
                "file not found for `\(path)`. Searched: \(searchedSummary). \(listingHint)"
            )
        case .copyFailed(let source, let detail):
            return fail(
                .executionError,
                "copy from `\(source)` to artifacts dir threw: \(detail). "
                    + "Retry once; if it persists, share the content inline."
            )
        }
    }

    private struct RunContext {
        let hasContent: Bool
        let userContent: String
        let memoryAgentId: String
        let memoryConversationId: String
        /// Project this chat belongs to, if any — captured at run-start
        /// alongside the other memory fields so the completion handler
        /// (which may run detached, off the main actor) doesn't need to
        /// touch `@Published var projectId` itself. Threading this through
        /// (rather than overwriting `memoryAgentId`) keeps the existing
        /// per-agent memory-toggle check below untouched: writes route to
        /// the project namespace additively, they don't replace the
        /// agent's own.
        let projectId: UUID?
        /// The session's source, captured at run start (upstream): a
        /// `.delegation` run buffers its turn with delegated provenance so
        /// the orchestrating agent's instructions never write the user's
        /// identity into the target agent's memory.
        let memorySource: SessionSource
        /// True for a helper report the host sent as the user turn
        /// (`SubagentReportBack`): host text, not the user's words, so it is
        /// not buffered into memory.
        var userContentIsHostAuthored = false
    }

    func isRunActive(_ runId: UUID) -> Bool {
        activeRunId == runId && !Task.isCancelled
    }

    /// Push the rolling-rate's current value onto the live `ChatTurn` field
    /// at ~5Hz so the UI tok/s display ramps smoothly during streaming.
    /// Throttled because text streams can produce 100+ deltas/sec — every
    /// SwiftUI re-render of the stats cell costs an animation tick, and at
    /// full rate that swamps the MainActor on smaller responses. The
    /// chosen 0.18s cadence (~5.5Hz) matches the existing tool-arg rebuild
    /// throttle (line ~1199) for visual consistency. Skips the update when
    /// the rolling rate is still in warm-up (`currentRate` returns nil) so
    /// the cell shows nothing until the steady-state read is meaningful —
    /// avoids the prior "shows 12 tok/s for the first half-second then
    /// jumps to 60 tok/s" jitter users complained about.
    func refreshLiveRate(
        rolling: inout RollingTokenRate,
        lastRefreshAt: inout Date,
        now: Date,
        turn: ChatTurn
    ) {
        guard now.timeIntervalSince(lastRefreshAt) >= 0.18 else { return }
        guard let rate = rolling.currentRate(at: now) else { return }
        lastRefreshAt = now
        turn.generationTokensPerSecond = rate
        // Don't bump generationTokenCount here — vmlx's authoritative count
        // arrives in the StreamingStatsHint sentinel and would be overwritten
        // by an estimate. Final stamp uses rolling.totalTokens only as a
        // last-resort fallback when the sentinel never fires.
    }

    private func trimTrailingEmptyAssistantTurn() {
        if let lastTurn = turns.last,
            lastTurn.role == .assistant,
            lastTurn.contentIsBlank,
            lastTurn.toolCalls == nil,
            !lastTurn.hasRenderableThinking,
            lastTurn.generationTokenCount == nil,
            lastTurn.generationTokensPerSecond == nil,
            // Never drop a turn the router billed — even a zero-output charge
            // must stay so the user sees the "you were charged" notice instead
            // of a silent gap (upstream).
            lastTurn.routerBilling == nil,
            // Never drop a turn carrying a terminal stop reason (upstream
            // #2392): a Stop before the first delta leaves the turn blank and
            // stat-less, but `finalizeRun` already stamped it `cancelled`.
            // Programmatic stops opt back into the clean trim.
            lastTurn.terminalStopReason == nil || !stopPreservesCancelledMarker
        {
            turns.removeLast()
        }
        stopPreservesCancelledMarker = true
    }

    /// Stamp an Osaurus Router billing event onto an assistant turn. Adopts the
    /// server-authoritative output-token count so the turn carries accurate
    /// stats and is preserved through run cleanup, and writes a durable,
    /// metadata-only ledger row the instant the charge lands (outcome is
    /// finalized at `completeRunCleanup`). Two-phase write = correct on crash.
    /// (Upstream.)
    private func recordRouterBilling(_ billing: RouterBillingSummary, on turn: ChatTurn) {
        turn.routerBilling = billing
        if billing.outputTokens > 0 {
            turn.generationTokenCount = billing.outputTokens
        }
        if let entryId = RouterBillingLedger.shared.record(
            summary: billing,
            sessionId: sessionId,
            turnId: turn.id,
            model: selectedModel,
            outcome: .pending
        ) {
            turn.billingEntryIds.insert(entryId)
        }
    }

    /// Classify how a completed assistant turn ultimately rendered. The same
    /// classification drives both the chat UI (keep + notice vs. trim) and the
    /// ledger's finalized outcome, so support sees exactly what the user saw.
    private func classifyBillingOutcome(for turn: ChatTurn) -> RouterBillingOutcome {
        RouterBillingOutcome.classify(
            hasVisibleText: !turn.visibleContent
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            hasToolCalls: !(turn.toolCalls?.isEmpty ?? true),
            hasReasoning: turn.hasRenderableThinking,
            wasCancelled: stopRequested,
            hadError: lastStreamError != nil
        )
    }

    /// Backfill the rendered outcome onto each billed turn's ledger rows. Called
    /// once per run at cleanup. Idempotent; reloaded turns have no transient
    /// entry ids and are skipped since their rows were finalized live.
    private func finalizeRouterBillingOutcomes() {
        for turn in turns where turn.role == .assistant {
            for entryId in turn.billingEntryIds {
                RouterBillingLedger.shared.finalizeOutcome(
                    entryId: entryId,
                    outcome: classifyBillingOutcome(for: turn)
                )
            }
            turn.billingEntryIds.removeAll()
        }
    }

    private func consolidateAssistantTurns() {
        for turn in turns where turn.role == .assistant {
            turn.consolidateContent()
        }
    }

    private func beginRun(_ runId: UUID, context: RunContext) {
        delegatedToolFailure.begin(runID: runId)
        activeRunId = runId
        activeRunContext = context
    }

    /// Best-effort estimate of the execution mode the next send will use.
    /// Prefers the registry's actual registered state (matches what
    /// `prepareChatExecutionMode` would resolve) so the token-budget preview
    /// doesn't disagree with the prompt that's actually sent. Falls back to
    /// the autonomous flag when sandbox tools have not yet been registered
    /// (first send of a session before any tool call has provisioned the
    /// container). When the user has a host folder mounted but sandbox is
    /// off, that wins — folder tools must enter the schema or
    /// `excludedToolNames(.none)` will hide them entirely.
    private func estimatedChatExecutionMode(agentId: UUID) -> ExecutionMode {
        let folder = folderState.context
        let autonomous = AgentManager.shared.effectiveAutonomousExec(for: agentId)?.enabled == true
        let resolved = ToolRegistry.shared.resolveExecutionMode(
            folderContext: folder,
            autonomousEnabled: autonomous
        )
        // Optimistic estimate: when autonomous is on but sandbox tools haven't
        // registered yet, report `.sandbox` so the budget preview matches what
        // the next send will most likely produce after `registerTools` runs.
        if autonomous && resolved.usesSandboxTools == false { return .sandbox }
        return resolved
    }

    private func completeRunCleanup() {
        // Before the trim and the save below: a Stop lands between two beats
        // of the reply, with the newest text still on its way to the turn.
        liveStreamProcessor?.finishImmediately()
        liveStreamProcessor = nil
        currentTask = nil
        isStreaming = false
        // The run ended; background workers it launched now outlive it on
        // purpose (they report back later) and stop only from Activity
        // (upstream, W-subagents stage 6).
        backgroundSpawnCallIdsThisRun.removeAll()
        // Sandbox background processes (W-seatbelt-sandbox stage 4) never
        // outlive the run that started them. A brand-new chat has no session
        // id yet while its first tools run, so both owner keys are stopped.
        let sandboxJobOwners = [sessionId?.uuidString, "chatwindow-\(ObjectIdentifier(self).hashValue)"]
            .compactMap { $0 }
        Task {
            for owner in sandboxJobOwners { await SandboxBackgroundJobs.shared.stopRun(owner: owner) }
        }
        budgetTracker.clear()
        ServerController.signalGenerationEnd()
        // Finalize ledger outcomes before trimming so the classification sees
        // the run's turns intact (the trim guard already preserves billed ones).
        finalizeRouterBillingOutcomes()
        // A Stop (or error) mid-tool must leave the call answered, or the next
        // send makes the model run it again. Not on a clean finish.
        if stopRequested || lastStreamError != nil {
            Self.closeUnfinishedToolCalls(in: &turns, cancelledByUser: stopRequested)
        }
        trimTrailingEmptyAssistantTurn()
        consolidateAssistantTurns()
        rebuildVisibleBlocks()
        save()
        // INVARIANT (upstream #3275): follow-up suggestions appear only once the
        // agent is truly done with the user's request. When
        // `prompt_working_folder` attached a folder, this same cleanup starts a
        // host continuation run below, and generating here would render the
        // "Follow up" rows mid-turn. Do not reorder after the continuation
        // without an equivalent check. The apply-time guard inside
        // `maybeGenerateFollowUps` is the second line of defense.
        if !pendingWorkingFolderContinuation {
            maybeGenerateFollowUps()
        }
        flushQueuedSendIfEligible()
        continueAfterWorkingFolderAttachIfEligible()
    }

    /// Auto-continue after a mid-run `prompt_working_folder` pick (upstream
    /// #2918). Runs after the queued-send flush: a message the user queued
    /// while the picker was up already carries the chat forward (and `send`
    /// clears the flag). Stopped or errored runs leave the transcript as is;
    /// the folder stays attached and the user decides what happens next.
    private func continueAfterWorkingFolderAttachIfEligible() {
        guard pendingWorkingFolderContinuation else { return }
        pendingWorkingFolderContinuation = false
        guard !stopRequested, lastStreamError == nil else { return }
        guard activeRunId == nil, !isStreaming else { return }
        guard folderState.hasActiveFolder else { return }
        send("")
    }

    /// The paired phone is replying in this chat. Intel's Regenerate and
    /// Edit cut the transcript before sending, and a held regeneration would
    /// leave it cut, so they wait for the phone instead (upstream rolls the
    /// cut back).
    private var isPhoneReplyingHere: Bool {
        sessionId.map(RemoteSessionContinuation.isPhoneReplying) ?? false
    }

    /// The phone's run in this chat ended and its turns are in: the send held
    /// for it goes now (see `RemoteSessionContinuation.isPhoneReplying`).
    func sendHeldForPhone() {
        guard !isStreaming, activeRunId == nil, let pending = queuedSend else { return }
        queuedSend = nil
        if let skillId = pending.oneOffSkillId {
            pendingOneOffSkillId = skillId
        }
        send(pending.text, attachments: pending.attachments)
    }

    /// Dispatch any queued send when the run ended naturally (no `stop()`
    /// in-flight, no streaming error). Cancelled or errored runs leave the
    /// queue in place so the user can re-decide via the chip or Send Now.
    /// Called from `completeRunCleanup` after state has been finalized.
    private func flushQueuedSendIfEligible() {
        guard !stopRequested, lastStreamError == nil else { return }
        guard let pending = queuedSend else { return }
        queuedSend = nil
        if let skillId = pending.oneOffSkillId {
            pendingOneOffSkillId = skillId
        }
        send(pending.text, attachments: pending.attachments)
    }

    /// Reused across runs so we don't pay the ICU date-symbol allocation that a
    /// fresh `ISO8601DateFormatter` (or the `ISO8601DateFormatter.string` static)
    /// triggers on every finalize. The time zone is reapplied per use.
    private static let sessionDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withDashSeparatorInDate]
        return formatter
    }()

    private func finalizeRun(runId: UUID?, persistConversationArtifacts: Bool) {
        guard let runId, activeRunId == runId else {
            if activeRunId == nil, isStreaming {
                completeRunCleanup()
            }
            return
        }

        delegatedToolFailure.finish(runID: runId)
        let context = activeRunContext
        // Upstream #2388: a user Stop is recorded as `cancelled` on the turn
        // it interrupted, so the saved transcript doesn't read as a reply
        // that finished on its own.
        // Intel: only the reply to the latest user message — a Stop before
        // this run appended its turn must not re-stamp the previous,
        // completed reply (`stop()` appends the marker for that case).
        if stopRequested, let lastAssistant = turns.lastIndex(where: { $0.role == .assistant }),
            lastAssistant > (turns.lastIndex(where: { $0.role == .user }) ?? -1)
        {
            if turns[lastAssistant].terminalStopReason == nil
                || turns[lastAssistant].terminalStopReason == "stop"
            {
                turns[lastAssistant].terminalStopReason = "cancelled"
            }
        }
        activeRunId = nil
        activeRunContext = nil

        // Snapshot "this was the first exchange" BEFORE completeRunCleanup(),
        // which — via flushQueuedSendIfEligible() — may synchronously append
        // a second `.user` turn right here if the user queued a follow-up
        // message while this run was still streaming. That auto-flushed
        // turn belongs to the NEXT run, not this one; counting it here made
        // the `== 1` check below fail for the run that actually just
        // finished its first exchange, and since `llmTitleAttempted` is only
        // ever set true inside that (now permanently unreachable) guard,
        // auto-titling silently never fired again for the rest of the
        // session. Anything queued lands strictly after the assistant turn
        // this run just completed, so it can't affect which assistant turn
        // `turns.last(where: role == .assistant)` finds below.
        let isFirstUserExchange = turns.filter { $0.role == .user }.count == 1

        completeRunCleanup()

        guard persistConversationArtifacts, let context else { return }

        if let lastAssistant = turns.last(where: { $0.role == .assistant }),
            !lastAssistant.contentIsBlank || lastAssistant.hasRenderableThinking
        {
            lastCompletedAssistantTurnId = lastAssistant.id
        }

        let assistantContent = turns.last(where: { $0.role == .assistant })?.content

        #if OSAURUS_INTEL
        // Smart title from the core model after the first exchange. Upstream
        // never had model-generated titles (first-line only); this adds them
        // on Intel. One-shot, async, non-blocking; first-line title stays as
        // the fallback if the model call fails. Gated by
        // `ChatConfiguration.autoGenerateChatTitles` (upstream 5bb946f7's
        // opt-out toggle in Settings → Chat), default-on to preserve
        // pre-existing behavior.
        if ChatConfiguration.shared.autoGenerateChatTitles,
            let sid = sessionId, !llmTitleAttempted,
            isFirstUserExchange,
            let assistant = assistantContent, !assistant.isEmpty
        {
            llmTitleAttempted = true
            generateLLMTitle(
                userText: context.userContent, assistantText: assistant, sessionId: sid)
        }
        // Opt-in description backfill after a clean run (upstream trigger;
        // no-op unless Settings › Chat › "Fill in missing agent descriptions").
        AgentDescriptionBackfill.shared.scheduleAll()
        #endif

        let agentUUID = UUID(uuidString: context.memoryAgentId) ?? Agent.defaultId
        let memoryOff = AgentManager.shared.effectiveMemoryDisabled(for: agentUUID)

        if (!memoryOff || context.projectId != nil), context.hasContent, let sid = sessionId {
            let convId = sid.uuidString
            let aid = context.memoryAgentId
            let chunkIdx = turns.count
            let userChunkIndex = chunkIdx - 1
            let conversationTitle = title
            // A delegated task is remembered without its contract (#3974).
            let userContent = DispatchEnvelope.withoutDelegationContract(context.userContent)
            let userTokenCount = TokenEstimator.estimate(userContent)

            // Move the SQL insert + Vectura indexing off the main
            // actor. Previously `db.insertTranscriptTurn` was called
            // synchronously here (against the database's serial
            // queue), which blocked the chat view's main-thread
            // post-stream cleanup. The companion Vectura calls were
            // already detached.
            Task.detached {
                let db = MemoryDatabase.shared
                if !memoryOff {
                    do {
                        try db.insertTranscriptTurn(
                            agentId: aid,
                            conversationId: convId,
                            chunkIndex: userChunkIndex,
                            role: "user",
                            content: userContent,
                            tokenCount: userTokenCount,
                            title: conversationTitle
                        )
                    } catch {
                        MemoryLogger.database.warning("Failed to insert user transcript turn: \(error)")
                    }
                    let userTurn = TranscriptTurn(
                        conversationId: convId,
                        chunkIndex: userChunkIndex,
                        role: "user",
                        content: userContent,
                        tokenCount: userTokenCount,
                        agentId: aid
                    )
                    await MemorySearchService.shared.indexTranscriptTurn(userTurn)
                }
                // Project memory (Phase 5): additively mirror the same turn
                // into the project's shared namespace, on top of the
                // agent-namespace write above.
                if let projectId = context.projectId {
                    await MemoryService.shared.mirrorTranscriptToProject(
                        projectId: projectId,
                        conversationId: convId,
                        chunkIndex: userChunkIndex,
                        role: "user",
                        content: userContent,
                        tokenCount: userTokenCount,
                        title: conversationTitle
                    )
                }
                await MemoryService.shared.removeTranscriptIfDeleted(chat: convId)
            }

            if let assistantContent, !assistantContent.isEmpty {
                let assistantTokenCount = TokenEstimator.estimate(assistantContent)
                Task.detached {
                    let db = MemoryDatabase.shared
                    if !memoryOff {
                        do {
                            try db.insertTranscriptTurn(
                                agentId: aid,
                                conversationId: convId,
                                chunkIndex: chunkIdx,
                                role: "assistant",
                                content: assistantContent,
                                tokenCount: assistantTokenCount,
                                title: conversationTitle
                            )
                        } catch {
                            MemoryLogger.database.warning("Failed to insert assistant transcript turn: \(error)")
                        }
                        let assistantTurn = TranscriptTurn(
                            conversationId: convId,
                            chunkIndex: chunkIdx,
                            role: "assistant",
                            content: assistantContent,
                            tokenCount: assistantTokenCount,
                            agentId: aid
                        )
                        await MemorySearchService.shared.indexTranscriptTurn(assistantTurn)
                    }
                    if let projectId = context.projectId {
                        await MemoryService.shared.mirrorTranscriptToProject(
                            projectId: projectId,
                            conversationId: convId,
                            chunkIndex: chunkIdx,
                            role: "assistant",
                            content: assistantContent,
                            tokenCount: assistantTokenCount,
                            title: conversationTitle
                        )
                    }
                    await MemoryService.shared.removeTranscriptIfDeleted(chat: convId)
                }
            }
        }

        if (!memoryOff || context.projectId != nil), context.hasContent, !context.userContentIsHostAuthored {
            let formatter = Self.sessionDateFormatter
            formatter.timeZone = .current
            let today = formatter.string(from: Date())
            Task.detached {
                await MemoryService.shared.bufferTurn(
                    userMessage: DispatchEnvelope.withoutDelegationContract(context.userContent),
                    assistantMessage: assistantContent,
                    agentId: context.memoryAgentId,
                    conversationId: context.memoryConversationId,
                    sessionDate: today,
                    projectId: context.projectId,
                    personalMemoryEnabled: !memoryOff,
                    provenance: context.memorySource == .delegation ? .delegated : .user
                )
            }
        }
    }

    /// Resolve the execution mode for the next send. When sandbox is on we
    /// `await registerTools` so the registry reflects the post-provision
    /// state before `resolveExecutionMode` reads it. The single resolver on
    /// `ToolRegistry` then applies the priority rule (sandbox > folder >
    /// none) and decides whether sandbox tools actually came online.
    func prepareChatExecutionMode(agentId: UUID) async -> ExecutionMode {
        let autonomous = AgentManager.shared.effectiveAutonomousExec(for: agentId)?.enabled == true
        if autonomous {
            await SandboxToolRegistrar.shared.registerTools(for: agentId)
        }
        return ToolRegistry.shared.resolveExecutionMode(
            folderContext: folderState.context,
            autonomousEnabled: autonomous
        )
    }

    // MARK: - Private Helpers

    /// The processor of the reply streaming now.
    private weak var liveStreamProcessor: StreamingDeltaProcessor?

    /// Processes the streaming delta loop from the chat engine, updating the given
    /// assistant turn and UI state. Returns any parsed tool invocations and the
    /// final updated assistant turn.
    private func processStreamDeltas(
        stream: AsyncThrowingStream<String, Error>,
        assistantTurn: ChatTurn,
        runId: UUID,
        streamStartTime: Date,
        ttftTrace: TTFTTrace?,
        selectedModel: String?
    ) async throws -> (invocations: [ServiceToolInvocation], finalTurn: ChatTurn) {
        var currentTurn = assistantTurn
        // A turn that ends while still reasoning gets its duration too
        // (upstream #1259).
        defer { currentTurn.finalizeThinkingDuration() }
        var uiDeltaCount = 0
        var firstDeltaTime: Date?
        // Throttle key for streaming tool-call argument rebuilds.
        var lastToolArgRebuildAt: Date = .distantPast
        // Throttle key to ensure the MainActor runloop gets a turn
        // to render SwiftUI updates even if the AsyncStream buffer
        // is saturated by a fast producer.
        var lastRunloopYieldAt: Date = .distantPast

        // Rolling tok/s estimator. Replaces the previous "single-final-
        // average" pattern that produced two visible artefacts:
        //
        //   1. Short responses appeared slow because the average included
        //      first-token latency + reasoning-parser stamp resolution
        //      (model warmup costs amortised over only ~100 tokens).
        //   2. Reasoning ON vs reasoning OFF on the same model showed
        //      noticeably different numbers — same decode rate, but the
        //      reasoning preamble's higher token count diluted setup costs
        //      so the AVERAGE looked higher with thinking on.
        //
        // The rolling rate skips a brief warm-up window then reports the
        // sliding-window decode rate (steady-state). It counts content,
        // reasoning, and tool-arg tokens uniformly so the visible value is
        // invariant across {thinking on/off, tools yes/no, local/remote}.
        // See `RollingTokenRate` doc for the window-choice rationale.
        var rollingRate = RollingTokenRate()
        // Throttle UI updates of the live rolling rate. The stream may
        // produce 100+ deltas/sec; clamping rate refreshes to ~5Hz keeps
        // SwiftUI repaints cheap without losing visible smoothness.
        var lastRateRefreshAt: Date = .distantPast

        // Reasoning text arrives as `StreamingReasoningHint` sentinel deltas
        // emitted by `GenerationEventMapper` (local MLX) or
        // `RemoteProviderService` (remote providers). The processor's
        // `receiveReasoning` routes it into the Think panel.
        var processor = StreamingDeltaProcessor(turn: currentTurn) { [weak self] in
            self?.rebuildVisibleBlocks()
        }
        liveStreamProcessor = processor
        // A thrown error or a cancel leaves text received within the last
        // beat: hand it over before anyone writes after it.
        defer { processor.finishImmediately() }

        // The engine surfaces parsed tool calls by *throwing* a
        // `ServiceToolInvocation` (or `ServiceToolInvocations`) at end-of-
        // stream. Catch them so this function can return them as data —
        // letting the throw escape would surface as an "Error: …
        // ServiceToolInvocation error 1" string in the UI.
        var capturedInvocations: [ServiceToolInvocation] = []

        debugLog("send: got stream, entering delta loop")
        do {
            for try await delta in stream {
                // Text deltas are stream progress; tool hints (`\u{FFFE}`
                // envelopes: a call starting or finishing) are discrete.
                noteRunProgress(delta.first == "\u{FFFE}" ? .discrete : .stream)
                if !isRunActive(runId) {
                    await processor.finalize()
                    return ([], currentTurn)
                }
                // Server-side tool call complete: add the call card + result turn to the chat log
                if let done = StreamingToolHint.decodeDone(delta) {
                    await processor.finalize()
                    let call = ToolCall(
                        id: done.callId,
                        type: "function",
                        function: ToolCallFunction(name: done.name, arguments: done.arguments)
                    )
                    currentTurn.pendingToolName = nil
                    currentTurn.clearPendingToolArgs()
                    if currentTurn.toolCalls == nil { currentTurn.toolCalls = [] }
                    currentTurn.toolCalls!.append(call)
                    // Duration spans detect → result (upstream #1259).
                    currentTurn.markToolCallStarted(done.callId)
                    currentTurn.setToolResult(done.result, for: done.callId)
                    // A background worker outlives this tool call in an
                    // unstructured task; remember it so a Stop on THIS run
                    // can reach it (`stop()`).
                    if done.name == SubagentCapabilityRegistry.spawnAgentToolName,
                        SubagentSession.isBackgroundAck(done.result)
                    {
                        backgroundSpawnCallIdsThisRun.append(done.callId)
                    }
                    let toolTurn = ChatTurn(role: .tool, content: done.result)
                    toolTurn.toolCallId = done.callId
                    let newAssistantTurn = ChatTurn(role: .assistant, content: "")
                    turns.append(contentsOf: [toolTurn, newAssistantTurn])
                    handleRunEndingToolResult(name: done.name, arguments: done.arguments, result: done.result)
                    currentTurn = newAssistantTurn
                    processor = StreamingDeltaProcessor(
                        turn: newAssistantTurn
                    ) { [weak self] in self?.rebuildVisibleBlocks() }
                    liveStreamProcessor = processor
                    rebuildVisibleBlocks()
                    continue
                }
                // Upstream #3258 (opt-in): the engine compacted its history
                // between tool batches, or tried to.
                if let report = StreamingCompactionHint.decode(delta) {
                    await processor.finalize()
                    handleAutoCompaction(report, runId: runId)
                    continue
                }
                // Upstream's mid-run steer (#1433): the engine took the
                // queued text at a round boundary; record it after the
                // round's tool results, before the fresh placeholder (#2653).
                if let steer = StreamingSteerHint.decode(delta) {
                    await processor.finalize()
                    appendMidRunUserTurn(ChatTurn(role: .user, content: steer))
                    continue
                }
                // Upstream `prepareGroundedClaimRetry`: the ungrounded answer
                // stays visible but leaves model history; the corrected one
                // streams into a fresh assistant turn.
                if StreamingGroundedRetryHint.isRetry(delta) {
                    await processor.finalize()
                    currentTurn.modelContextExcluded = true
                    let retryTurn = ChatTurn(role: .assistant, content: "")
                    turns.append(retryTurn)
                    currentTurn = retryTurn
                    processor = StreamingDeltaProcessor(
                        turn: retryTurn
                    ) { [weak self] in self?.rebuildVisibleBlocks() }
                    liveStreamProcessor = processor
                    rebuildVisibleBlocks()
                    continue
                }
                // Upstream `emitToolRejectionText`: a refused tool call ended the
                // run; close the turn visibly instead of leaving a blank bubble.
                // Upstream `recordTerminalToolRejection`: keep the typed refusal
                // for a delegated parent (`DelegatedToolFailureState`).
                if let envelope = StreamingRunEndHint.decodeToolRejectionEnvelope(delta) {
                    delegatedToolFailure.record(envelope, runID: runId)
                    continue
                }
                if let rejectionText = StreamingRunEndHint.decodeToolRejected(delta) {
                    await processor.finalize()
                    currentTurn.pendingToolName = nil
                    currentTurn.clearPendingToolArgs()
                    let separator = currentTurn.contentIsEmpty ? "" : "\n\n"
                    currentTurn.appendContentAndNotify(separator + rejectionText)
                    runEndToolRejected = true
                    rebuildVisibleBlocks()
                    continue
                }
                if let notice = StreamingRunEndHint.decodeWrapUp(delta) {
                    runEndWrapUpNotice = notice
                    continue
                }
                if let toolName = StreamingToolHint.decode(delta) {
                    currentTurn.pendingToolName = toolName.isEmpty ? nil : toolName
                    // An empty name drops a half-built card (a tool call the
                    // output limit cut short, retried by the engine).
                    if toolName.isEmpty { currentTurn.clearPendingToolArgs() }
                    rebuildVisibleBlocks()
                    continue
                }
                if let argFragment = StreamingToolHint.decodeArgs(delta) {
                    currentTurn.appendToolArgFragment(argFragment)
                    // Always rebuild for the first few fragments so the chip
                    // appears immediately; afterwards cap at ~12 rebuilds/sec
                    // so the table stays responsive during long arg streams
                    // without hiding chunky provider deltas.
                    let count = currentTurn.pendingToolArgFragmentCount
                    let now = Date()
                    if count <= 3 || now.timeIntervalSince(lastToolArgRebuildAt) >= 0.08 {
                        lastToolArgRebuildAt = now
                        rebuildVisibleBlocks()
                    }
                } else if let stats = StreamingStatsHint.decode(delta) {
                    // Final stats from vmlx — captured for the post-loop
                    // stamp. We DELIBERATELY do NOT overwrite the rolling
                    // rate here: vmlx's `tokensPerSecond` is the full-
                    // generation average, which has the same first-token-
                    // amortisation problem the rolling rate was added to
                    // fix. The rolling rate's steady-state value is used
                    // for the visible bubble after the stream ends; vmlx's
                    // tokenCount is preserved as the authoritative count.
                    currentTurn.generationTokenCount = stats.tokenCount
                    // Vmlx tells us the model never closed `</think>` before
                    // EOS / max_tokens. Persist on the turn so the bubble
                    // renderer can surface a one-line banner suggesting
                    // the user toggle Disable Thinking for this prompt class.
                    currentTurn.unclosedReasoning = stats.unclosedReasoning
                } else if let billing = StreamingBillingHint.decode(delta) {
                    // Osaurus Router billed this turn (upstream). Stamp it so
                    // the run can't silently drop a billed-but-empty turn and
                    // so the bubble can explain the charge; never shown as text.
                    recordRouterBilling(billing, on: currentTurn)
                } else if let block = StreamingAnthropicThinkingHint.decode(delta) {
                    // A signed thinking block: not visible text. Keep it on
                    // the turn so the next request replays it.
                    currentTurn.anthropicThinkingBlocks.append(block)
                } else if let reasoning = StreamingReasoningHint.decode(delta) {
                    let now = Date()
                    if firstDeltaTime == nil {
                        firstDeltaTime = now
                        ttftTrace?.set("first_chunk_ms", Int(now.timeIntervalSince(streamStartTime) * 1000))
                        ttftTrace?.mark("first_text_delta")
                        ttftTrace?.set("model", selectedModel ?? "unknown")
                        ttftTrace?.emit()
                    }
                    // Reasoning tokens count toward the rolling rate so
                    // thinking-ON and thinking-OFF show the same decode
                    // rate at steady state. See RollingTokenRate doc.
                    let tokens = ContextBudgetManager.estimateTokens(for: reasoning)
                    rollingRate.observe(tokens: tokens, at: now)
                    refreshLiveRate(
                        rolling: &rollingRate,
                        lastRefreshAt: &lastRateRefreshAt,
                        now: now,
                        turn: currentTurn
                    )
                    processor.receiveReasoning(reasoning)
                } else if !delta.isEmpty {
                    let now = Date()
                    if firstDeltaTime == nil {
                        firstDeltaTime = now
                        ttftTrace?.set("first_chunk_ms", Int(now.timeIntervalSince(streamStartTime) * 1000))
                        ttftTrace?.mark("first_text_delta")
                        ttftTrace?.set("model", selectedModel ?? "unknown")
                        ttftTrace?.emit()
                    }
                    uiDeltaCount += 1
                    // Content delta — counted uniformly with reasoning.
                    let tokens = ContextBudgetManager.estimateTokens(for: delta)
                    rollingRate.observe(tokens: tokens, at: now)
                    refreshLiveRate(
                        rolling: &rollingRate,
                        lastRefreshAt: &lastRateRefreshAt,
                        now: now,
                        turn: currentTurn
                    )
                    processor.receiveDelta(delta)
                }

                // Hand the main run loop a turn so SwiftUI can actually paint
                // any @Published mutations we just performed. Without this,
                // when many deltas land back-to-back (e.g. Venice tool args or
                // fast text streams) the consumer task monopolises the MainActor
                // and the render pass never fires — the UI appears to stall
                // mid-stream until the loop finishes. Gated to ~12 yields/sec
                // to avoid slowing down the stream with excessive 1ms sleeps.
                let now = Date()
                if now.timeIntervalSince(lastRunloopYieldAt) >= 0.08 {
                    lastRunloopYieldAt = now
                    try? await Task.sleep(nanoseconds: 1_000_000)
                }
            }
        } catch let invs as ServiceToolInvocations {
            capturedInvocations = invs.invocations
        } catch let inv as ServiceToolInvocation {
            capturedInvocations = [inv]
        }

        // Flush any remaining buffered content; with smooth streaming this
        // waits for the paced tail to finish typing (upstream).
        await processor.finalize()

        if let first = firstDeltaTime {
            currentTurn.timeToFirstToken = first.timeIntervalSince(streamStartTime)
            // Stamp the steady-state tok/s. Single source of truth across
            // local-MLX, remote-API, with-tools, and thinking-on/off paths
            // — the rolling rate observed every text-bearing delta during
            // the loop above. Falls back to full-generation average if the
            // response was too short for the warm-up to elapse (see
            // `RollingTokenRate.finalRate`).
            currentTurn.generationTokensPerSecond = rollingRate.finalRate()
            // Token count: prefer vmlx's authoritative count (already
            // assigned in the stats sentinel branch above) — only fall back
            // to our chars/4 estimate if the stats sentinel never fired
            // (remote provider paths that don't surface vmlx stats).
            if currentTurn.generationTokenCount == nil, rollingRate.totalTokens > 0 {
                currentTurn.generationTokenCount = rollingRate.totalTokens
            }
        }
        // Stamp stream-end wall-clock for opt-in export timing. Set
        // unconditionally so cancelled and zero-token streams still get
        // a timestamp — the token count tells the consumer how much was
        // actually generated.
        currentTurn.completedAt = Date()

        let totalTime = Date().timeIntervalSince(streamStartTime)
        print(
            "[Osaurus][UI] Stream consumption completed: \(uiDeltaCount) deltas in \(String(format: "%.2f", totalTime))s, final contentLen=\(currentTurn.contentLength)"
        )

        return (capturedInvocations, currentTurn)
    }

    func send(_ text: String, attachments: [Attachment] = [], hostAuthored: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasContent = !trimmed.isEmpty || !attachments.isEmpty
        let isRegeneration = !hasContent && !turns.isEmpty
        guard hasContent || isRegeneration else { return }
        // Lock Model (upstream #3423): a locked model that is not available
        // fails the turn clearly instead of running the agent on another one.
        if lockedModelUnavailable != nil {
            ToastManager.shared.error(
                L("This agent's model isn't available"),
                // Upstream's shorter copy: the model name made it run past
                // the toast's three lines (Rosy build 84). The chat's notice
                // still names the model.
                message: L(
                    "This agent is locked to this model, which isn't available. Repair it or change it in the agent's settings."
                ))
            if !hostAuthored { returnToComposer(text, attachments: attachments) }
            return
        }
        guard activeRunId == nil, !isStreaming else {
            #if OSAURUS_INTEL
            print(
                "[ChatSession] send BLOCKED by gate: activeRunId="
                    + "\(String(describing: activeRunId)) isStreaming=\(isStreaming) "
                    + "sessionId=\(String(describing: sessionId))"
            )
            #endif
            return
        }
        // Every other send path (queued flush, regeneration, voice) waits for
        // the phone's run in this chat too; a message is held, not lost
        // (upstream).
        if let sessionId, RemoteSessionContinuation.isPhoneReplying(sessionId) {
            if hasContent {
                queuedSend = QueuedSend(text: trimmed, attachments: attachments, oneOffSkillId: pendingOneOffSkillId)
            }
            return
        }

        // A new send supersedes the previous turn's follow-up suggestions.
        clearFollowUpSuggestions()

        // Fresh run: a previous stop() may have left the flag true. The
        // auto-flush in completeRunCleanup keys off this, so clear it
        // before the new run can finalize.
        stopRequested = false
        pendingWorkingFolderContinuation = false

        // Any new user input clears a prior completion banner — we're
        // moving on to a follow-up. Clarify prompts (when active) live
        // in the bottom-pinned overlay with their own embedded input;
        // the main input bar is dimmed while a prompt is mounted, so
        // the user can't normally reach this path with a clarify
        // pending. The `drainAll()` here is defensive: if a prompt is
        // somehow still queued, dismiss it before sending so the new
        // turn doesn't race a stale overlay resolution.
        lastCompletionSummary = nil
        lastCompletionWasBlocked = false
        if promptQueue.current != nil {
            promptQueue.drainAll()
        }
        // Resume from any prior clarify pause BEFORE the new run starts so
        // the BTM streaming-state sink sees `.awaitingClarification`
        // cleared and the next streaming tick transitions the task back
        // to `.running` cleanly. Redundant nil → nil writes are
        // collapsed downstream by `removeDuplicates`.
        awaitingClarify = nil

        if hasContent {
            turns.append(ChatTurn(role: .user, content: trimmed, attachments: attachments))
            isDirty = true
            rebuildVisibleBlocks()

            // Immediately save new session so it appears in sidebar
            if sessionId == nil {
                sessionId = UUID()
                createdAt = Date()
                updatedAt = Date()
                isDirty = false  // Already set updatedAt
                // Auto-generate title from first user message
                let turnData = turns.map { ChatTurnData(from: $0) }
                title = ChatSessionData.generateTitle(from: turnData)
                let data = toSessionData()
                ChatSessionsManager.shared.save(data)
                onSessionChanged?()
            } else {
                // Upstream #1830: persist the user turn before streaming, so
                // a crash or quit mid-reply never loses what the user typed.
                save()
            }
        }

        let memoryAgentId = (agentId ?? Agent.defaultId).uuidString
        let memoryConversationId = (sessionId ?? UUID()).uuidString

        // Upstream (`W-media-generation`): an image or video model generates
        // media instead of chatting. Capture the choice and its options now;
        // regenerate re-sends the last user turn's prompt.
        let turnMediaItem = selectedPickerItem?.mediaModel != nil ? selectedPickerItem : nil
        let mediaSettings = imageComposerSettings
        let mediaInput =
            turns.last(where: { $0.role == .user }).map { (prompt: $0.content, attachments: $0.attachments) }
            ?? (prompt: trimmed, attachments: attachments)
        // Upstream #3175: an agent on a harness runtime runs this turn in its
        // own process. Resolved at send time so a mid-run runtime edit can't
        // change the loop under a running turn.
        let turnHarness = harnessSelection

        let runId = UUID()
        beginRun(
            runId,
            context: RunContext(
                hasContent: hasContent,
                userContent: trimmed,
                memoryAgentId: memoryAgentId,
                memoryConversationId: memoryConversationId,
                projectId: projectId,
                memorySource: source,
                userContentIsHostAuthored: hasContent && hostAuthored
            )
        )

        // Freeze prompt-affecting model controls at send time (upstream
        // #2101). Every tool round rebuilds its request; reading the live
        // picker inside the loop could change Thinking halfway through a run.
        // The custom agent's saved generation settings and the explicit
        // temperature / Top P freeze with it (`W-agent-generation-overrides`,
        // upstream #3226 / #3233); the built-in agent has no saved settings.
        let generationAgentId = agentId ?? Agent.defaultId
        let turnAgentSettings = effectiveGenerationSettings(for: generationAgentId, model: selectedModel)
        // A higher-layer reasoning choice replaces the saved model default as
        // a unit (upstream #3707): no stale Thinking Off beside a chosen effort.
        let turnGenerationControls = ChatTurnGenerationControls.capture(
            activeModelOptions: ChatTurnGenerationControls.modelOptions(
                activeModelOptions, shadowedBy: turnAgentSettings),
            agentSettings: turnAgentSettings,
            temperature: AgentManager.shared.effectiveTemperature(for: generationAgentId).map { Float($0) },
            topP: ChatConfigurationStore.load().topPOverride.map { Float($0) }
        )

        // Upstream Classic rebinds `currentSessionSource` from the persisted
        // session on every turn: the composer strips every spawn tool from a
        // `.delegation` child, and tool bodies inherit the binding from this
        // Task's creation. (W-subagents stage 2.)
        currentTask = bindingRunTaskLocals { Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.isRunActive(runId) else {
                #if OSAURUS_INTEL
                print(
                    "[ChatSession] run \(runId) went INACTIVE before start "
                        + "(activeRunId=\(String(describing: self.activeRunId)) "
                        + "cancelled=\(Task.isCancelled)) — aborting, no reply"
                )
                #endif
                return
            }
            debugLog("send: task started runId=\(runId) model=\(self.selectedModel ?? "nil")")
            lastStreamError = nil
            providerFailedBeforeOutput = false
            isStreaming = true
            ServerController.signalGenerationStart()
            defer {
                finalizeRun(runId: runId, persistConversationArtifacts: true)
            }

            var assistantTurn = ChatTurn(role: .assistant, content: "")
            turns.append(assistantTurn)
            // Must refresh block memoizer before first delta — otherwise visibleBlocks stays
            // user-only while isStreaming is true and the table early-returns without assistant rows.
            rebuildVisibleBlocks()

            // A harness agent's turn has its own history and loop; none of
            // the built-in loop (or a media model left in the picker) applies (upstream #3175).
            if let turnHarness {
                // A restored chat may still be rebuilding its folder tree;
                // the harness starts in that folder, so wait for it.
                _ = await self.folderState.contextWaitingForRestore()
                guard self.isRunActive(runId) else { return }
                await self.runHarnessTurn(
                    turnHarness,
                    prompt: mediaInput.prompt,
                    attachments: mediaInput.attachments,
                    agentId: generationAgentId,
                    folderRoot: self.folderState.context?.rootPath,
                    into: assistantTurn,
                    runId: runId
                )
                return
            }
            if let media = turnMediaItem?.mediaModel {
                if media.kind.isVideo {
                    await self.runVideoGeneration(
                        prompt: mediaInput.prompt, attachments: mediaInput.attachments,
                        settings: mediaSettings, model: media, into: assistantTurn, runId: runId)
                } else {
                    await self.runRemoteImageGeneration(
                        prompt: mediaInput.prompt, attachments: mediaInput.attachments,
                        settings: mediaSettings, model: media, into: assistantTurn, runId: runId)
                }
                return
            }
            #if DEBUG
                let ttftTrace: TTFTTrace? = TTFTTrace()
            #else
                let ttftTrace: TTFTTrace? = nil
            #endif
            do {
                let engine = chatEngineFactory()
                let chatCfg = ChatConfigurationStore.load()
                // A saved agent reasoning default the selected model cannot
                // honor stops the send with a clear message (upstream #3233).
                if let model = selectedModel {
                    try turnGenerationControls.validateAgentReasoning(modelID: model)
                }

                // MARK: - Capability Setup
                let effectiveAgentId = agentId ?? Agent.defaultId
                ttftTrace?.mark("prepare_exec_mode_start")
                let executionMode = await prepareChatExecutionMode(agentId: effectiveAgentId)
                ttftTrace?.mark("prepare_exec_mode_done")
                guard isRunActive(runId) else { return }

                let priorUserMessages: [ChatMessage] = turns.compactMap { t in
                    guard t.role == .user, !t.contentIsEmpty else { return nil }
                    return ChatMessage(role: "user", content: t.content)
                }

                // Reuse the per-session preflight + capabilities_load union
                // on subsequent sends so we skip the LLM-based selection.
                // First, ask the store to drop the cache if the
                // (executionMode, toolMode) fingerprint flipped since the
                // last turn — otherwise stale dynamically-loaded tools or
                // an empty manual-mode preflight would leak into the new
                // mode's schema.
                let liveToolMode = AgentManager.shared.effectiveToolSelectionMode(for: effectiveAgentId)
                let liveFingerprint = SessionToolState.fingerprint(
                    executionMode: executionMode,
                    toolMode: liveToolMode,
                    agentId: effectiveAgentId
                )
                let cachedSession: SessionToolState?
                if let sid = sessionId {
                    let key = sessionStateKey(sid)
                    await SessionToolStateStore.shared.invalidateIfFingerprintChanged(
                        key,
                        liveFingerprint: liveFingerprint
                    )
                    // Upstream: a grant or catalog edit keeps the tools this
                    // chat already loaded (the composer re-filters them
                    // against the live grant).
                    await SessionToolStateStore.shared.reconcileToolGrants(
                        key,
                        current: SessionToolStateStore.ToolGrantSnapshot.current(agentId: effectiveAgentId)
                    )
                    cachedSession = await SessionToolStateStore.shared.get(key)
                } else {
                    cachedSession = nil
                }
                // Upstream: wait for the first plugin catalog scan so the
                // first manifest sees the installed plugins.
                await PluginManager.shared.ensurePromptCatalogReady()
                guard isRunActive(runId) else { return }
                // A restored session may still be rebuilding its folder tree.
                // Wait before composing so the first turn cannot silently run
                // without its project/chat working folder. Bounded (upstream
                // #3590) so a folder on an unreachable volume can't stall the send.
                let restoreWait = await folderState.contextWaitingForRestore(
                    timeout: Self.folderRestoreSendTimeout)
                guard isRunActive(runId) else { return }
                if restoreWait.timedOut {
                    let folderName =
                        folderState.persistedPath
                        .map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                    debugLog("[Folder] restore of '\(folderName)' still running at send; composing without it")
                    _ = ToastManager.shared.info(
                        L("Working folder is still loading"),
                        message: L("This message was sent without it. The folder is used once it finishes loading.")
                    )
                }
                // Upstream #2918: an attended, folder-less chat offers
                // `prompt_working_folder` and hands the tool this session.
                let offersFolderPrompt = canPromptForWorkingFolder
                // Always bound (upstream binds it for the whole turn): a
                // `background: true` spawn delivers its report to this exact
                // conversation, and an apply that grows the spawn pool stages
                // the spawn tool into it. `prompt_working_folder` is still
                // only OFFERED to an attended, folder-less chat.
                let folderPromptBox: WeakChatSessionBox? = WeakChatSessionBox(self)
                // One todo scope per run (upstream): `todo` tells progress
                // from assertion, `complete` checks only this run's list.
                let todoRunScope = AgentTodoRunScope()
                // Upstream #2145 / Classic: resolve a slash-invoked skill
                // BEFORE compose, so the tools it needs ride in through
                // `additionalToolNames` (the same channel `capabilities_load`
                // uses). For a user-editable skill that includes
                // `update_skill`, the only route by which "update this skill"
                // reaches a real write. Intel registers no dynamic tools
                // (`listDynamicTools` is empty), so no other names apply.
                var oneOffSkillSection: (name: String, body: String, editable: Bool)?
                var skillReferencedTools: [String] = []
                if let skillId = pendingOneOffSkillId {
                    pendingOneOffSkillId = nil
                    if let skill = SkillManager.shared.skill(for: skillId) {
                        let body = await SkillManager.shared.buildFullInstructions(for: skill)
                        oneOffSkillSection = (skill.name, body, SkillManager.isEditable(skill))
                        skillReferencedTools = SkillManager.preloadedToolNames(
                            for: skill, body: body, dynamicCandidates: [])
                    }
                }
                let composeExtraToolNames: [String] =
                    Array(cachedSession?.loadedToolNames ?? []) + skillReferencedTools
                let context = await SystemPromptComposer.composeChatContext(
                    agentId: effectiveAgentId,
                    executionMode: executionMode,
                    model: selectedModel,
                    query: trimmed,
                    messages: priorUserMessages,
                    // Upstream #2505: tool availability belongs to the active agent.
                    toolsDisabled: false,
                    cachedPreflight: cachedSession?.initialPreflight,
                    additionalToolNames: composeExtraToolNames,
                    // Upstream #2171: the first compose's baseline names, tool
                    // specs and manifest, frozen per chat.
                    frozenAlwaysLoadedNames: cachedSession?.initialAlwaysLoadedNames,
                    frozenToolSpecs: cachedSession?.initialToolSpecs,
                    frozenManifest: cachedSession?.frozenManifest,
                    trace: ttftTrace,
                    projectId: projectId,
                    folderContext: folderState.context,
                    offerFolderPrompt: offersFolderPrompt
                )
                guard isRunActive(runId) else { return }

                // Upstream #1798: memory and time ride the user turn they
                // were first sent with, frozen, before any message is built.
                // Upstream: the working app rides along only when `applescript`
                // is in the schema.
                let automationContext =
                    context.tools.contains(where: { $0.function.name == "applescript" })
                    ? SystemPromptComposer.appleScriptWorkingAppContext(
                        appName: FrontmostAppTracker.shared.lastNonSelfAppName)
                    : nil
                // W-computer-use stage 6 (upstream #1610): the opt-in screen
                // context, frozen once per chat. Only a per-agent opt-in
                // under Computer Use, and only from an attended chat, ever
                // captures; the text goes to this chat's model only.
                let screenContext = await screenContextFreeze.blockForSend(
                    allowed: ScreenContextGate.mayCapture(
                        agentEnabled: AgentManager.shared.effectiveScreenContextEnabled(for: effectiveAgentId),
                        source: self.source,
                        isUnattendedDispatch: ChatExecutionContext.isUnattendedDispatch,
                        isExternalSurface: ChatExecutionContext.isExternalSurface),
                    capture: { await ScreenContextDistiller.captureForChat().render() }
                )
                guard isRunActive(runId) else { return }
                freezeInjectedContextOntoLatestUserTurn(
                    memorySection: context.memorySection, screenContext: screenContext,
                    automationContext: automationContext)

                var sys = context.prompt

                // Plugin-dispatched tasks (host->dispatch) carry their
                // source plugin id on the session. Append that plugin's
                // instructions so the dispatched chat sees the same
                // contract the plugin would have published via
                // host->complete. Mirrors `PluginHostAPI.prepareInference`
                // through the shared `PluginInstructionsResolver`. Without
                // this, plugin manifest `instructions` are silently
                // dropped on the dispatch path, leaving the model
                // unaware of plugin-specific contracts (e.g. Telegram's
                // `[reply_token …]` / `reply` / `reply_typing` flow).
                if let pid = sourcePluginId,
                    let pluginInstructions = PluginInstructionsResolver.instructions(
                        pluginId: pid,
                        agentId: agentId
                    )
                {
                    // The composer already lists the instructions of every
                    // plugin whose tool is active; don't append them twice.
                    if !sys.contains(pluginInstructions) {
                        sys = sys.isEmpty ? pluginInstructions : sys + "\n\n" + pluginInstructions
                    }
                }

                // The one-off skill chosen with a slash command (resolved
                // above, before compose, so the tools it references made it
                // into the schema). Upstream's section text.
                if let oneOff = oneOffSkillSection {
                    sys += "\n\n" + SkillManager.activeSkillPromptSection(
                        name: oneOff.name, body: oneOff.body, editable: oneOff.editable)
                }

                var toolSpecs = context.tools
                let isManualTools = liveToolMode == .manual
                cachedContext = context

                // Persist the (possibly fresh) preflight + always-loaded
                // snapshot back onto the session so the next send reuses
                // both — preflight skips the LLM call, the always-loaded
                // snapshot freezes the schema against tools that register
                // mid-session. Preserves any capabilities_load names
                // already accumulated this session. Stamp the live
                // fingerprint so the invalidation rule above can detect
                // a flip on the next turn.
                // Upstream fills only the fields still missing, so this runs on
                // every send: a grant edit clears the frozen fields and the
                // next compose records fresh ones.
                if let sid = sessionId {
                    await SessionToolStateStore.shared.setInitial(
                        sessionStateKey(sid),
                        preflight: context.preflight,
                        alwaysLoadedNames: context.alwaysLoadedNames,
                        toolSpecs: context.initialToolSpecs,
                        fingerprint: liveFingerprint,
                        manifest: context.enabledManifest
                    )
                }

                // Manual mode ignores the preflight in `resolveTools`, so
                // surfacing a preflight panel from a stale auto-mode cache
                // would lie to the user about which tools the model is
                // actually getting. Gate on the live tool mode.
                if !isManualTools, !context.preflightItems.isEmpty {
                    assistantTurn.preflightCapabilities = context.preflightItems
                }

                budgetTracker.snapshot(context: context)

                var effectiveMaxTokensForAgent = AgentManager.shared.effectiveMaxTokens(for: effectiveAgentId)
                if let delegationBudget = self.delegationBudget {
                    // Delegated child: the contract's per-generation response
                    // ceiling is ENFORCED here. Tighten-only (upstream Classic).
                    effectiveMaxTokensForAgent = delegationBudget
                        .clampedResponseTokens(agentConfigured: effectiveMaxTokensForAgent)
                }
                let delegatedContextPositions = self.delegationBudget?.contextPositions

                // Upstream #3431: build attachment-bearing turn messages once per
                // run (each build reads every attachment from the blob store).
                let attachmentMessages = TurnAttachmentMessageCache()

                /// Convert a single turn to a ChatMessage (returns nil if should be skipped)
                @MainActor
                func turnToMessage(_ t: ChatTurn, isLastTurn: Bool) -> ChatMessage? {
                    switch t.role {
                    case .assistant:
                        // Upstream: an answer the model corrected stays
                        // visible but never re-enters model history.
                        if t.modelContextExcluded { return nil }
                        // Skip the last assistant turn if it's empty (it's the streaming placeholder)
                        if isLastTurn && t.contentIsBlank && t.thinkingIsBlank && t.toolCalls == nil
                            && t.anthropicThinkingBlocks.isEmpty
                        {
                            return nil
                        }

                        if t.contentIsBlank && t.thinkingIsBlank && t.anthropicThinkingBlocks.isEmpty
                            && (t.toolCalls == nil || t.toolCalls!.isEmpty)
                        {
                            return nil
                        }

                        let content: String? = t.contentIsBlank ? nil : t.content
                        // DeepSeek's thinking mode requires echoing the
                        // previous `reasoning_content` on follow-ups
                        // (issue #959). `RemoteProviderService` strips it
                        // again for providers that don't need it.
                        let reasoning: String? = t.thinkingIsBlank ? nil : t.thinking

                        return ChatMessage(
                            role: "assistant",
                            content: content,
                            tool_calls: t.toolCalls,
                            tool_call_id: nil,
                            reasoning_content: reasoning,
                            anthropic_thinking_blocks: t.anthropicThinkingBlocks.isEmpty
                                ? nil : t.anthropicThinkingBlocks
                        )
                    case .tool:
                        return ChatMessage(
                            role: "tool",
                            content: t.content,
                            tool_calls: nil,
                            tool_call_id: t.toolCallId
                        )
                    case .user:
                        let base = attachmentMessages.message(for: t) {
                            Self.buildUserChatMessage(
                                content: t.content,
                                attachments: t.attachments,
                                supportsImages: selectedModelSupportsImages,
                                supportsAudio: selectedModelSupportsAudio,
                                supportsVideo: selectedModelSupportsVideo
                            )
                        }
                        // The frozen memory / time block this turn was first
                        // sent with (upstream #1798).
                        return Self.applyingFrozenInjectedPrefix(t.injectedContextPrefix, to: base)
                    default:
                        return ChatMessage(role: t.role.rawValue, content: t.content)
                    }
                }

                @MainActor
                func buildMessages() -> [ChatMessage] {
                    var msgs: [ChatMessage] = []
                    if !sys.isEmpty { msgs.append(ChatMessage(role: "system", content: sys)) }

                    // A valid compaction summary stands in for the turns it
                    // covers (upstream #136); the transcript stays intact.
                    let summary = IntelContextCompaction.activeSummary(conversationSummary, for: turns)
                    if let summary {
                        msgs.append(ChatMessage(role: "user", content: summary.contextMessageText))
                    }
                    let skipCount = summary?.coveredTurnIds.count ?? 0

                    for (index, t) in turns.enumerated() {
                        if index < skipCount { continue }
                        let isLastTurn = index == turns.count - 1
                        if let msg = turnToMessage(t, isLastTurn: isLastTurn) {
                            msgs.append(msg)
                        }
                    }

                    return msgs
                }

                var maxAttempts = max(chatCfg.maxToolAttempts ?? 15, 1)
                if let delegationBudget = self.delegationBudget {
                    // Delegated child: the contract's turn ceiling is ENFORCED
                    // here. Tighten-only (upstream Classic).
                    maxAttempts = delegationBudget.clampedToolAttempts(surfaceConfigured: maxAttempts)
                }
                let toolBudgetWarningThreshold = 3
                var attempts = 0
                var reachedToolLimit = false
                var pendingBudgetNotice: String?
                // Transient stream errors (e.g. provider closes connection
                // mid-tool-args, see `RemoteProviderService` truncation
                // detection) shouldn't immediately surface to the user — they
                // tend to retry cleanly. We retry the same iteration up to
                // `maxTransientRetries` times before giving up. The counter
                // is reset whenever a stream finishes naturally so unrelated
                // future failures get a fresh budget.
                let maxTransientRetries = 2
                var transientRetries = 0
                let effectiveTemp = AgentManager.shared.effectiveTemperature(for: effectiveAgentId)

                ttftTrace?.mark("pre_ttft_done")

                runEndToolRejected = false
                runEndWrapUpNotice = nil
                outer: while attempts < maxAttempts {
                    attempts += 1
                    // Upstream's mid-run steer at this loop's own boundary
                    // (after a tool the chat ran itself); the engine handles
                    // its rounds. Only the run's budget notice survives it.
                    if attempts > 1, let steer = takeQueuedSteerIfEligible() {
                        appendMidRunUserTurn(ChatTurn(role: .user, content: steer))
                    }
                    ttftTrace?.mark("build_messages_start")
                    var msgs = buildMessages()
                    ttftTrace?.mark("build_messages_done")
                    ttftTrace?.set("messageCount", msgs.count)
                    ttftTrace?.set("conversationTurns", turns.count)

                    #if DEBUG
                        // Dump full prompt to debug log for TTFT analysis
                        if attempts == 1, DebugLogFile.isEnabled {
                            var promptDump = "═══ FULL PROMPT DUMP ═══\n"
                            for (i, m) in msgs.enumerated() {
                                promptDump += "── [\(i)] role=\(m.role) chars=\(m.content?.count ?? 0) ──\n"
                                promptDump += (m.content ?? "(nil)") + "\n"
                            }
                            if let tools = toolSpecs.isEmpty ? nil : toolSpecs {
                                promptDump += "── TOOLS (\(tools.count)) ──\n"
                                for t in tools {
                                    promptDump += "  - \(t.function.name): \(t.function.description ?? "")\n"
                                }
                            }
                            promptDump += "═══ END PROMPT DUMP ═══"
                            debugLog(promptDump)
                        }
                    #endif
                    if let notice = pendingBudgetNotice {
                        msgs.append(ChatMessage(role: "user", content: notice))
                        pendingBudgetNotice = nil
                    }

                    // Memory and time ride the user turns as frozen prefixes
                    // (`freezeInjectedContextOntoLatestUserTurn`, upstream
                    // #1798), so `buildMessages()` already rendered them. The
                    // current turn's block has its own budget row (Memory),
                    // so it leaves the Conversation total; earlier turns'
                    // frozen blocks are history and stay counted.
                    let currentInjectedTokens =
                        turns.last(where: { $0.role == .user })?.injectedContextPrefix
                        .map { ContextBudgetManager.estimateTokens(for: $0) } ?? 0
                    let convTokens =
                        msgs
                        .filter { $0.role != "system" }
                        .reduce(0) { $0 + ContextBudgetManager.estimateTokens(for: $1.content) }
                        - currentInjectedTokens
                    budgetTracker.updateConversation(tokens: max(0, convTokens), finishedOutputTurn: assistantTurn)
                    // Upstream resolves the choice from the user's own words
                    // (`ChatToolChoicePolicy.resolve`, #3203): a redaction request
                    // forces `redact_file` when it is offered. App-authored
                    // sends (`hostAuthored`) and a regenerate (no text) keep
                    // `auto`; no match is `auto` (nil without tools), as before.
                    let requestedToolChoice = ChatToolChoicePolicy.resolve(
                        tools: toolSpecs,
                        taskIntent: hostAuthored ? .hostContinuation : ChatTaskIntent(userText: trimmed),
                        attempt: attempts
                    )
                    var req = ChatCompletionRequest(
                        model: selectedModel ?? "default",
                        messages: msgs,
                        temperature: effectiveTemp,
                        max_tokens: effectiveMaxTokensForAgent,
                        stream: true,
                        top_p: chatCfg.topPOverride,
                        frequency_penalty: nil,
                        presence_penalty: nil,
                        stop: nil,
                        n: nil,
                        tools: toolSpecs.isEmpty ? nil : toolSpecs,
                        tool_choice: requestedToolChoice,
                        session_id: sessionId?.uuidString
                    )
                    // Upstream `ForcedToolChoiceGate` (#3203): a forced choice
                    // is for the first round only; the engine returns to `auto`
                    // after it and refuses a call that ignored the choice.
                    req.toolChoiceFirstRoundOnly = true
                    req.samplingParametersAreImplicit = true
                    turnGenerationControls.apply(to: &req)
                    req.ttftTrace = ttftTrace
                    // Router billing dedupe (upstream Classic): one stable key per
                    // logical step; the engine appends the round and a body
                    // fingerprint, so in-run re-POSTs of an identical body share
                    // a key. A user Retry is a new run and re-bills by design.
                    req.idempotencyKey = "\(runId.uuidString):\(attempts)"
                    // Intel: the engine runs the tool rounds itself, so it gets
                    // what is left of Max Tool Attempts (upstream's
                    // `maxIterations`); it used to stop at its own default of 12.
                    req.maxToolRounds = max(1, maxAttempts - attempts + 1)
                    // Delegated child: the engine trims history to this window.
                    req.contextPositionCap = delegatedContextPositions
                    debugLog(
                        "send: attempt=\(attempts) model=\(req.model) tools=\(req.tools?.count ?? 0) sessionId=\(req.session_id ?? "nil")"
                    )
                    // Cache-fingerprint diagnostic: one `[Cache]` log line +
                    // matching TTFT fields per send so we can audit KV reuse
                    // without instrumenting MLX. Helper lives on the store
                    // so the turn counter + previous-hint comparison sit
                    // next to the state they describe.
                    if let sid = sessionId {
                        await SessionToolStateStore.shared.recordSend(
                            sessionId: sessionStateKey(sid),
                            cacheHint: context.cacheHint,
                            trace: ttftTrace
                        )
                    }
                    // Tool calls parsed from this completion. Populated by
                    // either the single-throw or batch-throw catch below; the
                    // shared per-tool block then iterates through it.
                    var pendingInvocations: [ServiceToolInvocation] = []
                    do {
                        let streamStartTime = Date()
                        let responseStream = try await ChatExecutionContext.$currentFolderRoot
                            .withValue(folderState.rootPath) {
                                try await ChatExecutionContext.$currentAgentId.withValue(effectiveAgentId) {
                                    try await ChatExecutionContext.$currentProjectId.withValue(projectId) {
                                        try await ChatExecutionContext.$currentSessionId.withValue(
                                            sessionId?.uuidString ?? "draft-\(effectiveAgentId.uuidString)"
                                        ) {
                                            try await ChatExecutionContext.$currentChatSessionBox.withValue(folderPromptBox) {
                                                try await ChatExecutionContext.$agentTodoRunScope.withValue(todoRunScope) {
                                                    // `speak` ties playback to this reply (speaker
                                                    // button, row spinner).
                                                    try await ChatExecutionContext.$currentAssistantTurnId
                                                        .withValue(assistantTurn.id) {
                                                            // Upstream: `file_read` stages an image only
                                                            // when the model can take it.
                                                            try await ChatExecutionContext.$toolResultImagesEnabled
                                                                .withValue(self.selectedModelSupportsImages) {
                                                                    try await ChatExecutionContext.$interactiveChatRun
                                                                        .withValue(true) {
                                                                            try await ChatExecutionContext.$currentExecutionMode.withValue(executionMode) {
                                                                                // Upstream: the exact visible user text owns the
                                                                                // turn's scope for desktop subagents (AppleScript).
                                                                                try await ChatExecutionContext.$currentUserRequest.withValue(
                                                                                    trimmed.isEmpty ? nil : trimmed
                                                                                ) {
                                                                                    // Upstream's mid-run steer (#1433).
                                                                                    try await ChatExecutionContext.$midRunSteer.withValue({ [weak self] in
                                                                                        await MainActor.run {
                                                                                            guard let self, self.isRunActive(runId) else { return nil }
                                                                                            return self.takeQueuedSteerIfEligible()
                                                                                        }
                                                                                    }) {
                                                                                        // Upstream #3258, opt-in: compaction between
                                                                                        // tool batches (off unless the setting is on).
                                                                                        try await ChatExecutionContext.$autoCompaction.withValue(
                                                                                            IntelRunCompaction.makeConfig(
                                                                                                enabled: ChatConfigurationStore.load().autoCompactLongChats,
                                                                                                configuredModel: IntelContextCompaction.configuredModelIdentifier(),
                                                                                                chatModel: self.selectedModel,
                                                                                                isHarness: self.isHarnessAgentActive)
                                                                                        ) {
                                                                                            try await engine.streamChat(request: req)
                                                                                        }
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                }
                                                        }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        let (invocations, finalTurn) = try await processStreamDeltas(
                            stream: responseStream,
                            assistantTurn: assistantTurn,
                            runId: runId,
                            streamStartTime: streamStartTime,
                            ttftTrace: ttftTrace,
                            selectedModel: selectedModel
                        )
                        assistantTurn = finalTurn
                        pendingInvocations = invocations

                        // Stream finished naturally without a tool call — reset
                        // the transient-retry budget so a future, unrelated
                        // failure later in the conversation gets a fresh
                        // allowance.
                        if pendingInvocations.isEmpty {
                            transientRetries = 0
                            break  // finished normally
                        }
                    } catch is ChatEngine.ToolRoundLimitReached {
                        // The engine used every round it was given: the
                        // step-limit wrap-up below runs, as upstream's does
                        // after `iterationCapReached`. Its text goes in the
                        // reply the engine opened after the last tool result.
                        assistantTurn = liveAssistantTurn(fallback: assistantTurn)
                        reachedToolLimit = true
                        break outer
                    } catch let error as RemoteProviderServiceError {
                        // Transient provider-side stream errors — most commonly
                        // mid-tool-args truncation flagged by
                        // `RemoteProviderService.makeToolInvocation`'s
                        // `wasRepaired` guard. Silently retry the same
                        // iteration up to `maxTransientRetries` times before
                        // surfacing to the user; the model can't see what it
                        // actually streamed last time so it would just retry
                        // with the same broken args.
                        if transientRetries < maxTransientRetries {
                            transientRetries += 1
                            attempts -= 1  // don't charge this against the tool-iteration budget
                            print(
                                "[Osaurus] Transient stream error (retry \(transientRetries)/\(maxTransientRetries)): \(error.localizedDescription)"
                            )
                            // Roll back any partial UI state from the failed
                            // attempt so the retry starts clean. After tool
                            // rounds that is the engine's newest reply, not
                            // the run's first one.
                            assistantTurn = liveAssistantTurn(fallback: assistantTurn)
                            assistantTurn.pendingToolName = nil
                            assistantTurn.clearPendingToolArgs()
                            rebuildVisibleBlocks()
                            continue outer
                        }
                        throw error
                    }

                    // Shared per-tool processing for both single and batched
                    // catches. Iterates through every parsed tool call in
                    // order; on any execution rejection we break the outer
                    // loop just like the original single-tool code did.
                    if pendingInvocations.isEmpty {
                        break  // stream finished without surfacing any tool call
                    }

                    var rejectedDuringBatch = false
                    invocations: for inv in pendingInvocations {
                        guard isRunActive(runId) else { break outer }

                        let callId: String
                        if let preservedId = inv.toolCallId, !preservedId.isEmpty {
                            callId = preservedId
                        } else {
                            let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "")
                            callId = "call_" + String(raw.prefix(24))
                        }
                        let call = ToolCall(
                            id: callId,
                            type: "function",
                            function: ToolCallFunction(name: inv.toolName, arguments: inv.jsonArguments),
                            geminiThoughtSignature: inv.geminiThoughtSignature
                        )
                        assistantTurn.pendingToolName = nil
                        assistantTurn.clearPendingToolArgs()
                        if assistantTurn.toolCalls == nil { assistantTurn.toolCalls = [] }
                        assistantTurn.toolCalls!.append(call)
                        // Start the call's clock (upstream #1259); the
                        // result in `recordToolTurn` stops it.
                        assistantTurn.markToolCallStarted(callId)

                        // Build the matching tool-result turn for this call.
                        // Every assistant `tool_use` MUST be paired with a
                        // tool turn before the loop yields control —
                        // Anthropic's Messages API rejects subsequent sends
                        // otherwise ("tool_use ids were found without
                        // tool_result blocks immediately after"). This helper
                        // is shared by the agent-loop intercepts (`complete`,
                        // `clarify`) and the normal post-execution path so
                        // there's only one place that gets the pairing right.
                        @discardableResult
                        func recordToolTurn(_ result: String) -> ChatTurn {
                            assistantTurn.setToolResult(result, for: callId)
                            let toolTurn = ChatTurn(role: .tool, content: result)
                            toolTurn.toolCallId = callId
                            return toolTurn
                        }

                        // Materialise the tool-call row BEFORE we await
                        // execute(...). Without this the chat skips
                        // straight from `pendingToolCall` (args still
                        // streaming) to `toolCallGroup` with the result
                        // already attached — `NativeToolCallRowView`
                        // never gets a chance to render with
                        // `item.result == nil`, so its inline live-
                        // streaming pane (TerminalDisplayView) never mounts
                        // for sandbox_exec / shell_run. Rebuilding here
                        // emits the row with a nil result; the row
                        // subscribes to LiveExecRegistry and starts
                        // streaming the moment the tool body registers
                        // its sink.
                        rebuildVisibleBlocks()

                        // Execute tool and append hidden tool result turn
                        var resultText: String
                        do {
                            // Log tool execution start
                            let truncatedArgs = inv.jsonArguments.prefix(200)
                            print(
                                "[Osaurus][Tool] Executing: \(inv.toolName) with args: \(truncatedArgs)\(inv.jsonArguments.count > 200 ? "..." : "")"
                            )

                            if executionMode.usesSandboxTools {
                                await SandboxToolRegistrar.shared.registerTools(for: effectiveAgentId)
                                if !isRunActive(runId) { break outer }
                            }

                            // Bind the session id so the unified Chat agent
                            // tools (`todo`, etc.) can address per-session
                            // state in their stores. Falls back to a stable
                            // string when no session has been created yet so
                            // brand-new chats still get a todo store entry.
                            let sessionIdForTools =
                                sessionId?.uuidString ?? "chatwindow-\(ObjectIdentifier(self).hashValue)"
                            resultText = try await ChatExecutionContext.$currentFolderRoot.withValue(folderState.rootPath) {
                                try await ChatExecutionContext.$currentAgentId.withValue(effectiveAgentId) {
                                    try await ChatExecutionContext.$currentProjectId.withValue(projectId) {
                                        try await ChatExecutionContext.$currentSessionId.withValue(sessionIdForTools) {
                                            try await ChatExecutionContext.$currentAssistantTurnId.withValue(assistantTurn.id) {
                                                try await ChatExecutionContext.$currentToolCallId.withValue(callId) {
                                                    try await ChatExecutionContext.$currentChatSessionBox.withValue(folderPromptBox) {
                                                        try await ToolRegistry.shared.execute(
                                                            name: inv.toolName,
                                                            argumentsJSON: inv.jsonArguments
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            if !isRunActive(runId) { break outer }

                            // Agent-loop intercepts: `complete` and `clarify`
                            // end the iteration loop. `todo` already wrote
                            // into AgentTodoStore via TaskLocal; the session
                            // observer mirrors it into the inline UI block.
                            //
                            // CRITICAL: gate the inline UI on whether the
                            // tool result is a success envelope. The previous
                            // implementation pulled `summary` straight from
                            // the JSON arguments and surfaced it regardless
                            // of whether `CompleteTool.execute` rejected it
                            // for being a placeholder ("done", "looks good").
                            // That let the inline completion banner show a
                            // rejected summary as if the loop had ended
                            // cleanly. We now only intercept when the result
                            // is a success envelope; on rejection the loop
                            // continues so the model sees the failure and
                            // retries with a real summary.
                            if inv.toolName == "complete" {
                                if !ToolEnvelope.isError(resultText) {
                                    self.lastCompletionWasBlocked = Self.completionWasBlocked(result: resultText)
                                    self.lastCompletionSummary =
                                        Self.parseCompleteSummary(from: inv.jsonArguments) ?? resultText
                                    // Drain any pending prompts so a stale
                                    // clarify card doesn't sit on top of the
                                    // completion banner.
                                    self.promptQueue.drainAll()
                                    turns.append(recordToolTurn(resultText))
                                    rebuildVisibleBlocks()
                                    break outer
                                }
                                // Fall through — let the model see the
                                // failure envelope and try again with a
                                // proper summary.
                            }
                            if inv.toolName == PromptWorkingFolderTool.toolName, !ToolEnvelope.isError(resultText) {
                                // The user picked a folder inside the tool
                                // call. Nothing in THIS run can use it: the
                                // folder root, the file tools and the schema
                                // were fixed when the turn started. End the
                                // run; `completeRunCleanup` re-enters
                                // `send("")`, which recomposes with the folder
                                // bound. Cancel/failure falls through so the
                                // model sees it and answers without a folder.
                                turns.append(recordToolTurn(resultText))
                                rebuildVisibleBlocks()
                                pendingWorkingFolderContinuation = true
                                break outer
                            }
                            if inv.toolName == "clarify" {
                                if !ToolEnvelope.isError(resultText),
                                    let payload = Self.parseClarifyPayload(from: inv.jsonArguments)
                                {
                                    // Build a ClarifyPromptState bound to
                                    // `self.send(...)` so the user's answer
                                    // dispatches as the next user turn
                                    // through the existing chat send path.
                                    // The agent loop ends here; the model
                                    // resumes on the next send with the
                                    // answer in history.
                                    turns.append(recordToolTurn(resultText))
                                    rebuildVisibleBlocks()
                                    // Surface the parsed payload on the
                                    // session BEFORE breaking the loop so
                                    // the BackgroundTaskManager observer
                                    // sees the clarify state ahead of the
                                    // streaming-end tick — that ordering
                                    // is what gates the COMPLETED-suppression
                                    // path for plugin-dispatched runs.
                                    self.awaitingClarify = payload
                                    let clarifyState = ClarifyPromptState(
                                        question: payload.question,
                                        options: payload.options,
                                        allowMultiple: payload.allowMultiple,
                                        onSubmit: { [weak self] answer in
                                            self?.send(answer)
                                        },
                                        onUserCancel: { [weak self] in
                                            self?.appendClarifyQuestionTrace(payload)
                                            // The card is gone; so is the wait.
                                            self?.awaitingClarify = nil
                                        }
                                    )
                                    self.promptQueue.enqueue(.clarify(clarifyState))
                                    self.lastCompletionSummary = nil
                                    self.lastCompletionWasBlocked = false
                                    break outer
                                }
                                // Fall through on failure (empty question,
                                // etc.) so the model sees the rejection.
                            }

                            // Hot-load tools injected by capabilities_load or sandbox_plugin_register.
                            // Skipped in manual mode — the user's explicit tool set is fixed.
                            if !isManualTools,
                                inv.toolName == "capabilities_load"
                                    || inv.toolName == "sandbox_plugin_register"
                            {
                                // Intel: this upstream intercept path never runs (the
                                // engine executes tools itself); `capabilities` loads are
                                // adopted inside `CloudChatEngine` (docs/TOOL_DISCOVERY_INTEL.md).
                                let newTools: [Tool] = []
                                for tool in newTools {
                                    if let existing = toolSpecs.firstIndex(where: {
                                        $0.function.name == tool.function.name
                                    }) {
                                        // `capabilities_load` upgrades compact bootstrap schemas to
                                        // full schemas in-place, so the next tool iteration can use
                                        // the complete argument contract without waiting for a
                                        // fresh compose.
                                        toolSpecs[existing] = tool
                                    } else {
                                        toolSpecs.append(tool)
                                    }
                                }
                                // Persist names into the session's tool union
                                // so they survive the next compose call
                                // without re-running preflight.
                                if let sid = sessionId {
                                    let names = newTools.map { $0.function.name }
                                    let preflight = context.preflight
                                    let snapshot = context.alwaysLoadedNames
                                    await SessionToolStateStore.shared.appendLoadedTools(
                                        sessionStateKey(sid),
                                        names: names,
                                        fallbackPreflight: preflight,
                                        fallbackAlwaysLoadedNames: snapshot
                                    )
                                }
                            }

                            if inv.toolName == "share_artifact" {
                                resultText = processShareArtifactResult(
                                    toolResult: resultText,
                                    executionMode: executionMode
                                )
                                if let artifact = SharedArtifact.fromEnrichedToolResult(resultText) {
                                    await PluginManager.shared.notifyArtifactHandlers(artifact: artifact)
                                }
                            }

                            if inv.toolName == "sandbox_secret_set",
                                let prompt = SecretPromptParser.parse(resultText)
                            {
                                let stored: Bool = await withCheckedContinuation { continuation in
                                    let promptState = SecretPromptState(
                                        key: prompt.key,
                                        description: prompt.description,
                                        instructions: prompt.instructions,
                                        agentId: prompt.agentId
                                    ) { value in
                                        continuation.resume(returning: value != nil)
                                    }
                                    // Route through the shared queue so
                                    // a clarify can't pop on top of a
                                    // pending secret (and vice versa).
                                    self.promptQueue.enqueue(.secret(promptState))
                                }
                                // The overlay's dismiss closure already
                                // called `promptQueue.advance()` once
                                // the user resolved; nothing to clean
                                // up here.
                                resultText =
                                    stored
                                    ? SecretToolResult.stored(key: prompt.key)
                                    : SecretToolResult.cancelled(key: prompt.key)
                            }

                            // Log tool success (truncated result)
                            let truncatedResult = resultText.prefix(500)
                            print(
                                "[Osaurus][Tool] Success: \(inv.toolName) returned \(resultText.count) chars: \(truncatedResult)\(resultText.count > 500 ? "..." : "")"
                            )
                        } catch {
                            // Store rejection/error as the result so UI shows "Rejected" instead of hanging.
                            // The structured envelope replaces the legacy `[REJECTED] …` string so
                            // local models read a clear `{ok, kind, message, retryable}` rather than
                            // a marker they misinterpret as a sticky policy refusal. `fromError`
                            // maps FolderToolError + registry permission codes to the right `kind`
                            // so user denials, missing files, and bad arguments don't all get the
                            // same opaque `executionError` treatment.
                            let rejectionMessage = ToolEnvelope.fromError(error, tool: inv.toolName)
                            turns.append(recordToolTurn(rejectionMessage))
                            rejectedDuringBatch = true
                            break invocations  // Stop processing remaining tools in batch
                        }
                        guard isRunActive(runId) else { break outer }
                        let toolTurn = recordToolTurn(resultText)

                        // Create a new assistant turn for subsequent content
                        // This ensures tool calls and text are rendered sequentially
                        let newAssistantTurn = ChatTurn(role: .assistant, content: "")

                        // Batch both appends into a single mutation to reduce
                        // the number of @Published change signals and SwiftUI layout passes.
                        turns.append(contentsOf: [toolTurn, newAssistantTurn])
                        assistantTurn = newAssistantTurn
                        rebuildVisibleBlocks()
                    }

                    // Per-iteration budget bookkeeping (one decrement per outer
                    // iteration regardless of how many tools the batch ran).
                    if rejectedDuringBatch {
                        break outer
                    }
                    let remaining = maxAttempts - attempts
                    if remaining <= 0 {
                        reachedToolLimit = true
                    } else if remaining <= toolBudgetWarningThreshold {
                        pendingBudgetNotice =
                            "[System Notice] Tool call budget: \(remaining) of \(maxAttempts) remaining. Wrap up your current work and provide a summary."
                    }
                    continue
                }

                // One tool-free status step: the request carries no tool schema and the
                // notice explains the boundary. Used after the hard iteration cap (#2235)
                // and, with a different notice, after announce-only recovery or a repeated
                // retrieval failure ended the run on incomplete work (upstream
                // `streamToolFreeWrapUp`).
                @MainActor func streamToolFreeWrapUp(notice: String, emptyText: String, failurePrefix: String) async {
                        do {
                            var finalReq = ChatCompletionRequest(
                                model: selectedModel ?? "default",
                                messages: buildMessages(),
                                temperature: effectiveTemp,
                                max_tokens: effectiveMaxTokensForAgent,
                                stream: true,
                                top_p: chatCfg.topPOverride,
                                frequency_penalty: nil,
                                presence_penalty: nil,
                                stop: nil,
                                n: nil,
                                tools: nil,
                                tool_choice: nil,
                                session_id: sessionId?.uuidString
                            )
                            finalReq.samplingParametersAreImplicit = true
                            turnGenerationControls.apply(to: &finalReq)
                            finalReq.isToolFreeWrapUp = true
                            finalReq.contextPositionCap = delegatedContextPositions
                            finalReq.idempotencyKey = "\(runId.uuidString):final"
                            // The request has no tools; the notice says so, so
                            // the model reports what is unfinished instead of
                            // imitating a tool call (upstream #2235). It rides
                            // the engine's notice channel (on the last tool
                            // result), as every Intel loop notice does.
                            finalReq.transientNotices = [AgentToolLoop.iterationCapWrapUpNotice]

                            let processor = StreamingDeltaProcessor(
                                turn: assistantTurn
                            ) { [weak self] in
                                self?.rebuildVisibleBlocks()
                            }
                            liveStreamProcessor = processor
                            defer { processor.finishImmediately() }

                            let stream = try await ChatExecutionContext.$currentFolderRoot
                                .withValue(folderState.rootPath) {
                                    try await ChatExecutionContext.$currentAgentId.withValue(effectiveAgentId) {
                                        try await ChatExecutionContext.$currentProjectId.withValue(projectId) {
                                            try await ChatExecutionContext.$currentSessionId.withValue(
                                                sessionId?.uuidString ?? "draft-\(effectiveAgentId.uuidString)"
                                            ) {
                                                try await ChatExecutionContext.$currentChatSessionBox.withValue(folderPromptBox) {
                                                    try await ChatExecutionContext.$agentTodoRunScope.withValue(todoRunScope) {
                                                        // `speak` ties playback to this reply (speaker
                                                        // button, row spinner).
                                                        try await ChatExecutionContext.$currentAssistantTurnId
                                                            .withValue(assistantTurn.id) {
                                                                try await ChatExecutionContext.$toolResultImagesEnabled
                                                                    .withValue(self.selectedModelSupportsImages) {
                                                                        try await ChatExecutionContext.$interactiveChatRun
                                                                            .withValue(true) {
                                                                                try await ChatExecutionContext.$currentExecutionMode.withValue(executionMode) {
                                                                                    try await ChatExecutionContext.$currentUserRequest.withValue(
                                                                                        trimmed.isEmpty ? nil : trimmed
                                                                                    ) {
                                                                                        try await engine.streamChat(request: finalReq)
                                                                                    }
                                                                                }
                                                                            }
                                                                    }
                                                            }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            for try await delta in stream {
                                noteRunProgress(delta.first == "\u{FFFE}" ? .discrete : .stream)
                                if !isRunActive(runId) { break }
                                // Hints are not text: feeding them to the processor
                                // leaked `\u{FFFE}` envelopes into the reply
                                // (upstream fixed the same leak by routing this
                                // stream through its typed decoder).
                                if let billing = StreamingBillingHint.decode(delta) {
                                    recordRouterBilling(billing, on: assistantTurn)
                                } else if let reasoning = StreamingReasoningHint.decode(delta) {
                                    processor.receiveReasoning(reasoning)
                                } else if StreamingToolHint.isSentinel(delta) {
                                    continue
                                } else if !delta.isEmpty {
                                    processor.receiveDelta(delta)
                                }
                            }
                            await processor.finalize()
                            // Nothing visible (thinking only, or nothing): say
                            // where the work stands (upstream).
                            if isRunActive(runId), assistantTurn.contentIsBlank {
                                assistantTurn.content = AgentToolLoop.iterationCapEmptyWrapUpText
                                rebuildVisibleBlocks()
                            }
                        } catch {
                            debugLog("send: final wrap-up call failed: \(error.localizedDescription)")
                            let message =
                                "The agent reached the configured step limit, and its final wrap-up failed: "
                                + error.localizedDescription
                            assistantTurn.content = message
                            lastStreamError = message
                            rebuildVisibleBlocks()
                        }
                }

                if runEndToolRejected {
                    // Upstream: a refused tool call ended the run. Classify it as
                    // errored for lifecycle cleanup, and stamp the turn that closed on
                    // the rejection (never the empty placeholder after a tool result).
                    lastStreamError = "Tool call failed."
                    if let closing = turns.last(where: {
                        $0.role == .assistant && !Self.isEmptyAssistantPlaceholder($0)
                    }), closing.terminalStopReason == nil {
                        closing.terminalStopReason = "tool_rejected"
                    }
                }

                if reachedToolLimit && isRunActive(runId) {
                    // Upstream (#2167, #2175): a todo this run wrote that still
                    // has unchecked items gets the honest step-limit message,
                    // not a tool-free wrap-up that can only guess at the
                    // unfinished work.
                    let todoKey = sessionId?.uuidString ?? "draft-\(effectiveAgentId.uuidString)"
                    var unfinishedTodoItems = 0
                    if todoRunScope.hasCurrentRunTodo, let todo = await AgentTodoStore.shared.todo(for: todoKey) {
                        unfinishedTodoItems = todo.totalCount - todo.doneCount
                    }
                    if unfinishedTodoItems > 0 {
                        let message = AgentToolLoop.unfinishedTodoCapFallback(pending: unfinishedTodoItems)
                        assistantTurn.content = message
                        lastStreamError = message
                        rebuildVisibleBlocks()
                    } else {
                        await streamToolFreeWrapUp(
                            notice: AgentToolLoop.iterationCapWrapUpNotice,
                            emptyText: AgentToolLoop.iterationCapEmptyWrapUpText,
                            failurePrefix: "The agent reached the configured step limit, and its final wrap-up failed: "
                        )
                    }
                }
                if let wrapUpNotice = runEndWrapUpNotice, isRunActive(runId) {
                    // The run stopped on a promise or a replayed failure: the text on
                    // screen is not an answer. Stream the truthful status step instead
                    // of leaving it there (upstream `RunResult.wrapUpNotice`).
                    await streamToolFreeWrapUp(
                        notice: wrapUpNotice,
                        emptyText: AgentToolLoop.incompleteWorkEmptyWrapUpText,
                        failurePrefix: "The run stopped before the work was complete, and its final status call failed: "
                    )
                }
            } catch is CancellationError {
                // Upstream Classic: a Stop is not an error. `stop()` finalises
                // the run (the user turn stays, the empty placeholder is
                // trimmed); writing "Error: cancelled" here showed a failure
                // on a reply the user ended on purpose. (Upstream's other
                // cancel source, the privacy review sheet, arrived with
                // `W-privacy-filter` stage 4.)
                lastStreamError = nil
            } catch let pfError as PrivacyFilterPipelineError {
                // Upstream: the Privacy Filter blocked the send (a detection
                // with no one to review it, a scrub that did not hold). The
                // user turn stays visible; the reply bubble says why, in words
                // (`W-privacy-filter` stage 3). A Cancel in the review sheet is
                // a `CancellationError` above, not this.
                assistantTurn = liveAssistantTurn(fallback: assistantTurn)
                assistantTurn.content = pfError.localizedDescription
                lastStreamError = pfError.localizedDescription
            } catch {
                // After tool rounds the error belongs under the tool results,
                // in the engine's newest reply; writing it to the run's first
                // reply replaced what the model said before the tools.
                // Upstream Classic: keep what already streamed and append the
                // error below it; with nothing streamed the error stands alone.
                assistantTurn = liveAssistantTurn(fallback: assistantTurn)
                providerFailedBeforeOutput =
                    ProviderRetryPolicy.isPassing(error) && ProviderRetryPolicy.didNothing(turns)
                assistantTurn.content = Self.streamErrorContent(
                    streamed: assistantTurn.content, line: ChatErrorMessages.assistantMessage(for: error))
                lastStreamError = error.localizedDescription
                // Upstream Classic: an out-of-credits failure on a Router
                // send opens the "out of credits" notice (Add credits / Not
                // now) and remembers the blocked turn for a retry after top-up.
                noteInsufficientFundsIfNeeded(error: error, blockedTurn: assistantTurn)
            }
        } }
    }

    /// Task-locals the run's `Task` inherits: the session source and (Intel)
    /// the Read Only switches of a folder handed to a delegated worker. One
    /// helper keeps `send`'s nesting within the type checker's limit.
    private func bindingRunTaskLocals(_ body: () -> Task<Void, Never>) -> Task<Void, Never> {
        ChatExecutionContext.$inheritedFolderRestriction.withValue(inheritedFolderRestriction) {
            ChatExecutionContext.$currentSessionSource.withValue(source, operation: body)
        }
    }

    /// When a send fails because the router account is out of credits, surface
    /// the "out of credits" notice and remember the blocked turn so a
    /// post-top-up retry can resume. No-op for non-router sessions or other
    /// errors. Never starts a purchase: the notice only opens the existing
    /// Credits top-up sheet.
    func noteInsufficientFundsIfNeeded(error: Error, blockedTurn: ChatTurn) {
        guard isOsaurusRouterSession || isRouterBilledForInsufficientFunds(),
            OsaurusRouter.isInsufficientFundsError(error.localizedDescription)
        else { return }
        insufficientFundsAlert = true
        insufficientFundsTurnId = blockedTurn.id
        // Baseline from the authoritative balance (no charge happened, so it
        // is the true shortfall). Left nil until the refresh lands so the
        // refresh's own change does not read as a top-up.
        balanceMicroAtInsufficientFunds = nil
        let refresh = routerBalanceRefresh
        Task { [weak self] in
            let micro = await refresh()
            self?.balanceMicroAtInsufficientFunds = micro
        }
    }

    /// Offer a one-tap retry once the balance is restored after an
    /// insufficient-funds failure (called when the account balance changes;
    /// it auto-refreshes on app activation when returning from the browser).
    /// Only while the blocked turn is still last: `regenerate` truncates
    /// everything from that turn onward.
    func handleBalanceChangeForRetry() {
        guard let blockedId = insufficientFundsTurnId,
            let baseline = balanceMicroAtInsufficientFunds
        else { return }
        guard turns.last?.id == blockedId else {
            clearInsufficientFundsRetryState()
            return
        }
        let currentMicro = routerBalanceMicro()
        guard currentMicro > baseline, currentMicro > 0 else { return }
        topUpRetryAlert = true
    }

    /// Retry the blocked message by regenerating that turn (a fresh run that
    /// re-bills by design); only while it is still the last turn.
    func retryInsufficientFundsTurn() {
        defer { clearInsufficientFundsRetryState() }
        guard let blockedId = insufficientFundsTurnId, turns.last?.id == blockedId else { return }
        regenerate(turnId: blockedId)
    }

    func clearInsufficientFundsRetryState() {
        insufficientFundsTurnId = nil
        balanceMicroAtInsufficientFunds = nil
        topUpRetryAlert = false
    }

    /// Upstream Classic's catch: text the model already streamed stays, and
    /// the error goes below it after a blank line; with nothing streamed the
    /// error stands alone (Intel keeps its `Error: ` prefix).
    nonisolated static func streamErrorContent(streamed: String, message: String) -> String {
        streamErrorContent(streamed: streamed, line: "Error: \(message)")
    }

    /// Same, for a line already classified by `ChatErrorMessages`.
    nonisolated static func streamErrorContent(streamed: String, line: String) -> String {
        let hasText = streamed.contains { !$0.isWhitespace }
        return hasText ? streamed + "\n\n" + line : line
    }

    /// Intel: `CloudChatEngine` streams each reply after a tool result into a
    /// fresh assistant turn, and `processStreamDeltas` hands the newest one
    /// back only when the stream ends cleanly. After a throw, this run's
    /// newest reply is the last turn.
    func liveAssistantTurn(fallback: ChatTurn) -> ChatTurn {
        guard let last = turns.last, last.role == .assistant else { return fallback }
        return last
    }
}

/// Backs the "also delete your message" checkbox in the delete-response
/// confirmation. Observing it (rather than a plain `@State` binding) lets the
/// checkbox live inside a `ThemedAlertCenter`-presented accessory, which is
/// constructed once at present time rather than re-rendered by `ChatView`'s
/// own body. Upstream c4d9d140.
@MainActor
final class DeleteMessageOptions: ObservableObject {
    @Published var alsoDeleteUserMessage: Bool = false
}

/// Checkbox rendered as the delete-response confirmation accessory. Ticking it
/// escalates the delete from "just this response" to the whole exchange.
private struct DeleteAlsoUserMessageToggle: View {
    @Environment(\.theme) private var theme
    @ObservedObject var options: DeleteMessageOptions

    var body: some View {
        Toggle(isOn: $options.alsoDeleteUserMessage) {
            Text("Also delete my message", bundle: .module)
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
        }
        .toggleStyle(.checkbox)
    }
}

// MARK: - ChatView

struct ChatView: View {
    // MARK: - Window State

    /// Per-window state container (isolates this window from shared singletons)
    @ObservedObject private var windowState: ChatWindowState

    // MARK: - Environment & State

    @Environment(\.colorScheme) private var colorScheme

    @State private var focusTrigger: Int = 0
    /// Privacy-filter review sheet payload. Set by the `PrivacyReviewService`
    /// presenter registered in `.task` below, presented via `.sheet(item:)`
    /// (`W-privacy-filter` stage 4, upstream's `ChatView`).
    @State private var pendingRedactionReview: RedactionReviewState? = nil
    /// This window's presenter registration; handed back at teardown so
    /// another window's registration is not clobbered.
    @State private var privacyPresenterToken: PresenterToken? = nil
    @State private var isPinnedToBottom: Bool = true
    @State private var scrollToBottomTrigger: Int = 0
    @State private var keyMonitor: Any?
    // Inline editing state
    @State private var editingTurnId: UUID?
    @State private var editText: String = ""
    @State private var userImagePreview: NSImage?
    /// The chat's image attachments, opened on the tapped one; takes
    /// precedence over `userImagePreview` in the same sheet (upstream #3775).
    @State private var userImageGallery: (items: [ImageGalleryItem], startIndex: Int)?
    // Bonjour agent connection
    @State private var pendingDiscoveredAgent: DiscoveredAgent? = nil
    // Minimap
    @State private var activeMinimapTurnId: UUID?
    // Owns the minimap's expanded state here (stable identity) so it survives the
    // AnyView erasure on the messageThread closure. (Renée, 2026-06-13.)
    @State private var isMinimapExpanded: Bool = false
    @State private var scrollToTurnId: UUID?
    @State private var scrollToTurnTrigger: Int = 0
    // In-conversation find (Cmd+F). Visibility lives on `windowState` so the
    // window-level key monitor can toggle it; query/matches are view state.
    @State private var findQuery: String = ""
    /// `findQuery` after the typing debounce; what highlights and matches
    /// are computed from (upstream #1969).
    @State private var debouncedFindQuery: String = ""
    @State private var findDebounceTask: Task<Void, Never>?
    @State private var findSpinnerTask: Task<Void, Never>?
    @State private var isFindSearchPending: Bool = false
    /// Off-main match scan in flight; superseded scans are cancelled.
    @State private var findComputeTask: Task<Void, Never>?
    /// Every `debouncedFindQuery` occurrence in the conversation, in order.
    @State private var findMatches: [ChatFindMatch] = []
    @State private var findMatchIndex: Int = 0
    /// Occurrence (within the turn) the last find jump targeted; nil when the
    /// pending scroll request came from the minimap instead of the find bar.
    @State private var scrollToFindOccurrence: Int?
    // What's New modal
    @State private var pendingWhatsNew: WhatsNewRelease? = nil
    @State private var showAutoSpeakPrompt: Bool = false

    /// Convenience accessor for the window's theme
    private var theme: ThemeProtocol { windowState.theme }

    /// Convenience accessor for the window ID
    private var windowId: UUID { windowState.windowId }

    /// True while any prompt overlay (secret, clarify) is mounted.
    /// Drives the dim/blur on the message thread + main input bar so
    /// the prompt visibly takes the foreground. Single source of truth
    /// is `session.promptQueue.current`.
    private var isPromptOverlayActive: Bool {
        session.promptQueue.current != nil
    }

    /// Picker items filtered to the active Bonjour provider's models when a
    /// remote agent is selected, or ALL models (local + user-configured
    /// remote providers) when no remote agent is active.
    ///
    /// Prior to this fix, the no-agent branch hid every `.remote` model
    /// from the picker — which was correct for keeping Bonjour-discovered
    /// models from leaking into the local-only view, but also suppressed
    /// manually-configured remote providers (Ollama, custom OpenAI
    /// endpoints, etc.). Since user-configured providers are always
    /// intentional, they should be visible regardless of Bonjour state.
    private var filteredPickerItems: [ModelPickerItem] {
        if let providerId = windowState.selectedDiscoveredAgentProviderId {
            // Bonjour agent active: show only that agent's models.
            return session.pickerItems.filter {
                if case .remote(_, let id) = $0.source { return id == providerId }
                return false
            }
        }
        // No Bonjour agent: show everything — local, foundation, and
        // user-configured remote providers.
        return session.pickerItems
    }

    /// Observed session - needed to properly propagate @Published changes from ChatSession
    @ObservedObject private var observedSession: ChatSession

    /// Convenience accessor for the session (uses observedSession for proper SwiftUI updates)
    private var session: ChatSession { observedSession }

    // MARK: - Initializers

    /// Multi-window initializer with window state
    init(windowState: ChatWindowState) {
        _windowState = ObservedObject(wrappedValue: windowState)
        _observedSession = ObservedObject(wrappedValue: windowState.session)
    }

    /// Convenience initializer with window ID and optional initial state
    init(
        windowId: UUID,
        initialAgentId: UUID? = nil,
        initialSessionData: ChatSessionData? = nil
    ) {
        let agentId = initialSessionData?.agentId ?? initialAgentId ?? Agent.defaultId
        let state = ChatWindowState(
            windowId: windowId,
            agentId: agentId,
            sessionData: initialSessionData
        )
        _windowState = ObservedObject(wrappedValue: state)
        _observedSession = ObservedObject(wrappedValue: state.session)
    }

    private func showOnboardingAndClose() {
        ChatWindowManager.shared.closeWindow(id: windowState.windowId)
    }

    private func noteDiscoveredAgentSelected(_ agent: DiscoveredAgent) {
        Task { @MainActor in selectDiscoveredAgent(agent) }
    }

    private func handleChatToolbarSelectDiscovered(_ notification: Notification) {
        let winId = windowState.windowId
        guard let targetWindowId = notification.userInfo?["windowId"] as? UUID else { return }
        guard targetWindowId == winId else { return }
        guard let d = notification.object as? DiscoveredAgent else { return }
        DispatchQueue.main.async { selectDiscoveredAgent(d) }
    }

    private func relayAgentReceived(_ notification: Notification) {
        let winId = windowState.windowId
        guard let targetWindowId = notification.userInfo?["windowId"] as? UUID else { return }
        guard targetWindowId == winId else { return }
        guard let relay = notification.object as? PairedRelayAgent else { return }
        connectToRelayAgent(relay)
    }

    private func showMgmtWindow(_ tab: ManagementTab) {
        AppDelegate.shared?.showManagementWindow(initialTab: tab)
    }

    @ViewBuilder
    private func whatsNewContent(_ release: WhatsNewRelease) -> some View {
        WhatsNewModal(
            release: release,
            onClose: {
                WhatsNewGate.markShown(version: release.version)
                pendingWhatsNew = nil
            },
            onAction: { action in
                WhatsNewGate.markShown(version: release.version)
                pendingWhatsNew = nil
                switch action {
                case .openSandboxSettings: showMgmtWindow(.sandbox)
                case .openAPIKeysSettings: showMgmtWindow(.server)
                case .openSecurityDoc(let url): NSWorkspace.shared.open(url)
                case .openPrivacySettings: showMgmtWindow(.privacy)
                case .openStorageSettings, .exportPlaintextBackup:
                    // Storage lives in General → Advanced → Data & Storage
                    // (upstream #2950); the landing opens the disclosure.
                    showMgmtWindow(.settings)
                    DispatchQueue.main.async {
                        SettingsHighlightCoordinator.shared.request("storage.encryption")
                    }
                }
            }
        )
        .environment(\.theme, windowState.theme)
    }

    private func onPickerItemsChanged(_ newItems: [ModelPickerItem]) {
        guard let providerId = windowState.selectedDiscoveredAgentProviderId else { return }
        var providerItems: [ModelPickerItem] = []
        for item in newItems {
            if item.source.remoteProviderId == providerId { providerItems.append(item) }
        }
        guard let firstItem = providerItems.firstChatCapable else { return }
        let modelId = session.selectedModel
        var matched: ModelPickerItem?
        for item in newItems { if item.id == modelId { matched = item; break } }
        var currentIsFromProvider = false
        if let item = matched {
            currentIsFromProvider = (item.source.remoteProviderId == providerId)
        }
        if !currentIsFromProvider {
            session.selectedModel = firstItem.id
        }
    }

    private func onChangeSelectedProvider(_ providerId: UUID?) {
        guard providerId == nil else { return }
        let agentModel: String? = AgentManager.shared.effectiveModel(for: windowState.agentId)
        if let model = agentModel {
            let items: [ModelPickerItem] = session.pickerItems
            var found = false
            for item in items { if item.id == model { found = true; break } }
            if found { session.selectedModel = model; return }
        }
        if let firstChat = session.pickerItems.firstChatCapable {
            session.selectedModel = firstChat.id
        }
    }

    @ViewBuilder
    private func agentSheetContent(_ agent: DiscoveredAgent) -> some View {
        if agent.address != nil {
            PairingSheet(agent: agent) { apiKey, isPermanent in
                connectToDiscoveredAgent(agent, token: apiKey, isEphemeral: !isPermanent)
                pendingDiscoveredAgent = nil
            } onCancel: {
                pendingDiscoveredAgent = nil
            }
            .environment(\.theme, windowState.theme)
        } else {
            BonjourTokenSheet(agentName: agent.name) { token in
                connectToDiscoveredAgent(agent, token: token)
                pendingDiscoveredAgent = nil
            } onCancel: {
                pendingDiscoveredAgent = nil
            }
            .environment(\.theme, windowState.theme)
        }
    }

    var body: some View {
#if OSAURUS_INTEL
        chatModeContent
            // Upstream's declarative-config plan modal: the one review surface
            // for `osaurus_config` applies (stage 4 replaced Intel's own
            // `IntelConfigPlanApprovalCard` / `orchestrator_config`).
            // #3721: only the window of the chat that asked shows it.
            .overlay {
                ConfigApprovalModal(windowId: windowState.windowId, activeSessionId: windowState.session.sessionId)
            }
            // Chat ▸ Focus Message Field (⌘L) and Edit ▸ Find ▸ Find Next /
            // Previous (upstream #3597).
            .onChange(of: windowState.composerFocusRequestID) { _ in
                focusTrigger &+= 1
            }
            .onChange(of: windowState.findStepRequest) { request in
                guard let request else { return }
                advanceFindMatch(by: request.delta)
            }
            .onChange(of: observedSession.promptQueue.current?.id) { newValue in
                // Hand keyboard focus back to the composer once the last
                // prompt resolves — it was hit-test disabled while the
                // overlay was up and nothing else refocuses it (upstream
                // #1468).
                if newValue == nil {
                    focusTrigger &+= 1
                }
            }
            // Privacy-filter redaction review (upstream). The pipeline
            // suspends on a continuation in `RedactionReviewState`; the sheet's
            // Approve / Cancel resolve it (Escape resolves as Cancel through
            // `sheetDismissed()`), and we only clear our payload.
            .sheet(item: $pendingRedactionReview) { state in
                RedactionReviewSheet(state: state)
                    .intelSheetChrome(windowState.theme)
                    .onDisappear { pendingRedactionReview = nil }
            }
            .task {
                privacyPresenterToken = PrivacyReviewService.shared.registerPresenter { state in
                    pendingRedactionReview = state
                }
            }
            .onDisappear {
                if let token = privacyPresenterToken {
                    PrivacyReviewService.shared.unregisterPresenter(token)
                    privacyPresenterToken = nil
                }
            }
#else
        chatModeContent
#endif
    }

    /// Shared overlay layer for in-chat prompts (secrets + clarify).
    /// Renders a subtle backdrop scrim behind the prompt card and
    /// switches between concrete overlays based on the current item in
    /// `session.promptQueue`. Keyed off `current?.id` so consecutive
    /// prompts crossfade in place rather than the new card snapping in.
    /// The scrim is intentionally non-dismissive (these are deliberate
    /// pauses, not modals); ESC still cancels via the card.
    @ViewBuilder
    private var promptOverlayLayer: some View {
        let current = session.promptQueue.current
        ZStack {
            if current != nil {
                Color.black
                    .opacity(theme.isDark ? 0.28 : 0.18)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .allowsHitTesting(true)
            }

            Group {
                switch current {
                case .secret(let s):
                    SecretPromptOverlay(
                        state: s,
                        isStillQueued: { [weak session] in session?.promptQueue.holds(s) ?? false }
                    ) {
                        session.promptQueue.advance()
                    }
                case .clarify(let c):
                    ClarifyPromptOverlay(
                        state: c,
                        questionsAfter: session.promptQueue.pendingClarifyCount,
                        isStillQueued: { [weak session] in session?.promptQueue.holds(c) ?? false }
                    ) {
                        session.promptQueue.advance()
                    }
                case .none:
                    EmptyView()
                }
            }
            .id(current?.id)
            .transition(.opacity)

            // Upstream: desktop-subagent confirmations (AppleScript scripts,
            // later Computer Use actions). Process-wide queue, so a loop with
            // no ChatSession handle can park a request here.
            // #3721: only in the window of the chat that asked.
            ComputerUseConfirmOverlay(
                hostWindowId: windowState.windowId,
                activeSessionId: windowState.session.sessionId
            )
        }
        .animation(theme.springAnimation(), value: current?.id)
    }

    /// Chat mode content — extracted to ChatContentView struct
    private var chatModeContent: some View {
        ChatContentView(
            windowState: windowState,
            observedSession: observedSession,
            session: session,
            pendingWhatsNew: $pendingWhatsNew,
            pendingDiscoveredAgent: $pendingDiscoveredAgent,
            focusTrigger: $focusTrigger,
            isPinnedToBottom: $isPinnedToBottom,
            filteredPickerItems: filteredPickerItems,
            theme: theme,
            keyMonitor: keyMonitor as Any?,
            chatBackground: AnyView(chatBackground),
            chatHeader: AnyView(chatHeader),
            emptyStateView: AnyView(emptyStateView),
            messageThread: { w, h in AnyView(messageThread(w, h)) },
            promptOverlayLayer: AnyView(promptOverlayLayer),
            onChatOverlayActivated: {},
            onSetupFindKeyMonitor: { setupKeyMonitor() },
            onCleanupFindKeyMonitor: { cleanupKeyMonitor() },
            handleChatToolbarSelectDiscovered: { n in handleChatToolbarSelectDiscovered(n) },
            onRelayAgentNotify: { n in relayAgentReceived(n) },
            onPickerItemsChanged: { items in onPickerItemsChanged(items) },
            onChangeSelectedProvider: { id in onChangeSelectedProvider(id) },
            whatsNewContent: { r in AnyView(whatsNewContent(r)) },
            agentSheetContent: { a in AnyView(agentSheetContent(a)) }
        )
    }

    /// Called when the user picks a discovered agent from the menu.
    /// If a persistent (non-ephemeral) paired provider already exists for this agent,
    /// connect directly without showing the pairing sheet.
    private func selectDiscoveredAgent(_ agent: DiscoveredAgent) {
        let manager = RemoteProviderManager.shared
        let hasPersistentProvider = manager.configuration.providers.contains(where: {
            $0.providerType == .osaurus
                && $0.remoteAgentId == agent.id
                && !manager.isEphemeral(id: $0.id)
        })
        if hasPersistentProvider {
            connectToDiscoveredAgent(agent, token: "", isEphemeral: false)
        } else {
            pendingDiscoveredAgent = agent
        }
    }

    private func connectToDiscoveredAgent(_ agent: DiscoveredAgent, token: String, isEphemeral: Bool = true) {
        // Strip trailing dot from mDNS hostnames (e.g. "device.local." -> "device.local")
        let rawHost = agent.host ?? "localhost"
        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        let manager = RemoteProviderManager.shared

        let providerId: UUID
        // Reuse an existing Osaurus provider that already targets the same agent
        if let existing = manager.configuration.providers.first(where: {
            $0.providerType == .osaurus && $0.remoteAgentId == agent.id
        }) {
            providerId = existing.id
            var updated = existing
            updated.host = host
            updated.providerProtocol = .http
            updated.port = agent.port
            updated.enabled = true
            if let address = agent.address { updated.remoteAgentAddress = address }
            if !token.isEmpty {
                updated.authType = .apiKey
                manager.updateProvider(updated, apiKey: token)
            } else {
                manager.updateProvider(updated, apiKey: nil)
            }
            Task { try? await manager.connect(providerId: existing.id) }
        } else {
            // Use basePath="" so URLs are constructed directly as /agents/{id}/run
            let provider = RemoteProvider(
                name: agent.name,
                host: host,
                providerProtocol: .http,
                port: agent.port,
                basePath: "",
                authType: token.isEmpty ? .none : .apiKey,
                providerType: .osaurus,
                enabled: true,
                autoConnect: true,
                remoteAgentId: agent.id,
                remoteAgentAddress: agent.address
            )
            providerId = provider.id
            manager.addProvider(provider, apiKey: token.isEmpty ? nil : token, isEphemeral: isEphemeral)
        }

        windowState.selectedRelayAgent = nil
        windowState.selectedDiscoveredAgent = agent
        windowState.selectedDiscoveredAgentProviderId = providerId
        windowState.refreshPairedRelayAgents()
        session.reset()
        Task { await session.refreshPickerItems() }
    }

    private func connectToRelayAgent(_ relay: PairedRelayAgent) {
        let relayHost = "\(relay.remoteAgentAddress).agent.osaurus.ai"
        let manager = RemoteProviderManager.shared

        guard let existing = manager.configuration.providers.first(where: { $0.id == relay.providerId }) else {
            return
        }

        var updated = existing
        updated.host = relayHost
        updated.providerProtocol = .https
        updated.port = nil
        updated.enabled = true
        manager.updateProvider(updated, apiKey: nil)
        Task { try? await manager.connect(providerId: relay.providerId) }

        windowState.selectedDiscoveredAgent = nil
        windowState.selectedRelayAgent = relay
        windowState.selectedDiscoveredAgentProviderId = relay.providerId
        session.reset()
        Task { await session.refreshPickerItems() }
    }

    // MARK: - Empty State

    /// The chat empty-state surface, lifted into its own `@ViewBuilder`
    /// helper so the cumulative type-checker work in `body` stays under
    /// the budget — adding modifiers to the inline `ChatEmptyState(...)`
    /// here previously tipped the surrounding ZStack expression past the
    /// "unable to type-check in reasonable time" threshold.
    @ViewBuilder
    private var emptyStateView: some View {
        ChatEmptyState(
            hasModels: true,
            selectedModel: session.selectedModel,
            agents: windowState.agents,
            activeAgentId: windowState.agentId,
            // Hidden bar shows nothing, a hidden bar keeps its list (#3695).
            quickActions: windowState.activeAgent.actionBarQuickActions(
                defaults: AgentQuickAction.defaultChatQuickActions),
            onOpenModelManager: {
                AppDelegate.shared?.showManagementWindow(initialTab: .models)
            },
            onUseFoundation: windowState.foundationModelAvailable
                ? {
                    session.selectedModel =
                        session.pickerItems.firstChatCapable?.id
                        ?? "foundation"
                } : nil,
            onQuickAction: { prompt in
                session.input = prompt
            },
            onOpenOnboarding: nil,
            activeDiscoveredAgent: windowState.selectedDiscoveredAgent,
            activeRelayAgent: windowState.selectedRelayAgent
        )
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    // MARK: - Background

    private var chatBackground: some View {
        ZStack {
            ThemedBackgroundLayer(
                cachedBackgroundImage: windowState.cachedBackgroundImage,
                showSidebar: windowState.showSidebar
            )

            if theme.glassEnabled {
                ThemedGlassSurface(
                    cornerRadius: 24,
                    topLeadingRadius: windowState.showSidebar ? 0 : nil,
                    bottomLeadingRadius: windowState.showSidebar ? 0 : nil
                )
                .allowsHitTesting(false)

                let baseBacking = theme.windowBackingOpacity
                let backingOpacity = baseBacking * (0.4 + theme.glassOpacityPrimary * 0.6)

                LinearGradient(
                    colors: [
                        theme.primaryBackground.opacity(backingOpacity + theme.glassOpacityPrimary * 0.3),
                        theme.primaryBackground.opacity(backingOpacity + theme.glassOpacitySecondary * 0.2),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: windowState.showSidebar ? 0 : 24,
                        bottomLeadingRadius: windowState.showSidebar ? 0 : 24,
                        bottomTrailingRadius: 24,
                        topTrailingRadius: 24,
                        style: .continuous
                    )
                )
                .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Header

    private var chatHeader: some View {
        Color.clear
            .frame(height: 52)
            .allowsHitTesting(false)
    }

    // MARK: - Message Thread

    /// Isolated message thread view to prevent cascading re-renders
    private func messageThread(_ width: CGFloat, _ height: CGFloat) -> some View {
        ChatPerfTrace.shared.count("body.messageThread")
        // do not read `session.visibleBlocks` here as that would
        // subscribe this enclosing body to per-sync changes (via ChatSession's
        // objectWillChange, if visibleBlocks were @Published) and/or delay the
        // reactivity needed by the table. `IsolatedThreadView` observes the
        // store directly, so only *its* body re-runs on per-token updates
        let displayName = windowState.cachedAgentDisplayName
        let lastAssistantTurnId = session.lastAssistantTurnIdForThread
        let blocks = session.visibleBlocks
        let minimapMarkers = buildMinimapMarkers(from: blocks)

        let inlineInsetHeight = agentInlineInsetHeight

        // Thread + agent chrome in a ZStack, CLIPPED to the slot height so the
        // scroll view's Ventura over-sizing (see CenteredMessageScrollView) can't
        // bleed behind the header/composer. The minimap and scroll-to-bottom
        // button are `.overlay`s on this clipped frame: sized to the (stable)
        // thread area so they can't spill into the header/composer, yet not
        // themselves clipped — the minimap can still expand + scroll.
        // (Renée, 2026-06-13.)
        return ZStack {
            // Thread reserves a small top inset matching the *collapsed*
            // pill stack height so the topmost message stays visible
            // above the floating chrome. Expanded cards float over
            // content (semi-transparent material lets the conversation
            // read through). The inset animates with the same spring
            // as the pill mount/unmount so the thread visibly slides
            // when the agent emits a todo or completes.
            IsolatedThreadView(
                store: session.visibleBlocksStore,
                width: width,
                agentName: displayName,
                agentAvatar: windowState.cachedActiveAgent.avatar,
                agentCustomAvatarPath: windowState.cachedActiveAgent.customAvatarURL?.path,
                isStreaming: session.isStreaming,
                lastAssistantTurnId: lastAssistantTurnId,
                expandedBlocksStore: session.expandedBlocksStore,
                scrollPositionStore: session.scrollPositionStore,
                scrollToBottomTrigger: scrollToBottomTrigger,
                onScrolledToBottom: { isPinnedToBottom = true },
                onScrolledAwayFromBottom: { isPinnedToBottom = false },
                onCopy: copyTurnContent,
                onRegenerate: regenerateTurn,
                onEdit: beginEditingTurn,
                onDelete: deleteTurn,
                onSpeak: speakTurnContent,
                onDeleteMessage: confirmDeleteAssistantMessage,
                onFollowUpTap: { [weak session] suggestion in session?.sendFollowUp(suggestion) },
                editingTurnId: editingTurnId,
                editText: $editText,
                onConfirmEdit: confirmEditAndRegenerate,
                onCancelEdit: cancelEditing,
                onUserImagePreview: openUserAttachmentPreview(attachmentId:),
                onImagePreviewImage: { userImagePreview = $0 },
                onVisibleTopUserTurnChanged: { turnId in
                    activeMinimapTurnId = turnId
                },
                scrollToTurnId: scrollToTurnId,
                scrollToTurnTrigger: scrollToTurnTrigger,
                searchHighlightQuery: windowState.isFindBarVisible
                    ? debouncedFindQuery.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                searchCurrentTurnId: currentFindMatch?.turnId,
                searchCurrentOccurrence: currentFindMatch?.occurrence ?? 0,
                scrollToFindOccurrence: scrollToFindOccurrence,
                sessionRedactions: session.sessionRedactions,
                linkContext: chatLinkContext
            )
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: inlineInsetHeight)
                    .animation(theme.springAnimation(), value: inlineInsetHeight)
            }

            // Floating agent-loop chrome (Todo / Done) — top-anchored
            // overlay. Lives in the ZStack as a sibling to the thread
            // so it doesn't consume vertical space; pills compact, cards
            // expand on hover/pin (see `AgentInlineBlocks.swift`).
            VStack(spacing: AgentInlineBlockMetrics.stackSpacing) {
                agentInlineBlocks
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(session.lastCompletionSummary != nil || session.currentTodo != nil)

            // Find bar overlay (Cmd+F) — top-trailing, above the thread.
            if windowState.isFindBarVisible {
                VStack {
                    HStack {
                        Spacer()
                        ChatFindBar(
                            query: $findQuery,
                            focusTrigger: windowState.findBarFocusRequestID,
                            isSearching: isFindSearchPending,
                            matchIndex: findMatchIndex,
                            matchCount: findMatches.count,
                            onPrevious: { advanceFindMatch(by: -1) },
                            onNext: { advanceFindMatch(by: 1) },
                            onClose: { windowState.isFindBarVisible = false }
                        )
                        .padding(.trailing, 16)
                        .padding(.top, inlineInsetHeight + 8)
                    }
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .onChange(of: findQuery) { query in
                    scheduleFindRecompute(query: query)
                }
                .onChange(of: session.turns.count) { _ in
                    recomputeFindMatches(query: debouncedFindQuery, jumpToFirst: false)
                }
                .onAppear {
                    debouncedFindQuery = findQuery
                    recomputeFindMatches(query: findQuery, jumpToFirst: false)
                }
                .onDisappear {
                    findDebounceTask?.cancel()
                    findDebounceTask = nil
                    findSpinnerTask?.cancel()
                    findSpinnerTask = nil
                    findComputeTask?.cancel()
                    findComputeTask = nil
                    isFindSearchPending = false
                }
            }
        }
        .frame(height: height)
        .clipped()
        // Minimap — sized to the clipped thread frame (so it can't spill into the
        // header/composer) but drawn as an overlay so it isn't itself clipped;
        // expanded, it fills the height and scrolls internally. (Renée, 2026-06-13.)
        .overlay {
            if minimapMarkers.count >= 2 {
                GeometryReader { proxy in
                    ChatMinimap(
                        markers: minimapMarkers,
                        activeMarkerId: activeMinimapTurnId,
                        availableHeight: proxy.size.height,
                        onSelect: { turnId in
                            scrollToTurnId = turnId
                            scrollToFindOccurrence = nil
                            scrollToTurnTrigger &+= 1
                        },
                        isExpanded: $isMinimapExpanded
                    )
                    .padding(.trailing, ChatMinimap.trailingInset(threadWidth: proxy.size.width))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
                // Bound the minimap to the message area and CLIP it, so a long
                // chat's tall tick strip can't spill into the header/composer.
                // (Expanded, the minimap fills this height and scrolls.)
                // (Renée, 2026-06-13.)
                .frame(height: max(0, height - 16))
                .clipped()
                .allowsHitTesting(true)
            }
        }
        // Scroll-to-bottom button, pinned to the bottom-right of the thread frame
        // (above the composer), bounded to the thread area. (Renée, 2026-06-13.)
        .overlay(alignment: .bottomTrailing) {
            ScrollToBottomButton(
                isPinnedToBottom: isPinnedToBottom,
                hasTurns: session.hasVisibleThreadMessages,
                onTap: {
                    isPinnedToBottom = true
                    scrollToBottomTrigger += 1
                }
            )
        }
        .sheet(
            isPresented: Binding(
                get: { userImageGallery != nil || userImagePreview != nil },
                set: {
                    if !$0 {
                        userImageGallery = nil
                        userImagePreview = nil
                    }
                }
            )
        ) {
            if let gallery = userImageGallery {
                ImageGalleryFullScreenView(items: gallery.items, index: gallery.startIndex)
                    .imageFullScreenSheetPresentation()
                    .intelSheetChrome(theme)
            } else if let img = userImagePreview {
                ImageFullScreenView(image: img, altText: "")
                    .imageFullScreenSheetPresentation()
                    .intelSheetChrome(theme)
            }
        }
        // Compaction dialog (upstream). On Intel it opens only to pick a
        // model when none is known; dismissal routes through the session.
        .sheet(
            isPresented: Binding(
                get: { observedSession.showCompactionDialog },
                set: { isShown in
                    if !isShown, observedSession.showCompactionDialog {
                        observedSession.cancelCompactionDialog()
                    }
                }
            )
        ) {
            CompactionDialogView(session: observedSession)
                .environment(\.theme, theme)
                .intelControlRendering(theme: theme)
        }
        // re-pin to bottom when any in-chat prompt overlay opens. previously
        // wired on the MessageThreadView itself. hoisted here after the store
        // isolation so only ChatView's @State pin toggles, not the thread's
        // per-sync data path
        .onReceive(NotificationCenter.default.publisher(for: .chatOverlayActivated)) { _ in
            isPinnedToBottom = true
        }
    }

    /// Floating agent-loop chrome rendered as a top-anchored overlay
    /// over the message thread (see `messageThread(_:)`). Each block
    /// is gated on the corresponding `@Published` state on
    /// `ChatSession`; nothing renders when the state is nil/empty.
    ///
    /// Order: Todo at the top (compact, persistent state); the Done
    /// banner sits below the Todo as a translucent overlay. The thread
    /// inset only reserves space for the Todo pill — the Done banner
    /// floats over conversation content until the user dismisses it.
    ///
    /// `clarify` used to live here too but has been promoted to a
    /// bottom-pinned overlay (see `promptOverlayLayer`) so the question
    /// stays anchored above the input bar instead of floating above the
    /// thread.
    @ViewBuilder
    private var agentInlineBlocks: some View {
        if let todo = session.currentTodo {
            InlineTodoBlock(todo: todo)
                .transition(
                    .opacity
                        .combined(with: .move(edge: .top))
                        .combined(with: .scale(scale: 0.96, anchor: .top))
                )
        }
        if let summary = session.lastCompletionSummary {
            InlineCompleteBlock(
                summary: summary,
                isBlocked: session.lastCompletionWasBlocked,
                onDismiss: { [weak session] in
                    session?.lastCompletionSummary = nil
                    session?.lastCompletionWasBlocked = false
                }
            )
            // Asymmetric transition: appear with a soft slide+scale so
            // arrival reads as "new event"; dismiss with pure opacity
            // so it cleanly fades away when the user clicks ×.
            .transition(
                .asymmetric(
                    insertion: .opacity
                        .combined(with: .move(edge: .top))
                        .combined(with: .scale(scale: 0.96, anchor: .top)),
                    removal: .opacity
                )
            )
        }
    }

    /// Top safe-area inset reserved for the floating Todo pill so the
    /// topmost message stays visible underneath it. The Done banner
    /// (when present) intentionally overlays content beneath the Todo
    /// — it's a transient notification the user dismisses, not a
    /// persistent layout fixture, so reserving space for it would just
    /// chop the visible chat. Returns 0 when no Todo is active.
    private var agentInlineInsetHeight: CGFloat {
        guard session.currentTodo != nil else { return 0 }
        let topPadding: CGFloat = 4
        let bottomBuffer: CGFloat = 6
        return topPadding + AgentInlineBlockMetrics.collapsedPillHeight + bottomBuffer
    }

}

/// Isolates the streaming-driven `visibleBlocks` observation from `ChatView`'s
/// body. This view is the only place `VisibleBlocksStore.objectWillChange`
/// propagates into SwiftUI; ChatView and its other children (FloatingInputCard,
/// toolbar, sidebar) stay outside the subscription and do not re-evaluate on
/// every streaming sync.
private struct IsolatedThreadView: View {
    @ObservedObject var store: VisibleBlocksStore
    let width: CGFloat
    let agentName: String
    let agentAvatar: String?
    let agentCustomAvatarPath: String?
    let isStreaming: Bool
    let lastAssistantTurnId: UUID?
    let expandedBlocksStore: ExpandedBlocksStore
    let scrollPositionStore: ThreadScrollPositionStore
    let scrollToBottomTrigger: Int
    let onScrolledToBottom: () -> Void
    let onScrolledAwayFromBottom: () -> Void
    let onCopy: (UUID) -> Void
    let onRegenerate: ((UUID) -> Void)?
    let onEdit: ((UUID) -> Void)?
    let onDelete: ((UUID) -> Void)?
    let onSpeak: ((UUID) -> Void)?
    let onDeleteMessage: ((UUID) -> Void)?
    var onFollowUpTap: ((String) -> Void)? = nil
    let editingTurnId: UUID?
    let editText: Binding<String>?
    let onConfirmEdit: (() -> Void)?
    let onCancelEdit: (() -> Void)?
    let onUserImagePreview: ((String) -> Void)?
    /// A generated (markdown) image was clicked: open it full screen
    /// (upstream #2381).
    var onImagePreviewImage: ((NSImage) -> Void)? = nil
    var onVisibleTopUserTurnChanged: ((UUID?) -> Void)? = nil
    var scrollToTurnId: UUID? = nil
    var scrollToTurnTrigger: Int = 0
    /// Active in-conversation find query (Cmd+F); empty when the bar is closed.
    var searchHighlightQuery: String = ""
    var searchCurrentTurnId: UUID? = nil
    var searchCurrentOccurrence: Int = 0
    var scrollToFindOccurrence: Int? = nil
    /// Privacy Filter pairs (original -> placeholder) approved in this chat,
    /// for inline highlights in the bubbles (`W-privacy-filter` stage 3).
    var sessionRedactions: [String: String] = [:]
    /// Per-chat filesystem context used when resolving clicked file links (#3741).
    var linkContext: ChatLinkContext = ChatLinkContext()

    var body: some View {
        let _ = ChatPerfTrace.shared.count("body.IsolatedThreadView")
        MessageThreadView(
            blocks: store.blocks,
            groupHeaderMap: store.groupHeaderMap,
            width: width,
            agentName: agentName,
            agentAvatar: agentAvatar,
            agentCustomAvatarPath: agentCustomAvatarPath,
            isStreaming: isStreaming,
            lastAssistantTurnId: lastAssistantTurnId,
            expandedBlocksStore: expandedBlocksStore,
            scrollPositionStore: scrollPositionStore,
            scrollToBottomTrigger: scrollToBottomTrigger,
            onScrolledToBottom: onScrolledToBottom,
            onScrolledAwayFromBottom: onScrolledAwayFromBottom,
            onCopy: onCopy,
            onRegenerate: onRegenerate,
            onEdit: onEdit,
            onDelete: onDelete,
            onSpeak: onSpeak,
            onDeleteMessage: onDeleteMessage,
            onFollowUpTap: onFollowUpTap,
            editingTurnId: editingTurnId,
            editText: editText,
            onConfirmEdit: onConfirmEdit,
            onCancelEdit: onCancelEdit,
            onUserImagePreview: onUserImagePreview,
            onImagePreviewImage: onImagePreviewImage,
            onVisibleTopUserTurnChanged: onVisibleTopUserTurnChanged,
            scrollToTurnId: scrollToTurnId,
            scrollToTurnTrigger: scrollToTurnTrigger,
            searchHighlightQuery: searchHighlightQuery,
            searchCurrentTurnId: searchCurrentTurnId,
            searchCurrentOccurrence: searchCurrentOccurrence,
            scrollToFindOccurrence: scrollToFindOccurrence,
            linkContext: linkContext,
            sessionRedactions: sessionRedactions
        )
    }
}

// Reopen ChatView's declaration for the remaining methods (threadCore was
// inlined into `messageThread` via `IsolatedThreadView` above)
extension ChatView {

    private var chatLinkContext: ChatLinkContext {
        // Intel has no VM sandbox mount (upstream #3741 maps guest paths here).
        return ChatLinkContext(
            workingFolder: session.folderState.rootPath,
            sessionId: session.sessionId?.uuidString
        )
    }

    private func openUserAttachmentPreview(attachmentId: String) {
        let items = ImageGalleryItem.items(from: session.turns.flatMap(\.attachments))
        if let start = items.firstIndex(where: { $0.id == attachmentId }) {
            userImageGallery = (items, start)
            return
        }
        if let img = ChatImageCache.shared.cachedImage(for: attachmentId) {
            userImagePreview = img
            return
        }
        for turn in session.turns {
            for att in turn.attachments where att.id.uuidString == attachmentId {
                if let data = att.imageData, let img = NSImage(data: data) {
                    userImagePreview = img
                    return
                }
            }
        }
        if let url = sharedArtifactImageURL(artifactId: attachmentId),
            let data = try? Data(contentsOf: url),
            let img = NSImage(data: data)
        {
            userImagePreview = img
        }
    }

    private func sharedArtifactImageURL(artifactId: String) -> URL? {
        for block in session.visibleBlocks {
            guard case let .sharedArtifact(art) = block.kind else { continue }
            guard art.id == artifactId, art.isImage, !art.hostPath.isEmpty else { continue }
            return URL(fileURLWithPath: art.hostPath)
        }
        return nil
    }

    /// Build minimap markers from the current block stream (one per user message)
    private func buildMinimapMarkers(from blocks: [ContentBlock]) -> [ChatMinimap.Marker] {
        var markers: [ChatMinimap.Marker] = []
        markers.reserveCapacity(8)
        for block in blocks {
            if case let .userMessage(text, _, _, _, envelope) = block.kind {
                markers.append(ChatMinimap.Marker(id: block.turnId, preview: envelope?.displayText ?? text))
            }
        }
        return markers
    }

    /// Copy a turn's content to the clipboard.
    private func copyTurnContent(turnId: UUID) {
        guard let turn = session.turns.first(where: { $0.id == turnId }) else { return }
        // Thinking is left out: the copy button sits under the response, and
        // chat export covers the reasoning (upstream #3067).
        guard !turn.contentIsBlank else { return }
        let textToCopy = turn.visibleContent
        guard !textToCopy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textToCopy, forType: .string)
    }

    /// Stable callback for regenerate action - prevents closure recreation
    private func regenerateTurn(turnId: UUID) {
        session.regenerate(turnId: turnId)
    }

    /// Read the assistant turn aloud via PocketTTS. If the model isn't downloaded,
    /// TTSService posts a notification that opens the TTS settings tab.
    private func speakTurnContent(turnId: UUID) {
        guard let turn = session.turns.first(where: { $0.id == turnId }) else { return }
        guard !turn.contentIsBlank else { return }
        let isStartingPlayback = TTSService.shared.playingMessageId != turnId
        if isStartingPlayback && !session.hasAskedAutoSpeak {
            session.hasAskedAutoSpeak = true
            showAutoSpeakPrompt = true
        }
        TTSService.shared.toggleSpeak(
            text: turn.visibleContent,
            messageId: turnId,
            voiceOverride: agentTTSVoiceOverride()
        )
    }

    /// Auto-speak the just-finished assistant turn when the per-session
    /// preference is on. Skips if TTS is disabled, the model isn't loaded,
    /// or another message is already playing (don't interrupt).
    private func handleAssistantTurnCompleted(turnId: UUID?) {
        guard let turnId else { return }
        guard session.autoSpeakAssistant else { return }
        guard TTSConfigurationStore.load().enabled else { return }
        guard TTSService.shared.isModelReady else { return }
        guard TTSService.shared.playingMessageId == nil else { return }
        guard let turn = session.turns.first(where: { $0.id == turnId }),
            !turn.contentIsBlank
        else { return }
        TTSService.shared.toggleSpeak(
            text: turn.visibleContent,
            messageId: turnId,
            voiceOverride: agentTTSVoiceOverride()
        )
    }

    /// active agent's voice override, or nil to use the global voice.
    private func agentTTSVoiceOverride() -> String? {
        let id = session.agentId ?? Agent.defaultId
        return AgentManager.shared.agent(for: id)?.ttsVoice
    }

    /// Stop any active generation and remove the turn (plus all subsequent turns)
    private func deleteTurn(turnId: UUID) {
        if session.isStreaming { session.stop() }
        session.deleteTurn(id: turnId)
        discardSessionIfEmptied()
    }

    /// Ask before deleting an assistant response. Deleting mid-thread can change
    /// what later turns were answering, so we always confirm. The dialog offers
    /// an "also delete my message" checkbox that escalates the delete to the
    /// whole exchange. Upstream c4d9d140.
    ///
    /// This fork is cloud-only (no resident local model whose KV cache would
    /// need reprocessing), so upstream's local-vs-remote branch on the warning
    /// copy collapses to the single remote-model line. A turn covered by the
    /// compaction summary gets upstream's extra line.
    private func confirmDeleteAssistantMessage(turnId: UUID) {
        guard let turn = session.turns.first(where: { $0.id == turnId }),
            turn.role == .assistant
        else { return }

        let hasToolCalls = !(turn.toolCalls?.isEmpty ?? true)

        var lines: [String] = [
            L("This removes this response from the conversation. It won't be sent to the model on later turns.")
        ]
        if hasToolCalls {
            lines.append(
                L("Any tool calls in this response and their results will be removed together.")
            )
        }
        if session.conversationSummary?.coveredTurnIds.contains(turnId) ?? false {
            lines.append(
                L("This response is part of a conversation summary, so deleting it may affect the meaning of later turns.")
            )
        }

        let options = DeleteMessageOptions()
        let requestId = UUID()
        let scope = ThemedAlertScope.chat(windowState.windowId)
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: L("Delete this response?"),
                message: lines.joined(separator: "\n\n"),
                accessory: AnyView(DeleteAlsoUserMessageToggle(options: options)),
                buttons: [
                    .cancel(L("Cancel")),
                    .destructive(L("Delete")) { [weak session] in
                        guard let session else { return }
                        if session.isStreaming { session.stop() }
                        if options.alsoDeleteUserMessage {
                            session.removeExchange(anchoredAt: turnId)
                        } else {
                            session.removeTurn(id: turnId)
                        }
                        discardSessionIfEmptied()
                    },
                ],
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    /// A delete can empty the conversation (e.g. removing the only exchange).
    /// `save()` skips empty conversations, so the stale row would otherwise
    /// survive and reappear on reopen. Mirror the sidebar's delete of the
    /// current session: reset the window to a fresh chat, drop the persisted
    /// row, and refresh the history list. Upstream c4d9d140 also cancels a
    /// live `BackgroundTaskManager` task for the session here; that lookup
    /// (`liveTask(forSessionId:)`) isn't part of this fork's task manager —
    /// the callers above already stop an in-progress stream via
    /// `session.stop()`, which is this fork's equivalent live-run cancel.
    private func discardSessionIfEmptied() {
        guard session.turns.isEmpty, let id = session.sessionId else { return }
        session.reset()
        ChatSessionsManager.shared.delete(id: id)
        windowState.refreshSessions()
    }

    // MARK: - Inline Editing

    /// Begin inline editing of a user message
    private func beginEditingTurn(turnId: UUID) {
        guard let turn = session.turns.first(where: { $0.id == turnId }),
            turn.role == .user
        else { return }
        editText = turn.content
        editingTurnId = turnId
        // Register the Esc fallback for the window-level key monitor —
        // it can't see this view's @State, and the first-responder
        // check alone misses the "clicked away mid-edit" case.
        windowState.cancelInlineEdit = { cancelEditing() }
    }

    /// Confirm the edit and regenerate the assistant response
    private func confirmEditAndRegenerate() {
        guard let turnId = editingTurnId else { return }
        let trimmed = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.editAndRegenerate(turnId: turnId, newContent: trimmed)
        editingTurnId = nil
        editText = ""
        windowState.cancelInlineEdit = nil
    }

    /// Dismiss the inline editor without changes
    private func cancelEditing() {
        editingTurnId = nil
        editText = ""
        windowState.cancelInlineEdit = nil
    }

    // MARK: - In-Conversation Find (Cmd+F)

    /// Debounce find queries (upstream #1969): the recompute (and the cell
    /// repaints and scrolling that follow) runs only after a typing pause,
    /// never per keystroke. If the user types continuously past a grace
    /// period, a small spinner appears in the find field instead of the view
    /// jumping around on stale results.
    private func scheduleFindRecompute(query: String) {
        findDebounceTask?.cancel()
        findDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            debouncedFindQuery = query
            // Spinner state clears when the (off-main) scan delivers, not
            // here — a slow scan should keep showing progress.
            recomputeFindMatches(query: query, jumpToFirst: true)
            findDebounceTask = nil
        }
        // Arm the spinner once per typing burst; it fires only when the
        // debounce hasn't settled within the grace period.
        if findSpinnerTask == nil {
            findSpinnerTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                isFindSearchPending = true
            }
        }
    }

    /// Recompute every occurrence of `query` in the conversation. Snapshot on
    /// the main thread (O(turn count) — strings are CoW), scan off it: the
    /// scan is O(total conversation text) and must never block the main
    /// thread. `jumpToFirst` scrolls to the first match (used while typing);
    /// otherwise the current match is preserved when it survives (streaming).
    private func recomputeFindMatches(query: String, jumpToFirst: Bool) {
        findComputeTask?.cancel()
        let source = session.source
        let snapshot = session.turns.map { ChatFindTurnSnapshot(turn: $0, sessionSource: source) }
        let previous = ChatFindState(matches: findMatches, matchIndex: findMatchIndex)
        findComputeTask = Task { @MainActor in
            let (state, jumpTo) = await ChatFindMatcher.recomputeDetached(
                query: query,
                turns: snapshot,
                previous: previous,
                preserveCurrentMatch: !jumpToFirst
            )
            guard !Task.isCancelled else { return }
            findMatches = state.matches
            findMatchIndex = state.matchIndex
            findSpinnerTask?.cancel()
            findSpinnerTask = nil
            isFindSearchPending = false
            findComputeTask = nil
            if let jumpTo {
                scrollToFindMatch(jumpTo)
            }
        }
    }

    /// Step to the next/previous occurrence, wrapping at both ends. A
    /// pending debounce is flushed first — Enter or an arrow key mid-typing
    /// should search for what's in the field now, not navigate stale
    /// matches from the previous query.
    private func advanceFindMatch(by delta: Int) {
        if findDebounceTask != nil {
            findDebounceTask?.cancel()
            findDebounceTask = nil
            findSpinnerTask?.cancel()
            findSpinnerTask = nil
            isFindSearchPending = false
            debouncedFindQuery = findQuery
            recomputeFindMatches(query: findQuery, jumpToFirst: true)
            return
        }
        let (state, jumpTo) = ChatFindMatcher.advance(
            ChatFindState(matches: findMatches, matchIndex: findMatchIndex),
            by: delta
        )
        findMatches = state.matches
        findMatchIndex = state.matchIndex
        if let jumpTo {
            scrollToFindMatch(jumpTo)
        }
    }

    /// The occurrence the find bar currently points at; nil when the bar is
    /// closed or there are no matches. Threaded into the thread view so the
    /// current occurrence gets distinct highlighting.
    private var currentFindMatch: ChatFindMatch? {
        guard windowState.isFindBarVisible, findMatches.indices.contains(findMatchIndex)
        else { return nil }
        return findMatches[findMatchIndex]
    }

    private func scrollToFindMatch(_ match: ChatFindMatch) {
        scrollToTurnId = match.turnId
        scrollToFindOccurrence = match.occurrence
        scrollToTurnTrigger &+= 1
    }

    // Local monitors precede SwiftUI cancel shortcuts. Let the innermost
    // interaction consume Escape; only an unobstructed run gets Stop, and an
    // idle Escape never closes the window (upstream #3788).
    private func setupKeyMonitor() {
        if keyMonitor != nil { return }

        let capturedWindowId = windowState.windowId
        let windowState = self.windowState

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak windowState] event in
            // Cmd+C copies an active cross-block selection (a drag spanning
            // multiple message blocks, see ChatCrossSelection). Individual
            // NSTextViews only know their own slice, so the controller owns
            // the concatenated copy.
            if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                event.charactersIgnoringModifiers?.lowercased() == "c",
                ChatCrossSelection.shared.copyForKeyCommand(window: event.window)
            {
                return nil
            }

            // Only handle Esc for our own window: a closed window's monitor
            // must not act on events meant for another window.
            guard event.isPlainEscape, let windowState,
                let window = ChatWindowManager.shared.getNSWindow(id: capturedWindowId), window.isKeyWindow
            else { return event }
            return Self.routeEscape(event, in: window, state: windowState)
        }
    }

    /// Return the event only when the native responder chain owns it.
    /// Upstream #3788 `ChatView.routeEscape`, on Intel's stages: dismiss
    /// transient UI innermost first, then Stop the run, never close the window.
    static func routeEscape(_ event: NSEvent, in ourWindow: NSWindow, state windowState: ChatWindowState) -> NSEvent? {
        guard event.isPlainEscape, event.window === ourWindow, ourWindow.attachedSheet == nil else { return event }
        let session = windowState.session

        // Active IME composition (e.g. Japanese kanji conversion) owns Esc:
        // pass the event through to the responder chain so NSTextInputContext
        // can revert or clear the marked text (#3689 / #3719).
        if ourWindow.hasActiveIMEComposition { return event }
        // A held key must not cancel, then close, then cancel again.
        if event.isARepeat { return nil }

        // Slash command popup is open: the text view delegate handles it.
        if SlashCommandRegistry.shared.isPopupVisible { return event }

        // A transient popover (model picker, model options, context
        // breakdown, agent picker...) is anchored to this window. Popover
        // windows attach as child windows, and the NSPopover sits in the
        // content view controller's responder chain; performClose keeps
        // SwiftUI's isPresented binding in sync via the delegate.
        for child in ourWindow.childWindows ?? [] {
            if child.hasActiveIMEComposition { return event }
            if let popover = child.contentViewController?.nextResponder as? NSPopover {
                popover.performClose(nil)
                return nil
            }
        }

        // Themed alert (e.g. "Keep this chat running?"): even a modal with no
        // cancel button owns the key.
        if ThemedAlertCenter.shared.cancelActive(scope: .chat(windowState.windowId)) {
            return nil
        }

        // The rest is the chat's own; Settings handles its fields itself.
        if windowState.mainSurface == .settings { return event }

        // Inline message editor / @ completion belongs to its text view.
        if let focused = ourWindow.firstResponder as? CustomNSTextView, focused.handlesEscapeLocally {
            return event
        }

        // Voice overlay is visible.
        if session.showVoiceOverlay {
            if SpeechService.shared.isRecording {
                // Cancel voice input; the overlay hides via the
                // `isRecording` onChange in FloatingInputCard.
                print("[ChatView] Esc pressed: Cancelling voice input")
                Task {
                    _ = await SpeechService.shared.stopStreamingTranscription()
                    SpeechService.shared.clearTranscription()
                }
            }
            // Not recording means a transient overlay state: swallow it.
            return nil
        }

        // In-chat prompt overlay (clarify / secret). User-initiated, so
        // clarify keeps its question in the transcript.
        if let currentPrompt = session.promptQueue.current {
            currentPrompt.cancelByUser()
            session.promptQueue.advance()
            return nil
        }

        // Find bar is open: close it and return to the composer.
        if windowState.isFindBarVisible {
            windowState.isFindBarVisible = false
            windowState.focusComposer()
            return nil
        }

        // A single-line field has focus (sidebar search, a title rename, a
        // form field). The field gets this Esc first (search fields empty
        // their query, a rename cancels), then focus leaves it and Esc stops
        // here. Mid-composition the input method owns Esc.
        if let field = ourWindow.firstResponder as? NSTextView,
            field.isFieldEditor || field is IMETrackingTextView
        {
            if field.hasMarkedText() { return event }
            ourWindow.sendEvent(event)
            if ourWindow.firstResponder === field {
                ourWindow.makeFirstResponder(nil)
            }
            return nil
        }

        // Inline edit is active but its text view lost focus (user clicked
        // the thread background mid-edit): cancel via the imperative hook
        // ChatView registers in `beginEditingTurn`.
        if let cancelEdit = windowState.cancelInlineEdit {
            cancelEdit()
            return nil
        }

        // A drawer or the inspector floats over a small window's chat: Esc
        // closes it, like a click beside it (upstream 1.x).
        if windowState.dismissShellOverlay() { return nil }

        // Escape cancels visible work: a streaming reply or running tools.
        if windowState.stopActiveRun() { return nil }

        // An idle Escape may clear feedback, never close the window.
        if session.lastCompletionSummary != nil {
            session.lastCompletionSummary = nil
            session.lastCompletionWasBlocked = false
        }
        return nil
    }

    private func cleanupKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Bonjour Token Sheet

/// Sheet shown when the user selects a Bonjour-discovered remote agent.
/// Prompts for an optional server token before connecting.
private struct BonjourTokenSheet: View {
    let agentName: String
    let onConnect: (String) -> Void
    let onCancel: () -> Void

    @State private var token: String = ""
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect to \(agentName)", bundle: .module)
                    .font(theme.font(size: 16, weight: .semibold))
                    .foregroundColor(theme.primaryText)

                Text("Enter the server token for this agent, or leave blank if none is required.", bundle: .module)
                    .font(theme.font(size: 13))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SecureField(L("Server token (optional)"), text: $token)
                .textFieldStyle(.roundedBorder)
                .font(theme.font(size: 13))

            HStack {
                Button {
                    onCancel()
                } label: {
                    Text("Cancel", bundle: .module)
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    onConnect(token)
                } label: {
                    Text("Connect", bundle: .module)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(ThemedBorderedButtonStyle(prominent: true))
            }
        }
        .padding(24)
        .frame(width: 380)
    }
}

// MARK: - Pairing Sheet

/// Sheet shown when the user selects a Bonjour-discovered agent that has a crypto address.
/// Performs cryptographic pairing instead of prompting for a manual server token.
private struct PairingSheet: View {
    let agent: DiscoveredAgent
    let onSuccess: (String, Bool) -> Void  // (apiKey, isPermanent)
    let onCancel: () -> Void

    @State private var isPairing = false
    @State private var errorMessage: String? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pair with \(agent.name)", bundle: .module)
                    .font(theme.font(size: 16, weight: .semibold))
                    .foregroundColor(theme.primaryText)

                Text(
                    "This will cryptographically verify both devices. The remote device will show an approval prompt.",
                    bundle: .module
                )
                .font(theme.font(size: 13))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let error = errorMessage {
                Text(error)
                    .font(theme.font(size: 12))
                    .foregroundColor(theme.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button {
                    onCancel()
                } label: {
                    Text("Cancel", bundle: .module)
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isPairing)
                Spacer()
                if isPairing {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 4)
                } else {
                    Button {
                        Task { await performPairing() }
                    } label: {
                        Text("Pair", bundle: .module)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(ThemedBorderedButtonStyle(prominent: true))
                }
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private func performPairing() async {
        isPairing = true
        errorMessage = nil
        defer { isPairing = false }

        do {
            let (apiKey, isPermanent) = try await PairingClient.pair(with: agent)
            onSuccess(apiKey, isPermanent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Pairing Client

private enum PairingClient {
    struct PairRequestBody: Codable {
        let connectorAddress: String
        let agentId: String
        let nonce: String
        let signature: String
    }

    struct PairResponseBody: Codable {
        let agentAddress: String
        let apiKey: String
        let isPermanent: Bool
    }

    enum PairingError: LocalizedError {
        case missingHost
        case signFailed
        case networkError(Int)
        case decodingFailed
        case denied

        var errorDescription: String? {
            switch self {
            case .missingHost: return L("Could not resolve the agent's network address.")
            case .signFailed: return L("Failed to sign the pairing request.")
            case .networkError(let code): return L("Pairing request failed (HTTP \(code)).")
            case .decodingFailed: return L("Unexpected response from the remote device.")
            case .denied: return L("Pairing was denied by the remote device.")
            }
        }
    }

    static func pair(with agent: DiscoveredAgent) async throws -> (apiKey: String, isPermanent: Bool) {
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 300

        var masterKey = try MasterKey.getPrivateKey(context: context)
        defer {
            masterKey.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress { memset(base, 0, ptr.count) }
            }
        }

        let connectorAddress = try PairingKey.deriveAddress(masterKey: masterKey)
        let nonce = UUID().uuidString

        let signature = try PairingKey.sign(payload: Data(nonce.utf8), masterKey: masterKey)
        let hexSig = "0x" + signature.hexEncodedString

        let rawHost = agent.host ?? ""
        guard !rawHost.isEmpty else { throw PairingError.missingHost }
        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost

        let urlString = "http://\(host):\(agent.port)/pair"
        guard let url = URL(string: urlString) else { throw PairingError.missingHost }

        let body = PairRequestBody(
            connectorAddress: connectorAddress,
            agentId: agent.id.uuidString,
            nonce: nonce,
            signature: hexSig
        )
        let bodyData = try JSONEncoder().encode(body)

        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (responseData, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        if statusCode == 403 { throw PairingError.denied }
        guard statusCode == 200 else { throw PairingError.networkError(statusCode) }

        guard let decoded = try? JSONDecoder().decode(PairResponseBody.self, from: responseData) else {
            throw PairingError.decodingFailed
        }

        return (apiKey: decoded.apiKey, isPermanent: decoded.isPermanent)
    }
}

// MARK: - Shared Header Components
// HeaderActionButton, SettingsButton, CloseButton, PinButton are now in SharedHeaderComponents.swift

// MARK: - Media generation (upstream `W-media-generation`)

/// Upstream's chat path for a selected image or video model (Osaurus Cloud or
/// Venice): approval with the provider, privacy and price, then the
/// coordinator, then the result attached to the assistant turn. Upstream's
/// local (MLX) image branch is not here; Intel never lists local media models.
/// The two side effects of a chat-path media turn: the billing approval card
/// and the coordinator call. Injected so tests can capture them (no network,
/// no spending); `live` is the real card and coordinator.
struct ChatMediaServices: Sendable {
    var requestApproval: @MainActor @Sendable (_ toolName: String, _ description: String, _ argumentsJSON: String) async -> Bool
    var generateImage: @Sendable (MediaImageGenerationRequest) async throws -> [GeneratedMedia]

    static let live = ChatMediaServices(
        requestApproval: { toolName, description, argumentsJSON in
            // Upstream's card: Allow, Allow for This Task, Always Allow. The
            // billing prompt itself is asked on every call; a grant only
            // covers the `image` tool's own gate (Rosy 93, BX).
            await ToolPermissionPromptService.requestApproval(
                toolName: toolName, description: description, argumentsJSON: argumentsJSON)
        },
        generateImage: { try await MediaGenerationCoordinator.shared.generateImage($0) }
    )
}

extension ChatSession {
    /// Why a chat-path image request to `model` must be refused before the
    /// approval card and billing, or nil. Osaurus Cloud's image endpoint has
    /// no input-image or background field, so an edit or a transparent
    /// background (asked for in words, or set in the composer) would be
    /// answered with an unrelated, billed opaque image (Rosy 93, BX).
    static func mediaChatRefusal(
        prompt: String, settings: ImageComposerSettings, model: MediaModelInfo, hasSourceImages: Bool
    ) -> String? {
        guard model.target.backend == .osaurusCloud else { return nil }
        // The composer has no background/task fields on Intel: only words.
        return OsaurusCloudMediaClient.unsupportedCloudFields(
            hasSourceImages: hasSourceImages, task: nil, background: nil)
            ?? OsaurusCloudMediaClient.unsupportedCloudPrompt(prompt)
    }

    /// Upstream `ImageComposerRequestBuilder.prompt`: the typed text plus any
    /// large paste the composer stored as a document attachment.
    static func mediaPrompt(text: String, attachments: [Attachment]) throws -> String {
        var parts = [text]
        for attachment in attachments where attachment.isPastedContent {
            guard let content = attachment.loadDocumentContent() else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: Attachment.pastedContentFilename])
            }
            parts.append(content)
        }
        return parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func mediaBackendDescription(_ model: MediaModelInfo) -> String {
        switch model.target.backend {
        case .local: return L("Local")
        case .remoteProvider: return model.providerName
        case .osaurusCloud: return L("Osaurus Cloud")
        }
    }

    func runRemoteImageGeneration(
        prompt promptText: String,
        attachments: [Attachment],
        settings: ImageComposerSettings,
        model: MediaModelInfo,
        into turn: ChatTurn,
        runId: UUID
    ) async {
        let prompt: String
        do {
            prompt = try Self.mediaPrompt(text: promptText, attachments: attachments)
        } catch {
            turn.content = "\(L("Image generation failed:")) \(error.localizedDescription)"
            rebuildVisibleBlocks()
            return
        }
        guard !prompt.isEmpty else {
            turn.content = L("Enter a prompt to generate an image.")
            rebuildVisibleBlocks()
            return
        }
        guard attachments.loadImages().isEmpty else {
            turn.content = L("Remote image editing is not supported yet. Remove the source image.")
            rebuildVisibleBlocks()
            return
        }
        if let reason = Self.mediaChatRefusal(
            prompt: prompt, settings: settings, model: model, hasSourceImages: false)
        {
            turn.content = "\(L("Image generation was not started and nothing was billed.")) \(reason)"
            rebuildVisibleBlocks()
            return
        }
        if let limit = model.constraints.promptCharacterLimit, prompt.count > limit {
            turn.content = String(format: L("The image prompt exceeds this model's %d character limit."), limit)
            rebuildVisibleBlocks()
            return
        }

        turn.content = L("Generating image…")
        rebuildVisibleBlocks()
        let usesCatalogSize =
            !model.constraints.aspectRatios.isEmpty || !model.constraints.resolutions.isEmpty
        let request = MediaImageGenerationRequest(
            target: model.target,
            prompt: prompt,
            negativePrompt: settings.normalizedNegativePrompt,
            width: usesCatalogSize ? nil : settings.clampedWidth,
            height: usesCatalogSize ? nil : settings.clampedHeight,
            aspectRatio: settings.aspectRatio,
            resolution: settings.resolution,
            quality: settings.quality,
            steps: model.constraints.defaultSteps == nil ? nil : settings.clampedSteps,
            guidance: Double(settings.clampedGuidance),
            seed: settings.normalizedSeed.flatMap(Int.init(exactly:)),
            count: settings.clampedImageCount,
            format: settings.effectiveOutputFormat
        )
        do {
            var approvalValues: [String: Any] = [
                "prompt": prompt,
                "resolved_model": model.displayName,
                "backend": Self.mediaBackendDescription(model),
                "billing_notice": "Approving starts a billable remote image generation.",
            ]
            if let privacy = model.privacy {
                approvalValues["privacy"] = privacy
            }
            if let minimum = model.pricing?.minimumUSD {
                approvalValues["estimated_minimum_usd"] = minimum
            }
            approvalValues["aspect_ratio"] = settings.aspectRatio
            approvalValues["resolution"] = settings.resolution
            approvalValues["quality"] = settings.quality
            let approved = await mediaServices.requestApproval(
                "image",
                "Generate a billable remote image. Review the provider, privacy policy, "
                    + "estimated minimum price, and selected options.",
                SubagentApprovalArguments.enrichedJSON(from: "{}", values: approvalValues)
            )
            guard approved else {
                turn.content = L("Remote image generation cancelled before billing.")
                rebuildVisibleBlocks()
                return
            }
            noteRunProgress(.discrete)
            let generated = try await mediaServices.generateImage(request)
            guard !generated.isEmpty else {
                throw MediaGenerationError.invalidResponse
            }
            guard isRunActive(runId) else { return }
            for media in generated {
                attachGeneratedMedia(media, prompt: prompt, to: turn)
            }
            if generated.count > 1 {
                let cost = generated.compactMap(\.settledCostUSD).first
                turn.content = "\(L("Generated images")): \(generated.count)"
                if let cost {
                    turn.content += " · \(OsaurusRouter.formatUSDAsCredits(cost))"
                }
            }
        } catch is CancellationError {
            turn.content = L("Image generation cancelled.")
        } catch {
            debugLog(
                "[MediaGeneration] image generation failed "
                    + "backend=\(model.target.backend) model=\(model.target.modelID) "
                    + "error=\(String(reflecting: error))"
            )
            turn.content = "\(L("Image generation failed:")) \(error.localizedDescription)"
        }
        isDirty = true
        rebuildVisibleBlocks()
    }

    func runVideoGeneration(
        prompt promptText: String,
        attachments: [Attachment],
        settings: ImageComposerSettings,
        model: MediaModelInfo,
        into turn: ChatTurn,
        runId: UUID
    ) async {
        let prompt: String
        do {
            prompt = try Self.mediaPrompt(text: promptText, attachments: attachments)
        } catch {
            turn.content = "\(L("Video generation failed:")) \(error.localizedDescription)"
            rebuildVisibleBlocks()
            return
        }
        let sourceAttachments = attachments.filter { !$0.isPastedContent }
        let sourceImages = sourceAttachments.loadImages()
        switch model.kind {
        case .imageToVideo:
            guard sourceImages.count == 1, sourceImages.count == sourceAttachments.count else {
                turn.content = L("Attach exactly one source image for image-to-video generation.")
                rebuildVisibleBlocks()
                return
            }
        case .textToVideo:
            guard sourceAttachments.isEmpty else {
                turn.content = L("This text-to-video model does not accept attachments.")
                rebuildVisibleBlocks()
                return
            }
        case .image:
            turn.content = L("The selected model is not a video model.")
            rebuildVisibleBlocks()
            return
        }
        guard let duration = settings.duration ?? model.constraints.durations.first else {
            turn.content = L("The selected video model does not advertise a duration.")
            rebuildVisibleBlocks()
            return
        }
        if let limit = model.constraints.promptCharacterLimit, prompt.count > limit {
            turn.content = String(format: L("The video prompt exceeds this model's %d character limit."), limit)
            rebuildVisibleBlocks()
            return
        }

        let request = MediaVideoGenerationRequest(
            target: model.target,
            prompt: prompt,
            negativePrompt: settings.normalizedNegativePrompt,
            sourceImage: sourceImages.first,
            sourceImageMIMEType: sourceImages.isEmpty ? nil : "image/png",
            duration: duration,
            aspectRatio: settings.aspectRatio,
            resolution: settings.resolution,
            audio: model.constraints.audioConfigurable ? settings.audio : nil
        )

        do {
            turn.content = L("Getting video quote…")
            rebuildVisibleBlocks()
            let quote = try await MediaGenerationCoordinator.shared.quoteVideo(request)
            var approvalValues: [String: Any] = [
                "prompt": prompt,
                "resolved_model": model.displayName,
                "duration": duration,
                "quote_usd": quote.usd,
                "billing_notice": "Approving queues a billable remote job that cannot be cancelled upstream.",
            ]
            approvalValues["resolution"] = settings.resolution
            approvalValues["aspect_ratio"] = settings.aspectRatio
            approvalValues["audio"] = settings.audio
            let approved = await mediaServices.requestApproval(
                "video",
                VideoTool.toolDescription,
                SubagentApprovalArguments.enrichedJSON(from: "{}", values: approvalValues)
            )
            guard approved else {
                turn.content = L("Video generation cancelled before queueing.")
                rebuildVisibleBlocks()
                return
            }

            turn.content = String(
                format: L("Queueing video (quoted %@)…"),
                OsaurusRouter.formatUSDAsCredits(quote.usd)
            )
            rebuildVisibleBlocks()
            let turnID = turn.id
            let media = try await MediaGenerationCoordinator.shared.generateVideo(
                request,
                approvedQuote: quote
            ) { [weak self] event in
                Task { @MainActor in
                    guard
                        let self,
                        let turn = self.turns.first(where: { $0.id == turnID }),
                        self.isRunActive(runId)
                    else { return }
                    switch event {
                    case .queued(let jobID):
                        turn.content = jobID.map { "Video queued (\($0))…" } ?? L("Video queued…")
                    case .running(let progress, let eta):
                        let percent = progress.map { " \(Int($0 * 100))%" } ?? ""
                        let estimate = eta.map { " · ~\(Int($0))s remaining" } ?? ""
                        turn.content = "Generating video…\(percent)\(estimate)"
                    case .completed:
                        break
                    case .failed(let message):
                        turn.content = "\(L("Video generation failed:")) \(message)"
                    case .cancelled:
                        turn.content = L("Video generation cancelled.")
                    }
                    self.noteRunProgress(.discrete)
                    self.rebuildVisibleBlocks()
                }
            }
            guard isRunActive(runId) else { return }
            attachGeneratedMedia(media, prompt: prompt, to: turn)
        } catch let error as MediaGenerationError {
            turn.content = error.errorDescription ?? L("Video generation failed.")
        } catch is CancellationError {
            turn.content = L("Video generation cancelled.")
        } catch {
            turn.content = "\(L("Video generation failed:")) \(error.localizedDescription)"
        }
        isDirty = true
        rebuildVisibleBlocks()
    }

    private func attachGeneratedMedia(_ media: GeneratedMedia, prompt: String, to turn: ChatTurn) {
        guard let contextID = sessionId?.uuidString else {
            turn.content = media.url.absoluteString
            return
        }
        switch SharedArtifact.processTrustedLocalFileResult(
            fileURL: media.url,
            filename: media.url.lastPathComponent,
            mimeType: media.mimeType,
            description: prompt,
            contextId: contextID,
            contextType: .chat
        ) {
        case .success(let processed):
            turn.sharedArtifacts.append(processed.artifact)
            let label = media.kind.isVideo ? L("Generated video") : L("Generated image")
            if let cost = media.settledCostUSD {
                turn.content = "\(label) · \(OsaurusRouter.formatUSDAsCredits(cost))"
            } else {
                turn.content = label
            }
        case .failure(let failure):
            turn.content = "\(L("Generated media could not be displayed:")) \(failure)"
        }
    }
}
