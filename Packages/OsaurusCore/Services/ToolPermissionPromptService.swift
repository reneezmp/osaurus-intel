//
//  ToolPermissionPromptService.swift
//  osaurus
//
//  Presents a modern confirmation dialog when a tool requires user approval.
//
//  One coordinator, one panel at a time. Every approval request becomes a
//  queued entry with its own identity and continuation; exactly one entry is
//  presented, and resolving it (button, keyboard, close, cancellation) tears
//  down exactly its own panel and presents the next entry. Concurrent callers
//  — parallel tool calls whose bodies prompt (`spawn_agent`, image/video
//  billing, the config fallback) or a delegated child prompting while the
//  parent does — therefore never overwrite each other's window.
//
//  History: the previous implementation kept a single static window slot. Two
//  concurrent `spawn_agent` prompts overwrote it; the first panel stayed on
//  screen with dead button handlers after the second resolved, and its Stop
//  cancellation hook was lost, so its continuation could never be resumed.
//

import AppKit
import Foundation
import SwiftUI

@MainActor
enum ToolPermissionPromptService {
    // MARK: - Public outcome vocabularies (unchanged for callers)

    enum PolicyApprovalOutcome: Sendable, Equatable {
        case denied
        case allowOnce
        case alwaysAllow
    }

    enum ApprovalOutcome: Sendable, Equatable {
        case denied
        case allowOnce
        case allowForRun
        case alwaysAllow
    }

    /// Internal resolution shared by every entry point. Public entry points
    /// map it onto their own narrower vocabulary.
    enum PromptResolution: Sendable, Equatable {
        case denied
        case allowOnce
        case allowForRun
        case alwaysAllow
        /// #3434: "Don't ask again" for this tool, for the calling agent only.
        /// Mac panel only; committed as the agent's per-tool Auto policy.
        case alwaysAllowForAgent
        /// #3434: the calling agent's Tool Approvals becomes Never Ask. Mac
        /// panel only, ordinary tools only.
        case neverAskForAgent
    }

    /// The custom agent a card can grant to (#3434). Present only on a card
    /// the Mac panel answers, for an agent that has per-agent settings.
    struct AgentApprovalChoice: Sendable, Equatable {
        let agentId: UUID
        let agentName: String
        /// False for a tool Never Ask cannot cover (`ToolApprovalSafety`).
        let offersNeverAsk: Bool
    }

    /// A caller-owned lasting answer shown in place of **Always Allow…**,
    /// which would name the tool. Its confirmation resolves `.alwaysAllow`;
    /// the caller persists what that means. Already-localized text.
    struct StandingChoice: Sendable, Equatable {
        let buttonTitle: String
        let confirmTitle: String
        let confirmMessage: String
        let confirmButton: String
    }

    /// Whether a card raised now is answered on this Mac's panel only (not
    /// a paired phone or an HTTP caller's run), the one place a
    /// `StandingChoice` is offered.
    static var requestIsAnsweredOnThisMac: Bool {
        !ChatExecutionContext.hasRemoteReviewer && !ChatExecutionContext.isExternalSurface
    }

    /// Re-evaluated immediately before an entry is presented. A non-nil value
    /// resolves the entry without showing a panel — e.g. a sibling spawn
    /// prompt already persisted "Always Allow" while this one was queued.
    typealias Revalidation = @Sendable () async -> PromptResolution?

    // MARK: - Queue state

    struct PromptRequest {
        let toolName: String
        let description: String
        let argumentsJSON: String
        let knowledgeWritePreview: KnowledgeWritePreview?
        let perCallApprovalOnly: Bool
        /// Whether the card offers "Allow for This Task". Only the generic
        /// registry prompt has a run lease to grant into.
        let offersRunLease: Bool
        /// Where the approved call will run (VM / this Mac / remote MCP
        /// server), shown on the card so consent is informed
        /// (osaurus#2651). Nil for prompts that are not about executing a
        /// tool on a machine (billing, spawn policy), which show no badge.
        let executionSurface: ToolExecutionSurface?
        /// Raised by a run of the paired phone. Only these reach the phone's
        /// `GET /approvals`, as in the computer-use and config queues: a card
        /// from a Mac chat is answered on the Mac.
        let fromPairedPhone: Bool
        /// `W-attention-center`: raised by the registry's ordinary permission
        /// gate for a call no policy forces to be asked every time. Only these
        /// may be answered by "Approve the rest" or a notification's Allow.
        var ordinaryToolCall: Bool = false
        /// #3409 (adapted): the working folder of the chat that raised the
        /// card, so the sheet can say where each path in the call lives.
        var folderRoot: URL? = nil
        /// #3434: the calling custom agent, when the card may grant to it.
        var agentChoice: AgentApprovalChoice? = nil
        /// Set only for a caller-owned card answered on this Mac.
        var standingChoice: StandingChoice? = nil
        /// Runs before the waiting caller resumes, so a card queued behind
        /// this one already sees what was stored.
        var commitResolution: (@MainActor @Sendable (PromptResolution) -> Void)? = nil
    }

    private struct PendingPrompt {
        let id: UUID
        let request: PromptRequest
        let revalidate: Revalidation?
        /// Captured from the requesting task so a test presenter follows its
        /// own requests through the queue regardless of which task pumps.
        let presenter: TestPresenter?
    }

    private enum PresenterSlot {
        /// The head entry is running its `revalidate` hook. The slot is held
        /// so no other entry can present in the meantime.
        case revalidating(UUID)
        case presented(UUID)

        var id: UUID {
            switch self {
            case .revalidating(let id), .presented(let id): return id
            }
        }
    }

    private static var queue: [PendingPrompt] = []
    private static var continuations: [UUID: CheckedContinuation<PromptResolution, Never>] = [:]
    private static var slot: PresenterSlot?
    /// Lives for a batch, not for an individual request (#3792). Test
    /// presenters never need a window.
    private static var panel: ApprovalPanel?
    /// The request behind the presented `slot`, kept for test introspection.
    private static var presentedRequest: PromptRequest?
    /// Card size reported by `onGeometryChange` during the sizing layout
    /// pass, applied once the panel is registered.
    private static var lastRenderedCardSize: CGSize?

    // MARK: - Headless / test seams

    /// A test process has nobody to press the button.
    ///
    /// Every approval entry point blocks on a `withCheckedContinuation` that
    /// is only ever resumed by a panel button, so a test that reaches one
    /// hangs — and because the bundle runs in a single process, every test
    /// behind it hangs too. Observed 2026-08-22: the whole OsaurusCore suite
    /// sat for 40+ minutes with a 0-byte log while a live
    /// `swiftpm-testing-helper` held a 460x478 "Tool Permission" panel on
    /// screen. Denying is the deterministic answer and matches the registry's
    /// "external-surface / headless denials" semantics.
    ///
    /// Tests that exercise the queue itself bind `presentationOverrideForTests`
    /// around their requests, which replaces the AppKit panel with a callback
    /// and lifts this guard for exactly those requests.
    private static var isHeadlessTestProcess: Bool {
        RuntimeEnvironment.isUnderTests && presentationOverrideForTests == nil
    }

    /// Replaces panel construction. Receives the presented entry's id, tool
    /// name, and how many entries are queued behind it; the test resolves the
    /// entry with `resolveForTesting`. Task-local so concurrently running
    /// suites that do not bind it keep the headless denial.
    typealias TestPresenter = @Sendable (_ id: UUID, _ toolName: String, _ queuedBehind: Int) -> Void

    @TaskLocal
    static var presentationOverrideForTests: TestPresenter?

    static func resolveForTesting(id: UUID, outcome: PromptResolution) {
        resolve(id: id, outcome: outcome)
    }

    /// Whether a real AppKit permission panel is currently presented. Exists
    /// so a test can assert that no window outlives an approval call — the
    /// window left behind is the thing that could neither be clicked nor
    /// quit. Test stand-ins (presenter override) are not windows; see
    /// `presentedPromptIDForTesting`.
    static var hasOpenPermissionWindowForTesting: Bool {
        panel?.isVisible == true
    }

    static var presentedPromptIDForTesting: UUID? { slot?.id }
    /// The presented card's `StandingChoice`, for tests.
    static var presentedStandingChoiceForTesting: StandingChoice? { presentedRequest?.standingChoice }
    static var queuedPromptCountForTesting: Int { queue.count }
    /// The surface the presented card is showing, so a test can prove the
    /// gate's routing answer reached the prompt.
    static var presentedExecutionSurfaceForTesting: ToolExecutionSurface? {
        presentedRequest?.executionSurface
    }

    /// Deny everything outstanding.
    static func resetForTesting() {
        let outstanding = queue.map(\.id) + Array(continuations.keys)
        for id in Set(outstanding) { resolve(id: id, outcome: .denied) }
        finishPresentation()
        slot = nil
        presentedRequest = nil
        queue.removeAll()
    }

    // MARK: - Remote approvals (Osaurus Connect)

    /// One card as a paired phone sees it (docs/MOBILE_PROTOCOL.md §16).
    struct RemotePrompt: Sendable, Equatable {
        let id: UUID
        let toolName: String
        let description: String
        let argumentsJSON: String
        /// Whether "Allow for This Task" is on offer.
        let offersRunLease: Bool
        /// Where the approved call would run, so consent is informed.
        let surface: String?
        /// True for the card on screen; the rest are queued behind it.
        let isPresented: Bool
    }

    /// Everything outstanding from the paired phone's runs, presented card
    /// first. The phone shows these and answers them with `resolveRemotely`.
    static var remotePrompts: [RemotePrompt] {
        var result: [RemotePrompt] = []
        if let slot, let request = presentedRequest, request.fromPairedPhone {
            result.append(remotePrompt(id: slot.id, request: request, isPresented: true))
        }
        for entry in queue where entry.id != slot?.id && entry.request.fromPairedPhone {
            result.append(remotePrompt(id: entry.id, request: entry.request, isPresented: false))
        }
        return result
    }

    /// The outstanding card `id`, presented or queued.
    private static func pendingRequest(id: UUID) -> PromptRequest? {
        if let slot, slot.id == id { return presentedRequest }
        return queue.first { $0.id == id }?.request
    }

    private static func remotePrompt(id: UUID, request: PromptRequest, isPresented: Bool) -> RemotePrompt {
        RemotePrompt(
            id: id,
            toolName: request.toolName,
            description: request.description,
            argumentsJSON: request.argumentsJSON,
            offersRunLease: request.offersRunLease && !request.perCallApprovalOnly,
            surface: request.executionSurface?.rawValue,
            isPresented: isPresented
        )
    }

    /// Answers a card from a paired phone, exactly as the panel's buttons do:
    /// the waiting run resumes and any open panel is torn down. False when
    /// the id is unknown — already answered on the Mac, or the run ended —
    /// or the card is not from one of the phone's runs.
    @discardableResult
    static func resolveRemotely(id: UUID, outcome: PromptResolution) -> Bool {
        guard continuations[id] != nil, pendingRequest(id: id)?.fromPairedPhone == true else { return false }
        // The phone can approve this call, never change the agent's settings.
        if outcome == .alwaysAllowForAgent || outcome == .neverAskForAgent { return false }
        resolve(id: id, outcome: outcome)
        return true
    }

    // MARK: - Entry points

    static func requestApproval(
        toolName: String,
        description: String,
        argumentsJSON: String,
        knowledgeWritePreview: KnowledgeWritePreview? = nil,
        perCallApprovalOnly: Bool = false,
        executionSurface: ToolExecutionSurface? = nil,
        ordinaryToolCall: Bool = false
    ) async -> Bool {
        switch await requestApprovalOutcome(
            toolName: toolName,
            description: description,
            argumentsJSON: argumentsJSON,
            knowledgeWritePreview: knowledgeWritePreview,
            perCallApprovalOnly: perCallApprovalOnly,
            executionSurface: executionSurface,
            ordinaryToolCall: ordinaryToolCall
        ) {
        case .denied: return false
        case .allowOnce, .allowForRun, .alwaysAllow: return true
        }
    }

    /// `knowledgeWritePreview` swaps the generic JSON arguments block for a
    /// per-document manifest with diffs. Supplied only by the knowledge write
    /// tools; every other caller leaves it nil and the modal is unchanged.
    ///
    /// `perCallApprovalOnly` suppresses "Allow for This Task" and "Always
    /// Allow" so the call cannot be pre-granted. See `PerCallApprovalTool`.
    ///
    /// `executionSurface` names the machine the call runs on (VM / this Mac /
    /// remote MCP server). The registry gate resolves it from the tool's
    /// live routing; other callers leave it nil and the card shows no badge.
    static func requestApprovalOutcome(
        toolName: String,
        description: String,
        argumentsJSON: String,
        knowledgeWritePreview: KnowledgeWritePreview? = nil,
        perCallApprovalOnly: Bool = false,
        executionSurface: ToolExecutionSurface? = nil,
        ordinaryToolCall: Bool = false,
        agentChoice: AgentApprovalChoice? = nil,
        revalidate: Revalidation? = nil
    ) async -> ApprovalOutcome {
        if isHeadlessTestProcess { return .denied }
        if Task.isCancelled { return .denied }
        // Intel (owner policy): an unattended schedule / watcher run never
        // shows or auto-answers a card; every tool's own prompt (image,
        // video, file history) is refused here as the backstop.
        if ChatExecutionContext.isUnattendedDispatch { return .denied }

        let fromPhone = ChatExecutionContext.hasRemoteReviewer
        // #3761: a tool that looks its facts up (`add_skill`) shows those on
        // the card, not the model's arguments. Grants below keep the original.
        let shownArguments =
            await ToolRegistry.shared.approvalFacts(for: toolName, argumentsJSON: argumentsJSON)
            ?? argumentsJSON
        let resolution = await enqueue(
            PromptRequest(
                toolName: toolName,
                description: description,
                argumentsJSON: shownArguments,
                knowledgeWritePreview: knowledgeWritePreview,
                perCallApprovalOnly: perCallApprovalOnly,
                offersRunLease: !perCallApprovalOnly,
                executionSurface: executionSurface,
                fromPairedPhone: fromPhone,
                ordinaryToolCall: ordinaryToolCall && !perCallApprovalOnly && knowledgeWritePreview == nil,
                folderRoot: ChatExecutionContext.currentFolderRoot,
                agentChoice: fromPhone || perCallApprovalOnly || knowledgeWritePreview != nil ? nil : agentChoice
            ),
            revalidate: revalidate
        )
        switch resolution {
        case .denied:
            return .denied
        case .allowOnce:
            return .allowOnce
        case .allowForRun:
            return .allowForRun
        case .alwaysAllow:
            ToolRegistry.shared.setPolicy(.auto, for: toolName)
            return .alwaysAllow
        case .alwaysAllowForAgent, .neverAskForAgent:
            commitAgentChoice(
                resolution, choice: agentChoice, toolName: toolName, argumentsJSON: argumentsJSON)
            return .allowOnce
        }
    }

    /// Persists an agent-scoped "Don't ask again". Re-checks every hard
    /// limit at commit time, whatever the card offered, so a stale or forged
    /// resolution can never grant a tool `ToolApprovalSafety` excludes. The
    /// call itself was approved either way.
    static func commitAgentChoice(
        _ resolution: PromptResolution,
        choice: AgentApprovalChoice?,
        toolName: String,
        argumentsJSON: String
    ) {
        guard let choice else { return }
        let facts = ToolRegistry.shared.approvalSafetyFacts(for: toolName, argumentsJSON: argumentsJSON)
        switch resolution {
        case .alwaysAllowForAgent:
            guard ToolApprovalSafety.perToolAutoExclusion(for: facts) == nil else { return }
            AgentManager.shared.updateToolPolicy(for: choice.agentId, tool: toolName, policy: .auto)
        case .neverAskForAgent:
            guard choice.offersNeverAsk, ToolApprovalSafety.exclusion(for: facts) == nil else { return }
            AgentManager.shared.updateToolApprovalMode(for: choice.agentId, mode: .neverAsk)
        default:
            return
        }
    }

    /// Approval prompt for a caller-owned policy. Unlike `requestApproval`,
    /// choosing "Always Allow" does NOT mutate `ToolRegistry`: the caller owns
    /// the policy namespace and persists that outcome in its own store.
    ///
    /// Cancellation is terminal and denial-shaped. This is required by spawn
    /// preparation, where the feed's Stop control can fire while the panel is
    /// open (or while the request is still queued behind another prompt); the
    /// continuation must be resumed and the modal dismissed rather than
    /// stranding the tool call.
    ///
    /// `revalidate` runs right before this request would be presented. Return
    /// a resolution to settle it silently (the caller's policy changed while it
    /// waited in the queue), or nil to show the panel.
    /// `standingChoice` replaces the card's **Always Allow…** copy; it is
    /// dropped unless the card is answered on this Mac. `commitApproval`
    /// runs when the card is answered, before the caller resumes.
    static func requestPolicyApproval(
        toolName: String,
        description: String,
        argumentsJSON: String,
        standingChoice: StandingChoice? = nil,
        commitApproval: (@MainActor @Sendable (PolicyApprovalOutcome) -> Void)? = nil,
        revalidate: (@Sendable () async -> PolicyApprovalOutcome?)? = nil
    ) async -> PolicyApprovalOutcome {
        if isHeadlessTestProcess { return .denied }
        if Task.isCancelled { return .denied }
        if ChatExecutionContext.isUnattendedDispatch { return .denied }  // see requestApprovalOutcome

        var mappedRevalidate: Revalidation?
        if let hook = revalidate {
            mappedRevalidate = { () async -> PromptResolution? in
                guard let outcome = await hook() else { return nil }
                return Self.resolution(for: outcome)
            }
        }
        let offered = requestIsAnsweredOnThisMac ? standingChoice : nil
        var commit: (@MainActor @Sendable (PromptResolution) -> Void)?
        if let commitApproval {
            commit = { commitApproval(Self.policyOutcome(for: $0)) }
        }
        let resolution = await enqueue(
            PromptRequest(
                toolName: toolName,
                description: description,
                argumentsJSON: argumentsJSON,
                knowledgeWritePreview: nil,
                // A standing choice replaces every tool-wide grant.
                perCallApprovalOnly: offered != nil,
                offersRunLease: false,
                executionSurface: nil,
                fromPairedPhone: ChatExecutionContext.hasRemoteReviewer,
                folderRoot: offered == nil ? nil : ChatExecutionContext.currentFolderRoot,
                standingChoice: offered,
                commitResolution: commit
            ),
            revalidate: mappedRevalidate
        )
        return policyOutcome(for: resolution)
    }

    nonisolated private static func policyOutcome(for resolution: PromptResolution) -> PolicyApprovalOutcome {
        switch resolution {
        case .denied: return .denied
        case .allowOnce, .allowForRun, .alwaysAllowForAgent, .neverAskForAgent: return .allowOnce
        case .alwaysAllow: return .alwaysAllow
        }
    }

    nonisolated private static func resolution(
        for outcome: PolicyApprovalOutcome
    ) -> PromptResolution {
        switch outcome {
        case .denied: return .denied
        case .allowOnce: return .allowOnce
        case .alwaysAllow: return .alwaysAllow
        }
    }

    // MARK: - Queue core

    private static func enqueue(
        _ request: PromptRequest,
        revalidate: Revalidation?
    ) async -> PromptResolution {
        let id = UUID()
        let presenter = presentationOverrideForTests
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                continuations[id] = continuation
                queue.append(
                    PendingPrompt(
                        id: id,
                        request: request,
                        revalidate: revalidate,
                        presenter: presenter
                    )
                )
                // Cancellation can race the MainActor hop into this
                // continuation. Re-check after the entry is registered so the
                // hook below (or this check) always finds something to deny.
                if Task.isCancelled {
                    resolve(id: id, outcome: .denied)
                    return
                }
                if presenter == nil { preparePanel() }
                raiseAttention(id: id, request: request)
                pump()
            }
        } onCancel: {
            Task { @MainActor in
                resolve(id: id, outcome: .denied)
            }
        }
    }

    /// Present the head of the queue if nothing is presented. Re-entrant safe:
    /// a resolution that happens synchronously inside presentation (headless
    /// guard, immediate cancellation) simply pumps again.
    private static func pump() {
        guard slot == nil else { return }
        while !queue.isEmpty {
            let next = queue.removeFirst()
            // Resolved (cancelled) while it was still queued.
            guard continuations[next.id] != nil else { continue }

            if let revalidate = next.revalidate {
                slot = .revalidating(next.id)
                Task { @MainActor in
                    let early = await revalidate()
                    // Resolved during the re-check: `resolve` already
                    // released the slot and pumped.
                    guard case .revalidating(let heldId)? = slot, heldId == next.id else { return }
                    if let early {
                        resolve(id: next.id, outcome: early)
                    } else {
                        present(next)
                    }
                }
                return
            }

            present(next)
            return
        }
        finishPresentation()
    }

    private static func resolve(id: UUID, outcome: PromptResolution) {
        // AttentionCenter can call back synchronously while we settle the
        // card. Only the owner of the continuation may advance the queue.
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        pendingRequest(id: id)?.commitResolution?(outcome)
        queue.removeAll { $0.id == id }
        if let current = slot, current.id == id {
            panel?.retire(id: id)
            slot = nil
            presentedRequest = nil
        }
        AttentionCenter.shared.settle(
            id: id, with: AttentionProducers.inline(attentionOutcome(for: outcome)))
        continuation.resume(returning: outcome)
        pump()
    }

    // MARK: - Attention center (`W-attention-center`)

    /// Lists the card in the Approvals tab (and, per the user's routing,
    /// on a desktop notification) so it can be answered away from the
    /// panel. Every answer lands in `resolve`, which settles the item
    /// everywhere. Mirrors upstream 1.x `raiseAttention`.
    static let attentionArgumentsLimit = 4_000

    private static func raiseAttention(id: UUID, request: PromptRequest) {
        var actions: [AttentionAction] = [.approve, .deny, .open]
        let offersLease = request.offersRunLease && !request.perCallApprovalOnly
        if offersLease { actions.insert(.allowForConversation, at: 1) }
        let arguments = request.argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only approve what is shown in full: arguments too long for the list
        // (or a knowledge-write manifest, which has its own diff view) are
        // answered on the card.
        if arguments.count > attentionArgumentsLimit || request.knowledgeWritePreview != nil {
            actions.removeAll { $0 == .approve || $0 == .allowForConversation }
        }
        let item = AttentionProducers.item(
            id: id,
            kind: .toolApproval,
            title: L("Allow \(request.toolName)?"),
            body: String(request.description.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)),
            toolName: request.toolName,
            argumentsPreview: (arguments.isEmpty || arguments == "{}") ? nil : String(arguments.prefix(attentionArgumentsLimit)),
            actions: actions,
            isOrdinaryToolCall: request.ordinaryToolCall && actions.contains(.approve)
        )
        AttentionCenter.shared.raise(item) { resolution in
            let outcome: PromptResolution
            switch resolution.outcome {
            case .approved: outcome = .allowOnce
            case .allowedForConversation: outcome = offersLease ? .allowForRun : .allowOnce
            default: outcome = .denied
            }
            resolve(id: id, outcome: outcome)
        }
    }

    nonisolated private static func attentionOutcome(for outcome: PromptResolution) -> AttentionResolution.Outcome {
        switch outcome {
        case .denied: return .denied
        case .allowOnce, .alwaysAllow, .alwaysAllowForAgent, .neverAskForAgent: return .approved
        case .allowForRun: return .allowedForConversation
        }
    }

    private static func finishPresentation() {
        let finished = panel
        panel = nil
        lastRenderedCardSize = nil
        finished?.finish()
    }

    // MARK: - Presentation

    private static func present(_ entry: PendingPrompt) {
        let id = entry.id
        let request = entry.request
        let queuedBehind = queue.count
        presentedRequest = request

        if let override = entry.presenter {
            slot = .presented(id)
            override(id, request.toolName, queuedBehind)
            return
        }

        let onAllow = { resolve(id: id, outcome: .allowOnce) }
        let onDeny = { resolve(id: id, outcome: .denied) }
        let onAlwaysAllow = { resolve(id: id, outcome: .alwaysAllow) }
        let agentChoices: ToolPermissionView.AgentChoices? = {
            guard let choice = request.agentChoice, !request.perCallApprovalOnly,
                request.knowledgeWritePreview == nil, !request.fromPairedPhone
            else { return nil }
            let facts = ToolRegistry.shared.approvalSafetyFacts(
                for: request.toolName, argumentsJSON: request.argumentsJSON)
            let grant = ToolApprovalSafety.perToolAutoExclusion(for: facts) == nil
            let never = choice.offersNeverAsk && ToolApprovalSafety.exclusion(for: facts) == nil
            guard grant || never else { return nil }
            return ToolPermissionView.AgentChoices(
                agentName: choice.agentName,
                onAlwaysAllowForAgent: grant ? { resolve(id: id, outcome: .alwaysAllowForAgent) } : nil,
                onNeverAskForAgent: never ? { resolve(id: id, outcome: .neverAskForAgent) } : nil
            )
        }()
        let onAllowForRun: (() -> Void)? =
            request.offersRunLease && !request.perCallApprovalOnly
            ? { resolve(id: id, outcome: .allowForRun) }
            : nil

        let themeManager = ThemeManager.shared
        let permissionView = ToolPermissionView(
            toolName: request.toolName,
            description:
                request.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "This action requires your approval."
                : request.description,
            argumentsJSON: request.argumentsJSON,
            onAllow: onAllow,
            onDeny: onDeny,
            onAlwaysAllow: onAlwaysAllow,
            onAllowForRun: onAllowForRun,
            agentChoices: agentChoices,
            knowledgeWritePreview: request.knowledgeWritePreview,
            perCallApprovalOnly: request.perCallApprovalOnly,
            queuedBehind: queuedBehind,
            standingChoice: request.standingChoice,
            executionSurface: request.executionSurface,
            paths: ToolApprovalPaths.make(
                argumentsJSON: request.argumentsJSON, folderRoot: request.folderRoot,
                osaurusRoot: OsaurusPaths.root())
        )
        .environment(\.theme, themeManager.currentTheme)

        presentCard(id: id, view: permissionView, onAllow: onAllow, onDeny: onDeny)
    }

    /// macOS handles activation for foreground notification actions. Never
    /// transfer a queued or stale notification's intent to a different card
    /// (#3792).
    static func openFromNotification(id: UUID) {
        guard continuations[id] != nil, slot?.id == id else { return }
        panel?.open(id: id)
    }

    private static func presentCard<V: View>(
        id: UUID,
        view: V,
        onAllow: @escaping () -> Void,
        onDeny: @escaping () -> Void
    ) {
        guard let panel else { return }
        slot = .presented(id)
        lastRenderedCardSize = nil
        // `fittingSize` measures the card at its ideal size, but the
        // description/arguments ScrollViews report their full content height
        // as ideal while rendering capped. Sizing the window from that
        // measurement leaves transparent slack around the card whose edge
        // shows as a scribbled outline. Track the rendered size instead and
        // keep the window glued to it.
        let sizedView = view.onGeometryChange(for: CGSize.self, of: \.size) { [weak panel] size in
            guard slot?.id == id else { return }
            lastRenderedCardSize = size
            if panel?.cardID == id { resizePanelToRenderedContent(size) }
        }
        let hostingController = NSHostingController(rootView: sizedView)
        // The hidden title bar must not become a SwiftUI safe-area inset:
        // it pushes the card down and leaves a transparent strip at the top
        // of the panel where the window edge shows through.
        // Intel: macOS 13.3+ (Ventura 13.0–13.2 keep the inset).
        if #available(macOS 13.3, *) { hostingController.safeAreaRegions = [] }
        panel.contentViewController = hostingController
        hostingController.view.layoutSubtreeIfNeeded()
        let fittingSize = hostingController.view.fittingSize
        let windowSize = lastRenderedCardSize ?? NSSize(
            width: max(fittingSize.width, 480),
            height: max(fittingSize.height, 300)
        )
        panel.setContentSize(windowSize)
        panel.install(id: id, onAllow: onAllow, onDeny: onDeny)
    }

    private static func preparePanel() {
        guard panel == nil else { return }
        let panel = ApprovalPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 300),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L("Tool Permission")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Follow the app theme, not the system appearance: otherwise the
        // scroll indicators render for the wrong appearance (white thumb on
        // the light card).
        panel.appearance = NSAppearance(
            named: ThemeManager.shared.currentTheme.isDark ? .darkAqua : .aqua
        )
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.animationBehavior = .alertPanel
        self.panel = panel
        panel.start()
    }

    private static func position(_ panel: NSPanel, size windowSize: CGSize) {
        let mouse = NSEvent.mouseLocation
        let mouseScreen = NSScreen.screens.first {
            NSMouseInRect(mouse, $0.frame, false)
        }
        // Keep the decision on the launching app window's display. Falling
        // back to the mouse display can make a security prompt appear on a
        // different monitor than the chat that is visibly blocked on it.
        let targetScreen = preferredPresentationCandidate(
            keyWindow: NSApp.keyWindow?.screen,
            mainWindow: NSApp.mainWindow?.screen,
            mouse: mouseScreen,
            fallback: NSScreen.main
        )
        if let screen = targetScreen {
            let vf = screen.visibleFrame
            // The approval buttons must stay reachable: never size the panel
            // taller (or wider) than the visible screen area. With
            // .fullSizeContentView the content fills the whole frame, so the
            // fitting size is the frame size; adding a title-bar conversion
            // here over-sizes the window and leaves empty strips.
            let frameSize = clampedWindowSize(windowSize, to: vf.size)
            panel.setFrame(
                NSRect(
                    x: vf.origin.x + (vf.width - frameSize.width) / 2,
                    y: vf.origin.y + (vf.height - frameSize.height) / 2,
                    width: frameSize.width,
                    height: frameSize.height
                ),
                display: false
            )
        } else {
            panel.setContentSize(windowSize)
            panel.center()
        }
    }

    /// Snaps the panel to the card's actually rendered size, recentered on
    /// its screen and clamped to the visible frame so the approval buttons
    /// stay reachable. Called from `onGeometryChange`, so the window follows
    /// the card if its layout settles differently than first measured.
    private static func resizePanelToRenderedContent(_ size: CGSize) {
        guard let panel, size.width > 1, size.height > 1 else { return }
        var target = NSSize(width: size.width, height: size.height)
        let vf = (panel.screen ?? NSScreen.main)?.visibleFrame
        if let vf { target = clampedWindowSize(target, to: vf.size) }
        guard abs(panel.frame.width - target.width) > 0.5
            || abs(panel.frame.height - target.height) > 0.5
        else { return }
        let origin: NSPoint
        if let vf {
            origin = NSPoint(
                x: vf.origin.x + (vf.width - target.width) / 2,
                y: vf.origin.y + (vf.height - target.height) / 2
            )
        } else {
            origin = panel.frame.origin
        }
        panel.setFrame(NSRect(origin: origin, size: target), display: true)
        panel.invalidateShadow()
    }

    /// One passive window per queue. Refusing key status until the mouse
    /// down (or Open) also prevents AppKit from choosing this window during
    /// activation, before a field editor has restored its marked text.
    final class ApprovalPanel: NSPanel {
        // SwiftPM has a window server but no active application. Keep just
        // the application's focus operations replaceable in AppKit tests.
        var appIsActive: () -> Bool = { NSApp.isActive }
        var currentKeyWindow: () -> NSWindow? = { NSApp.keyWindow }
        var makeKeyWindow: (NSWindow) -> Void = { $0.makeKey() }
        private(set) var cardID: UUID?
        private var onAllow: (() -> Void)?
        private var onDeny: (() -> Void)?
        private var keyMonitor: Any?
        private var shownAt: TimeInterval?
        private var pendingOpen: UUID?
        private var explicitlyFocused = false
        private weak var previousWindow: NSWindow?
        private var lastExternalApp: NSRunningApplication?
        private var returnApp: NSRunningApplication?
        private var closing = false

        override var canBecomeKey: Bool { explicitlyFocused }
        override var canBecomeMain: Bool { false }

        func start() {
            let center = NotificationCenter.default
            center.addObserver(
                self, selector: #selector(activated(_:)), name: NSApplication.didBecomeActiveNotification, object: NSApp)
            center.addObserver(
                self, selector: #selector(deactivated(_:)), name: NSApplication.didResignActiveNotification, object: NSApp)
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(trackFrontmostApp(_:)),
                name: NSWorkspace.didActivateApplicationNotification, object: nil)
            trackFrontmostApp(nil)
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return handleKeyEvent(event)
            }
        }

        func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
            let isPanelKey = currentKeyWindow() === self
            guard event.window === self, isPanelKey, event.keyCode == 36 || event.keyCode == 53 else { return event }
            // Swallow unarmed panel shortcuts; never swallow the editor's keys.
            guard !event.isARepeat, let shownAt,
                shouldAcceptKeyboardShortcut(
                    isVisible: isVisible, isKeyWindow: isPanelKey, isAppActive: appIsActive(),
                    explicitlyFocused: explicitlyFocused, shownFor: event.timestamp - shownAt)
            else { return nil }
            if event.keyCode == 36 { onAllow?() } else { onDeny?() }
            return nil
        }

        func install(id: UUID, onAllow: @escaping () -> Void, onDeny: @escaping () -> Void) {
            cardID = id
            self.onAllow = onAllow
            self.onDeny = onDeny
            showCard()
        }

        func retire(id: UUID) {
            if pendingOpen == id { pendingOpen = nil }
            guard cardID == id else { return }
            cardID = nil
            shownAt = nil
            explicitlyFocused = false
            onAllow = nil
            onDeny = nil
        }

        @objc private func trackFrontmostApp(_ notification: Notification?) {
            if let app = NSWorkspace.shared.frontmostApplication, app != .current {
                lastExternalApp = app
            }
        }

        @objc private func activated(_ notification: Notification) {
            AttentionCenter.shared.refreshToolApprovalDesktop()
            showCard()
        }

        @objc private func deactivated(_ notification: Notification) {
            pendingOpen = nil
            shownAt = nil
            relinquishFocus()
            orderOut(nil)
            AttentionCenter.shared.refreshToolApprovalDesktop()
        }

        func showCard() {
            guard appIsActive(), let cardID else { return }
            if shownAt == nil { position(self, size: frame.size) }
            if !isVisible { orderFront(nil) }
            if shownAt == nil { shownAt = ProcessInfo.processInfo.systemUptime }
            if pendingOpen == cardID {
                pendingOpen = nil
                returnApp = lastExternalApp
                focusCard()
            }
        }

        func open(id: UUID) {
            // The response can precede activation or the end of revalidation.
            pendingOpen = id
            showCard()
        }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .leftMouseDown {
                guard cardID != nil else { return }
                focusCard()
            }
            super.sendEvent(event)
        }

        private func focusCard() {
            guard appIsActive(), isVisible else { return }
            let key = currentKeyWindow()
            if key !== self { previousWindow = key }
            explicitlyFocused = true
            makeKeyWindow(self)
        }

        override func resignKey() {
            super.resignKey()
            if !closing { relinquishFocus() }
        }

        private func relinquishFocus() {
            explicitlyFocused = false
            previousWindow = nil
            returnApp = nil
        }

        override func close() {
            // Finish closing before the denial can install another card.
            let deny = onDeny
            closing = true
            super.close()
            deny?()
            closing = false
        }

        func finish() {
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            let restore = appIsActive() && (currentKeyWindow() === self || closing)
            let window = previousWindow
            let app = returnApp
            orderOut(nil)
            contentViewController = nil
            guard restore else { return }
            if let window, window.isVisible, !window.isMiniaturized { makeKeyWindow(window) }
            if let app, !app.isTerminated { app.activate(options: []) }
        }
    }

    // MARK: - Pure seams

    /// Pure seams keep the security-sensitive screen and key-event policy
    /// deterministic in tests without constructing AppKit windows.
    nonisolated static func clampedWindowSize(_ size: NSSize, to visible: NSSize) -> NSSize {
        NSSize(
            width: min(size.width, visible.width),
            height: min(size.height, visible.height)
        )
    }

    nonisolated static func preferredPresentationCandidate<T>(
        keyWindow: T?,
        mainWindow: T?,
        mouse: T?,
        fallback: T?
    ) -> T? {
        keyWindow ?? mainWindow ?? mouse ?? fallback
    }

    /// Explicit focus is necessary but not sufficient: keep the grace
    /// period for a Return already in flight as the card appears.
    nonisolated static let keyboardArmDelay: TimeInterval = 0.8

    nonisolated static func shouldAcceptKeyboardShortcut(
        isVisible: Bool,
        isKeyWindow: Bool,
        isAppActive: Bool,
        explicitlyFocused: Bool,
        shownFor: TimeInterval
    ) -> Bool {
        explicitlyFocused && isVisible && isKeyWindow && isAppActive && shownFor >= keyboardArmDelay
    }
}
