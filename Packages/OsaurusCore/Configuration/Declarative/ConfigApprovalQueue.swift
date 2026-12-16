//
//  ConfigApprovalQueue.swift
//  osaurus
//
//  The dedicated approval surface for `osaurus_config` applies. Every
//  attended apply parks a `ConfigApprovalRequest` here; the window holding
//  the chat that asked renders it as a plan-review dialog (#3721: other
//  windows get the attention toast) and the user's tap resolves the
//  suspended tool call. When no chat
//  surface is mounted (e.g. an App Intents flow with no window),
//  `ConfigApprovalService` falls back to the generic modal panel so the
//  apply is still gated — never silently approved.
//
//  This replaces the old flow where `osaurus_config` went through the
//  generic tool-permission NSPanel (which showed raw YAML args instead of
//  the diff) plus a second high-risk text dialog.
//

import Combine
import Foundation

/// One pending config-apply approval, carrying the full structured plan so
/// the card can render an actual diff instead of a text blob.
public struct ConfigApprovalRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let plan: ConfigPlan
    /// Whether the apply runs with prune semantics (deletes entries not
    /// listed in the document) — surfaced prominently on the card.
    public let prune: Bool
    /// Raised by a run from the owner's paired phone: listed on
    /// `GET /config/approvals` for the phone to answer (MOBILE_PROTOCOL
    /// §16.3). Plans raised in a Mac chat never leave the Mac.
    public let fromPairedPhone: Bool
    /// The chat whose turn asked. Only that chat's window shows the card;
    /// nil (no chat) shows it in the last focused window.
    public let sessionId: UUID?

    public init(
        id: UUID = UUID(), plan: ConfigPlan, prune: Bool, fromPairedPhone: Bool = false, sessionId: UUID? = nil
    ) {
        self.id = id
        self.plan = plan
        self.prune = prune
        self.fromPairedPhone = fromPairedPhone
        self.sessionId = sessionId
    }
}

/// Terminal reason for an attended configuration review. Keeping timeout and
/// teardown distinct from an explicit button tap prevents the tool envelope
/// from falsely claiming that the user declined a card they never answered.
public enum ConfigApprovalOutcome: Sendable, Equatable {
    case approved
    case denied
    case timedOut
    case cancelled
}

/// MainActor-confined queue of pending config approvals. SwiftUI observes
/// `pending` and renders the card; `requestApproval` is the async seam the
/// tool awaits. Mirrors `ComputerUsePromptQueue`.
@MainActor
public final class ConfigApprovalQueue: ObservableObject {
    public static let shared = ConfigApprovalQueue()

    @Published public private(set) var pending: [ConfigApprovalRequest] = []

    private var continuations: [UUID: CheckedContinuation<ConfigApprovalOutcome, Never>] = [:]
    private var timeoutTasks: [UUID: Task<Void, Never>] = [:]
    /// Count of chat surfaces currently able to render the card. When zero,
    /// `ConfigApprovalService` uses the modal-panel fallback instead of
    /// parking a request nobody can see.
    private var mountedSurfaces = 0

    private init() {}

    // MARK: - Surface tracking

    public func surfaceDidMount() { mountedSurfaces += 1 }
    public func surfaceDidUnmount() { mountedSurfaces = max(0, mountedSurfaces - 1) }
    public var hasMountedSurface: Bool { mountedSurfaces > 0 }

    /// The first pending request window `windowId` should show now.
    func head(forWindow windowId: UUID) -> ConfigApprovalRequest? {
        pending.first { ChatWindowManager.shared.promptHostWindowId(forSessionId: $0.sessionId) == windowId }
    }

    // MARK: - Approval

    /// Park an approval and suspend until the user (or teardown /
    /// cancellation) resolves it. Cancellation-aware: a cancelled chat turn
    /// resolves as cancelled so the tool never hangs on a card nobody answers.
    public func requestApproval(
        plan: ConfigPlan,
        prune: Bool,
        fromPairedPhone: Bool = false,
        timeout: Duration = .seconds(120)
    ) async -> ConfigApprovalOutcome {
        let request = ConfigApprovalRequest(
            plan: plan, prune: prune, fromPairedPhone: fromPairedPhone,
            sessionId: PromptHostRouting.currentChatSessionId)
        return await withTaskCancellationHandler {
            await withCheckedContinuation {
                (continuation: CheckedContinuation<ConfigApprovalOutcome, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: .cancelled)
                    return
                }
                continuations[request.id] = continuation
                pending.append(request)
                raiseAttention(for: request)
                timeoutTasks[request.id] = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.resolve(id: request.id, outcome: .timedOut)
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.resolve(id: request.id, outcome: .cancelled)
            }
        }
    }

    /// Resolve a specific pending request (user tapped Apply / Cancel, the
    /// bounded review deadline expired, or the owning chat was torn down).
    public func resolve(id: UUID, outcome: ConfigApprovalOutcome) {
        pending.removeAll { $0.id == id }
        timeoutTasks.removeValue(forKey: id)?.cancel()
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        AttentionCenter.shared.settle(id: id, with: Self.attentionResolution(for: outcome))
        continuation.resume(returning: outcome)
    }

    // MARK: - Attention center (`W-attention-center`)

    /// Lists the plan in the Approvals tab with what it would change. The
    /// list can Deny it or open the chat; Apply is only ever the card's
    /// button, never a notification or a batch.
    private func raiseAttention(for request: ConfigApprovalRequest) {
        var lines = request.plan.summaryText().split(separator: "\n").map(String.init)
        if lines.count > 12 { lines = Array(lines.prefix(12)) + [L("…and more. Open the chat to review all of it.")] }
        if request.prune { lines.insert(L("Also removes entries not listed (prune)."), at: 0) }
        let item = AttentionProducers.item(
            id: request.id,
            kind: .configApproval,
            title: L("Review a configuration change"),
            body: L("An agent wants to change Osaurus settings. Nothing is applied until you approve it in the chat."),
            detailLines: lines,
            actions: [.deny, .open]
        )
        AttentionCenter.shared.raise(item) { [weak self] resolution in
            // Only Deny is offered here; anything else is not an approval.
            self?.resolve(id: request.id, outcome: resolution.outcome == .denied ? .denied : .cancelled)
        }
    }

    private static func attentionResolution(for outcome: ConfigApprovalOutcome) -> AttentionResolution {
        switch outcome {
        case .approved: return AttentionProducers.inline(.approved)
        case .denied: return AttentionProducers.inline(.denied)
        case .timedOut: return AttentionResolution(outcome: .timedOut, surface: .system)
        case .cancelled: return AttentionResolution(outcome: .abandoned, surface: .system)
        }
    }

    /// Answers a plan from the paired phone. False when the id is not a
    /// pending phone plan: already answered, timed out, or never the phone's.
    public func resolveFromPairedPhone(id: UUID, apply: Bool) -> Bool {
        guard pending.contains(where: { $0.id == id && $0.fromPairedPhone }) else { return false }
        resolve(id: id, outcome: apply ? .approved : .denied)
        return true
    }

    /// The phone's pending plans as `GET /config/approvals` JSON.
    public func pairedPhoneListJSON() -> Data {
        let rows: [[String: Any]] = pending.filter(\.fromPairedPhone).map { request in
            var row = request.plan.payload()
            row["id"] = request.id.uuidString
            row["prune"] = request.prune
            row["summary"] = request.plan.summaryText()
            return row
        }
        return (try? JSONSerialization.data(withJSONObject: ["approvals": rows], options: [.sortedKeys]))
            ?? Data(#"{"approvals":[]}"#.utf8)
    }

    /// Deny + clear every pending approval (chat teardown, Stop).
    public func cancelAll() {
        let affected = pending
        pending.removeAll()
        for request in affected {
            timeoutTasks.removeValue(forKey: request.id)?.cancel()
            AttentionCenter.shared.settle(id: request.id, with: AttentionProducers.abandoned)
            continuations.removeValue(forKey: request.id)?.resume(returning: .cancelled)
        }
    }
}

/// Entry point the tool calls: the in-chat card when a chat surface is
/// mounted; otherwise (Intel) nothing is applied, so an apply is always
/// human-gated.
public enum ConfigApprovalService {
    public static func requestApproval(
        plan: ConfigPlan,
        prune: Bool
    ) async -> ConfigApprovalOutcome {
        let useCard = await MainActor.run { ConfigApprovalQueue.shared.hasMountedSurface }
        if useCard {
            return await ConfigApprovalQueue.shared.requestApproval(plan: plan, prune: prune)
        }
        // Intel (Gate 5B, kept in the stage 4 swap): with no mounted chat
        // surface this FAILS CLOSED. Upstream falls back to the generic
        // permission panel, whose "Always Allow" could persist an approval
        // for configuration changes; here nothing is applied instead.
        return .cancelled
    }
}
