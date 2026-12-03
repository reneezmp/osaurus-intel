//
//  AttentionItem.swift
//  osaurus
//
//  One "a person is needed" moment: a tool approval card, a configuration
//  plan, a Computer Use step, a secret request, an MCP form, a privacy
//  review, a clarifying question, an agent notice. Producers (the existing
//  prompt queues) raise these on `AttentionCenter`, which lists them in the
//  Approvals tab and routes them to the notification channels the user chose.
//
//  Intel port of upstream 1.x `Services/Attention/AttentionItem.swift`
//  (`W-attention-center`). Left out: `Participant` (Osaurus ID / wallet),
//  owner approvals, workflow dialogs, inbound messages and shared runs
//  (Sync / shared agents), phone and push delivery (Sync). See
//  docs/UPSTREAM_SYNC.md, "Attention center, 2026-12-01".
//

import Foundation

/// Limits shared by every surface that takes a typed answer.
public enum AttentionLimits {
    /// The longest reply a surface may send for a question (upstream
    /// `AttentionLimits.textCharacters`).
    public static let textCharacters = 16_384

    /// A reply as sent: trimmed, not empty, not over the limit; nil otherwise.
    public static func acceptedReply(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty, trimmed.count <= textCharacters
        else { return nil }
        return trimmed
    }
}

public enum AttentionKind: String, Codable, Sendable, CaseIterable {
    /// A tool approval card (`ToolPermissionPromptService`).
    case toolApproval = "tool_approval"
    /// The agent asked a clarifying question and stopped.
    case clarification
    /// An `osaurus_config` plan waiting for review.
    case configApproval = "config_approval"
    /// A Computer Use step (or cloud-vision consent) waiting for confirmation.
    case computerUse = "computer_use"
    /// A sandbox secret the agent asked the owner to enter.
    case secretRequest = "secret_request"
    /// An MCP server's elicitation form.
    case elicitation
    /// The Privacy Filter's review of what is about to leave this Mac.
    case privacyReview = "privacy_review"
    /// The agent's `notify` tool.
    case agentNotice = "agent_notice"

    /// Whether the item blocks a run until a person answers.
    public var isBlocking: Bool {
        switch self {
        case .toolApproval, .clarification, .configApproval, .computerUse, .secretRequest, .elicitation,
            .privacyReview:
            return true
        case .agentNotice:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .toolApproval: return L("Tool approval")
        case .clarification: return L("Question from an agent")
        case .configApproval: return L("Configuration change")
        case .computerUse: return L("Computer Use confirmation")
        case .secretRequest: return L("Secret request")
        case .elicitation: return L("MCP form")
        case .privacyReview: return L("Privacy review")
        case .agentNotice: return L("Agent notification")
        }
    }

    public var systemImage: String {
        switch self {
        case .toolApproval: return "wrench.and.screwdriver"
        case .clarification: return "questionmark.bubble"
        case .configApproval: return "gearshape"
        case .computerUse: return "cursorarrow.rays"
        case .secretRequest: return "key"
        case .elicitation: return "list.bullet.rectangle"
        case .privacyReview: return "hand.raised"
        case .agentNotice: return "bell"
        }
    }
}

/// What a person can do with an item from the Approvals list or a notification.
public enum AttentionAction: String, Codable, Sendable, CaseIterable {
    case approve
    case deny
    /// A tool approval card's "Allow for This Task". Never offered from a
    /// notification.
    case allowForConversation = "allow_for_conversation"
    case open
    case dismiss
    /// A question's typed or chosen answer (#3583). Only `.clarification`
    /// items may carry it, and only a Mac surface (the Approvals tab, the menu
    /// bar) may use it: a notification never replies.
    case reply
}

/// Which surface answered an item.
public enum AttentionSurface: String, Codable, Sendable, CaseIterable {
    /// The card or panel the producer shows itself.
    case inline
    /// A button in the Approvals tab.
    case center
    /// A macOS notification action.
    case desktop
    /// No person: the item timed out or the run ended.
    case system

    var displayName: String {
        switch self {
        case .inline: return L("In the app")
        case .center: return L("Approvals")
        case .desktop: return L("Desktop")
        case .system: return L("Automatic")
        }
    }
}

public struct AttentionResolution: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case approved
        case denied
        case allowedForConversation = "allowed_for_conversation"
        /// A question was answered from the Approvals tab or the menu bar.
        /// The text is `AttentionResolution.replyText`.
        case replied
        case dismissed
        case timedOut = "timed_out"
        /// The run that asked ended or was cancelled before an answer.
        case abandoned
    }

    public var outcome: Outcome
    public var surface: AttentionSurface
    /// The answer's text, for `.replied` only.
    public var replyText: String?

    public init(outcome: Outcome, surface: AttentionSurface, replyText: String? = nil) {
        self.outcome = outcome
        self.surface = surface
        self.replyText = replyText
    }

    public var isGrant: Bool { outcome == .approved || outcome == .allowedForConversation }
}

public enum AttentionState: Equatable, Sendable {
    case pending
    case resolved(AttentionResolution)
    /// Withdrawn by the producer (answered elsewhere, run ended).
    case retracted
}

public struct AttentionItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var kind: AttentionKind
    public var title: String
    public var body: String
    /// Tool name for approval kinds.
    public var toolName: String?
    /// The call's arguments, shown only in this Mac's Approvals tab so a
    /// request answered there is as informed as the card. Desktop
    /// notifications never read it (arguments can hold secrets).
    public var argumentsPreview: String?
    /// What an approval would do, one line each (a Computer Use step's app
    /// and effect, a config plan's actions). Shown in the Approvals tab.
    public var detailLines: [String]
    /// A question's suggested answers (the agent's `clarify` options), shown
    /// as one-tap choices on this Mac. Free text is always accepted too.
    /// Only a `.clarification` keeps them (#3583).
    public var replyOptions: [String]
    /// The suggested answers are a pick-several set, sent joined by ", ".
    public var allowsMultipleReplies: Bool
    public var agentId: UUID?
    public var agentName: String?
    public var sessionId: UUID?
    /// The background task (queue entry) whose run raised this item. While a
    /// blocking item is open the task is "Waiting on You" and its execution
    /// slot is free (`W-task-queue`).
    public var backgroundId: UUID?
    public var actions: [AttentionAction]
    public var createdAt: Date
    public var expiresAt: Date?
    public var state: AttentionState
    public var settledAt: Date?
    /// Channel ids the item was delivered to.
    public var deliveredTo: [String]
    /// Set only by the ordinary tool-approval gate for a call that no policy
    /// forces to be asked every time. The one thing "Approve the rest" and a
    /// notification's Allow button may answer. Everything else is false.
    public var isOrdinaryToolCall: Bool
    /// The producer shows its own card on screen.
    public var hasInlineCard: Bool

    public init(
        id: UUID = UUID(),
        kind: AttentionKind,
        title: String,
        body: String = "",
        toolName: String? = nil,
        argumentsPreview: String? = nil,
        detailLines: [String] = [],
        replyOptions: [String] = [],
        allowsMultipleReplies: Bool = false,
        agentId: UUID? = nil,
        agentName: String? = nil,
        sessionId: UUID? = nil,
        backgroundId: UUID? = nil,
        actions: [AttentionAction]? = nil,
        createdAt: Date = Date(),
        expiresAt: Date? = nil,
        isOrdinaryToolCall: Bool = false,
        hasInlineCard: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.toolName = toolName
        self.argumentsPreview = argumentsPreview
        self.detailLines = detailLines
        self.agentId = agentId
        self.agentName = agentName
        self.sessionId = sessionId
        self.backgroundId = backgroundId
        // Fail closed: only a question can be replied to, so a forged item of
        // another kind cannot gain a typed-answer path.
        var offered = actions ?? Self.defaultActions(for: kind)
        if kind != .clarification { offered.removeAll { $0 == .reply } }
        self.actions = offered
        self.replyOptions = kind == .clarification ? replyOptions : []
        self.allowsMultipleReplies = kind == .clarification && !replyOptions.isEmpty && allowsMultipleReplies
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.state = .pending
        self.settledAt = nil
        self.deliveredTo = []
        self.isOrdinaryToolCall = kind == .toolApproval && isOrdinaryToolCall
        self.hasInlineCard = hasInlineCard
    }

    public var isPending: Bool { state == .pending }

    public var resolution: AttentionResolution? {
        if case .resolved(let resolution) = state { return resolution }
        return nil
    }

    /// Whether a notification may carry an Allow button for this item, and
    /// whether "Approve the rest" may cover it. Fail closed: only an ordinary
    /// tool call that offers `approve` and that `AttentionBatch` does not keep
    /// for the person (spend, secrets, config, network, Computer Use).
    public var notificationCanApprove: Bool {
        isOrdinaryToolCall && actions.contains(.approve) && AttentionBatch.keptReason(for: self) == nil
    }

    static func defaultActions(for kind: AttentionKind) -> [AttentionAction] {
        switch kind {
        case .toolApproval: return [.approve, .deny, .open]
        case .configApproval: return [.deny, .open]
        case .computerUse: return [.approve, .deny, .open]
        case .clarification, .secretRequest, .elicitation, .privacyReview: return [.open]
        case .agentNotice: return [.open, .dismiss]
        }
    }
}
