//
//  ChatSessionSidebar.swift
//  osaurus
//
//  The chat window's left rail: Agents | Projects lenses.
//

import AppKit
import SwiftUI

/// Persisted "Don't ask me again" for the delete-conversation confirmation.
/// Survives relaunches (upstream #3860). Settings ▸ Conversation ▸ Confirm
/// Before Deleting Chats turns the dialog back on.
@MainActor
final class DeleteConfirmationPreference: ObservableObject {
    static let shared = DeleteConfirmationPreference()
    static let defaultsKey = "DeleteConfirmationSkip"

    private let defaults: UserDefaults

    @Published var skip: Bool {
        didSet { defaults.set(skip, forKey: Self.defaultsKey) }
    }

    /// `defaults` is for tests.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        skip = defaults.bool(forKey: Self.defaultsKey)
    }
}

struct ChatSessionSidebar: View {
    /// The window's currently-active agent. Its group starts open; switching
    /// to it (row tap, tab switch, `loadSession`) marks it seen.
    let agentId: UUID
    /// Live width of the rail, driven by the parent's resize handle.
    var width: CGFloat = SidebarStyle.width
    /// The saved chat on screen, if any.
    var activeSessionId: UUID? = nil
    /// The chat on screen is untouched and in no project: its agent's
    /// `New chat` row is the current one.
    var isShowingNewChat = false
    /// Open a chat in the window's current tab, or focus the tab it is in.
    let onSelect: (ChatSessionData) -> Void
    /// Delete a project: detaches member sessions, then removes the record.
    let onDeleteProject: (UUID) -> Void
    /// Open a project's page in the window's content area.
    var onOpenProject: ((Project) -> Void)? = nil
    /// The project on screen, if any: its header is the current row.
    var openProjectId: UUID? = nil
    /// Start a fresh chat in a project.
    var onNewChatInProject: ((Project) -> Void)? = nil
    /// Stop the live run driving the given session id.
    var onStop: ((UUID) -> Void)? = nil
    /// Open a chat in a new tab of this window (browser-style).
    var onOpenInNewTab: ((ChatSessionData) -> Void)? = nil
    /// Show an agent's new chat screen.
    var onNewChatWithAgent: ((UUID) -> Void)? = nil
    /// The History panel, for one agent (nil: every agent), with a search.
    /// Upstream opens an All chats page here; Intel keeps the panel
    /// (Renée 2026-12-27).
    var onShowHistory: ((_ agentId: UUID?, _ query: String) -> Void)? = nil
    /// Row actions that keep the window's live session in step.
    var actions: ChatHistoryWindowActions? = nil
    // Intel: no workspace, directly-shared or LAN-discovered agent sections.

    /// Export formats offered by chat rows; the type lives here because the
    /// sidebar has always been its home (`ChatSessionExportCoordinator`,
    /// `ExportChooserSheet` and `ChatHistoryList` share it).
    enum ExportFormat {
        case markdown
        case pdf
        case zip
    }

    @Environment(\.theme) private var theme
    @Environment(\.themedAlertScope) private var alertScope
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var projectManager = ProjectManager.shared
    @ObservedObject private var conversations = ChatSessionsManager.shared
    /// Live "session id → working / waiting for input" map.
    @ObservedObject private var activityMonitor = SessionActivityMonitor.shared
    /// Observed for the agent rows' live step text.
    @ObservedObject private var taskManager = BackgroundTaskManager.shared
    /// Agents that appeared during this app run and haven't been opened yet.
    @ObservedObject private var newAgentHighlight = NewAgentHighlightStore.shared
    /// The search field's text, and the query the lists use: it trails the
    /// text by a short pause, because each change rescans every chat.
    @State private var navigatorSearchText = ""
    @State private var navigatorQuery = ""
    @FocusState private var isNavigatorSearchFocused: Bool
    @State private var renamingChatId: UUID?
    /// Agents the user folded open or closed; others follow the default
    /// (only the active agent open).
    @State private var agentExpansion: [UUID: Bool] = [:]
    @AppStorage("chatSidebar.agentsCollapsed") private var agentsCollapsed = false
    @AppStorage("chatSidebar.pinnedCollapsed") private var pinnedCollapsed = false
    /// Projects folded to their headers (comma-separated ids).
    @AppStorage("chatSidebar.collapsedProjects") private var collapsedProjectsStorage = ""

    var body: some View {
        // One pass over the store per render; the sections share it.
        let sessions = Array(conversations.sessions.values)
        let pinned = Self.filterByName(
            Self.pinnedSessions(sessions, keepingArchived: activeIds), query: navigatorQuery, name: \.title)
        let shownAgents = displayedAgents.filter { navigatorShows($0, sessions) }
        let builtIns = shownAgents.filter(\.isBuiltIn)
        let customAgents = shownAgents.filter { !$0.isBuiltIn }
        let projects = filteredProjects(sessions)

        return SidebarContainer(attachedEdge: .leading, topPadding: 40, width: width, cornerRadius: 0) {
            navigatorSearchRow
            if isFilteringNavigator, shownAgents.isEmpty, pinned.isEmpty, projects.isEmpty {
                searchMessagesLink.padding(.horizontal, theme.space.s8)
                SidebarEmptyState(icon: "magnifyingglass", title: "No agents or chats match")
            } else {
                ScrollView {
                    // Plain VStack: every agent needs a live frame for
                    // drag-to-reorder, and groups list a handful of rows.
                    VStack(spacing: theme.space.s2) {
                        if isFilteringNavigator {
                            searchMessagesLink
                        } else if let onShowHistory {
                            NavigatorLinkRow(
                                icon: "clock", title: L("All chats"),
                                count: sessions.lazy.filter { !$0.archived }.count
                            ) { onShowHistory(nil, "") }
                        }
                        VStack(spacing: theme.space.s2) {
                            ForEach(builtIns) { agentSection($0, sessions) }
                        }
                        // Tour spotlight anchor (invisible; reports its frame).
                        .background(TourAnchorMarker(anchor: .sidebarAgents))
                        pinnedSection(pinned)
                        if !isFilteringNavigator || !customAgents.isEmpty {
                            agentsHeader(customAgents)
                        }
                        if !agentsCollapsed || isFilteringNavigator {
                            agentSections(customAgents, sessions)
                        }
                        ForEach(projects) { projectSection($0, sessions) }
                        if !isFilteringNavigator {
                            NavigatorLinkRow(icon: "folder.badge.plus", title: L("New Project…")) {
                                requestNewProject()
                            }
                            .padding(.top, theme.space.s8)
                        }
                    }
                    .padding(.horizontal, theme.space.s8)
                    .padding(.bottom, theme.space.s16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onChange(of: agentId) { newAgentId in
            // Opening an agent by any route is "seen": the ring comes off.
            newAgentHighlight.markSeen(localAgentId: newAgentId)
        }
        .onAppear { newAgentHighlight.markSeen(localAgentId: agentId) }
    }

    // MARK: - Search

    private var trimmedNavigatorQuery: String {
        navigatorQuery.trimmingCharacters(in: .whitespaces)
    }

    private var isFilteringNavigator: Bool { !trimmedNavigatorQuery.isEmpty }

    /// Pure name filter shared by every navigator list (testable): keeps
    /// the items whose name matches `query` the way the chat search does.
    nonisolated static func filterByName<T>(_ items: [T], query: String, name: (T) -> String) -> [T] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return items }
        return items.filter { SearchService.matches(query: trimmed, in: name($0)) }
    }

    private var navigatorSearchRow: some View {
        SidebarSearchField(
            text: $navigatorSearchText,
            placeholder: "Search agents and chats",
            isFocused: $isNavigatorSearchFocused
        )
        .task(id: navigatorSearchText) {
            let text = navigatorSearchText
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
            }
            if navigatorQuery != text { navigatorQuery = text }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, theme.space.s12)
        .padding(.top, theme.space.s16)
        .padding(.bottom, theme.space.s12)
    }

    /// Titles are searched here; message text is searched in History.
    @ViewBuilder
    private var searchMessagesLink: some View {
        if let onShowHistory {
            NavigatorLinkRow(
                icon: "text.magnifyingglass", title: L("Search messages for “\(trimmedNavigatorQuery)”")
            ) { onShowHistory(nil, trimmedNavigatorQuery) }
        }
    }

    // MARK: - Lists

    private var activeIds: Set<UUID> { Set(activityMonitor.statuses.keys) }
    private var agentIds: Set<UUID> { Set(agentManager.agents.map(\.id)) }
    private var projectIds: Set<UUID> { Set(projectManager.projects.map(\.id)) }

    private var highlight: NavigatorHighlight {
        Self.highlightedRow(
            openProjectId: openProjectId, activeChatId: activeSessionId,
            untouchedChatAgentId: isShowingNewChat ? agentId : nil)
    }

    private func chats(of agent: Agent, _ sessions: [ChatSessionData]) -> [ChatSessionData] {
        Self.agentHistorySessions(
            sessions, agentId: agent.id, agents: agentIds, keepingArchived: activeIds,
            excludingProjects: projectIds)
    }

    private func navigatorShows(_ agent: Agent, _ sessions: [ChatSessionData]) -> Bool {
        guard isFilteringNavigator else { return true }
        return Self.navigatorShowsAgent(
            name: agent.displayName, chatTitles: chats(of: agent, sessions).map(\.title), query: navigatorQuery)
    }

    // MARK: - Agents

    private func agentsHeader(_ agents: [Agent]) -> some View {
        let collapsed = agentsCollapsed && !isFilteringNavigator
        return NavigatorGroupHeader(
            title: L("Agents"),
            isCollapsed: collapsed,
            isToggleEnabled: !isFilteringNavigator,
            help: collapsed ? "Show agents" : "Hide agents",
            activityStatus: collapsed
                ? SessionActivityMonitor.rollUp(agents.compactMap { activityStatus(for: $0) }) : nil,
            onToggle: { withAnimation(theme.motion.quick) { agentsCollapsed.toggle() } }
        ) { _ in
            // Agent creation is a full form, so it opens in Settings › Agents.
            NavigatorIconButton(icon: "plus", help: "New Agent") {
                AppDelegate.shared?.showManagementWindow(initialTab: .agents, deeplinkCreateAgent: true)
            }
        }
        .padding(.top, theme.space.s14)
    }

    private func agentSections(_ agents: [Agent], _ sessions: [ChatSessionData]) -> some View {
        VStack(spacing: Self.agentSpacing) {
            ForEach(agents) { agent in
                agentSection(agent, sessions)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: AgentRowFramesKey.self,
                                value: [agent.id: proxy.frame(in: .named("agentList"))])
                        }
                    )
                    // The agent's chats travel with it.
                    .offset(y: draggingAgentId == agent.id ? agentDragOffset : 0)
                    .zIndex(draggingAgentId == agent.id ? 1 : 0)
            }
        }
        .coordinateSpace(name: "agentList")
        .onPreferenceChange(AgentRowFramesKey.self) { agentRowFrames = $0 }
        .animation(theme.animationQuick(), value: displayedAgents.map(\.id))
    }

    /// While searching, an agent opens on its matching chats; otherwise the
    /// user's choice holds (default: the active agent open).
    private func isExpanded(_ agent: Agent, matching: [ChatSessionData]) -> Bool {
        if isFilteringNavigator { return !matching.isEmpty }
        return agentExpansion[agent.id] ?? (agent.id == agentId)
    }

    /// Opening a chat can change the window's agent, which moves the default
    /// (the active agent open). Fixing the current state first means a pick
    /// never folds or unfolds anything.
    private func keepAgentExpansion(for ids: [UUID]) {
        for id in ids where agentExpansion[id] == nil {
            agentExpansion[id] = id == agentId
        }
    }

    /// The agent's new chat screen, with its group open.
    private func showNewChat(with agent: Agent) {
        newAgentHighlight.markSeen(localAgentId: agent.id)
        keepAgentExpansion(for: [agentId])
        agentExpansion[agent.id] = true
        if highlight == .newChat(agent.id) { return }
        onNewChatWithAgent?(agent.id)
    }

    private func agentSection(_ agent: Agent, _ sessions: [ChatSessionData]) -> some View {
        let all = chats(of: agent, sessions)
        let recent = Self.filterByName(all, query: navigatorQuery, name: \.title)
        let expanded = isExpanded(agent, matching: recent)
        let activity = activityStatus(for: agent)
        return VStack(spacing: theme.space.s2) {
            AgentSidebarRow(
                agent: agent,
                isExpanded: expanded,
                activityStatus: activity,
                activityStep: activity == nil ? nil : activityStep(for: agent),
                isNew: newAgentHighlight.isNew(localAgentId: agent.id),
                // A closed agent opens on its new chat; an open one folds
                // and leaves the screen alone. Upstream `agentRowClick`.
                onSelect: {
                    guard !isFilteringNavigator, expanded else { return showNewChat(with: agent) }
                    withAnimation(theme.motion.quick) { agentExpansion[agent.id] = false }
                },
                onNewChat: { showNewChat(with: agent) },
                onStop: activity == nil ? nil : { stopActivity(for: agent) },
                onRename: agent.isBuiltIn ? nil : { rename(agent, to: $0) },
                onShowHistory: onShowHistory.map { show in { show(agent.id, "") } },
                // A filtered list is not the real order: no reordering until
                // the query clears.
                isReorderable: !agent.isBuiltIn && !isFilteringNavigator,
                onDragChanged: { handleAgentDrag(agent.id, translation: $0) },
                onDragEnded: { endAgentDrag() }
            )
            if expanded {
                if !isFilteringNavigator {
                    NavigatorLinkRow(
                        icon: "plus", title: L("New chat"), isSelected: highlight == .newChat(agent.id)
                    ) { showNewChat(with: agent) }
                    .accessibilityLabel(Text(verbatim: L("New chat with \(agent.displayName)")))
                }
                chatRows(recent, showsAvatar: false) {
                    onShowHistory?(agent.id, trimmedNavigatorQuery)
                }
            }
        }
    }

    private func rename(_ agent: Agent, to name: String) {
        guard var current = agentManager.agent(for: agent.id) else { return }
        current.name = name
        agentManager.update(current)
    }

    // MARK: - Chat rows

    /// The first few chats and any live one, then a link to the rest.
    @ViewBuilder
    private func chatRows(
        _ chats: [ChatSessionData], showsAvatar: Bool, onShowAll: @escaping () -> Void
    ) -> some View {
        let visible = Self.navigatorVisibleChats(chats, cap: Self.chatsPerAgent, activeIds: activeIds)
        ForEach(visible) { chatRow($0, showsAvatar: showsAvatar) }
        if chats.count > visible.count {
            Button(action: onShowAll) {
                Text(verbatim: L("All \(chats.count) chats"))
                    .textStyle(.label)
                    .monospacedDigit()
                    .foregroundStyle(theme.text.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, NavigatorRowMetrics.textLeading)
                    .frame(height: NavigatorRowMetrics.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func chatRow(_ session: ChatSessionData, showsAvatar: Bool) -> some View {
        SessionRow(
            session: session,
            agent: agentManager.agent(for: Self.listedAgentId(session, agents: agentIds)),
            isSelected: highlight == .chat(session.id),
            navigatorStyle: true,
            showsAgentAvatar: showsAvatar,
            activityStatus: activityMonitor.statuses[session.id],
            isEditing: renamingChatId == session.id,
            onSelect: {
                keepAgentExpansion(for: [agentId, session.agentId])
                onSelect(session)
            },
            onStartRename: { renamingChatId = session.id },
            onConfirmRename: { title in
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { actions?.rename(session.id, trimmed) }
                renamingChatId = nil
            },
            onCancelRename: { renamingChatId = nil },
            onDelete: {
                renamingChatId = nil
                actions?.delete(session.id)
            },
            onToggleArchive: { actions?.setArchived(session.id, !session.archived) },
            onTogglePin: { actions?.setPinned(session.id, !session.pinned) },
            projects: projectManager.projects,
            onSetProject: { actions?.setProject(session.id, $0) },
            onExport: { actions?.export(session, $0) },
            onStop: onStop.map { stop in { stop(session.id) } },
            onOpenInNewWindow: { actions?.openInNewWindow(session) },
            onOpenInNewTab: onOpenInNewTab.map { open in { open(session) } }
        )
        .id(session.id)
    }

    // MARK: - Pinned

    /// Shown once a chat is pinned. Its rows carry their agent's avatar,
    /// since they come from several agents.
    @ViewBuilder
    private func pinnedSection(_ pinned: [ChatSessionData]) -> some View {
        if !pinned.isEmpty {
            let collapsed = pinnedCollapsed && !isFilteringNavigator
            NavigatorGroupHeader(
                title: L("Pinned"),
                isCollapsed: collapsed,
                isToggleEnabled: !isFilteringNavigator,
                help: collapsed ? "Show pinned chats" : "Hide pinned chats",
                activityStatus: collapsed ? rolledUpActivity(pinned) : nil,
                onToggle: { withAnimation(theme.motion.quick) { pinnedCollapsed.toggle() } }
            )
            .padding(.top, theme.space.s14)
            if !collapsed {
                ForEach(pinned) { chatRow($0, showsAvatar: true) }
            }
        }
    }

    private func rolledUpActivity(_ sessions: [ChatSessionData]) -> SessionActivityMonitor.Status? {
        SessionActivityMonitor.rollUp(sessions.compactMap { activityMonitor.statuses[$0.id] })
    }

    // MARK: - Projects

    private func filteredProjects(_ sessions: [ChatSessionData]) -> [Project] {
        projectManager.projects
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .filter { project in
                guard isFilteringNavigator else { return true }
                return Self.navigatorShowsAgent(
                    name: project.name,
                    chatTitles: Self.projectHistorySessions(sessions, projectId: project.id).map(\.title),
                    query: navigatorQuery)
            }
    }

    /// One group per project: the name folds its chats, the folder opens its
    /// page and + starts a chat in it. Upstream's gear opens Settings ›
    /// Projects; Intel's projects have their own page in this window.
    @ViewBuilder
    private func projectSection(_ project: Project, _ sessions: [ChatSessionData]) -> some View {
        let collapsed = !isFilteringNavigator && Self.foldedIds(collapsedProjectsStorage).contains(project.id)
        let all = Self.projectHistorySessions(sessions, projectId: project.id, keepingArchived: activeIds)
        let matching = Self.filterByName(all, query: navigatorQuery, name: \.title)
        let isOpen = highlight == .project(project.id)
        NavigatorGroupHeader(
            title: project.name,
            isCollapsed: collapsed,
            isToggleEnabled: !isFilteringNavigator,
            isSelected: isOpen,
            help: collapsed ? "Expand chats" : "Collapse chats",
            activityStatus: collapsed ? rolledUpActivity(all) : nil,
            onToggle: {
                withAnimation(theme.motion.quick) {
                    collapsedProjectsStorage = Self.toggling(
                        project.id, in: collapsedProjectsStorage, keeping: projectIds)
                }
            }
        ) { _ in
            NavigatorIconButton(icon: "folder", help: "Open Project") { onOpenProject?(project) }
            NavigatorIconButton(icon: "plus", help: "New Chat") { onNewChatInProject?(project) }
        }
        .contextMenu {
            Button { onNewChatInProject?(project) } label: { Text("New Chat", bundle: .module) }
            Button { onOpenProject?(project) } label: { Text("Open Project", bundle: .module) }
            Divider()
            Button { requestRenameProject(project) } label: { Text("Rename", bundle: .module) }
            Button { requestEditProjectInstructions(project) } label: {
                Text("Edit Instructions…", bundle: .module)
            }
            Divider()
            Button(role: .destructive) { requestDeleteProject(project) } label: {
                Text("Delete", bundle: .module)
            }
        }
        .padding(.top, theme.space.s14)
        if !collapsed {
            // A query that names the project lists all its chats.
            let named = Self.navigatorShowsAgent(name: project.name, chatTitles: [], query: navigatorQuery)
            chatRows(named ? all : matching, showsAvatar: true) { onOpenProject?(project) }
        }
    }

    // MARK: - Project CRUD

    private func requestNewProject() {
        presentProjectNamePrompt(
            title: "New Project",
            initialName: "",
            submitLabel: "Create",
            showsIntro: true
        ) { name in
            let project = ProjectManager.shared.create(name: name)
            // Land the user straight on the fresh project's page.
            onOpenProject?(project)
        }
    }

    private func requestRenameProject(_ project: Project) {
        presentProjectNamePrompt(
            title: "Rename Project",
            initialName: project.name,
            submitLabel: "Save"
        ) { name in
            var updated = project
            updated.name = name
            ProjectManager.shared.update(updated)
        }
    }

    private func presentProjectNamePrompt(
        title: String,
        initialName: String,
        submitLabel: LocalizedStringKey,
        showsIntro: Bool = false,
        onSubmit: @escaping (String) -> Void
    ) {
        let requestId = UUID()
        let scope = alertScope
        let sheet = ProjectNamePromptSheet(
            initialName: initialName,
            submitLabel: submitLabel,
            showsIntro: showsIntro
        ) { name in
            ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
            onSubmit(name)
        }
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: title,
                message: nil,
                buttons: [.cancel(L("Cancel"))],
                showsCloseButton: true,
                customContent: AnyView(sheet),
                width: showsIntro ? 400 : 360,
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    /// Edits the project's shared instructions (prepended to the system
    /// prompt of every chat in the project).
    private func requestEditProjectInstructions(_ project: Project) {
        let requestId = UUID()
        let scope = alertScope
        let sheet = ProjectInstructionsSheet(
            initialInstructions: project.instructions
        ) { instructions in
            ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
            var updated = project
            updated.instructions = instructions
            ProjectManager.shared.update(updated)
        }
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Project Instructions",
                message: nil,
                buttons: [.cancel(L("Cancel"))],
                showsCloseButton: true,
                customContent: AnyView(sheet),
                width: 440,
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    /// Confirms, then detaches member chats and deletes the project.
    /// Conversations themselves are never deleted by this flow.
    private func requestDeleteProject(_ project: Project) {
        let requestId = UUID()
        let scope = alertScope
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Delete Project?",
                message: L(
                    "\"\(project.name)\" will be removed. Its conversations are kept and move out of the project."
                ),
                buttons: [
                    .cancel(L("Cancel")),
                    .destructive(L("Delete")) {
                        onDeleteProject(project.id)
                    },
                ],
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    // MARK: Agent drag-to-reorder

    /// Live order while a drag is in flight; nil otherwise (manager order).
    @State private var agentDragOrder: [Agent]?
    @State private var draggingAgentId: UUID?
    @State private var agentDragOffset: CGFloat = 0
    /// Cumulative pitch already absorbed by live swaps during this drag.
    @State private var agentSwappedDistance: CGFloat = 0
    @State private var agentRowFrames: [UUID: CGRect] = [:]

    /// Space between two agents' groups.
    private static let agentSpacing: CGFloat = 8

    private var displayedAgents: [Agent] { agentDragOrder ?? agentManager.agents }

    /// Built-ins (the orchestrator) stay pinned at the top: the movable
    /// range starts after the last built-in row.
    private var firstMovableIndex: Int {
        displayedAgents.lastIndex(where: { $0.isBuiltIn }).map { $0 + 1 } ?? 0
    }

    private func handleAgentDrag(_ id: UUID, translation: CGFloat) {
        if draggingAgentId != id {
            draggingAgentId = id
            agentDragOrder = agentManager.agents
            agentDragOffset = 0
            agentSwappedDistance = 0
        }
        guard var order = agentDragOrder,
            var index = order.firstIndex(where: { $0.id == id })
        else { return }
        let last = order.count - 1
        // Same scheme as the tab strip: `translation` is cumulative from
        // the press; subtract the distance already absorbed by swaps so the
        // row stays glued to the pointer. Each crossing of a neighbour's
        // midpoint swaps one slot and re-bases by that slot's pitch (the
        // neighbour's measured height plus the list spacing, since the
        // selected row is taller than the rest).
        var offset = translation - agentSwappedDistance
        while index < last, offset > pitch(of: order[index + 1]) / 2 {
            let p = pitch(of: order[index + 1])
            order.swapAt(index, index + 1)
            index += 1
            agentSwappedDistance += p
            offset -= p
        }
        while index > firstMovableIndex, offset < -pitch(of: order[index - 1]) / 2 {
            let p = pitch(of: order[index - 1])
            order.swapAt(index, index - 1)
            index -= 1
            agentSwappedDistance -= p
            offset += p
        }
        // The end rows can't be pulled past the movable range.
        if index == firstMovableIndex { offset = max(offset, 0) }
        if index == last { offset = min(offset, 0) }
        agentDragOrder = order
        agentDragOffset = offset
    }

    /// Distance the dragged row travels to take over `agent`'s slot.
    private func pitch(of agent: Agent) -> CGFloat {
        (agentRowFrames[agent.id]?.height ?? NavigatorRowMetrics.rowHeight) + Self.agentSpacing
    }

    private func endAgentDrag() {
        if let order = agentDragOrder {
            agentManager.reorder(orderedIds: order.filter { !$0.isBuiltIn }.map(\.id))
        }
        withAnimation(theme.springAnimation(responseMultiplier: 0.8)) {
            agentDragOffset = 0
        }
        draggingAgentId = nil
        agentDragOrder = nil
    }

    /// Roll the per-session activity up to the agent; nil when none of its
    /// chats are live. Intel: no workspace-agent chats to leave out.
    private func activityStatus(for agent: Agent) -> SessionActivityMonitor.Status? {
        SessionActivityMonitor.rollUp(liveSessionIds(for: agent).compactMap { activityMonitor.statuses[$0] })
    }

    /// Session ids of this agent's live sessions, most recent first.
    private func liveSessionIds(for agent: Agent) -> [UUID] {
        let known = agentIds
        return activityMonitor.statuses.keys
            .compactMap { conversations.sessions[$0] }
            .filter { Self.listedAgentId($0, agents: known) == agent.id }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.id)
    }

    /// One-line current step for the agent row's live status line. Detached
    /// registry runs (schedules, watchers) expose their step; a windowed
    /// run reports no step and falls back to "Working…".
    private func activityStep(for agent: Agent) -> String? {
        _ = taskManager.backgroundTasks.count
        for sessionId in liveSessionIds(for: agent) {
            guard let task = BackgroundTaskManager.shared.liveTask(forSessionId: sessionId) else { continue }
            if let step = task.currentStep, !step.isEmpty { return step }
        }
        return nil
    }

    /// Stop everything live on this agent (via the host's `onStop`, which
    /// routes through the activity monitor).
    private func stopActivity(for agent: Agent) {
        for sessionId in liveSessionIds(for: agent) {
            onStop?(sessionId)
        }
    }
}

// MARK: - Agent Row

/// An agent's row: avatar, name, and one hover-only ⋯ holding its actions
/// (Stop while a run is live). Never highlighted: its `New chat` row or a
/// chat row is.
private struct AgentSidebarRow: View {
    let agent: Agent
    let isExpanded: Bool
    var activityStatus: SessionActivityMonitor.Status? = nil
    /// One-line current step for the tooltip ("Reading files…").
    var activityStep: String? = nil
    /// Appeared during this app run and not opened yet: accent ring + pill.
    var isNew: Bool = false
    let onSelect: () -> Void
    let onNewChat: () -> Void
    /// Stop every live run on this agent.
    var onStop: (() -> Void)? = nil
    /// Rename in place (custom agents only).
    var onRename: ((String) -> Void)? = nil
    /// The History panel, for this agent.
    var onShowHistory: (() -> Void)? = nil
    /// Drag-to-reorder (custom agents only; built-ins are pinned to the
    /// top). The list owns the state; the row just reports translation.
    var isReorderable: Bool = false
    var onDragChanged: ((CGFloat) -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil

    @Environment(\.theme) private var theme
    @State private var isHovered = false
    @State private var isRenaming = false
    @State private var renameText = ""
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        HStack(spacing: theme.space.s8) {
            AgentAvatarView(
                mascotId: agent.avatar,
                name: agent.displayName,
                tint: agentColorFor(agent.name),
                diameter: 24,
                customImageURL: agent.customAvatarURL,
                monogramFontSize: 12,
                borderWidth: 0
            )
            .overlay {
                if let activityStatus {
                    NavigatorActivityIndicator(status: activityStatus, diameter: 28)
                        .allowsHitTesting(false)
                }
            }
            if isRenaming {
                renameField
            } else {
                Text(agent.displayName)
                    .textStyle(.label, weight: 500)
                    .foregroundColor(theme.text.primary)
                    .lineLimit(1)
                if agent.isBuiltIn {
                    Image(systemName: "star.circle")
                        .glyphSize(.caption)
                        .foregroundColor(theme.text.secondary)
                        .accessibilityLabel(Text("Orchestrator", bundle: .module))
                }
                if isNew {
                    NewAgentPill().transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            Spacer(minLength: 0)
            // Always laid out, so hovering never shifts the row.
            Group {
                if activityStatus != nil, let onStop {
                    SessionStopButton(action: onStop)
                } else {
                    NavigatorMoreMenu { agentMenu }
                }
            }
            .opacity(isHovered && !isRenaming ? 1 : 0)
            .allowsHitTesting(isHovered && !isRenaming)
        }
        .padding(.leading, NavigatorRowMetrics.leadingInset)
        .padding(.trailing, 2)
        .frame(height: NavigatorRowMetrics.rowHeight)
        .navigatorRowChrome(isSelected: false, isHovered: isHovered)
        .newAgentHighlight(isNew)
        .help(activityStatus.map { liveStatusLine($0) } ?? agent.displayName)
        .onTapGesture { if !isRenaming { onSelect() } }
        .accessibilityElement(children: .contain)
        .accessibilityValue(isExpanded ? Text("Expanded", bundle: .module) : Text("Collapsed", bundle: .module))
        .accessibilityAction { onSelect() }
        .contextMenu { agentMenu }
        // Same threshold as the tab strip: a short travel keeps clicks as
        // taps. `.subviews` disables only this drag; `.none` would disable
        // the row's own tap and menu too, which made the Orchestrator row
        // unselectable (#2729).
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { onDragChanged?($0.translation.height) }
                .onEnded { _ in onDragEnded?() },
            including: isReorderable && !isRenaming ? .all : .subviews
        )
        .onHover { isHovered = $0 }
    }

    private var renameField: some View {
        TextField("", text: $renameText)
        .textFieldStyle(.plain)
        .accessibilityLabel(Text("Name", bundle: .module))
        .textStyle(.label, weight: 500)
        .foregroundStyle(theme.text.primary)
        .focused($isRenameFocused)
        .onSubmit(commitRename)
        .onExitCommand { isRenaming = false }
        .onChange(of: isRenameFocused) { focused in
            if !focused, isRenaming { commitRename() }
        }
        .onAppear {
            // After the menu that started the rename has closed, or AppKit
            // hands first responder back to the previous field.
            DispatchQueue.main.async { isRenameFocused = true }
        }
    }

    /// Return commits; an empty or unchanged name cancels.
    private func commitRename() {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        isRenaming = false
        guard !name.isEmpty, name != agent.name else { return }
        onRename?(name)
    }

    /// Where this agent is configured: a user agent's detail page under
    /// Settings → Agents, or Settings → Orchestrator for the built-in
    /// Osaurus agent (which has no Agents row). Shared by the hover gear and
    /// the context menu so both land in the same place.
    private func openAgentSettings() {
        if agent.isBuiltIn {
            AppDelegate.shared?.showManagementWindow(initialTab: .orchestrator)
        } else {
            AppDelegate.shared?.showManagementWindow(initialTab: .agents, deeplinkAgentId: agent.id)
        }
    }

    @ViewBuilder
    private var agentMenu: some View {
        Button(action: onNewChat) {
            Label(LCached("New Chat"), systemImage: "plus.bubble")
        }
        Button(action: openAgentSettings) {
            Label(LCached("Open Settings"), systemImage: "gearshape")
        }
        if onRename != nil {
            Button {
                renameText = agent.name
                isRenaming = true
            } label: {
                Label(LCached("Rename"), systemImage: "pencil")
            }
        }
        if let onShowHistory {
            Button(action: onShowHistory) {
                Label(L("All chats with \(agent.displayName)"), systemImage: "clock")
            }
        }
    }

    /// "Working · Reading files…" / "Working…" / "Needs your input".
    private func liveStatusLine(_ status: SessionActivityMonitor.Status) -> String {
        switch status {
        case .waitingForInput:
            return LCached("Needs your input")
        case .working:
            if let step = activityStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty {
                return "\(LCached("Working")) · \(step)"
            }
            return LCached("Working…")
        }
    }
}

// MARK: - New Agent Highlight

/// Accent ring + soft glow around an agent row that appeared after the
/// sidebar first saw the agent list (created, imported, shared, or paired
/// during this app run). Same idiom as the session-import flash, but it
/// stays until the user opens the agent once (`NewAgentHighlightStore`).
private struct NewAgentRowHighlight: ViewModifier {
    let isNew: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: SidebarStyle.rowCornerRadius, style: .continuous)
                    .stroke(theme.accentColor.opacity(isNew ? 0.75 : 0), lineWidth: 1.5)
                    .shadow(color: theme.accentColor.opacity(isNew ? 0.45 : 0), radius: 5)
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.6), value: isNew)
    }
}

extension View {
    fileprivate func newAgentHighlight(_ isNew: Bool) -> some View {
        modifier(NewAgentRowHighlight(isNew: isNew))
    }
}

/// Small "New" capsule after an agent's name so the row reads as new even
/// where the ring is subtle (light themes, a row at the very edge).
private struct NewAgentPill: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Text("New", bundle: .module)
            .font(.system(size: 8, weight: .bold))
            .textCase(.uppercase)
            .foregroundColor(theme.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(theme.accentColor.opacity(0.16)))
            .accessibilityLabel(Text("New agent", bundle: .module))
    }
}

// MARK: - Session Row

private struct SessionRow: View {
    let session: ChatSessionData
    let agent: Agent?
    let isSelected: Bool
    /// Whether this row is part of an active multi-selection. Drives the
    /// accent background and the leading checkmark.
    var isMultiSelected: Bool = false
    /// The sidebar's one-line row, instead of History's two-line one.
    var navigatorStyle: Bool = false
    /// Navigator rows outside their agent's group (Pinned, projects) show
    /// the agent's avatar in the icon column.
    var showsAgentAvatar: Bool = false
    /// True while this session is in the freshly-imported flash window;
    /// renders a short accent glow so the row is findable in the list.
    var isImportHighlighted: Bool = false
    /// Live activity for this row's session: `.working` animates the avatar
    /// ring, `.waitingForInput` renders the warning ring + badge, and either
    /// state swaps the metadata line for a status line and surfaces Stop.
    var activityStatus: SessionActivityMonitor.Status? = nil
    let isEditing: Bool
    let onSelect: () -> Void
    let onStartRename: () -> Void
    /// Fires with the typed buffer when the user confirms the rename.
    /// Parent owns trim and persist.
    let onConfirmRename: (String) -> Void
    let onCancelRename: () -> Void
    var onBufferChange: ((String) -> Void)? = nil
    let onDelete: () -> Void
    let onToggleArchive: () -> Void
    let onTogglePin: () -> Void
    /// Projects available as move targets. Empty hides the move menu.
    var projects: [Project] = []
    /// Move this session into a project (nil = remove from its project).
    var onSetProject: ((UUID?) -> Void)? = nil
    let onExport: (ChatSessionSidebar.ExportFormat) -> Void
    /// Stop this row's live run. Only rendered while `activityStatus` is set.
    var onStop: (() -> Void)? = nil
    /// Optional callback for opening in a new window
    var onOpenInNewWindow: (() -> Void)? = nil
    /// Optional callback for opening in a new tab of the current window
    var onOpenInNewTab: (() -> Void)? = nil
    /// Open this chat with its File Changes inspector showing.
    var onShowFileChanges: (() -> Void)? = nil

    @Environment(\.theme) private var theme
    @Environment(\.themedAlertScope) private var alertScope
    @ObservedObject private var fileChanges = FileChangeSummaryStore.shared
    @State private var isHovered = false
    @State private var showActionsPopover = false
    /// Drill-in page state for the actions popover: false shows the main
    /// action list, true shows the project picker rows.
    @State private var showProjectPicker = false
    /// Local buffer for the rename TextField. Kept on the row (not the
    /// sidebar) so focus churn during popover dismissal cannot desync it
    /// from the focused row.
    @State private var editBuffer: String = ""
    @FocusState private var isTextFieldFocused: Bool

    /// Whether this is the default agent
    private var isDefaultAgent: Bool {
        guard let agent = agent else { return true }
        return agent.isBuiltIn
    }

    /// Get a consistent color for the agent based on its ID
    private var agentColor: Color {
        guard let agent = agent, !agent.isBuiltIn else { return theme.secondaryText }
        // Generate a consistent hue from the agent ID
        // Not `hashValue`: it is randomised per launch, so the colour moved.
        let hue = StableHue.hue(for: agent.id.uuidString)
        return Color(hue: hue, saturation: 0.6, brightness: 0.8)
    }

    var body: some View {
        if isEditing {
            editingView
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SidebarRowBackground(isSelected: isSelected, isHovered: isHovered))
                .clipShape(RoundedRectangle(cornerRadius: SidebarStyle.rowCornerRadius, style: .continuous))
        } else if navigatorStyle {
            navigatorRow
        } else {
            HStack(spacing: 10) {
                // Multi-select check, shown in place of leading padding so the
                // row doesn't shift when selection toggles.
                if isMultiSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.accentColor)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }

                // Agent indicator, ringed while the session's run is live.
                Group {
                    if isDefaultAgent {
                        defaultAgentIndicator
                    } else if let agent = agent {
                        agentIndicatorView(agent)
                    }
                }
                .overlay(
                    Group {
                        if let activityStatus {
                            SessionActivityRing(status: activityStatus)
                        }
                    }
                    .allowsHitTesting(false)
                )
                .animation(theme.springAnimation(responseMultiplier: 0.8), value: activityStatus)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if session.pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(theme.secondaryText.opacity(0.85))
                                .rotationEffect(.degrees(45))
                        }

                        Text(session.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                            // The Text itself must be greedy so it claims all
                            // free width and pushes the trailing badges to the
                            // right; putting maxWidth on the enclosing HStack
                            // instead let the text hug its ideal and truncate
                            // early while empty space sat after the badges.
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if session.source != .chat || isFromPairedPhone {
                            sourceBadge
                        }

                        if !session.capabilities.isEmpty {
                            capabilityBadges
                        }

                        if let summary = fileChanges.summary(for: session.id), summary.setCount > 0 {
                            fileChangesBadge(summary)
                        }
                    }

                    // Live status replaces the relative timestamp while the
                    // session's run is active so the state is glanceable.
                    Group {
                        switch activityStatus {
                        case .working:
                            Text("Running…", bundle: .module)
                                .foregroundColor(theme.accentColor)
                        case .waitingForInput:
                            Text("Needs your input", bundle: .module)
                                .foregroundColor(theme.warningColor)
                        case nil:
                            Text(metadataLine)
                                .foregroundColor(theme.secondaryText.opacity(0.85))
                        }
                    }
                    .font(.system(size: 10))
                    .lineLimit(1)
                }
                // Fill the row so the title uses the full available width
                // instead of hugging its ideal size and letting the trailing
                // Spacer eat the slack (which truncated titles prematurely).
                .frame(maxWidth: .infinity, alignment: .leading)

                // Persistent (not hover-gated) Stop for the live run, so an
                // active task can be halted straight from the sidebar.
                if activityStatus != nil, let onStop {
                    SessionStopButton(action: onStop)
                }

                if isHovered || showActionsPopover {
                    SidebarRowActionButton(
                        icon: "ellipsis",
                        help: "Actions",
                        action: {
                            // Always reopen on the main page, not a stale
                            // project-picker drill-in from last time.
                            showProjectPicker = false
                            showActionsPopover.toggle()
                        }
                    )
                    .popover(isPresented: $showActionsPopover, arrowEdge: .trailing) {
                        actionsPopover
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(SidebarRowBackground(isSelected: isSelected || isMultiSelected, isHovered: isHovered))
            .clipShape(RoundedRectangle(cornerRadius: SidebarStyle.rowCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SidebarStyle.rowCornerRadius, style: .continuous)
                    .stroke(
                        theme.accentColor.opacity(isImportHighlighted ? 0.8 : 0),
                        lineWidth: 1.5
                    )
                    .shadow(
                        color: theme.accentColor.opacity(isImportHighlighted ? 0.5 : 0),
                        radius: 5
                    )
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.6), value: isImportHighlighted)
            .contentShape(RoundedRectangle(cornerRadius: SidebarStyle.rowCornerRadius, style: .continuous))
            .onTapGesture {
                onSelect()
            }
            .animation(theme.springAnimation(responseMultiplier: 0.8), value: isMultiSelected)
            .onHover { hovering in
                withAnimation(theme.springAnimation(responseMultiplier: 0.8)) {
                    isHovered = hovering
                }
            }
            .animation(theme.springAnimation(responseMultiplier: 0.8), value: isSelected)
            .contextMenu { conversationMenu }
        }
    }

    /// The sidebar's row: title and age on one line; ⋯ takes the age's place
    /// on hover. Same menu as History's rows.
    private var navigatorRow: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(spacing: 0) {
                    // A real view, so the column keeps its width when empty.
                    ZStack {
                        if showsAgentAvatar, let agent {
                            AgentAvatarView(
                                mascotId: agent.avatar,
                                name: agent.displayName,
                                tint: agentColorFor(agent.name),
                                diameter: 18,
                                customImageURL: agent.customAvatarURL,
                                monogramFontSize: 9,
                                borderWidth: 0
                            )
                            .overlay {
                                if let activityStatus {
                                    NavigatorActivityIndicator(status: activityStatus, diameter: 22)
                                }
                            }
                            .help(Text(verbatim: agent.displayName))
                        } else if let activityStatus {
                            NavigatorActivityIndicator(status: activityStatus)
                        }
                    }
                    .frame(width: NavigatorRowMetrics.iconColumn)
                    .padding(.leading, NavigatorRowMetrics.leadingInset)
                    .padding(.trailing, NavigatorRowMetrics.iconGap)
                    Text(verbatim: session.title.isEmpty ? L("New chat") : session.title)
                        .textStyle(.label)
                        .foregroundStyle(
                            isSelected || activityStatus == .waitingForInput
                                ? theme.text.primary : theme.text.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(navigatorActivityLine ?? session.title)
            .accessibilityValue(
                Text(verbatim: [navigatorActivityLine, formatRelativeDate(session.updatedAt)]
                    .compactMap { $0 }.joined(separator: ", ")))
            ZStack(alignment: .trailing) {
                TimelineView(.everyMinute) { context in
                    Text(verbatim: compactRelativeAge(session.updatedAt, now: context.date))
                        .textStyle(.caption)
                        .monospacedDigit()
                        .foregroundStyle(theme.text.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.trailing, NavigatorRowMetrics.trailingInset - 2)
                .opacity(isHovered ? 0 : 1)
                .accessibilityHidden(true)
                NavigatorMoreMenu { conversationMenu }
                    .opacity(isHovered ? 1 : 0)
                    .allowsHitTesting(isHovered)
            }
            .padding(.leading, theme.space.s4)
            .padding(.trailing, 2)
        }
        .frame(height: NavigatorRowMetrics.rowHeight)
        .navigatorRowChrome(isSelected: isSelected, isHovered: isHovered)
        .onHover { isHovered = $0 }
        .contextMenu { conversationMenu }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var navigatorActivityLine: String? {
        switch activityStatus {
        case .working: return L("Running…")
        case .waitingForInput: return L("Needs your input")
        case nil: return nil
        }
    }

    @ViewBuilder
    private var conversationMenu: some View {
        if activityStatus != nil, let onStop {
            Button {
                onStop()
            } label: {
                Label {
                    Text("Stop", bundle: .module)
                } icon: {
                    Image(systemName: "stop.circle")
                }
            }
            Divider()
        }
        if onOpenInNewTab != nil || onOpenInNewWindow != nil {
            if let openInNewTab = onOpenInNewTab {
                Button {
                    openInNewTab()
                } label: {
                    Label {
                        Text("Open in New Tab", bundle: .module)
                    } icon: {
                        Image(systemName: "plus.square.on.square")
                    }
                }
            }
            if let openInNewWindow = onOpenInNewWindow {
                Button {
                    openInNewWindow()
                } label: {
                    Label {
                        Text("Open in New Window", bundle: .module)
                    } icon: {
                        Image(systemName: "macwindow.badge.plus")
                    }
                }
            }
            Divider()
        }
        Button(action: onStartRename) { Text("Rename", bundle: .module) }
        Button(action: onTogglePin) {
            Text(session.pinned ? "Unpin" : "Pin", bundle: .module)
        }
        if !projects.isEmpty, let onSetProject {
            Menu {
                moveToProjectItems(onMove: onSetProject)
            } label: {
                Text(
                    session.projectId == nil ? "Move to Project" : "Change Project",
                    bundle: .module)
            }
        }
        Divider()
        Button(action: requestExport) { Text("Export…", bundle: .module) }
        Divider()
        Button(action: onToggleArchive) {
            Text(session.archived ? "Unarchive" : "Archive", bundle: .module)
        }
        Button(role: .destructive, action: requestDelete) { Text("Delete", bundle: .module) }
    }

    // MARK: - Move to Project

    /// Menu rows for moving this session: one per project (checkmark on the
    /// current one) plus "Remove from Project" when the session is in one.
    @ViewBuilder
    private func moveToProjectItems(onMove: @escaping (UUID?) -> Void) -> some View {
        ForEach(projects) { project in
            Button {
                onMove(project.id)
            } label: {
                if project.id == session.projectId {
                    Label { Text(verbatim: project.name) } icon: { Image(systemName: "checkmark") }
                } else {
                    Text(verbatim: project.name)
                }
            }
        }
        if session.projectId != nil {
            Divider()
            Button(role: .destructive) {
                onMove(nil)
            } label: {
                Text("Remove from Project", bundle: .module)
            }
        }
    }

    // MARK: - Actions Popover

    @ViewBuilder
    private var actionsPopover: some View {
        if showProjectPicker {
            projectPickerPopoverPage
        } else {
            mainActionsPopoverPage
        }
    }

    /// Second page of the actions popover: one row per project, plus
    /// "Remove from Project" and a back row. Same `ActionsPopoverButton`
    /// styling as the main page.
    private var projectPickerPopoverPage: some View {
        VStack(alignment: .leading, spacing: 2) {
            ActionsPopoverButton(icon: "chevron.left", label: "Back", isDestructive: false) {
                showProjectPicker = false
            }
            Divider().padding(.vertical, 2)
            ForEach(projects) { project in
                ActionsPopoverButton(
                    icon: project.id == session.projectId ? "checkmark" : "folder",
                    label: project.name,
                    labelIsVerbatim: true,
                    isDestructive: false
                ) {
                    dismissProjectPicker()
                    onSetProject?(project.id)
                }
            }
            if session.projectId != nil {
                Divider().padding(.vertical, 2)
                ActionsPopoverButton(
                    icon: "folder.badge.minus", label: "Remove from Project", isDestructive: true
                ) {
                    dismissProjectPicker()
                    onSetProject?(nil)
                }
            }
        }
        .padding(6)
        .frame(minWidth: 180)
    }

    private func dismissProjectPicker() {
        showProjectPicker = false
        showActionsPopover = false
    }

    private var mainActionsPopoverPage: some View {
        VStack(alignment: .leading, spacing: 2) {
            ActionsPopoverButton(icon: "pencil", label: "Rename", isDestructive: false) {
                showActionsPopover = false
                onStartRename()
            }
            ActionsPopoverButton(
                icon: session.pinned ? "pin.slash" : "pin",
                label: session.pinned ? "Unpin" : "Pin",
                isDestructive: false
            ) {
                showActionsPopover = false
                onTogglePin()
            }
            if !projects.isEmpty, onSetProject != nil {
                ActionsPopoverButton(
                    icon: "folder",
                    label: session.projectId == nil ? "Move to Project" : "Change Project",
                    isDestructive: false
                ) {
                    showProjectPicker = true
                }
            }
            Divider().padding(.vertical, 2)
            ActionsPopoverButton(icon: "square.and.arrow.up", label: "Export…", isDestructive: false) {
                showActionsPopover = false
                requestExport()
            }
            Divider().padding(.vertical, 2)
            ActionsPopoverButton(
                icon: session.archived ? "tray.and.arrow.up" : "archivebox",
                label: session.archived ? "Unarchive" : "Archive",
                isDestructive: false
            ) {
                showActionsPopover = false
                onToggleArchive()
            }
            ActionsPopoverButton(icon: "trash", label: "Delete", isDestructive: true) {
                showActionsPopover = false
                requestDelete()
            }
        }
        .padding(6)
        .frame(minWidth: 180)
    }

    // MARK: - Export Format Chooser

    private func requestExport() {
        let requestId = UUID()
        let scope = alertScope
        let metadata = session
        let sheet = ExportChooserSheet(session: session) { format, options in
            ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
            ChatSessionExportCoordinator.run(
                metadataSession: metadata,
                format: format,
                options: options,
                scope: scope
            )
        }
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Export Conversation",
                message: nil,
                buttons: [.cancel(L("Cancel"))],
                showsCloseButton: true,
                customContent: AnyView(sheet),
                width: 420,
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    // MARK: - Delete Confirmation

    /// Entry point for both the context menu and the popover's Delete row.
    /// Skips the dialog if the user chose "Don't ask me again".
    private func requestDelete() {
        if DeleteConfirmationPreference.shared.skip {
            onDelete()
            return
        }
        let requestId = UUID()
        let accessory = AnyView(DontAskAgainToggle())
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Delete Conversation?",
                message: L("\"\(session.title)\" will be removed permanently. This can't be undone."),
                accessory: accessory,
                buttons: [
                    .cancel(L("Cancel")),
                    .destructive(L("Delete")) { onDelete() },
                ],
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: alertScope, id: requestId)
                }
            ),
            scope: alertScope
        )
    }

    // MARK: - Capability Badges

    /// Stable rendering order.
    private var orderedCapabilities: [SessionCapability] {
        SessionCapability.allCases.filter { session.capabilities.contains($0) }
    }

    /// Up to 3 icons, then a `+N` pill.
    private var capabilityBadges: some View {
        let visibleLimit = 3
        let ordered = orderedCapabilities
        let visible = Array(ordered.prefix(visibleLimit))
        let overflow = ordered.count - visible.count
        return HStack(spacing: 3) {
            ForEach(visible, id: \.self) { cap in
                capabilityIcon(cap)
            }
            if overflow > 0 {
                Text(verbatim: "+\(overflow)")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        Capsule(style: .continuous)
                            .fill(theme.secondaryText.opacity(theme.isDark ? 0.16 : 0.12))
                    )
                    .help(Text(verbatim: ordered.dropFirst(visibleLimit).map(\.label).joined(separator: ", ")))
            }
        }
    }


    private func capabilityIcon(_ cap: SessionCapability) -> some View {
        Image(systemName: cap.iconName)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundColor(theme.secondaryText)
            .frame(width: 14, height: 14)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(theme.secondaryText.opacity(theme.isDark ? 0.16 : 0.12))
            )
            .help(Text(LocalizedStringKey(cap.label), bundle: .module))
    }

    /// File history badge: outstanding changed files (or a dimmed icon when
    /// every change was reverted). Opens the chat's File Changes inspector.
    private func fileChangesBadge(_ summary: FileChangeSessionSummary) -> some View {
        let active = summary.outstandingFiles > 0
        let color = active ? theme.accentColor : theme.tertiaryText
        return Button {
            onShowFileChanges?()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 7.5, weight: .bold))
                if active {
                    Text(verbatim: "\(summary.outstandingFiles)")
                        .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                }
            }
            .foregroundColor(color)
            .padding(.horizontal, 4)
            .frame(height: 14)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(color.opacity(theme.isDark ? 0.16 : 0.12))
            )
        }
        .buttonStyle(.plain)
        .help(
            active
                ? (summary.outstandingFiles == 1
                    ? Text("1 file changed in this chat", bundle: .module)
                    : Text("\(summary.outstandingFiles) files changed in this chat", bundle: .module))
                : Text("File changes in this chat were reverted", bundle: .module)
        )
        .accessibilityLabel(Text("Show file changes", bundle: .module))
    }

    // MARK: - Source Badge

    /// Compact icon-only badge that surfaces the session's `SessionSource`
    /// (plugin / http / schedule / watcher). Chat-source rows hide it.
    /// Intel: no channel, delegation or workspace origins.
    private var sourceBadge: some View {
        Image(systemName: isFromPairedPhone ? "iphone" : session.source.iconName)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundColor(sourceBadgeColor)
            .frame(width: 14, height: 14)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(sourceBadgeColor.opacity(theme.isDark ? 0.16 : 0.12))
            )
            .help(sourceBadgeHelp)
    }

    /// Composes "<relative date> · via <plugin> · <key>" so the audit
    /// dimension is glanceable without expanding the row.
    private var metadataLine: String {
        var parts: [String] = [formatRelativeDate(session.updatedAt)]
        // A phone chat's key is a marker, not something to read, so the row
        // names the device kind and stops there (upstream).
        if isFromPairedPhone {
            parts.append("via Mobile")
            return parts.joined(separator: " · ")
        }
        let pluginName = session.sourcePluginId.map(PluginDisplayNameResolver.displayName(for:))
        if let origin = session.source.originLabel(pluginDisplayName: pluginName) {
            parts.append(origin)
        }
        if let key = session.externalSessionKey,
            !key.trimmingCharacters(in: .whitespaces).isEmpty
        {
            // Truncate noisy external keys (e.g. long Telegram chat ids)
            // so the row doesn't overflow horizontally.
            let trimmed = key.count > 14 ? "\(key.prefix(12))…" : key
            parts.append("·\u{00A0}\(trimmed)")
        }
        return parts.joined(separator: " · ")
    }

    private var sourceBadgeColor: Color {
        switch session.source {
        case .chat: return theme.secondaryText
        case .plugin: return theme.accentColorLight
        case .http: return theme.accentColorLight.opacity(0.85)
        case .schedule: return theme.warningColor
        case .watcher: return theme.successColor
        case .selfSchedule: return theme.warningColor.opacity(0.9)
        case .imported: return theme.accentColorLight.opacity(0.7)
        case .delegation: return theme.accentColorLight.opacity(0.6)
        case .automation: return theme.warningColor
        }
    }

    /// A chat the paired iPhone started (upstream #3135): an ordinary chat,
    /// shown as the iPhone's.
    private var isFromPairedPhone: Bool {
        RemoteSessionContinuation.isFromPairedPhone(session)
    }

    private var sourceBadgeHelp: Text {
        switch session.source {
        case .chat:
            if isFromPairedPhone {
                return Text("Mobile", bundle: .module)
            }
            return Text("Chat", bundle: .module)
        case .plugin:
            if let pid = session.sourcePluginId {
                return Text(verbatim: "Plugin · \(PluginDisplayNameResolver.displayName(for: pid))")
            }
            return Text("Plugin", bundle: .module)
        case .http:
            return Text("HTTP API", bundle: .module)
        case .schedule:
            return Text("Schedule", bundle: .module)
        case .watcher:
            return Text("Watcher", bundle: .module)
        case .selfSchedule:
            return Text("Self-scheduled", bundle: .module)
        case .imported:
            return Text("Imported", bundle: .module)
        case .delegation:
            return Text("Delegated", bundle: .module)
        case .automation:
            return Text("Automation", bundle: .module)
        }
    }

    /// Default agent indicator with person icon
    private var defaultAgentIndicator: some View {
        ZStack {
            Circle()
                .fill(theme.secondaryText.opacity(theme.isDark ? 0.12 : 0.08))
                .frame(width: 24, height: 24)

            Image(systemName: "person.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(theme.secondaryText.opacity(0.8))
        }
        .localizedHelp("Default")
    }

    @ViewBuilder
    private func agentIndicatorView(_ agent: Agent) -> some View {
        AgentAvatarView(
            mascotId: agent.avatar,
            name: agent.name,
            tint: agentColor,
            diameter: 24,
            customImageURL: agent.customAvatarURL,
            monogramFontSize: 10,
            borderWidth: 1
        )
        .help(agent.name)
    }

    private var editingView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField("", text: $editBuffer)
                    .themedPlaceholder(
                        Text("Title", bundle: .module),
                        isShown: editBuffer.isEmpty)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .submitLabel(.done)
                    .onSubmit { onConfirmRename(editBuffer) }
                    .focused($isTextFieldFocused)
                    .onExitCommand(perform: onCancelRename)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(theme.primaryBackground.opacity(0.5))
                    )

                // Mouse fallbacks for the Return and Esc shortcuts.
                SidebarRowActionButton(
                    icon: "checkmark",
                    help: "Save (Return)",
                    action: { onConfirmRename(editBuffer) }
                )
                SidebarRowActionButton(
                    icon: "xmark",
                    help: "Cancel (Esc)",
                    action: onCancelRename
                )
            }

            renameKeyboardHint
        }
        .onAppear {
            editBuffer = session.title
            onBufferChange?(session.title)
            // Defer focus until the context menu finishes dismissing,
            // otherwise AppKit restores first-responder to the search field
            // on a later tick and clobbers it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isTextFieldFocused = true
            }
        }
        .onChange(of: editBuffer) { newValue in
            onBufferChange?(newValue)
        }
    }

    /// Low-contrast hint showing the Return and Esc shortcuts.
    private var renameKeyboardHint: some View {
        HStack(spacing: 6) {
            keyHintChip(symbol: "return", label: "Save")
            Text("·")
                .font(.system(size: 9))
            keyHintChip(symbol: "escape", label: "Cancel")
        }
        .foregroundColor(theme.secondaryText.opacity(0.75))
        .padding(.leading, 6)
    }

    private func keyHintChip(symbol: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(LocalizedStringKey(label), bundle: .module)
                .font(.system(size: 9, weight: .medium))
        }
    }

}

// MARK: - Actions Popover Button

/// Menu-style row used inside the actions popover. Owns its own hover state.
private struct ActionsPopoverButton: View {
    let icon: String
    let label: String
    /// True when `label` is user content (e.g. a project name) that must
    /// render verbatim instead of through the localization table.
    var labelIsVerbatim: Bool = false
    let isDestructive: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 14)
                Group {
                    if labelIsVerbatim {
                        Text(verbatim: label)
                    } else {
                        Text(LocalizedStringKey(label), bundle: .module)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundColor(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? hoverFill : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var foreground: Color {
        if isDestructive { return .red }
        return isHovered ? theme.accentColor : theme.primaryText
    }

    private var hoverFill: Color {
        if isDestructive { return Color.red.opacity(0.12) }
        return theme.accentColor.opacity(0.12)
    }
}

// MARK: - Session Activity Ring

/// Ring drawn around a row's 24pt avatar while its run is live. `.working`
/// continuously rotates an angular-gradient stroke (a steady ring under
/// Reduce Motion); `.waitingForInput` renders a steady warning ring with a
/// question-mark badge, matching `BackgroundTaskStatus.waitingForInput`'s
/// iconography.
struct SessionActivityRing: View {
    let status: SessionActivityMonitor.Status

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    private static let diameter: CGFloat = 30
    private static let lineWidth: CGFloat = 2

    var body: some View {
        switch status {
        case .working:
            if reduceMotion {
                ring(theme.accentColor.opacity(0.85))
            } else {
                Circle()
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                theme.accentColor.opacity(0.05),
                                theme.accentColor,
                            ]),
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
                    )
                    .frame(width: Self.diameter, height: Self.diameter)
                    .rotationEffect(.degrees(isSpinning ? 360 : 0))
                    .animation(
                        .linear(duration: 1.1).repeatForever(autoreverses: false),
                        value: isSpinning
                    )
                    .onAppear { isSpinning = true }
                    .onDisappear { isSpinning = false }
            }
        case .waitingForInput:
            ring(theme.warningColor.opacity(0.9))
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        // Mask the ring/backdrop behind the badge glyph so it
                        // stays legible at this size.
                        Circle()
                            .fill(theme.primaryBackground)
                            .frame(width: 11, height: 11)
                        Image(systemName: "questionmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(theme.warningColor)
                    }
                    .offset(x: 2, y: 2)
                }
        }
    }

    private func ring(_ color: Color) -> some View {
        Circle()
            .stroke(color, lineWidth: Self.lineWidth)
            .frame(width: Self.diameter, height: Self.diameter)
    }
}

// MARK: - Session Stop Button

/// Persistent (non-hover-gated) stop control for a row whose run is live.
/// Styled like `SidebarRowActionButton` but tinted with the error color on
/// hover to telegraph that it halts execution.
struct SessionStopButton: View {
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isHovered ? theme.errorColor : theme.secondaryText)
                .frame(width: SidebarStyle.actionButtonSize, height: SidebarStyle.actionButtonSize)
                .background(
                    RoundedRectangle(
                        cornerRadius: SidebarStyle.actionButtonCornerRadius, style: .continuous
                    )
                    .fill(isHovered ? theme.errorColor.opacity(0.12) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .localizedHelp("Stop")
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}

// MARK: - Don't Ask Again Toggle

/// Checkbox row rendered as the delete-confirmation accessory. Writes
/// straight to the persisted preference. Shared with the tab strip's
/// Delete item.
struct DontAskAgainToggle: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var pref = DeleteConfirmationPreference.shared

    var body: some View {
        Toggle(isOn: $pref.skip) {
            Text("Don't ask me again", bundle: .module)
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
        }
        .toggleStyle(.checkbox)
    }
}

// MARK: - Preview

#if DEBUG
    struct ChatSessionSidebar_Previews: PreviewProvider {
        static var previews: some View {
            ChatSessionSidebar(
                agentId: Agent.defaultId,
                onSelect: { _ in },
                onDeleteProject: { _ in }
            )
            .frame(height: 400)
        }
    }
#endif

// MARK: - History List (inspector pane)

/// The chat list behind the inspector's History pane (`ChatHistoryPaneView`):
/// search (title, metadata and full-text over message bodies) above the
/// same `SessionRow`s with activity rings, capability badges and the
/// per-row actions popover. Reuses the sidebar's private row types.
struct ChatHistoryList: View {
    let sessions: [ChatSessionData]
    let currentSessionId: UUID?
    /// Alert scope for the batch-delete confirmation.
    let scope: ThemedAlertScope
    let onSelect: (ChatSessionData) -> Void
    let onDelete: (UUID) -> Void
    let onRename: (UUID, String) -> Void
    let onSetArchived: (UUID, Bool) -> Void
    let onSetPinned: (UUID, Bool) -> Void
    let onSetProject: (UUID, UUID?) -> Void
    let onExport: (ChatSessionData, ChatSessionSidebar.ExportFormat) -> Void
    var onStop: ((UUID) -> Void)? = nil
    var onOpenInNewWindow: ((ChatSessionData) -> Void)? = nil
    var onOpenInNewTab: ((ChatSessionData) -> Void)? = nil
    /// Origin lens chosen in the dialog's Filter popover.
    var sourceFilter: ChatHistorySourceFilter = .all
    /// Archived lens: true lists only archived chats, false hides them.
    var showArchived: Bool = false
    /// Project lens chosen in the dialog's Filter popover (nil = any).
    var projectFilter: UUID? = nil
    /// Workspace lens chosen in the dialog's Filter popover (nil = any).
    var workspaceFilter: String? = nil
    /// Plugin lens chosen in the dialog's Filter popover (nil = any; "" =
    /// plugin chats with no recorded plugin id).
    var pluginFilter: String? = nil
    /// Schedule / watcher lenses: the schedule or watcher id those runs
    /// stamp as the session's external key (nil = any).
    var scheduleFilter: String? = nil
    var watcherFilter: String? = nil
    /// Capability lenses; a chat must carry every selected badge.
    var capabilityFilter: Set<SessionCapability> = []
    /// Resets the dialog's source / archived lenses from the empty state.
    var onClearFilters: (() -> Void)? = nil
    /// Cap on the list's height. The dialog capped it at 360pt; the
    /// inspector's History pane passes nil so the list fills the rail.
    var listMaxHeight: CGFloat? = 360
    /// Control shown at the trailing end of the search row (the host's
    /// Filter button), so search and filter form one row.
    var searchAccessory: AnyView? = nil
    /// Hint under "No chats yet": whose chats the host lists.
    var emptyHint: LocalizedStringKey = "Chats with this agent appear here."
    /// Each change focuses the search field (Edit ▸ Find ▸ Search Chats,
    /// upstream #3597).
    var searchFocusRequest: Int = 0
    /// A search handed over by the sidebar; taken once, then cleared.
    var pendingQuery: Binding<String?>? = nil

    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var projectManager = ProjectManager.shared
    @ObservedObject private var activityMonitor = SessionActivityMonitor.shared
    @ObservedObject private var importHighlight = ChatSessionImportHighlight.shared

    @State private var searchQuery: String = ""
    @State private var contentMatchedSessionIds: Set<UUID> = []
    @State private var contentSearchTask: Task<Void, Never>?
    @State private var isContentSearchInFlight = false
    @FocusState private var isSearchFocused: Bool
    @State private var editingSessionId: UUID?
    /// Multi-selection (⌘-click toggles, ⇧-click extends from the anchor).
    @State private var selectedIds: Set<UUID> = []
    @State private var selectionAnchorId: UUID?

    private var hasActiveFilter: Bool {
        showArchived || sourceFilter != .all || projectFilter != nil || workspaceFilter != nil
            || pluginFilter != nil || scheduleFilter != nil || watcherFilter != nil
            || !capabilityFilter.isEmpty
    }

    private var filteredSessions: [ChatSessionData] {
        let visible = sessions.filter { session in
            session.archived == showArchived && sourceFilter.matches(session)
                && (projectFilter == nil || session.projectId == projectFilter)
                // Intel: no workspaces, so `workspaceFilter` is always nil.
                && (pluginFilter == nil
                    || (session.source == .plugin && (session.sourcePluginId ?? "") == pluginFilter))
                && (scheduleFilter == nil
                    || (session.source == .schedule && session.externalSessionKey == scheduleFilter))
                && (watcherFilter == nil
                    || (session.source == .watcher && session.externalSessionKey == watcherFilter))
                && capabilityFilter.isSubset(of: session.capabilities)
        }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespaces)
        let matched: [ChatSessionData]
        if trimmed.isEmpty {
            matched = visible
        } else {
            matched = visible.filter { session in
                if SearchService.matches(query: searchQuery, in: session.title) { return true }
                if let key = session.externalSessionKey,
                    SearchService.matches(query: searchQuery, in: key)
                {
                    return true
                }
                if contentMatchedSessionIds.contains(session.id) { return true }
                return session.capabilities.contains { cap in
                    SearchService.matches(query: searchQuery, in: cap.label)
                }
            }
        }
        return SessionActivityOrdering.ordered(
            matched,
            activeIds: Set(activityMonitor.statuses.keys)
        )
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                SidebarSearchField(
                    text: $searchQuery,
                    placeholder: "Search chats...",
                    isFocused: $isSearchFocused,
                    isSearching: isContentSearchInFlight
                )
                if let searchAccessory {
                    searchAccessory
                }
            }

            if !selectedIds.isEmpty {
                selectionActionBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if sessions.isEmpty {
                SidebarEmptyState(
                    icon: "bubble.left.and.bubble.right",
                    title: "No chats yet",
                    hint: emptyHint
                )
            } else if filteredSessions.isEmpty, isContentSearchInFlight {
                placeholder(icon: nil, text: "Searching conversations…")
            } else if filteredSessions.isEmpty, hasActiveFilter,
                searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
            {
                // Lens (not search) produced the empty list: offer a way
                // back instead of the search-flavored no-results view.
                VStack(spacing: 8) {
                    placeholder(
                        icon: showArchived ? "archivebox" : "line.3.horizontal.decrease.circle",
                        text: showArchived ? "No archived chats" : "No chats match this filter"
                    )
                    if let onClearFilters {
                        Button {
                            withAnimation(theme.animationQuick()) { onClearFilters() }
                        } label: {
                            Text("Clear Filters", bundle: .module)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(theme.accentColor)
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        .padding(.bottom, 16)
                    }
                }
            } else if filteredSessions.isEmpty {
                SidebarNoResultsView(searchQuery: searchQuery) {
                    withAnimation(theme.animationQuick()) { searchQuery = "" }
                }
                .frame(maxHeight: listMaxHeight ?? .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredSessions) { session in
                            SessionRow(
                                session: session,
                                agent: agentManager.agent(for: session.agentId ?? Agent.defaultId),
                                isSelected: session.id == currentSessionId,
                                isMultiSelected: selectedIds.contains(session.id),
                                isImportHighlighted: importHighlight.sessionIds.contains(session.id),
                                activityStatus: activityMonitor.statuses[session.id],
                                isEditing: editingSessionId == session.id,
                                onSelect: { handleTap(session) },
                                onStartRename: { editingSessionId = session.id },
                                onConfirmRename: { newTitle in
                                    let trimmed = newTitle.trimmingCharacters(in: .whitespaces)
                                    if !trimmed.isEmpty { onRename(session.id, trimmed) }
                                    editingSessionId = nil
                                },
                                onCancelRename: { editingSessionId = nil },
                                onDelete: {
                                    editingSessionId = nil
                                    onDelete(session.id)
                                },
                                onToggleArchive: { onSetArchived(session.id, !session.archived) },
                                onTogglePin: { onSetPinned(session.id, !session.pinned) },
                                projects: projectManager.projects,
                                onSetProject: { onSetProject(session.id, $0) },
                                onExport: { onExport(session, $0) },
                                onStop: onStop.map { stop in { stop(session.id) } },
                                onOpenInNewWindow: onOpenInNewWindow.map { open in { open(session) } },
                                onOpenInNewTab: onOpenInNewTab.map { open in { open(session) } },
                                onShowFileChanges: {
                                    onSelect(session)
                                    FileChangeSummaryStore.requestPanel(sessionId: session.id.uuidString)
                                }
                            )
                            .id(session.id)
                        }
                    }
                    .padding(.bottom, 4)
                    .animation(
                        theme.springAnimation(responseMultiplier: 0.9),
                        value: filteredSessions.map(\.id))
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: listMaxHeight ?? .infinity)
            }
        }
        .animation(theme.animationQuick(), value: selectedIds)
        .onChange(of: searchFocusRequest) { _ in
            isSearchFocused = true
        }
        .onAppear(perform: takePendingQuery)
        .onChange(of: pendingQuery?.wrappedValue) { _ in takePendingQuery() }
        .onChange(of: searchQuery) { query in
            scheduleContentSearch(query)
        }
    }

    private func takePendingQuery() {
        guard let pendingQuery, let query = pendingQuery.wrappedValue else { return }
        searchQuery = query
        // Not inside the update that delivered it.
        DispatchQueue.main.async { pendingQuery.wrappedValue = nil }
    }

    // MARK: Multi-selection

    private func handleTap(_ session: ChatSessionData) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            toggleSelection(session.id)
        } else if flags.contains(.shift) {
            extendSelection(to: session.id)
        } else if !selectedIds.isEmpty {
            toggleSelection(session.id)
        } else {
            selectionAnchorId = session.id
            onSelect(session)
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIds.contains(id) { selectedIds.remove(id) } else { selectedIds.insert(id) }
        selectionAnchorId = id
    }

    private func extendSelection(to id: UUID) {
        let ids = filteredSessions.map(\.id)
        guard
            let anchor = selectionAnchorId ?? currentSessionId,
            let anchorIndex = ids.firstIndex(of: anchor),
            let targetIndex = ids.firstIndex(of: id)
        else {
            selectedIds.insert(id)
            selectionAnchorId = id
            return
        }
        let range = anchorIndex <= targetIndex ? anchorIndex...targetIndex : targetIndex...anchorIndex
        selectedIds.formUnion(ids[range])
    }

    private func clearSelection() {
        selectedIds.removeAll()
        selectionAnchorId = nil
    }

    /// Batch bar for the selection: move to project, archive, delete, clear.
    private var selectionActionBar: some View {
        HStack(spacing: 8) {
            Text("\(selectedIds.count) selected", bundle: .module)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !projectManager.projects.isEmpty {
                Menu {
                    ForEach(projectManager.projects) { project in
                        Button { moveSelected(to: project.id) } label: { Text(verbatim: project.name) }
                    }
                    Divider()
                    Button { moveSelected(to: nil) } label: {
                        Text("Remove from Project", bundle: .module)
                    }
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.secondaryText)
                        .frame(width: SidebarStyle.actionButtonSize, height: SidebarStyle.actionButtonSize)
                        .background(
                            RoundedRectangle(cornerRadius: SidebarStyle.actionButtonCornerRadius, style: .continuous)
                                .fill(theme.secondaryBackground.opacity(0.5))
                        )
                }
                .themedMenu()
                .tint(theme.secondaryText)
                .fixedSize()
                .localizedHelp("Move to Project")
            }
            selectionBarButton(icon: "archivebox", help: "Archive", tint: theme.secondaryText) {
                for id in selectedIds { onSetArchived(id, true) }
                clearSelection()
            }
            selectionBarButton(icon: "trash", help: "Delete", tint: .red) {
                requestDeleteSelected()
            }
            selectionBarButton(icon: "xmark", help: "Clear Selection", tint: theme.secondaryText) {
                clearSelection()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: SidebarStyle.rowCornerRadius, style: .continuous)
                .fill(theme.accentColor.opacity(theme.isDark ? 0.16 : 0.10))
        )
    }

    private func selectionBarButton(
        icon: String, help: LocalizedStringKey, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: SidebarStyle.actionButtonSize, height: SidebarStyle.actionButtonSize)
                .background(
                    RoundedRectangle(cornerRadius: SidebarStyle.actionButtonCornerRadius, style: .continuous)
                        .fill(theme.secondaryBackground.opacity(0.5))
                )
        }
        .buttonStyle(.plain)
        .localizedHelp(help)
    }

    private func moveSelected(to projectId: UUID?) {
        for id in selectedIds { onSetProject(id, projectId) }
        clearSelection()
    }

    /// Confirms once, then deletes every selected session; honors the
    /// "don't ask again" opt-out like the single-row flow.
    private func requestDeleteSelected() {
        let ids = selectedIds
        guard !ids.isEmpty else { return }
        if DeleteConfirmationPreference.shared.skip {
            performDelete(ids)
            return
        }
        let requestId = UUID()
        let scope = self.scope
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Delete Conversations?",
                message: L("\(ids.count) conversations will be removed permanently. This can't be undone."),
                accessory: AnyView(DontAskAgainToggle()),
                buttons: [
                    .cancel(L("Cancel")),
                    .destructive(L("Delete")) { performDelete(ids) },
                ],
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    private func performDelete(_ ids: Set<UUID>) {
        for id in ids { onDelete(id) }
        clearSelection()
    }

    private func placeholder(icon: String?, text: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundColor(theme.secondaryText.opacity(0.6))
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text, bundle: .module)
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    /// Debounced full-text lookup, mirroring the sidebar's implementation.
    private func scheduleContentSearch(_ query: String) {
        contentSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            contentMatchedSessionIds = []
            isContentSearchInFlight = false
            return
        }
        isContentSearchInFlight = true
        contentSearchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            // Intel: sessions keep their turns in memory (no SQLite store to
            // query), so this is a scan rather than upstream's database
            // lookup.
            let ids = Self.sessionIds(withContentContaining: trimmed)
            guard !Task.isCancelled else { return }
            contentMatchedSessionIds = ids
            isContentSearchInFlight = false
        }
    }
}

extension ChatHistoryList {
    /// Ids of saved chats whose message text matches `query`. Intel stand-in
    /// for upstream `ChatSessionStore.sessionIds(withContentContaining:)`.
    @MainActor
    static func sessionIds(withContentContaining query: String) -> Set<UUID> {
        Set(
            ChatSessionsManager.shared.sessions.values
                .filter { session in
                    session.turns.contains { SearchService.matches(query: query, in: $0.content) }
                }
                .map(\.id))
    }
}

/// Row frames for the agent list's drag-to-reorder hit testing.
private struct AgentRowFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
