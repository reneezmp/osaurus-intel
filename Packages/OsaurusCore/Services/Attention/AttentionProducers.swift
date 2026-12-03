//
//  AttentionProducers.swift
//  osaurus
//
//  Shared helpers for the prompt queues that raise attention items: build an
//  item from the running turn's context, and open the place an item lives.
//  Intel port of upstream 1.x `AttentionProducers` and `AttentionOpener`.
//

import AppKit
import Foundation

@MainActor
enum AttentionProducers {
    /// An item stamped with the current run's agent and chat (when the
    /// queue is called from inside a run).
    static func item(
        id: UUID = UUID(),
        kind: AttentionKind,
        title: String,
        body: String = "",
        toolName: String? = nil,
        argumentsPreview: String? = nil,
        detailLines: [String] = [],
        actions: [AttentionAction]? = nil,
        isOrdinaryToolCall: Bool = false
    ) -> AttentionItem {
        let agentId = ChatExecutionContext.currentAgentId
        let agentName = agentId.flatMap { AgentManager.shared.agent(for: $0)?.name }
        let sessionId = ChatExecutionContext.currentSessionId.flatMap(UUID.init(uuidString:))
        return AttentionItem(
            id: id,
            kind: kind,
            title: title,
            body: body,
            toolName: toolName,
            argumentsPreview: argumentsPreview,
            detailLines: detailLines,
            agentId: agentId,
            agentName: agentName,
            sessionId: sessionId,
            backgroundId: ChatExecutionContext.currentBackgroundId,
            actions: actions,
            isOrdinaryToolCall: isOrdinaryToolCall
        )
    }

    /// The producer's own card was answered on this Mac.
    static func inline(_ outcome: AttentionResolution.Outcome) -> AttentionResolution {
        AttentionResolution(outcome: outcome, surface: .inline)
    }

    /// The run ended or was cancelled before anyone answered.
    static let abandoned = AttentionResolution(outcome: .abandoned, surface: .system)

    /// Lists a prompt that is answered on its own card (a secret, a
    /// question): "Open" is the action, and a question also offers `reply`
    /// with its suggested answers (#3583), which the Approvals tab and the
    /// menu bar send through `onReply`, the same entry as the card's own
    /// answer. A secret is never replied to here. Returns the item id.
    static func raisePrompt(
        kind: AttentionKind,
        title: String,
        body: String,
        sessionId: UUID?,
        agentId: UUID?,
        agentName: String?,
        replyOptions: [String] = [],
        allowsMultipleReplies: Bool = false,
        onReply: ((String) -> Void)? = nil,
        center: AttentionCenter = .shared
    ) -> UUID {
        let repliable = kind == .clarification && onReply != nil
        let item = AttentionItem(
            kind: kind,
            title: title,
            body: body,
            replyOptions: repliable ? replyOptions : [],
            allowsMultipleReplies: repliable && allowsMultipleReplies,
            agentId: agentId,
            agentName: agentName,
            sessionId: sessionId,
            actions: repliable ? [.reply, .open] : [.open]
        )
        guard repliable, let onReply else { return center.raise(item) }
        return center.raise(item) { resolution in
            guard resolution.outcome == .replied, let text = AttentionLimits.acceptedReply(resolution.replyText)
            else { return }
            onReply(text)
        }
    }

    /// The producer answered or dropped its own item.
    static func retract(_ id: UUID?) {
        guard let id else { return }
        AttentionCenter.shared.retract(id: id)
    }
}

/// Opens the place an attention item lives: its chat, or the Approvals tab.
@MainActor
enum AttentionOpener {
    static func open(_ item: AttentionItem) {
        if item.kind == .agentNotice, let agentId = item.agentId {
            AppDelegate.shared?.showManagementWindow(initialTab: .agents, deeplinkAgentId: agentId)
            return
        }
        if let sessionId = item.sessionId, let windowId = ChatWindowManager.shared.findWindow(bySessionId: sessionId) {
            ChatWindowManager.shared.showWindow(id: windowId)
            return
        }
        // A request with nowhere else to go (or whose chat window is gone)
        // is answered in the Approvals tab or on the card the queue shows.
        AppDelegate.shared?.showManagementWindow(initialTab: .approvals)
    }
}
