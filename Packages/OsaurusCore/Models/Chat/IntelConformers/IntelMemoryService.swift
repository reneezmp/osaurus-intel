//
//  IntelMemoryService.swift
//  OsaurusCore (Intel fork)
//
//  Phase 2 distillation orchestrator. Mirrors the upstream
//  `Services/Memory/MemoryService.swift` write pipeline (buffer → debounce →
//  one LLM call per session → episode + pinned facts + identity delta) but
//  swaps the MLX/Foundation `CoreModelService.generate` for the Intel
//  `ChatEngine` (CloudChatEngine), so distillation runs on the very same remote
//  model the user already chats with (DeepSeek / Osaurus Router / any
//  OpenAI-compatible provider).
//
//  Intel deltas from upstream:
//    * `DistillationCoordinator` (single-flight + chat-idle yield) and
//      `MemoryContextAssembler.invalidateCache` are excluded on Intel — those
//      couplings exist to protect a resident MLX model from concurrent prefills.
//      Cloud inference has no such residency cost, so we run distills directly;
//      the actor itself serializes them.
//    * No `hasCoreModel()` / `canDistillCheaply()` MLX residency gates. The
//      core model is resolved from config with a graceful fallback to the
//      first discovered provider model so memory works out of the box.
//

#if OSAURUS_INTEL

import Foundation

struct DistillDeadlineExceeded: LocalizedError {
    var errorDescription: String? {
        "The Memory model did not answer within \(Int(MemoryService.distillDeadline)) seconds"
    }
}

public actor MemoryService {
    public static let shared = MemoryService()

    private let db = MemoryDatabase.shared
    /// Chats deleted since launch, see `removeTranscriptIfDeleted`.
    private var deletedChats: Set<String> = []

    // MARK: Core-model breaker (Intel port of upstream 93513e8d6)
    //
    // Upstream falls back from a hung or unavailable core model to the chat
    // model. Intel keeps its no-automatic-paid-retry rule: an UNAVAILABLE
    // primary (no endpoint, HTTP 404) is retried once on the chat model because
    // the failed request cannot have been billed; a HUNG primary only trips
    // this breaker, so the pending signals are retried later on the chat model
    // rather than re-sent immediately.
    private var brokenCoreModel: String?
    private var coreModelBrokenUntil: Date?
    static let coreModelBreakerInterval: TimeInterval = 10 * 60
    /// Bound on one distillation call. Longer than a healthy reasoning
    /// response (Qwen's 4,096-token allowance included), shorter than the
    /// transport's 300 s idle timeout.
    static let distillDeadline: TimeInterval = 150

    nonisolated(unsafe) private static let iso8601Formatter: ISO8601DateFormatter = {
        ISO8601DateFormatter()
    }()

    /// Test seam for the distill model call, receiving (prompt, system
    /// prompt) (upstream). Nil in production, where `ChatEngine` answers.
    /// While set, distillation also skips model resolution, which needs a
    /// connected provider.
    private var distillGenerateOverride: (@Sendable (String, String) async throws -> String)?

    func setDistillGenerateOverrideForTests(_ override: (@Sendable (String, String) async throws -> String)?) {
        distillGenerateOverride = override
    }

    private static func iso8601Now() -> String {
        iso8601Formatter.string(from: Date())
    }

    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private var activeConversation: [String: String] = [:]
    private var conversationSessionDates: [String: String] = [:]
    /// Project membership captured at `bufferTurn` time (Phase 5 — project
    /// memory), keyed by conversation id. Mirrors upstream's
    /// `conversationProjectIds`: recorded while the live session
    /// unambiguously knows its project, so `performDistillSession` can
    /// mirror the resulting episode into `MemoryNamespace.project(_:)`
    /// without a lookup in the common case.
    ///
    /// It does NOT survive a relaunch, so it is a cache, not the source of
    /// truth — `projectId(for:)` falls back to the persisted session. The
    /// upstream `Managers/Chat/ChatSessionsManager.swift` is excluded here,
    /// but `IntelManagerConformers` provides a live replacement that loads
    /// every session from disk in its initialiser, so the fallback is
    /// available even during launch-time orphan recovery.
    private var conversationProjectIds: [String: UUID] = [:]

    /// Reset on every process launch — see `BufferTurnTelemetry`.
    private var telemetry = BufferTurnTelemetry()

    public func bufferTelemetry() -> BufferTurnTelemetry { telemetry }

    private init() {}

    // MARK: - Buffer Turn (no LLM)

    public enum TurnProvenance: Sendable, Equatable {
        case user
        case delegated
    }

    /// Buffer a conversation turn for later distillation. Hot path for every
    /// chat turn — no LLM call. The debounce timer is (re)armed; if no new turn
    /// arrives within `summaryDebounceSeconds`, the session is distilled.
    /// Switching to a different conversation flushes the previous one.
    /// A delegated session (upstream #3210) passes `.delegated`, so the
    /// delegating agent's instructions never write the user's identity.
    /// `ChatSession` passes `.delegated` for a `.delegation` run
    /// (`W-subagents` stage 2); every other caller uses the `.user` default.
    public func bufferTurn(
        userMessage: String,
        assistantMessage: String?,
        agentId: String,
        conversationId: String,
        sessionDate: String? = nil,
        projectId: UUID? = nil,
        personalMemoryEnabled: Bool = true,
        provenance: TurnProvenance = .user
    ) async {
        telemetry.attempts += 1
        telemetry.lastAttemptAt = Date()

        guard !userMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            telemetry.earlyReturnsEmptyMessage += 1
            return
        }

        let config = MemoryConfigurationStore.load()
        guard config.enabled else {
            telemetry.earlyReturnsDisabled += 1
            return
        }

        // Phase 3 gate (2026-09-05 owner decision — docs/MEMORY_PLAN.md §2):
        // distillation is opt-in per agent, default OFF. This is the entry
        // point of the whole pipeline — refusing here means a disabled
        // agent's turns never even reach `pending_signals`, so there is
        // nothing left for `flushSession`/`syncNow`/`recoverOrphanedSignals`
        // to distill later. Uses `AgentManager.shared.effectiveDistillationDisabled`
        // (Models/Chat/IntelConformers/IntelManagerConformers.swift) as the
        // single source of truth rather than re-deriving the check here.
        // This is deliberately independent of the `config.enabled` guard
        // just above: `enabled` gates the local, on-device recall/write path
        // (unchanged by this task); this gate governs only whether the
        // buffered content may later be sent to a cloud provider.
        let agentUUID = UUID(uuidString: agentId) ?? Agent.defaultId
        let personalDistillationEnabled = personalMemoryEnabled
            && !AgentManager.shared.effectiveMemoryDisabled(for: agentUUID)
            && !AgentManager.shared.effectiveDistillationDisabled(for: agentUUID)
        guard personalDistillationEnabled || projectId != nil else {
            telemetry.earlyReturnsDisabled += 1
            return
        }

        do {
            // Record provenance before a signal can become eligible for any
            // distillation path (including restart recovery). If this fails,
            // do not enqueue an agent's instructions as the user's words.
            if provenance == .delegated {
                try db.markDelegatedConversation(conversationId)
            }
            try db.insertPendingSignal(
                PendingSignal(
                    agentId: agentId,
                    conversationId: conversationId,
                    userMessage: userMessage,
                    assistantMessage: assistantMessage
                )
            )
            telemetry.insertSuccesses += 1
            telemetry.lastSuccessAt = Date()
            telemetry.lastError = nil
        } catch {
            telemetry.insertFailures += 1
            telemetry.lastError = error.localizedDescription
            MemoryLogger.service.error("Failed to buffer turn: \(error)")
            return
        }

        if let sessionDate, !sessionDate.isEmpty {
            conversationSessionDates[conversationId] = sessionDate
        }
        // Capture project membership at buffer time (see
        // `conversationProjectIds`) — reflects the live value exactly, set
        // when in a project, cleared when not, so a chat moved out of a
        // project stops mirroring to it.
        conversationProjectIds[conversationId] = projectId

        // Session change → flush the previous conversation.
        let previous = activeConversation[agentId]
        activeConversation[agentId] = conversationId
        if let prev = previous, prev != conversationId {
            debounceTasks[prev]?.cancel()
            debounceTasks[prev] = nil
            let prevDate = conversationSessionDates[prev]
            Task { await self.distillSession(agentId: agentId, conversationId: prev, sessionDate: prevDate) }
        }

        guard config.extractionMode == .sessionEnd else { return }

        // Re-arm debounce for this session.
        debounceTasks[conversationId]?.cancel()
        let debounceSeconds = config.summaryDebounceSeconds
        let capturedDate = conversationSessionDates[conversationId]
        debounceTasks[conversationId] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(debounceSeconds))
            guard !Task.isCancelled else { return }
            await self?.distillSession(
                agentId: agentId,
                conversationId: conversationId,
                sessionDate: capturedDate
            )
        }
    }

    /// Force immediate distillation for a session. Called from the chat UI when
    /// the user navigates away.
    public func flushSession(agentId: String, conversationId: String) {
        debounceTasks[conversationId]?.cancel()
        debounceTasks[conversationId] = Task { [weak self] in
            await self?.distillSession(agentId: agentId, conversationId: conversationId)
        }
    }

    /// Force immediate distillation for a session and await the outcome
    /// (upstream). Used by `POST /memory/ingest` so the response reports
    /// whether an episode was written instead of a blind `{"status":"ok"}`.
    /// Intel has no residency gate to lift: distillation runs on the cloud
    /// model the user chats with.
    @discardableResult
    public func flushSessionAndWait(
        agentId: String,
        conversationId: String,
        sessionDate: String? = nil
    ) async -> DistillOutcome {
        // Cancel any armed debounce so we don't double-distill this
        // session; we drive the distill directly below and await it.
        debounceTasks[conversationId]?.cancel()
        debounceTasks[conversationId] = nil
        return await distillSession(agentId: agentId, conversationId: conversationId, sessionDate: sessionDate)
    }

    /// Immediately mirror a raw transcript turn into a project's shared
    /// memory namespace, so a fact stated in a project chat is recallable
    /// across the whole project the moment it's sent, without waiting on
    /// background distillation. No LLM call — this is the write half of
    /// "immediate" project memory (mirrors upstream
    /// `mirrorTranscriptToProject`). Runs for every project chat regardless
    /// of the agent's own memory toggle (projects always share), but stays
    /// under the global memory switch. Best-effort; failures are logged.
    public func mirrorTranscriptToProject(
        projectId: UUID,
        conversationId: String,
        chunkIndex: Int,
        role: String,
        content: String,
        tokenCount: Int,
        title: String?
    ) async {
        guard MemoryConfigurationStore.load().enabled else { return }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let namespaceKey = MemoryNamespace.project(projectId).key
        do {
            try db.insertTranscriptTurn(
                agentId: namespaceKey,
                conversationId: conversationId,
                chunkIndex: chunkIndex,
                role: role,
                content: content,
                tokenCount: tokenCount,
                title: title
            )
        } catch {
            MemoryLogger.database.warning("project transcript mirror insert failed: \(error)")
        }
        let turn = TranscriptTurn(
            conversationId: conversationId,
            chunkIndex: chunkIndex,
            role: role,
            content: content,
            tokenCount: tokenCount,
            agentId: namespaceKey
        )
        await MemorySearchService.shared.indexTranscriptTurn(turn)
    }

    /// Takes the verbatim turns of deleted chats out of memory, for the agent
    /// and for the project a chat was in; their vectors live in the same rows.
    /// What was learned from them stays (upstream #3967).
    func removeTranscripts(ofDeletedChats chats: Set<String>) async {
        deletedChats.formUnion(chats)
        // Closed (memory off, or not open yet): `MemorySearchService.initialize`
        // calls again once it opens.
        guard !deletedChats.isEmpty, db.isOpen else { return }
        // All of them, so a removal that failed is tried again.
        for chat in deletedChats {
            do {
                try db.deleteTranscriptForConversation(chat)
            } catch {
                MemoryLogger.database.error("Failed to remove a deleted chat from the transcript: \(error)")
            }
        }
    }

    /// A turn can still be on its way into the transcript when its chat is
    /// deleted. Called once it is written, this takes it out again.
    func removeTranscriptIfDeleted(chat: String) async {
        guard deletedChats.contains(chat) else { return }
        await removeTranscripts(ofDeletedChats: [chat])
    }

    /// Distill every pending conversation. `force` is kept for call-site parity
    /// with upstream (the "Distill pending" / "Sync" buttons) — on Intel there's
    /// no residency gate to bypass, so both paths behave the same.
    public func syncNow(force: Bool = false) async {
        let config = MemoryConfigurationStore.load()
        guard config.enabled else { return }

        let conversations: [(agentId: String, conversationId: String)]
        do { conversations = try db.pendingConversations() } catch {
            MemoryLogger.service.error("syncNow: failed to load pending conversations: \(error)")
            return
        }

        for conv in conversations {
            guard !Task.isCancelled else { return }
            await performDistillSession(
                agentId: conv.agentId,
                conversationId: conv.conversationId
            )
        }
    }

    /// Startup hook: drain anything that didn't get distilled before the
    /// previous launch was killed.
    public func recoverOrphanedSignals() async {
        await syncNow()
    }

    /// Buffer pre-existing Intel JSON chat sessions into the same pending-
    /// signal pipeline used by live chats. The upstream implementation reads
    /// `ChatHistoryDatabase`; Intel persists `ChatSessionData` through
    /// `ChatSessionsManager`, so the storage adapter differs while the
    /// idempotency, pairing, cancellation, and progress contract stays the
    /// same.
    @discardableResult
    public func backfillFromChatHistory(
        distillAfterBuffering: Bool = true,
        progress: @escaping @Sendable @MainActor (MemoryBackfillProgress) -> Void
    ) async -> MemoryBackfillProgress {
        guard MemoryConfigurationStore.load().enabled else {
            let snapshot = MemoryBackfillProgress(stage: .done)
            await MainActor.run { progress(snapshot) }
            return snapshot
        }

        let sessions = await MainActor.run {
            Array(ChatSessionsManager.shared.sessions.values)
                .sorted { $0.createdAt < $1.createdAt }
        }
        let alreadyDistilled = (try? db.distilledConversationIds()) ?? []
        let alreadyBuffered = (try? db.bufferedConversationIds()) ?? []

        var snapshot = MemoryBackfillProgress(
            stage: .buffering,
            sessionsTotal: sessions.count
        )
        await MainActor.run { progress(snapshot) }

        for session in sessions {
            if Task.isCancelled {
                snapshot.stage = .cancelled
                await MainActor.run { progress(snapshot) }
                return snapshot
            }

            let conversationId = session.id.uuidString
            let personalEnabled = !AgentManager.shared.effectiveMemoryDisabled(for: session.agentId)
                && !AgentManager.shared.effectiveDistillationDisabled(for: session.agentId)
            guard personalEnabled || session.projectId != nil,
                  !alreadyDistilled.contains(conversationId),
                  !alreadyBuffered.contains(conversationId)
            else {
                snapshot.sessionsSkipped += 1
                snapshot.lastSessionTitle = session.title
                await MainActor.run { progress(snapshot) }
                continue
            }

            let pairs = Self.pairTurnsForBackfill(session.turns)
            guard !pairs.isEmpty else {
                snapshot.sessionsSkipped += 1
                snapshot.lastSessionTitle = session.title
                await MainActor.run { progress(snapshot) }
                continue
            }

            let sessionDate = Self.iso8601Formatter.string(from: session.createdAt)
            var buffered = 0
            for pair in pairs {
                do {
                    try db.insertPendingSignal(
                        PendingSignal(
                            agentId: session.agentId.uuidString,
                            conversationId: conversationId,
                            userMessage: pair.user,
                            assistantMessage: pair.assistant,
                            createdAt: sessionDate
                        )
                    )
                    buffered += 1
                } catch {
                    MemoryLogger.service.error(
                        "backfill: insertPendingSignal failed for \(conversationId): \(error)"
                    )
                }
            }

            if buffered > 0 {
                conversationSessionDates[conversationId] = sessionDate
                conversationProjectIds[conversationId] = session.projectId
            }
            if buffered > 0 {
                snapshot.sessionsProcessed += 1
                snapshot.turnsBuffered += buffered
            } else {
                snapshot.sessionsSkipped += 1
            }
            snapshot.lastSessionTitle = session.title
            await MainActor.run { progress(snapshot) }
        }

        guard distillAfterBuffering else {
            snapshot.stage = .done
            await MainActor.run { progress(snapshot) }
            return snapshot
        }

        snapshot.stage = .distilling
        await MainActor.run { progress(snapshot) }
        await syncNow(force: true)
        snapshot.stage = Task.isCancelled ? .cancelled : .done
        await MainActor.run { progress(snapshot) }
        return snapshot
    }

    /// Convert persisted turns into the user/assistant pairs accepted by the
    /// distiller. System/tool turns and blank content are intentionally not
    /// sent to the provider; unmatched user turns remain recoverable.
    nonisolated static func pairTurnsForBackfill(
        _ turns: [ChatTurnData]
    ) -> [(user: String, assistant: String?)] {
        var pairs: [(user: String, assistant: String?)] = []
        var pendingUser: String?

        for turn in turns {
            let trimmed = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            switch turn.role {
            case .user:
                if let previous = pendingUser {
                    pairs.append((user: previous, assistant: nil))
                }
                pendingUser = trimmed
            case .assistant:
                if let user = pendingUser {
                    pairs.append((user: user, assistant: trimmed))
                    pendingUser = nil
                }
            case .system, .tool:
                continue
            }
        }
        if let pendingUser {
            pairs.append((user: pendingUser, assistant: nil))
        }
        return pairs
    }

    // MARK: - Distillation (one LLM call per session)

    @discardableResult
    private func distillSession(
        agentId: String,
        conversationId: String,
        sessionDate: String? = nil
    ) async -> DistillOutcome {
        let config = MemoryConfigurationStore.load()
        guard config.enabled else { return .skipped(reason: "memory_disabled") }
        return await performDistillSession(
            agentId: agentId,
            conversationId: conversationId,
            sessionDate: sessionDate
        )
    }

    /// The actual distillation body. Re-loads signals fresh so we don't miss
    /// turns buffered while the call was queued behind another distill.
    /// Returns what happened, for `POST /memory/ingest` (upstream).
    @discardableResult
    private func performDistillSession(
        agentId: String,
        conversationId: String,
        sessionDate: String? = nil
    ) async -> DistillOutcome {
        let config = MemoryConfigurationStore.load()
        guard config.enabled else { return .skipped(reason: "memory_disabled") }

        // Defense-in-depth for the same Phase 3 gate `bufferTurn` enforces
        // at the front door. `bufferTurn` refusing to queue a disabled
        // agent's turns closes the debounce/`distillSession` path, but this
        // is the one place every distillation attempt funnels through —
        // `distillSession`, `syncNow`, and therefore `flushSession` and
        // `recoverOrphanedSignals` (which call `syncNow`) all end up here.
        // Without this second check, a conversation buffered while
        // distillation was enabled, then left pending across an opt-out,
        // could still be distilled later by a `syncNow`/flush call that
        // never passes through `bufferTurn` at all. Signals stay pending
        // (not marked processed) so opting back in picks them up, same as
        // the "no model available" skip below.
        let agentUUID = UUID(uuidString: agentId) ?? Agent.defaultId
        let projectId = await projectId(for: conversationId)
        let personalDistillationEnabled =
            !AgentManager.shared.effectiveMemoryDisabled(for: agentUUID)
            && !AgentManager.shared.effectiveDistillationDisabled(for: agentUUID)
        guard personalDistillationEnabled || projectId != nil else {
            MemoryLogger.service.info(
                "distill: skipping \(conversationId) — distillation not opted in for agent \(agentId)"
            )
            logProcessing(
                agentId: agentId, taskType: "distill", model: "none",
                status: "skipped", details: "distillation_opted_out")
            return .skipped(reason: "distillation_opted_out")
        }

        let resolvedModel = distillGenerateOverride != nil ? "test-distill-override" : await resolveDistillModel()
        guard let model = resolvedModel else {
            // `resolveDistillModel()` already validated the configured core/
            // default model against every connected provider's discovered
            // models and rejected both (or found nothing configured at all).
            // Naming the specific unservable value here — rather than just
            // "no model available" — is what makes the skip actionable: the
            // user picked something real, it just isn't reachable.
            let configured = await unresolvedConfiguredModel()
            let detail: String
            if let configured {
                detail = "no_model:configured_unservable:\(configured)"
                MemoryLogger.service.warning(
                    "distill: no model available — configured model \"\(configured)\" is not servable by any connected provider (pick a servable model, or connect the provider that serves it); signals stay pending"
                )
            } else {
                detail = "no_model"
                MemoryLogger.service.warning(
                    "distill: no model available (configure a Core Model in Settings, or add a provider); signals stay pending"
                )
            }
            logProcessing(
                agentId: agentId, taskType: "distill", model: "none",
                status: "skipped", details: detail)
            return .skipped(reason: detail)
        }

        let startTime = Date()

        let signals: [PendingSignal]
        do { signals = try db.loadPendingSignals(conversationId: conversationId) } catch {
            MemoryLogger.service.error("distill: failed to load signals for \(conversationId): \(error)")
            return .error("load_signals_failed: \(error.localizedDescription)")
        }
        guard !signals.isEmpty else { return .noSignals }
        // Snapshot the ids so we only ever mark *these* signals processed —
        // turns buffered while the LLM call is in flight stay pending
        // (upstream #1635, issue #1632 D2).
        let signalIds = signals.map(\.id)

        // Cheap pre-LLM gate: combined char count must clear novelty floor.
        let combinedChars = signals.reduce(0) {
            $0 + $1.userMessage.count + ($1.assistantMessage?.count ?? 0)
        }
        guard combinedChars >= MemoryConfiguration.distillNoveltyMinChars else {
            // Terminal + non-retryable: clear exactly these signals
            // (id-scoped) so a low-novelty session can't loop forever.
            try? db.markSignals(ids: signalIds, status: "processed")
            MemoryLogger.service.warning(
                "distill: skipping low-novelty session \(conversationId) (\(combinedChars) chars)"
            )
            logProcessing(
                agentId: agentId, taskType: "distill", model: model,
                status: "skipped", details: "low_novelty:\(combinedChars)chars")
            debounceTasks[conversationId] = nil
            return .skipped(reason: "low_novelty:\(combinedChars)chars")
        }

        let identity = (try? db.loadIdentity()) ?? Identity()
        let recentEpisodes =
            (try? db.loadEpisodes(agentId: agentId, days: 90, limit: MemoryConfiguration.distillContextEpisodeCount))
            ?? []

        let resolvedDate: String = {
            if let sessionDate, !sessionDate.isEmpty { return sessionDate }
            return Self.iso8601Now()
        }()

        // A delegated session's "user" turns are the delegating agent's
        // instructions. They are labeled as such for the distiller, and the
        // session never writes the user's global identity: upstream's replay
        // minted "User's token is BG_TOKEN_9 within the delegated task
        // context" from a helper run and injected it into every later request.
        let delegated: Bool
        do {
            delegated = try db.isDelegatedConversation(conversationId)
        } catch {
            // Unknown provenance must not be downgraded to user identity.
            MemoryLogger.service.error("distill: provenance lookup failed for \(conversationId): \(error)")
            return .error("provenance_lookup_failed: \(error.localizedDescription)")
        }
        let prompt = buildDistillPrompt(
            signals: signals,
            identity: identity,
            recentEpisodes: recentEpisodes,
            sessionDate: resolvedDate,
            requesterLabel: delegated ? "Delegating agent" : "User"
        )

        do {
            var model = model
            let response: String
            do {
                response = try await generate(prompt: prompt, model: model)
            } catch {
                switch await coreModelFailureAction(for: error, model: model) {
                case .retry(let fallback):
                    MemoryLogger.service.warning(
                        "distill: core model \(model) unavailable; retrying once on chat model \(fallback)")
                    model = fallback
                    response = try await generate(prompt: prompt, model: model)
                case .rethrow:
                    throw error
                }
            }
            // Screen once, before the episode / pinned / project-mirror /
            // identity fan-out, so every sink sees the same distillate
            // (upstream #3210).
            let parsed = MemoryDistillateScreen.screen(
                parseDistillResponse(response),
                userMessages: signals.map(\.userMessage)
            )
            guard let episode = parsed.episode else {
                // Terminal: the model ran but produced no usable episode.
                // Mark these signals processed (id-scoped) so an unparseable
                // session is not retried on every launch/sync forever
                // (upstream #1635, issue #1632 D1).
                try? db.markSignals(ids: signalIds, status: "processed")
                MemoryLogger.service.warning("distill: no episode produced for \(conversationId)")
                logProcessing(
                    agentId: agentId, taskType: "distill", model: model, status: "empty",
                    durationMs: Int(Date().timeIntervalSince(startTime) * 1000),
                    details: "no_episode")
                debounceTasks[conversationId] = nil
                return .empty(reason: "no_episode")
            }

            let summaryText = stripPreamble(episode.summary)
            guard !summaryText.isEmpty else {
                try? db.markSignals(ids: signalIds, status: "processed")
                MemoryLogger.service.warning("distill: empty summary for \(conversationId)")
                logProcessing(
                    agentId: agentId, taskType: "distill", model: model, status: "empty",
                    durationMs: Int(Date().timeIntervalSince(startTime) * 1000),
                    details: "empty_summary")
                debounceTasks[conversationId] = nil
                return .empty(reason: "empty_summary")
            }

            let tokenCount = max(1, summaryText.count / MemoryConfiguration.charsPerToken)
            let entitiesCSV = parsed.entities.joined(separator: ", ")
            let topicsCSV = episode.topics.joined(separator: ", ")
            let decisions = episode.decisions.joined(separator: "\n")
            let actionItems = episode.actionItems.joined(separator: "\n")
            let salience = max(0, min(1, episode.salience ?? 0.5))

            let ep = Episode(
                agentId: agentId,
                conversationId: conversationId,
                summary: summaryText,
                topicsCSV: topicsCSV,
                entitiesCSV: entitiesCSV,
                decisions: decisions,
                actionItems: actionItems,
                salience: salience,
                tokenCount: tokenCount,
                model: model,
                conversationAt: resolvedDate
            )

            let episodeId: Int
            let storedPinned: Int
            if personalDistillationEnabled {
                do {
                    // Id-scoped marking (D2): only the snapshotted ids are
                    // cleared inside the same transaction as the episode insert.
                    episodeId = try db.insertEpisodeAndMarkProcessed(ep, signalIds: signalIds)
                } catch {
                    MemoryLogger.service.error(
                        "distill: failed to insert episode for \(conversationId): \(error)")
                    return recordRetryableDistillFailure(
                        message: "episode_insert_failed: \(error.localizedDescription)",
                        agentId: agentId, conversationId: conversationId, model: model,
                        signalIds: signalIds,
                        durationMs: Int(Date().timeIntervalSince(startTime) * 1000))
                }

                var stored = ep
                stored.id = episodeId
                await MemorySearchService.shared.indexEpisode(stored)
                storedPinned = await persistPinnedCandidates(
                    parsed.pinnedCandidates, agentId: agentId, episodeId: episodeId,
                    sessionDate: resolvedDate)

                await mirrorDistillateToProject(
                    episode: ep,
                    pinnedCandidates: parsed.pinnedCandidates,
                    conversationId: conversationId,
                    sessionDate: resolvedDate
                )

                // Never from a delegated session: its requester is an agent,
                // not the user.
                if !delegated, !parsed.identityFacts.isEmpty {
                    applyIdentityDelta(facts: parsed.identityFacts, model: model)
                }
            } else if let projectId {
                var projectEpisode = ep
                projectEpisode.agentId = MemoryNamespace.project(projectId).key
                do {
                    episodeId = try db.insertEpisode(projectEpisode)
                    try db.markSignals(ids: signalIds, status: "processed")
                } catch {
                    MemoryLogger.service.error(
                        "distill: failed to insert project episode for \(conversationId): \(error)")
                    return recordRetryableDistillFailure(
                        message: "episode_insert_failed: \(error.localizedDescription)",
                        agentId: agentId, conversationId: conversationId, model: model,
                        signalIds: signalIds,
                        durationMs: Int(Date().timeIntervalSince(startTime) * 1000))
                }
                projectEpisode.id = episodeId
                await MemorySearchService.shared.indexEpisode(projectEpisode)
                storedPinned = await persistPinnedCandidates(
                    parsed.pinnedCandidates,
                    agentId: projectEpisode.agentId,
                    episodeId: episodeId,
                    sessionDate: resolvedDate
                )
            } else {
                return .skipped(reason: "distillation_opted_out")
            }

            let durationMs = Int(Date().timeIntervalSince(startTime) * 1000)
            logProcessing(
                agentId: agentId, taskType: "distill", model: model, status: "success",
                inputTokens: prompt.count / MemoryConfiguration.charsPerToken,
                outputTokens: response.count / MemoryConfiguration.charsPerToken,
                durationMs: durationMs)
            MemoryLogger.service.info(
                "distill: \(conversationId) → episode #\(episodeId), \(storedPinned) pinned, \(personalDistillationEnabled && !delegated ? parsed.identityFacts.count : 0) identity facts\(delegated ? " (delegated session: identity not written)" : "") (\(durationMs)ms)"
            )
            debounceTasks[conversationId] = nil
            return .distilled(
                episodeId: episodeId, pinned: storedPinned,
                identityFacts: personalDistillationEnabled && !delegated ? parsed.identityFacts.count : 0)
        } catch is CancellationError {
            // Interrupted (app quitting, caller walked away). Not an error
            // and NOT counted toward the dead-letter cap — signals stay
            // pending and recover next launch.
            MemoryLogger.service.info("distill: cancelled for \(conversationId)")
            logProcessing(
                agentId: agentId, taskType: "distill", model: model, status: "skipped",
                durationMs: Int(Date().timeIntervalSince(startTime) * 1000),
                details: "cancelled")
            debounceTasks[conversationId] = nil
            return .skipped(reason: "cancelled")
        } catch {
            let durationMs = Int(Date().timeIntervalSince(startTime) * 1000)
            if Self.classifyCoreModelFailure(error) == .unavailable {
                // Intel's counterpart of upstream's `.modelUnavailable`: the
                // request never reached a model. Stay pending and recover once
                // the model resolves; a misconfiguration must not permanently
                // lose the user's turns, so this does not count toward the cap.
                MemoryLogger.service.warning("distill: core model unavailable for \(conversationId): \(error)")
                logProcessing(
                    agentId: agentId, taskType: "distill", model: model, status: "skipped",
                    durationMs: durationMs, details: "core_model_unavailable")
                debounceTasks[conversationId] = nil
                return .skipped(reason: "core_model_unavailable")
            } else {
                // Timeouts and hung models (`.hung`) count, like upstream's
                // `.timedOut` / `.unresponsive`, so a session that is always
                // too slow eventually dead-letters instead of retrying forever.
                MemoryLogger.service.error("distill: failed for \(conversationId): \(error)")
                return recordRetryableDistillFailure(
                    message: error.localizedDescription,
                    agentId: agentId, conversationId: conversationId, model: model,
                    signalIds: signalIds, durationMs: durationMs)
            }
        }
    }

    /// Record one retryable distillation failure and dead-letter the
    /// session's signals once they reach `distillMaxAttempts` (upstream
    /// #1635, issue #1632 D1). Writes the matching `processing_log` row
    /// (`error` or `dead_letter`), and returns the matching outcome.
    @discardableResult
    private func recordRetryableDistillFailure(
        message: String,
        agentId: String,
        conversationId: String,
        model: String,
        signalIds: [Int],
        durationMs: Int
    ) -> DistillOutcome {
        let failure =
            (try? db.recordDistillFailure(
                ids: signalIds,
                maxAttempts: MemoryConfiguration.distillMaxAttempts
            )) ?? (attempts: 0, deadLettered: false)
        logProcessing(
            agentId: agentId,
            taskType: "distill",
            model: model,
            status: failure.deadLettered ? "dead_letter" : "error",
            durationMs: durationMs,
            details: failure.deadLettered
                ? "dead_letter_after_\(failure.attempts)_attempts: \(message)"
                : message
        )
        debounceTasks[conversationId] = nil
        return failure.deadLettered ? .deadLettered(attempts: failure.attempts) : .error(message)
    }

    // MARK: - Core Model Call (Intel: CloudChatEngine)

    /// Resolve the model used for distillation. Prefers an explicitly-configured
    /// Core Model, then the default chat model, and finally the first model any
    /// configured provider discovered — so memory consolidation works against
    /// whatever the user actually chats with, with zero extra setup.
    /// Resolves the model distillation will actually use. Also read by
    /// `MemoryDiagnostics` so the panel reports the SAME model this actor
    /// would pick — this was briefly duplicated there, and two copies of a
    /// resolution chain that must agree is how they drift apart.
    public func resolveDistillModel() async -> String? {
        let cfg = ChatConfigurationStore.load()
        let (servable, bareModels) = await Self.servableModels()
        let configuredProviders = await MainActor.run {
            RemoteProviderManager.shared.configuration.providers
        }

        func isEligible(_ candidate: String) -> Bool {
            servable.contains(candidate)
                || configuredProviders.contains {
                    IntelRemoteModelEligibility.canRouteQualifiedModelDuringDiscovery(
                        candidate,
                        through: $0
                    )
                }
                || IntelRemoteModelEligibility.canRouteManagedRouterModelDuringColdLaunch(candidate)
        }

        // `coreModelIdentifier` is built from the Core (local/MLX) model
        // picker — amputated on Intel (see `IntelManagerConformers.swift`).
        // Its value (e.g. an MLX HuggingFace repo id like
        // "mlx-community/Qwen3-8B-4bit") is NOT a remote-provider model and
        // MLX cannot run on this fork, so it must be validated exactly like
        // any other candidate rather than trusted just because it's set.
        if let core = cfg.coreModelIdentifier, !core.isEmpty, isEligible(core),
            !isCoreModelBroken(core)
        {
            return core
        }
        if let def = cfg.defaultModel, !def.isEmpty, isEligible(def) {
            return def
        }
        // Final fallback: whatever a connected provider actually discovered,
        // so memory works out of the box even with nothing explicitly
        // configured. Already servable by construction — no validation needed.
        return bareModels.first
    }

    private func isCoreModelBroken(_ model: String, now: Date = Date()) -> Bool {
        guard brokenCoreModel == model, let until = coreModelBrokenUntil else { return false }
        return now < until
    }

    enum CoreModelFailureAction: Equatable {
        case retry(String)
        case rethrow
    }

    enum CoreModelFailureKind: Equatable {
        /// The request never reached a model that could bill it.
        case unavailable
        /// The request may have been accepted (and billed) but never answered.
        case hung
        case other
    }

    nonisolated static func classifyCoreModelFailure(_ error: Error) -> CoreModelFailureKind {
        if error is CancellationError { return .other }
        if error is DistillDeadlineExceeded { return .hung }
        if let urlError = error as? URLError, urlError.code == .timedOut { return .hung }
        if case CloudChatError.httpError(_, let status, _) = error, status == 404 { return .unavailable }
        if let engineError = error as? ChatEngine.EngineError,
            engineError.message.hasPrefix("No endpoint for model")
        {
            return .unavailable
        }
        return .other
    }

    /// Trips the breaker when the configured Core Model (not the chat
    /// fallback) hangs or is unavailable, and names a not-billed retry target
    /// for the unavailable case only.
    private func coreModelFailureAction(for error: Error, model: String) async -> CoreModelFailureAction {
        let cfg = ChatConfigurationStore.load()
        guard let core = cfg.coreModelIdentifier, core == model else { return .rethrow }
        let kind = Self.classifyCoreModelFailure(error)
        guard kind != .other else { return .rethrow }
        brokenCoreModel = core
        coreModelBrokenUntil = Date().addingTimeInterval(Self.coreModelBreakerInterval)
        guard kind == .unavailable, let fallback = await resolveDistillModel(), fallback != core else {
            return .rethrow
        }
        return .retry(fallback)
    }

    #if DEBUG
        func _setCoreModelBrokenForTesting(_ model: String?, until: Date?) {
            brokenCoreModel = model
            coreModelBrokenUntil = until
        }
        func _isCoreModelBrokenForTesting(_ model: String, now: Date) -> Bool {
            isCoreModelBroken(model, now: now)
        }
    #endif

    /// When `resolveDistillModel()` returns nil, names the configured value
    /// that was rejected (core model preferred, then default model) — for
    /// skip-log / diagnostics messages only. Returns nil when nothing was
    /// configured at all (a "no provider yet" situation, not a
    /// misconfiguration). Does not re-run the servability check: callers
    /// only use this after `resolveDistillModel()` has already returned nil,
    /// at which point any non-empty configured value is unservable by
    /// definition — reading it back is not a second copy of the chain.
    public func unresolvedConfiguredModel() async -> String? {
        let cfg = ChatConfigurationStore.load()
        if let core = cfg.coreModelIdentifier, !core.isEmpty { return core }
        if let def = cfg.defaultModel, !def.isEmpty { return def }
        return nil
    }

    /// The full set of model identifiers any connected remote provider can
    /// actually serve, in both shapes a caller might have stored: the bare
    /// id `RemoteProviderManager` discovers (e.g. "deepseek-v4-pro") and the
    /// "provider-prefix/bare-id" shape `ModelPickerItemCache` / upstream's
    /// `cachedAvailableModels()` display (built the same way: provider name,
    /// lowercased, spaces and slashes turned to hyphens). Accepting both
    /// shapes — without stripping a prefix off the candidate itself — is
    /// deliberate: guessing which shape a stored identifier is in is exactly
    /// how a coincidental-looking "org/name" value like an MLX repo id gets
    /// misread as a servable "provider/model" pair.
    private static func servableModels() async -> (servable: Set<String>, bareModels: [String]) {
        // `RemoteProviderManager` is @MainActor-isolated — hop over once.
        await MainActor.run {
            let manager = RemoteProviderManager.shared
            var servable = Set<String>()
            var bare: [String] = []
            for provider in manager.configuration.providers {
                guard provider.enabled else { continue }
                let discovered = manager.providerStates[provider.id]?.discoveredModels ?? []
                let prefix = IntelRemoteModelEligibility.providerPrefix(provider.name)
                var modelIds: [String] = []
                for modelId in discovered + provider.manualModelIds where !modelIds.contains(modelId) {
                    modelIds.append(modelId)
                }
                for modelId in modelIds {
                    servable.insert(modelId)
                    servable.insert("\(prefix)/\(modelId)")
                    bare.append(modelId)
                }
            }
            return (servable, bare)
        }
    }

    /// One-shot completion via the Intel cloud engine, mirroring the
    /// `intelComplete` plugin path. Returns the assistant message text.
    private func generate(prompt: String, model: String) async throws -> String {
        if let distillGenerateOverride {
            return try await distillGenerateOverride(prompt, distillSystemPrompt)
        }
        let engine = ChatEngine(model: model)
        let request = ChatCompletionRequest(
            model: model,
            messages: [
                ChatMessage(role: "system", content: distillSystemPrompt),
                ChatMessage(role: "user", content: prompt),
            ],
            temperature: 0.2,
            // The managed Router's Qwen can spend the entire 1,024-token
            // allowance without emitting assistant text (finish_reason=length).
            // Give this exact model a bounded reasoning + JSON allowance;
            // do not add an immediate retry of a potentially billed empty response.
            max_tokens: Self.distillationOutputTokenLimit(for: model)
        )
        // Upstream's first-token deadline, adapted to Intel's non-streaming
        // call: a hung provider must not hold the distill queue for the full
        // transport timeout. Cancellation propagates to the request.
        let response = try await withThrowingTaskGroup(of: ChatCompletionResponse.self) { group in
            group.addTask {
                try await ChatEngine.$activityPurpose.withValue("memory_distillation") {
                    try await engine.completeChat(request: request)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(Self.distillDeadline * 1_000_000_000))
                throw DistillDeadlineExceeded()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
        return response.choices.first?.message?.content ?? ""
    }

    nonisolated static func distillationOutputTokenLimit(for model: String) -> Int {
        model.lowercased() == "osaurus/qwen-3-8-max" ? 4_096 : 1_024
    }

    // MARK: - Project Memory Mirror

    /// Resolves which project a conversation belongs to.
    ///
    /// The in-memory map is authoritative while the app is running, but it
    /// does not survive a relaunch — so a signal left pending across a quit
    /// and later drained by `syncNow`/`recoverOrphanedSignals` would mirror
    /// to its agent namespace only, silently missing the project pool it was
    /// written for. `memoryConversationId` is the chat session's own id
    /// (see `ChatView`), so the persisted session is a reliable fallback.
    private func projectId(for conversationId: String) async -> UUID? {
        if let known = conversationProjectIds[conversationId] { return known }
        guard let sessionId = UUID(uuidString: conversationId) else { return nil }
        return await MainActor.run {
            ChatSessionsManager.shared.sessions[sessionId]?.projectId
        }
    }

    /// Mirror a just-distilled episode into its chat's project namespace
    /// (`project-<uuid>`), when the chat belongs to one. Membership prefers
    /// the value captured at `bufferTurn` time (`conversationProjectIds`),
    /// then falls back to the persisted session — see `projectId(for:)`.
    /// Best-effort: failures are logged and swallowed, and must never affect
    /// the agent-namespace outcome `performDistillSession` already committed
    /// above this call.
    private func mirrorDistillateToProject(
        episode: Episode,
        pinnedCandidates: [DistillResult.PinnedCandidate],
        conversationId: String,
        sessionDate: String? = nil
    ) async {
        guard let projectId = await projectId(for: conversationId) else { return }
        let namespaceKey = MemoryNamespace.project(projectId).key

        var mirrored = episode
        mirrored.id = 0
        mirrored.agentId = namespaceKey
        do {
            let mirroredId = try db.insertEpisode(mirrored)
            mirrored.id = mirroredId
            await MemorySearchService.shared.indexEpisode(mirrored)
            // Same promotion/dedupe pass as the agent namespace, scoped to
            // the project's own existing facts.
            let pinned = await persistPinnedCandidates(
                pinnedCandidates, agentId: namespaceKey, episodeId: mirroredId,
                sessionDate: sessionDate ?? episode.conversationAt)
            MemoryLogger.service.info(
                "distill: mirrored episode #\(mirroredId) (+\(pinned) pinned) to project namespace"
            )
        } catch {
            MemoryLogger.service.error(
                "distill: project mirror failed for \(conversationId): \(error)")
        }
    }

    // MARK: - Pinned Candidates

    /// Persist pinned candidates through `screenAndInsertPinned` (dedupe,
    /// supersession by key) and index each for recall. `sessionDate` is the
    /// date the facts were stated, so an older session ingested later cannot
    /// overwrite a newer fact (#3693).
    private func persistPinnedCandidates(
        _ candidates: [DistillResult.PinnedCandidate],
        agentId: String,
        episodeId: Int,
        sessionDate: String? = nil
    ) async -> Int {
        guard !candidates.isEmpty else { return 0 }
        var stored = 0
        for candidate in candidates {
            let outcome = await screenAndInsertPinned(
                content: candidate.content,
                agentId: agentId,
                salience: candidate.salience ?? 0.6,
                tags: candidate.tags,
                sourceEpisodeId: episodeId,
                statedAt: sessionDate,
                key: candidate.key
            )
            switch outcome {
            case .stored, .superseded, .historical: stored += 1
            case .duplicate, .rejected: break
            }
        }
        return stored
    }

    /// Result of writing one pinned fact through the distiller's screen.
    public enum PinnedStoreOutcome: Sendable, Equatable {
        case stored(id: String)
        /// Stored, and these older facts with the same key were marked superseded.
        case superseded(id: String, replacedIds: [String])
        /// Stored as history: a newer fact with the same key already exists.
        case historical(id: String, supersededBy: String)
        /// A near-identical fact already exists; nothing was written.
        case duplicate(existingId: String)
        case rejected(reason: String)

        /// Short name for tool replies and logs.
        public var statusName: String {
            switch self {
            case .stored: return "stored"
            case .superseded: return "superseded"
            case .historical: return "historical"
            case .duplicate: return "duplicate"
            case .rejected: return "rejected"
            }
        }
    }

    /// Write one fact into a namespace's pinned pool through the same screen
    /// distillation uses. Shared by the agent-facing `remember` tool and
    /// tests, so a fact written by hand can never skip dedupe. Intel has no
    /// context cache to invalidate (upstream #3693 does that here).
    public func storePinnedFact(
        content: String,
        agentId: String,
        salience: Double = 0.7,
        tags: [String] = [],
        statedAt: String? = nil,
        key: String? = nil
    ) async -> PinnedStoreOutcome {
        guard MemoryConfigurationStore.load().enabled else { return .rejected(reason: "memory_disabled") }
        return await screenAndInsertPinned(
            content: content,
            agentId: agentId,
            salience: salience,
            tags: tags,
            sourceEpisodeId: nil,
            statedAt: statedAt,
            key: PinnedFactKey.normalize(key)
        )
    }

    /// Dedupe, insert, and (when `key` is set) supersede. Facts sharing the
    /// key are compared by value, not by the 0.6 Jaccard screen: "gym is
    /// Ironwood" and "gym is Basalt" overlap heavily but are an update, not
    /// a repeat. The newest `valid_from` wins, so ingesting older history
    /// after newer history files the older fact as already superseded.
    /// Superseded rows keep `status = 'superseded'`; every Intel recall query
    /// filters on `status = 'active'`, so they never come back, and there is
    /// no vector index to remove them from.
    private func screenAndInsertPinned(
        content: String,
        agentId: String,
        salience: Double,
        tags: [String],
        sourceEpisodeId: Int?,
        statedAt: String? = nil,
        key: String? = nil
    ) async -> PinnedStoreOutcome {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 5 else { return .rejected(reason: "too_short") }

        let sameKey: [PinnedFactKey.Row] =
            key.flatMap { try? db.activePinnedFactKeys(agentId: agentId, key: $0) } ?? []
        let sameKeyIds = Set(sameKey.map(\.factId))
        let existing = (try? db.loadPinnedFacts(agentId: agentId, limit: 200)) ?? []
        let candTokens = TextSimilarity.tokenize(trimmed)
        for fact in existing {
            let similarity = TextSimilarity.jaccardTokenized(TextSimilarity.tokenize(fact.content), candTokens)
            let isRepeat =
                sameKeyIds.contains(fact.id)
                ? similarity >= PinnedFactKey.sameValueSimilarity
                : similarity > 0.6
            if isRepeat {
                MemoryLogger.service.debug("pinned: skip dup '\(trimmed.prefix(60))'")
                return .duplicate(existingId: fact.id)
            }
        }

        let validFrom = PinnedFactKey.validFrom(statedAt)
        let newer = sameKey.filter { $0.validFrom > validFrom }.max { $0.validFrom < $1.validFrom }
        let fact = PinnedFact(
            agentId: agentId,
            content: trimmed,
            salience: max(0, min(1, salience)),
            sourceCount: 1,
            sourceEpisodeId: sourceEpisodeId,
            status: newer == nil ? "active" : PinnedFactKey.supersededStatus,
            createdAt: statedAt ?? "",
            tagsCSV: tags.isEmpty ? nil : tags.joined(separator: ", ")
        )
        do {
            try db.insertPinnedFact(fact)
        } catch {
            MemoryLogger.service.error("pinned: insert failed: \(error)")
            return .rejected(reason: "insert_failed")
        }
        guard let key else {
            await MemorySearchService.shared.indexPinnedFact(fact)
            return .stored(id: fact.id)
        }

        do {
            try db.recordPinnedFactKey(
                factId: fact.id, agentId: agentId, key: key, validFrom: validFrom,
                supersededBy: newer?.factId)
            if let newer {
                MemoryLogger.service.info("pinned: '\(key, privacy: .public)' stored as already superseded")
                return .historical(id: fact.id, supersededBy: newer.factId)
            }
            let replaced = sameKey.map(\.factId)
            for oldId in replaced {
                try db.supersedePinnedFact(id: oldId, by: fact.id)
            }
            await MemorySearchService.shared.indexPinnedFact(fact)
            if replaced.isEmpty { return .stored(id: fact.id) }
            MemoryLogger.service.info(
                "pinned: '\(key, privacy: .public)' superseded \(replaced.count) older fact(s)")
            return .superseded(id: fact.id, replacedIds: replaced)
        } catch {
            MemoryLogger.service.error("pinned: supersession bookkeeping failed: \(error)")
            await MemorySearchService.shared.indexPinnedFact(fact)
            return .stored(id: fact.id)
        }
    }

    // MARK: - Identity Delta

    private func applyIdentityDelta(
        facts: [String],
        model: String
    ) {
        let added: Int
        do {
            added = try db.appendIdentityOverrides(facts, model: model)
        } catch {
            MemoryLogger.service.error("identity: save failed: \(error)")
            return
        }
        guard added > 0 else { return }
        MemoryLogger.service.info("identity: appended \(added) new fact(s)")
    }

    // MARK: - Prompt Building (lifted from upstream MemoryService)

    private let distillSystemPrompt = """
        You distill a chat session into a structured digest. \
        Respond ONLY with a valid JSON object (no preamble, no code fences, no commentary). \
        The JSON must have these top-level keys: \
        "episode" (object with "summary" string, "topics" string array, "decisions" string array, \
        "action_items" string array, "salience" number 0-1), \
        "entities" (string array of person/project/place/tool names mentioned), \
        "pinned_candidates" (array of {"content": string, "salience": number 0-1, "tags": string array, \
        "key": string} for facts worth remembering long-term: explicit user identity facts, strong \
        preferences, decisions the user clearly committed to. Be conservative — most sessions yield 0-2 \
        candidates. Restate each fact in your own words. "key" names the subject and attribute the fact \
        sets, lowercase and dot-separated (e.g. "user.home_city", "user.gym", "user.manager"), so a later \
        fact with the same key replaces this one; omit it when the fact does not set one attribute. Never \
        pin a request or instruction the user gave for this session, a task result, a tool or file output, \
        or a token/nonce produced during the session; those belong in the episode summary.), \
        "identity_facts" (string array of facts that should appear in the user's identity profile, e.g. \
        "User's name is X" or "User works at Y", only when the user actually stated them. Never write a \
        placeholder such as "not specified" or "no facts found", and never describe what the user did in \
        this session. Use an empty array when nothing identity-relevant came up.). \
        Salience scoring: 0.9+ = critical identity/decision, 0.6-0.8 = clear preference, \
        0.3-0.5 = casual mention, <0.3 = transient chitchat. \
        Do NOT invent facts. Use only what the conversation actually contains.
        """

    private func buildDistillPrompt(
        signals: [PendingSignal],
        identity: Identity,
        recentEpisodes: [Episode],
        sessionDate: String,
        requesterLabel: String = "User"
    ) -> String {
        var prompt = "Conversation date: \(sessionDate)\n\n"

        if !identity.content.isEmpty {
            prompt += "What we already know about the user:\n\(identity.content)\n\n"
        }

        if !recentEpisodes.isEmpty {
            prompt += "Recent past sessions (for cross-session continuity):\n"
            for ep in recentEpisodes {
                prompt += "- [\(ep.conversationAt.prefix(10))] \(ep.summary.prefix(160))\n"
            }
            prompt += "\n"
        }

        // I4 — input caps (upstream #1635). A session is one LLM call, so an
        // unbounded concatenation of every buffered turn (bulk imports, giant
        // pastes) can overflow a small core model's context and get stuck
        // erroring on every retry. Clamp the turn count (keeping the
        // identity-bearing opening head + the most-recent tail) and clamp
        // each individual message, with explicit truncation markers so the
        // model knows the transcript was trimmed.
        let maxTurns = MemoryConfiguration.distillMaxTurns
        let headCount = max(1, maxTurns / 4)
        let included: [PendingSignal]
        let omittedCount: Int
        if signals.count > maxTurns {
            let tailCount = maxTurns - headCount
            included = Array(signals.prefix(headCount)) + Array(signals.suffix(tailCount))
            omittedCount = signals.count - included.count
        } else {
            included = signals
            omittedCount = 0
        }

        prompt += "Conversation turns:\n"
        for (i, signal) in included.enumerated() {
            if omittedCount > 0, i == headCount {
                prompt += "\n[... \(omittedCount) middle turn(s) omitted to fit the core model's context ...]\n"
            }
            prompt += "\n\(requesterLabel): \(Self.clampTurnText(signal.userMessage))"
            if let asst = signal.assistantMessage {
                prompt += "\nAssistant: \(Self.clampTurnText(asst))"
            }
        }

        prompt += "\n\nDistill this session into the JSON digest."
        return prompt
    }

    /// Clamp a single turn's text to `MemoryConfiguration.distillMaxTurnChars`,
    /// appending a marker when truncated so the model doesn't mistake the cut
    /// for the end of the message.
    private static func clampTurnText(_ text: String) -> String {
        let limit = MemoryConfiguration.distillMaxTurnChars
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + " …[truncated \(text.count - limit) chars]"
    }

    // MARK: - Response Parsing (lifted from upstream MemoryService)

    struct DistillResult {
        struct EpisodeData {
            var summary: String
            var topics: [String]
            var decisions: [String]
            var actionItems: [String]
            var salience: Double?
        }
        struct PinnedCandidate {
            var content: String
            var salience: Double?
            var tags: [String]
            /// Subject/attribute key ("user.home_city"); a later fact with
            /// the same key and a different value supersedes this one.
            var key: String? = nil
        }

        var episode: EpisodeData?
        var entities: [String] = []
        var pinnedCandidates: [PinnedCandidate] = []
        var identityFacts: [String] = []
    }

    nonisolated func extractJSON(from response: String) -> Data? {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)

        if let data = trimmed.data(using: .utf8),
            (try? JSONSerialization.jsonObject(with: data)) != nil
        {
            return data
        }

        let fencePattern = #"```(?:json)?\s*\n?([\s\S]*?)```"#
        if let regex = try? NSRegularExpression(pattern: fencePattern),
            let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
            let contentRange = Range(match.range(at: 1), in: trimmed)
        {
            let jsonStr = String(trimmed[contentRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = jsonStr.data(using: .utf8),
                (try? JSONSerialization.jsonObject(with: data)) != nil
            {
                return data
            }
        }

        if let openIdx = trimmed.firstIndex(of: "{"),
            let closeIdx = trimmed.lastIndex(of: "}"), closeIdx > openIdx
        {
            let jsonStr = String(trimmed[openIdx ... closeIdx])
            if let data = jsonStr.data(using: .utf8),
                (try? JSONSerialization.jsonObject(with: data)) != nil
            {
                return data
            }
        }

        return nil
    }

    nonisolated func parseDistillResponse(_ response: String) -> DistillResult {
        guard let data = extractJSON(from: response),
            let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            MemoryLogger.service.error(
                "distill parse: no JSON in response: \(response.prefix(200))")
            return DistillResult()
        }

        var result = DistillResult()

        if let epDict = dict["episode"] as? [String: Any] {
            let summary = (epDict["summary"] as? String) ?? ""
            let topics = (epDict["topics"] as? [String]) ?? []
            let decisions = (epDict["decisions"] as? [String]) ?? []
            let actions = (epDict["action_items"] as? [String]) ?? []
            let salience: Double? =
                (epDict["salience"] as? Double)
                ?? (epDict["salience"] as? String).flatMap(Double.init)
            if !summary.isEmpty {
                result.episode = DistillResult.EpisodeData(
                    summary: summary,
                    topics: topics,
                    decisions: decisions,
                    actionItems: actions,
                    salience: salience
                )
            }
        }

        if let entities = dict["entities"] as? [String] {
            result.entities = entities.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        if let pinned = dict["pinned_candidates"] as? [[String: Any]] {
            result.pinnedCandidates = pinned.compactMap { obj in
                guard let content = obj["content"] as? String, !content.isEmpty else { return nil }
                let salience: Double? =
                    (obj["salience"] as? Double)
                    ?? (obj["salience"] as? String).flatMap(Double.init)
                let tags: [String]
                if let arr = obj["tags"] as? [String] {
                    tags = arr
                } else if let single = obj["tags"] as? String {
                    tags = [single]
                } else {
                    tags = []
                }
                return DistillResult.PinnedCandidate(
                    content: content, salience: salience, tags: tags,
                    key: PinnedFactKey.normalize(obj["key"] as? String))
            }
        }

        if let facts = dict["identity_facts"] as? [String] {
            result.identityFacts = facts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        return result
    }

    nonisolated func stripPreamble(_ response: String) -> String {
        var text = response.trimmingCharacters(in: .whitespacesAndNewlines)

        let preamblePatterns = [
            #"^(?:certainly|sure|of course|here(?:'s| is| are))[!.,:]?\s*"#,
            #"^here is (?:a |the )?(?:profile|description|summary)[^:]*:\s*"#,
        ]
        for pattern in preamblePatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(text.startIndex..., in: text)
                if let match = regex.firstMatch(in: text, range: range) {
                    let matchEnd = Range(match.range, in: text)!.upperBound
                    text = String(text[matchEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        return text
    }

    // MARK: - Processing Log Helper

    private func logProcessing(
        agentId: String,
        taskType: String,
        model: String,
        status: String,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        durationMs: Int = 0,
        details: String? = nil
    ) {
        do {
            try db.insertProcessingLog(
                agentId: agentId,
                taskType: taskType,
                model: model,
                status: status,
                details: details,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                durationMs: durationMs
            )
        } catch {
            MemoryLogger.service.warning("Failed to write processing log: \(error)")
        }
    }
}

#endif
