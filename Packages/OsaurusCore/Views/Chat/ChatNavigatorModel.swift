//
//  ChatNavigatorModel.swift
//  osaurus
//
//  The 1.x chat sidebar's list rules, kept pure so tests can pin them:
//  which chats sit under an agent, a project or Pinned, and which row reads
//  as current. Upstream `ChatSessionSidebar` statics, minus workspaces.
//

import Foundation

extension ChatSessionSidebar {
    /// Chats listed under an open agent or project; the rest are in History.
    static let chatsPerAgent = 5

    /// The agent a chat is listed under. Intel gives a chat saved without an
    /// agent a random id, and a deleted agent's chats stay on disk: both
    /// belong to the Orchestrator's list, or no list would show them.
    nonisolated static func listedAgentId(_ session: ChatSessionData, agents: Set<UUID>) -> UUID {
        agents.contains(session.agentId) ? session.agentId : Agent.defaultId
    }

    /// Chats listed under an agent, newest first: its own, minus pinned ones
    /// (the Pinned group shows those), chats in an existing project (their
    /// project lists them) and archived ones (History lists those). Archived
    /// chats in `keepingArchived` (live runs) stay listed.
    nonisolated static func agentHistorySessions(
        _ sessions: [ChatSessionData], agentId: UUID, agents: Set<UUID>,
        keepingArchived: Set<UUID> = [], excludingProjects: Set<UUID> = []
    ) -> [ChatSessionData] {
        newestFirst(
            sessions.filter {
                (!$0.archived || keepingArchived.contains($0.id)) && !$0.pinned
                    && listedAgentId($0, agents: agents) == agentId
                    && !($0.projectId.map(excludingProjects.contains) ?? false)
            })
    }

    /// Chats listed under a project, from any agent, by the same rules.
    nonisolated static func projectHistorySessions(
        _ sessions: [ChatSessionData], projectId: UUID, keepingArchived: Set<UUID> = []
    ) -> [ChatSessionData] {
        newestFirst(
            sessions.filter {
                (!$0.archived || keepingArchived.contains($0.id)) && !$0.pinned && $0.projectId == projectId
            })
    }

    /// The Pinned group's chats, from any agent or project.
    nonisolated static func pinnedSessions(
        _ sessions: [ChatSessionData], keepingArchived: Set<UUID> = []
    ) -> [ChatSessionData] {
        newestFirst(sessions.filter { $0.pinned && (!$0.archived || keepingArchived.contains($0.id)) })
    }

    nonisolated private static func newestFirst(_ sessions: [ChatSessionData]) -> [ChatSessionData] {
        sessions.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt
        }
    }

    /// The first `cap` chats, plus any live chat past the cap, in the
    /// incoming order: a running or waiting chat is never hidden, and rows
    /// never reorder when a run starts.
    nonisolated static func navigatorVisibleChats<Item: Identifiable>(
        _ items: [Item], cap: Int, activeIds: Set<UUID>
    ) -> [Item] where Item.ID == UUID {
        items.enumerated().filter { $0.offset < cap || activeIds.contains($0.element.id) }.map(\.element)
    }

    /// Whether a group stays listed under a query: by its name or by one of
    /// its chats' titles.
    nonisolated static func navigatorShowsAgent(name: String, chatTitles: [String], query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        return SearchService.matches(query: trimmed, in: name)
            || chatTitles.contains { SearchService.matches(query: trimmed, in: $0) }
    }

    /// The one sidebar row that reads as current.
    enum NavigatorHighlight: Equatable {
        case project(UUID)
        /// The `New chat` row of this agent.
        case newChat(UUID)
        case chat(UUID)
        case none
    }

    /// An open project page wins, else the `New chat` row of the agent whose
    /// untouched chat is on screen, else the chat on screen. Agent rows are
    /// never highlighted.
    nonisolated static func highlightedRow(
        openProjectId: UUID?, activeChatId: UUID?, untouchedChatAgentId: UUID?
    ) -> NavigatorHighlight {
        if let openProjectId { return .project(openProjectId) }
        if let untouchedChatAgentId { return .newChat(untouchedChatAgentId) }
        return activeChatId.map(NavigatorHighlight.chat) ?? .none
    }

    /// Flip one id in a comma-separated list of folded groups, forgetting
    /// groups that are gone.
    nonisolated static func toggling(_ id: UUID, in storage: String, keeping existing: Set<UUID>) -> String {
        var ids = foldedIds(storage).intersection(existing)
        if ids.remove(id) == nil { ids.insert(id) }
        return ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    nonisolated static func foldedIds(_ storage: String) -> Set<UUID> {
        Set(storage.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }
}

extension SessionActivityMonitor {
    /// One status for several chats (an agent's row): waiting on the owner
    /// outranks working, so a row never hides a question behind a spinner.
    nonisolated static func rollUp(_ statuses: some Sequence<Status>) -> Status? {
        var rolled: Status?
        for status in statuses {
            if status == .waitingForInput { return .waitingForInput }
            rolled = status
        }
        return rolled
    }
}
