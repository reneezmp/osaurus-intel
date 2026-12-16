//
//  ComputerUsePromptQueue.swift
//  OsaurusCore — Computer Use
//
//  The local-first consent surface. When the gate returns `.confirm`, the
//  loop awaits `ComputerUsePromptQueue.shared.requestConfirmation(...)`,
//  which parks a `ConfirmRequest` the chat view renders as an inline
//  approve/deny overlay. The user's tap resolves the suspended call. A run
//  that is interrupted or torn down resolves any of its pending prompts as
//  denied so the loop never hangs on a card nobody will answer.
//

import Combine
import Foundation

/// One pending confirmation, surfaced to the user before a gated action runs.
public struct ConfirmRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let toolCallId: String
    public let preview: ActionPreview
    /// Raised by a run from the owner's paired phone: listed on
    /// `GET /computer-use/prompts` for the phone to answer (MOBILE_PROTOCOL
    /// §16.4). The Mac shows it too, in the window of the chat that asked.
    public let fromPairedPhone: Bool
    /// The chat whose run asked; nil shows it in the last focused window.
    public let sessionId: UUID?

    public init(
        id: UUID = UUID(), toolCallId: String, preview: ActionPreview, fromPairedPhone: Bool = false,
        sessionId: UUID? = nil
    ) {
        self.id = id
        self.toolCallId = toolCallId
        self.preview = preview
        self.fromPairedPhone = fromPairedPhone
        self.sessionId = sessionId
    }
}

/// The user's answer to a just-in-time cloud-vision consent prompt.
public enum CloudVisionConsentChoice: String, Sendable, Equatable {
    /// Allow for this run only (session grant).
    case allowOnce
    /// Allow and remember (persistent grant).
    case allowAlways
    /// Don't allow; stay on-device for the rest of the run.
    case deny
}

/// One pending cloud-vision consent prompt, surfaced when a run would benefit
/// from a screenshot but the user hasn't granted cloud-vision consent yet.
public struct CloudVisionConsentRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let toolCallId: String
    /// See `ConfirmRequest.fromPairedPhone`.
    public let fromPairedPhone: Bool
    /// See `ConfirmRequest.sessionId`.
    public let sessionId: UUID?

    public init(id: UUID = UUID(), toolCallId: String, fromPairedPhone: Bool = false, sessionId: UUID? = nil) {
        self.id = id
        self.toolCallId = toolCallId
        self.fromPairedPhone = fromPairedPhone
        self.sessionId = sessionId
    }
}

/// MainActor-confined queue of pending prompts. SwiftUI observes `pending` /
/// `pendingConsent` and renders the overlay; `requestConfirmation` and
/// `requestCloudVisionConsent` are the async seams the loop awaits.
@MainActor
public final class ComputerUsePromptQueue: ObservableObject {
    public static let shared = ComputerUsePromptQueue()

    @Published public private(set) var pending: [ConfirmRequest] = []
    @Published public private(set) var pendingConsent: [CloudVisionConsentRequest] = []

    private var continuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var consentContinuations: [UUID: CheckedContinuation<CloudVisionConsentChoice, Never>] =
        [:]
    /// Per-run "approve remaining" thresholds: `toolCallId → normalized app →
    /// highest effect auto-approved`. An action confirms automatically when its
    /// effect is `<=` the recorded ceiling for its app. Cleared on teardown.
    private var autoApprove: [String: [String: EffectClass]] = [:]
    /// Number of mounted `ComputerUseConfirmOverlay`s. Zero means nobody can
    /// render a card, so a confirm would suspend until the wall clock — the
    /// loop asks `canPresent` first and fails fast instead.
    @Published public private(set) var presenterCount = 0

    private init() {}

    // MARK: - Presenters

    public func registerPresenter() { presenterCount += 1 }

    public func unregisterPresenter() { presenterCount = max(0, presenterCount - 1) }

    /// Whether a confirm / consent card can currently be shown to the user.
    /// Under tests there is no UI; treat the queue as presentable so scripted
    /// confirm seams keep working.
    public var canPresent: Bool {
        presenterCount > 0 || RuntimeEnvironment.isUnderTests
    }

    // MARK: - Confirmation

    /// Park a confirmation and suspend until the user (or a teardown) resolves
    /// it. Returns whether the action was approved. Auto-approves without a
    /// prompt when the user previously chose "approve remaining" for this app at
    /// this effect or higher. Cancellation-aware: if the run's Task is cancelled
    /// while suspended, the call resolves as denied so the loop never hangs.
    public func requestConfirmation(_ preview: ActionPreview, toolCallId: String) async -> Bool {
        if let app = preview.appName, !app.isEmpty,
            let ceiling = autoApprove[toolCallId]?[AutonomyPolicy.normalize(app)],
            preview.effect <= ceiling
        {
            ComputerUseTraceLog.recordConfirmationQueue(
                toolCallId: toolCallId,
                requestId: UUID(),
                event: "auto_approved",
                preview: preview,
                approved: true
            )
            return true
        }
        let request = ConfirmRequest(
            toolCallId: toolCallId,
            preview: preview,
            fromPairedPhone: ChatExecutionContext.hasRemoteReviewer,
            sessionId: PromptHostRouting.currentChatSessionId
        )
        ComputerUseTraceLog.recordConfirmationQueue(
            toolCallId: toolCallId,
            requestId: request.id,
            event: "enqueued",
            preview: preview
        )
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                continuations[request.id] = continuation
                pending.append(request)
                raiseAttention(for: request)
            }
        } onCancel: {
            Task { @MainActor in
                self.resolve(id: request.id, approved: false)
            }
        }
    }

    // MARK: - Attention center (`W-attention-center`)

    /// Lists the step in the Approvals tab with exactly what it would do.
    /// Approve and Deny there answer this one step. "Approve remaining" is
    /// only ever the card's own button (never from the list, a batch or a
    /// notification), and a desktop notification can only open the app.
    static let attentionTypedLimit = 2_000
    static let attentionScriptLimit = 4_000

    private func raiseAttention(for request: ConfirmRequest) {
        let preview = request.preview
        var lines = [L("Action: \(preview.actionLabel)"), L("Effect: \(preview.effect.rawValue)")]
        if let app = preview.appName, !app.isEmpty { lines.append(L("App: \(app)")) }
        if let target = preview.targetLabel, !target.isEmpty { lines.append(L("Target: \(target)")) }
        if let note = preview.note, !note.isEmpty { lines.append(note) }
        // Show exactly what would run. A payload too long to show in full can
        // only be answered on the card, so the list offers Deny and Open.
        var complete = true
        if let typed = preview.typedText, !typed.isEmpty {
            lines.append(L("Types: \(String(typed.prefix(Self.attentionTypedLimit)))"))
            if typed.count > Self.attentionTypedLimit { complete = false }
        }
        if let script = preview.scriptBody, !script.isEmpty {
            lines.append(L("Script: \(String(script.prefix(Self.attentionScriptLimit)))"))
            if script.count > Self.attentionScriptLimit { complete = false }
        }
        if !complete { lines.append(L("Too long to show here. Open the chat to review all of it.")) }
        let item = AttentionProducers.item(
            id: request.id,
            kind: .computerUse,
            title: L("Computer Use: \(preview.actionLabel)"),
            body: preview.appName ?? "",
            detailLines: lines,
            actions: complete ? [.approve, .deny, .open] : [.deny, .open]
        )
        AttentionCenter.shared.raise(item) { [weak self] resolution in
            self?.resolve(id: request.id, approved: resolution.outcome == .approved)
        }
    }

    /// Cloud-vision consent: the list can only Deny or open the chat. Allowing
    /// (and "always") stays on the card.
    private func raiseAttention(for request: CloudVisionConsentRequest) {
        let item = AttentionProducers.item(
            id: request.id,
            kind: .computerUse,
            title: L("Computer Use wants to send a screenshot to your model provider"),
            body: L("Allowing it is done on the card in the chat."),
            actions: [.deny, .open]
        )
        AttentionCenter.shared.raise(item) { [weak self] resolution in
            self?.resolveConsent(id: request.id, choice: .deny)
            _ = resolution
        }
    }

    /// Resolve a specific pending request (user tapped approve/deny).
    public func resolve(id: UUID, approved: Bool) {
        if let request = pending.first(where: { $0.id == id }) {
            ComputerUseTraceLog.recordConfirmationQueue(
                toolCallId: request.toolCallId,
                requestId: request.id,
                event: "resolved",
                preview: request.preview,
                approved: approved
            )
        }
        pending.removeAll { $0.id == id }
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        AttentionCenter.shared.settle(id: id, with: AttentionProducers.inline(approved ? .approved : .denied))
        continuation.resume(returning: approved)
    }

    /// Approve a request AND auto-approve subsequent same-or-lower-effect actions
    /// in the same app for the rest of this run. A no-op for a request whose
    /// preview has no app (nothing safe to scope the blanket approval to).
    public func resolveApprovingRest(id: UUID) {
        guard let request = pending.first(where: { $0.id == id }) else { return }
        ComputerUseTraceLog.recordConfirmationQueue(
            toolCallId: request.toolCallId,
            requestId: request.id,
            event: "approve_remaining",
            preview: request.preview,
            approved: true
        )
        if let app = request.preview.appName, !app.isEmpty {
            let key = AutonomyPolicy.normalize(app)
            var perApp = autoApprove[request.toolCallId] ?? [:]
            perApp[key] =
                perApp[key].map { EffectClass.max($0, request.preview.effect) }
                ?? request.preview.effect
            autoApprove[request.toolCallId] = perApp
        }
        resolve(id: id, approved: true)
    }

    // MARK: - Cloud-vision consent

    /// Park a cloud-vision consent prompt and suspend until the user resolves it.
    /// Cancellation-aware (resolves as `.deny`) so the loop never hangs.
    public func requestCloudVisionConsent(toolCallId: String) async -> CloudVisionConsentChoice {
        let request = CloudVisionConsentRequest(
            toolCallId: toolCallId,
            fromPairedPhone: ChatExecutionContext.hasRemoteReviewer,
            sessionId: PromptHostRouting.currentChatSessionId
        )
        return await withTaskCancellationHandler {
            await withCheckedContinuation {
                (continuation: CheckedContinuation<CloudVisionConsentChoice, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: .deny)
                    return
                }
                consentContinuations[request.id] = continuation
                pendingConsent.append(request)
                raiseAttention(for: request)
            }
        } onCancel: {
            Task { @MainActor in
                self.resolveConsent(id: request.id, choice: .deny)
            }
        }
    }

    /// Resolve a specific pending consent prompt (user picked allow/deny).
    public func resolveConsent(id: UUID, choice: CloudVisionConsentChoice) {
        pendingConsent.removeAll { $0.id == id }
        guard let continuation = consentContinuations.removeValue(forKey: id) else { return }
        AttentionCenter.shared.settle(
            id: id, with: AttentionProducers.inline(choice == .deny ? .denied : .approved))
        continuation.resume(returning: choice)
    }

    // MARK: - Teardown

    /// Deny and clear every pending prompt of every run (quit teardown): a card
    /// nobody can answer must never leave a run parked, and never approves.
    public func denyAllPending() {
        autoApprove.removeAll()
        let confirms = pending
        pending.removeAll()
        for request in confirms {
            AttentionCenter.shared.settle(id: request.id, with: AttentionProducers.abandoned)
            continuations.removeValue(forKey: request.id)?.resume(returning: false)
        }
        let consents = pendingConsent
        pendingConsent.removeAll()
        for request in consents {
            AttentionCenter.shared.settle(id: request.id, with: AttentionProducers.abandoned)
            consentContinuations.removeValue(forKey: request.id)?.resume(returning: .deny)
        }
    }

    /// Deny + clear every pending prompt (confirm + consent) for a run and drop
    /// its "approve remaining" thresholds. Called on interrupt / teardown, and
    /// by the feed's Stop control so Stop works even while a card is up.
    public func cancelAll(forToolCallId toolCallId: String) {
        autoApprove.removeValue(forKey: toolCallId)

        let affected = pending.filter { $0.toolCallId == toolCallId }
        pending.removeAll { $0.toolCallId == toolCallId }
        for request in affected {
            AttentionCenter.shared.settle(id: request.id, with: AttentionProducers.abandoned)
            continuations.removeValue(forKey: request.id)?.resume(returning: false)
        }

        let affectedConsent = pendingConsent.filter { $0.toolCallId == toolCallId }
        pendingConsent.removeAll { $0.toolCallId == toolCallId }
        for request in affectedConsent {
            AttentionCenter.shared.settle(id: request.id, with: AttentionProducers.abandoned)
            consentContinuations.removeValue(forKey: request.id)?.resume(returning: .deny)
        }
    }
}

// MARK: - Paired phone (MOBILE_PROTOCOL §16.4)

extension ComputerUsePromptQueue {
    /// The phone's pending confirm and consent cards as
    /// `GET /computer-use/prompts` JSON, confirmations first.
    public func pairedPhoneListJSON() -> Data {
        var rows: [[String: Any]] = pending.filter(\.fromPairedPhone).map { request in
            let preview = request.preview
            var row: [String: Any] = [
                "id": request.id.uuidString,
                "kind": "action",
                "action": preview.actionLabel,
                "effect": preview.effect.rawValue,
                // "Approve the rest" needs an app to scope the lease to.
                "offers_approve_rest": !(preview.appName ?? "").isEmpty,
            ]
            if let app = preview.appName { row["app"] = app }
            if let target = preview.targetLabel { row["target"] = target }
            if let note = preview.note { row["note"] = note }
            if let typed = preview.typedText { row["typed_text"] = typed }
            if let script = preview.scriptBody { row["script"] = script }
            return row
        }
        rows += pendingConsent.filter(\.fromPairedPhone).map { request -> [String: Any] in
            ["id": request.id.uuidString, "kind": "cloud_vision_consent"]
        }
        return (try? JSONSerialization.data(withJSONObject: ["prompts": rows], options: [.sortedKeys]))
            ?? Data(#"{"prompts":[]}"#.utf8)
    }

    /// How a phone's answer landed.
    public enum PairedPhoneAnswer: Sendable {
        case answered
        /// Already answered, the run ended, or never the phone's card.
        case notPending
        /// The card is still waiting: this decision does not fit its kind.
        case invalidDecision
    }

    /// Answers one of the phone's cards. Actions take `approve | deny |
    /// approve_rest`; consent takes `allow_once | allow_always | deny`. A
    /// decision that does not fit is refused, never read as an approval, and
    /// leaves the card pending.
    public func resolveFromPairedPhone(id: UUID, decision: String) -> PairedPhoneAnswer {
        if pending.contains(where: { $0.id == id && $0.fromPairedPhone }) {
            switch decision {
            case "approve": resolve(id: id, approved: true)
            case "deny": resolve(id: id, approved: false)
            case "approve_rest": resolveApprovingRest(id: id)
            default: return .invalidDecision
            }
            return .answered
        }
        if pendingConsent.contains(where: { $0.id == id && $0.fromPairedPhone }) {
            switch decision {
            case "allow_once": resolveConsent(id: id, choice: .allowOnce)
            case "allow_always": resolveConsent(id: id, choice: .allowAlways)
            case "deny": resolveConsent(id: id, choice: .deny)
            default: return .invalidDecision
            }
            return .answered
        }
        return .notPending
    }
}
