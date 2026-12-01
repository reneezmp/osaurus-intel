//
//  AttentionBatch.swift
//  osaurus
//
//  "Approve the rest": answers every ordinary tool approval that is waiting,
//  after showing exactly which calls those are. Upstream 1.x's "approve the
//  rest" is Computer Use's lease; on Intel (owner rule 2026-12-01) this
//  action never covers spend, secrets, configuration, network exposure or
//  Computer Use, and fails closed: an item is covered only when it is
//  provably an ordinary tool call, so anything unrecognised stays with the
//  person.
//
//  Covered: a tool approval raised by the registry's ordinary permission
//  gate (`isOrdinaryToolCall`), whose policy does not force a fresh approval
//  every time (mail/message sends, deletes) and whose tool name does not
//  suggest money, credentials, configuration, network exposure or driving
//  the Mac. Each covered call is approved once ("allow once"): no lease, no
//  "Always Allow", no policy change.
//

import Foundation

/// Why an item is not covered by "Approve the rest".
public enum AttentionKeptReason: String, Sendable, Equatable {
    case notOrdinaryToolCall
    case spend
    case secret
    case configuration
    case networkExposure
    case computerUse
    case needsOwnReview
    /// The call's details were too long to show in full, so only its own card may answer it.
    case notShownInFull

    public var displayName: String {
        switch self {
        case .notOrdinaryToolCall: return L("Asks every time")
        case .spend: return L("Can spend money")
        case .secret: return L("Involves a secret or credential")
        case .configuration: return L("Changes configuration")
        case .networkExposure: return L("Network exposure")
        case .computerUse: return L("Controls this Mac")
        case .needsOwnReview: return L("Needs your own answer")
        case .notShownInFull: return L("Too long to show here")
        }
    }
}

public struct AttentionBatchPlan: Equatable, Sendable {
    /// What would be approved, oldest first. Shown to the person first.
    public var covered: [AttentionItem]
    /// What stays for the person, with the reason.
    public var kept: [(item: AttentionItem, reason: AttentionKeptReason)]

    public static func == (lhs: AttentionBatchPlan, rhs: AttentionBatchPlan) -> Bool {
        lhs.covered == rhs.covered && lhs.kept.map(\.item) == rhs.kept.map(\.item)
            && lhs.kept.map(\.reason) == rhs.kept.map(\.reason)
    }
}

public enum AttentionBatch {
    /// Substrings of a tool name that keep a call with the person. Over-broad
    /// on purpose: a false match costs one click, a miss costs trust.
    static let keptNameFragments: [(fragment: String, reason: AttentionKeptReason)] = [
        ("secret", .secret), ("credential", .secret), ("password", .secret), ("token", .secret),
        ("apikey", .secret), ("api_key", .secret), ("keychain", .secret),
        ("config", .configuration), ("setting", .configuration), ("policy", .configuration),
        ("network", .networkExposure), ("expose", .networkExposure), ("relay", .networkExposure),
        ("tunnel", .networkExposure), ("server", .networkExposure),
        ("computer", .computerUse), ("browser", .computerUse), ("applescript", .computerUse),
        ("screen", .computerUse), ("click", .computerUse),
        ("image", .spend), ("video", .spend), ("generate", .spend), ("pay", .spend),
        ("purchase", .spend), ("buy", .spend), ("billing", .spend), ("order", .spend),
        ("spend", .spend), ("spawn", .spend), ("transfer", .spend), ("checkout", .spend),
    ]

    /// Nil when "Approve the rest" (and a notification's Allow) may cover
    /// `item`; otherwise why it stays with the person.
    public static func keptReason(for item: AttentionItem) -> AttentionKeptReason? {
        switch item.kind {
        case .computerUse: return .computerUse
        case .configApproval: return .configuration
        case .secretRequest: return .secret
        case .clarification, .elicitation, .privacyReview, .agentNotice: return .needsOwnReview
        case .toolApproval: break
        }
        guard item.isOrdinaryToolCall else { return .notOrdinaryToolCall }
        guard item.actions.contains(.approve) else { return .notShownInFull }
        guard let name = item.toolName?.lowercased(), !name.isEmpty else { return .notOrdinaryToolCall }
        for (fragment, reason) in keptNameFragments where name.contains(fragment) { return reason }
        return nil
    }

    /// What "Approve the rest" would do right now.
    public static func plan(from pending: [AttentionItem]) -> AttentionBatchPlan {
        var covered: [AttentionItem] = []
        var kept: [(AttentionItem, AttentionKeptReason)] = []
        for item in pending where item.isPending && item.kind.isBlocking {
            if let reason = keptReason(for: item) {
                kept.append((item, reason))
            } else {
                covered.append(item)
            }
        }
        return AttentionBatchPlan(covered: covered, kept: kept.map { (item: $0.0, reason: $0.1) })
    }
}
