//
//  ToolApprovalSafety.swift
//  osaurus
//
//  Intel's hard limits on what a per-agent approval setting may answer for the
//  user (owner's standing rules, 2026-12-02; upstream 1.x #3434 / #3481).
//
//  "Never Ask" and a per-tool "Auto" for one agent only ever replace the
//  ordinary approval card of an ordinary registry tool call. They never
//  cover a call that spends money (media generation, paid requests), handles
//  a secret or credential, changes configuration, exposes this Mac to the
//  network (Expose to Network, the relay), drives the Mac (Computer Use,
//  Browser Use, AppleScript), delegates to another agent, sends or deletes
//  as the user, runs its own review, or is an MCP tool its server declares
//  destructive. Fail closed: a tool whose name merely suggests one of these
//  keeps asking; a false match costs one click, a miss would cost trust.
//
//  The name fragments are the same list "Approve the rest" uses
//  (`AttentionBatch.keptNameFragments`) plus the send / delete / delegate
//  words that list leaves to the per-call flag, so the two can never
//  disagree about what an ordinary tool call is.
//

import Foundation

/// Why an agent approval setting does not apply to a call.
enum ToolApprovalExclusion: String, Sendable, CaseIterable, Equatable {
    case spend
    case secret
    case configuration
    case networkExposure
    case computerUse
    case delegation
    case sendOrDelete
    case askEveryCall
    case ownReview
    case destructiveMCP
}

enum ToolApprovalSafety {

    /// What the registry knows about the tool a call names.
    struct Facts: Sendable, Equatable {
        var toolName: String
        /// `PerCallApprovalTool` / `ArgumentAwarePerCallApprovalTool` said yes
        /// for these arguments (sends, deletes).
        var requiresApprovalEveryCall = false
        /// The tool runs its own confirmation (`PermissionedTool.handlesOwnApproval`).
        var handlesOwnApproval = false
        /// An MCP tool whose server declares `destructiveHint: true`
        /// (`BlanketApprovalExemptTool`).
        var blanketExempt = false

        init(
            toolName: String, requiresApprovalEveryCall: Bool = false, handlesOwnApproval: Bool = false,
            blanketExempt: Bool = false
        ) {
            self.toolName = toolName
            self.requiresApprovalEveryCall = requiresApprovalEveryCall
            self.handlesOwnApproval = handlesOwnApproval
            self.blanketExempt = blanketExempt
        }
    }

    /// Words beyond `AttentionBatch.keptNameFragments`.
    static let extraNameFragments: [(fragment: String, reason: ToolApprovalExclusion)] = [
        ("send", .sendOrDelete), ("delete", .sendOrDelete), ("remove", .sendOrDelete),
        ("erase", .sendOrDelete), ("destroy", .sendOrDelete), ("uninstall", .sendOrDelete),
        ("delegate", .delegation), ("subagent", .delegation), ("teammate", .delegation),
    ]

    /// Nil when an agent's Never Ask / per-tool Auto may answer the call for
    /// the user; otherwise the reason it keeps asking.
    static func exclusion(for facts: Facts) -> ToolApprovalExclusion? {
        if facts.requiresApprovalEveryCall { return .askEveryCall }
        if facts.blanketExempt { return .destructiveMCP }
        if facts.handlesOwnApproval { return .ownReview }
        return exclusion(forToolNamed: facts.toolName)
    }

    /// Same as `exclusion(for:)` for an agent's per-tool Auto, which names
    /// the tool: a destructive MCP tool may take that grant (upstream #3481,
    /// the person's own "Always Allow" for that tool), but never a blanket one.
    /// A destructive tool whose name is also flagged stays excluded.
    static func perToolAutoExclusion(for facts: Facts) -> ToolApprovalExclusion? {
        if facts.requiresApprovalEveryCall { return .askEveryCall }
        if facts.handlesOwnApproval { return .ownReview }
        return exclusion(forToolNamed: facts.toolName)
    }

    static func exclusion(forToolNamed name: String) -> ToolApprovalExclusion? {
        let lowered = name.lowercased()
        if lowered.isEmpty { return .ownReview }
        for (fragment, reason) in AttentionBatch.keptNameFragments where lowered.contains(fragment) {
            switch reason {
            case .spend: return .spend
            case .secret: return .secret
            case .configuration: return .configuration
            case .networkExposure: return .networkExposure
            case .computerUse: return .computerUse
            default: return .ownReview
            }
        }
        for (fragment, reason) in extraNameFragments where lowered.contains(fragment) { return reason }
        return nil
    }
}
