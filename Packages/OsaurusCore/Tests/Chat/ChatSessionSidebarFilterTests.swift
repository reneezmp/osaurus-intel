//
//  ChatSessionSidebarFilterTests.swift
//  osaurusTests
//
//  The 1.x sidebar's list rules: the search, which chats sit under an
//  agent, a project or Pinned, and which row reads as current.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite
struct ChatSessionSidebarFilterTests {

    private struct Named { let name: String }

    private let items = [
        Named(name: "Orchestrator"),
        Named(name: "Content Writer"),
        Named(name: "Code Reviewer"),
        Named(name: "Résumé Coach"),
    ]

    @Test("an empty or blank query is no filter and keeps the order")
    func emptyQueryKeepsEverything() {
        #expect(ChatSessionSidebar.filterByName(items, query: "", name: \.name).map(\.name) == items.map(\.name))
        #expect(ChatSessionSidebar.filterByName(items, query: "   ", name: \.name).map(\.name) == items.map(\.name))
    }

    @Test("names match case-insensitively on any word, with surrounding whitespace ignored")
    func matchesByName() {
        #expect(
            ChatSessionSidebar.filterByName(items, query: "reviewer", name: \.name).map(\.name) == ["Code Reviewer"]
        )
        #expect(
            ChatSessionSidebar.filterByName(items, query: " writer ", name: \.name).map(\.name) == ["Content Writer"]
        )
        #expect(ChatSessionSidebar.filterByName(items, query: "Coach", name: \.name).map(\.name) == ["Résumé Coach"])
        #expect(ChatSessionSidebar.filterByName(items, query: "ORCH", name: \.name).map(\.name) == ["Orchestrator"])
    }

    @Test("a query nothing matches leaves an empty list for the lens's empty state")
    func noMatches() {
        #expect(ChatSessionSidebar.filterByName(items, query: "zzz", name: \.name).isEmpty)
    }

    // MARK: 1.x list rules (upstream's cases, minus workspaces)

    @Test("search keeps an agent listed when its name or one of its chats' titles matches")
    func agentsMatchByChatTitle() {
        let chats = ["Fetch Downloads", "Quarterly taxes"]
        #expect(ChatSessionSidebar.navigatorShowsAgent(name: "Dinoki", chatTitles: chats, query: ""))
        #expect(ChatSessionSidebar.navigatorShowsAgent(name: "Dinoki", chatTitles: chats, query: "dino"))
        #expect(ChatSessionSidebar.navigatorShowsAgent(name: "Dinoki", chatTitles: chats, query: " TAXES "))
        #expect(!ChatSessionSidebar.navigatorShowsAgent(name: "Dinoki", chatTitles: chats, query: "calendar"))
    }

    private let dinoki = UUID()
    private var known: Set<UUID> { [Agent.defaultId, dinoki] }

    private func titles(
        _ sessions: [ChatSessionData], under agent: UUID, live: Set<UUID> = [], projects: Set<UUID> = []
    ) -> [String] {
        ChatSessionSidebar.agentHistorySessions(
            sessions, agentId: agent, agents: known, keepingArchived: live, excludingProjects: projects
        ).map(\.title)
    }

    @Test("pinned chats move from their agent's list to the Pinned group, newest first")
    func pinnedChatsGroupTogether() {
        let now = Date()
        let sessions = [
            ChatSessionData(title: "Taxes", updatedAt: now.addingTimeInterval(-60), agentId: dinoki, pinned: true),
            ChatSessionData(title: "Older", updatedAt: now.addingTimeInterval(-90), agentId: dinoki),
            ChatSessionData(title: "Fetch Downloads", updatedAt: now, agentId: dinoki),
            ChatSessionData(title: "Plan", updatedAt: now, agentId: Agent.defaultId, pinned: true),
            ChatSessionData(title: "Old", updatedAt: now, agentId: dinoki, archived: true, pinned: true),
            ChatSessionData(title: "hey", updatedAt: now, agentId: dinoki, archived: true),
        ]
        #expect(titles(sessions, under: dinoki) == ["Fetch Downloads", "Older"])
        #expect(titles(sessions, under: Agent.defaultId).isEmpty)
        #expect(ChatSessionSidebar.pinnedSessions(sessions).map(\.title) == ["Plan", "Taxes"])
    }

    @Test("an archived chat with a live run stays listed")
    func liveArchivedChatsStayListed() {
        let running = ChatSessionData(title: "hey", agentId: dinoki, archived: true)
        let idle = ChatSessionData(title: "idle", agentId: dinoki, archived: true)
        #expect(titles([running, idle], under: dinoki, live: [running.id]) == ["hey"])
    }

    @Test("a chat in an existing project is listed there; one in a missing project stays with its agent")
    func projectChats() {
        let project = UUID()
        let spec = ChatSessionData(title: "Spec", agentId: dinoki, projectId: project)
        #expect(titles([spec], under: dinoki, projects: [project]).isEmpty)
        #expect(ChatSessionSidebar.projectHistorySessions([spec], projectId: project).map(\.title) == ["Spec"])
        #expect(titles([spec], under: dinoki, projects: [UUID()]) == ["Spec"])
    }

    @Test("a chat with no agent, or a deleted one's, is listed under the Orchestrator")
    func orphanedChatsStayReachable() {
        let sessions = [
            ChatSessionData(title: "No agent"),
            ChatSessionData(title: "Deleted agent", updatedAt: Date(timeIntervalSinceNow: -60), agentId: UUID()),
        ]
        #expect(titles(sessions, under: Agent.defaultId) == ["No agent", "Deleted agent"])
        #expect(titles(sessions, under: dinoki).isEmpty)
    }

    private struct Chat: Identifiable { let id = UUID() }

    @Test("live chats past the cap stay visible, in order, without duplicates")
    func liveChatsPastTheCapStayVisible() {
        let chats = (0..<8).map { _ in Chat() }
        let ids = chats.map(\.id)
        #expect(ChatSessionSidebar.navigatorVisibleChats(chats, cap: 5, activeIds: []).map(\.id) == Array(ids[0..<5]))
        #expect(
            ChatSessionSidebar.navigatorVisibleChats(chats, cap: 5, activeIds: [ids[6], ids[1]]).map(\.id)
                == Array(ids[0..<5]) + [ids[6]])
    }

    @Test("one row is current: the open project, else the new chat, else the chat")
    func highlight() {
        let project = UUID(), chat = UUID()
        #expect(ChatSessionSidebar.highlightedRow(
            openProjectId: project, activeChatId: chat, untouchedChatAgentId: dinoki) == .project(project))
        #expect(ChatSessionSidebar.highlightedRow(
            openProjectId: nil, activeChatId: nil, untouchedChatAgentId: dinoki) == .newChat(dinoki))
        #expect(ChatSessionSidebar.highlightedRow(
            openProjectId: nil, activeChatId: chat, untouchedChatAgentId: nil) == .chat(chat))
    }

    @Test("folding a project flips only it and forgets projects that are gone")
    func groupFoldStorage() {
        let a = UUID(), b = UUID(), gone = UUID()
        let one = ChatSessionSidebar.toggling(a, in: gone.uuidString, keeping: [a, b])
        #expect(ChatSessionSidebar.foldedIds(one) == [a])
        #expect(ChatSessionSidebar.toggling(a, in: one, keeping: [a, b]).isEmpty)
    }

    @Test("ages keep only the largest whole unit")
    func compactAges() {
        let now = Date()
        #expect(compactRelativeAge(now.addingTimeInterval(-30), now: now) == L("Now"))
        #expect(compactRelativeAge(now.addingTimeInterval(-3 * 3600 - 3500), now: now).contains("3"))
    }

    @Test("waiting outranks working in an agent's rolled-up status")
    func rollUp() {
        #expect(SessionActivityMonitor.rollUp([.working, .waitingForInput, .working]) == .waitingForInput)
        #expect(SessionActivityMonitor.rollUp([.working]) == .working)
        #expect(SessionActivityMonitor.rollUp([]) == nil)
    }
}
