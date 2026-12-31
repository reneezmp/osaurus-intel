//
//  ProjectsView.swift
//  osaurus
//
//  Settings → Projects: every project in one place, to create, edit, open and
//  delete. Ported from upstream. On Intel the chat window keeps its own
//  project page and rail (docs/PROJECTS_SETTINGS_INTEL.md); both read and
//  write through `ProjectManager`, so they stay in step.
//

import AppKit
import SwiftUI

struct ProjectsView: View {
    @Environment(\.themedAlertScope) private var alertScope
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var projectManager = ProjectManager.shared
    @ObservedObject private var sessionsManager = ChatSessionsManager.shared
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var highlightCoordinator = SettingsHighlightCoordinator.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var hasAppeared = false
    @State private var selectedProjectId: UUID?
    @State private var projectToDelete: Project?
    @State private var showDeleteAlert = false

    /// Anchors that live on a project's page rather than on the list.
    static let detailAnchorIds: Set<String> = [
        "projects.name", "projects.defaultAgent", "projects.instructions", "projects.knowledge",
        "projects.workingFolder", "projects.sharedMemory", "projects.delete",
    ]

    private var sortedProjects: [Project] { ProjectListing.sorted(projectManager.projects) }

    var body: some View {
        Group {
            if let project = projectManager.project(for: selectedProjectId) {
                ProjectSettingsPage(
                    projectId: project.id,
                    onBack: { selectedProjectId = nil },
                    onDelete: { requestDelete(project.id) }
                )
                // A fresh page per project, so no draft crosses over.
                .id(project.id)
            } else {
                listPage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .onAppear {
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) { hasAppeared = true }
            routeSettingsLanding(highlightCoordinator.pending)
        }
        .onChange(of: highlightCoordinator.pending) { routeSettingsLanding($0) }
        .themedAlert(
            L("Delete Project?"),
            isPresented: $showDeleteAlert,
            message: deleteMessage,
            buttons: [
                .cancel(L("Cancel")) { projectToDelete = nil },
                .destructive(L("Delete")) { confirmDelete() },
            ]
        )
    }

    // MARK: - List

    private var listPage: some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: L("Projects"),
                subtitle: L("Group chats around shared instructions, knowledge and a working folder"),
                count: projectManager.projects.count
            ) {
                HeaderPrimaryButton("New Project", icon: "plus", action: requestCreate)
                    .settingsLandingAnchor("projects.new")
            }
            .managerHeaderEntrance(hasAppeared: hasAppeared)

            if projectManager.projects.isEmpty {
                SettingsEmptyState(
                    icon: "folder.fill",
                    title: "No Projects Yet",
                    subtitle: "A project keeps related chats together and gives them the same background.",
                    examples: [
                        .init(
                            icon: "list.bullet.rectangle", title: "Instructions",
                            description: "Guidance added to every chat."),
                        .init(
                            icon: "books.vertical", title: "Knowledge",
                            description: "Documents every chat can search."),
                        .init(
                            icon: "folder", title: "Working Folder",
                            description: "New chats open in the same folder."),
                    ],
                    primaryAction: .init(title: "New Project", icon: "plus", handler: requestCreate),
                    hasAppeared: hasAppeared
                )
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(sortedProjects) { project in
                            projectRow(project)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .settingsPageColumn()
                }
                .opacity(hasAppeared ? 1 : 0)
            }
        }
    }

    private func projectRow(_ project: Project) -> some View {
        HStack(spacing: 12) {
            Button {
                selectedProjectId = project.id
            } label: {
                HStack(spacing: 12) {
                    ProjectFolderTile(theme: theme, side: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: project.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                        Text(verbatim: rowSubtitle(project))
                            .font(.system(size: 11))
                            .foregroundColor(theme.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()

            Menu {
                Button {
                    ChatWindowManager.shared.openProject(project.id)
                } label: {
                    Text("Open in Chat", bundle: .module)
                }
                Button {
                    requestRename(project)
                } label: {
                    Text("Rename", bundle: .module)
                }
                Divider()
                Button(role: .destructive) {
                    requestDelete(project.id)
                } label: {
                    Text("Delete", bundle: .module)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .themedMenu()
            .fixedSize()
            .localizedHelp("More")

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.tertiaryText)
        }
        .padding(12)
        .settingsCardSurface(theme)
    }

    private func rowSubtitle(_ project: Project) -> String {
        let count = ProjectListing.activeChatCount(
            of: project.id, in: Array(sessionsManager.sessions.values))
        let chats = count == 1 ? L("1 chat") : L("\(count) chats")
        guard let agentId = project.defaultAgentId,
            let agent = ProjectAgentOptions.agents(agentManager.agents).first(where: { $0.id == agentId })
        else { return chats }
        return chats + " · " + agent.displayName
    }

    // MARK: - Create / Rename

    private func requestCreate() {
        presentNamePrompt(title: "New Project", initialName: "", submitLabel: "Create", showsIntro: true) { name in
            selectedProjectId = ProjectManager.shared.create(name: name).id
        }
    }

    private func requestRename(_ project: Project) {
        presentNamePrompt(title: "Rename Project", initialName: project.name, submitLabel: "Save") { name in
            guard var updated = ProjectManager.shared.project(for: project.id) else { return }
            updated.name = name
            ProjectManager.shared.update(updated)
        }
    }

    private func presentNamePrompt(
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
                customContent: AnyView(sheet.environment(\.theme, themeManager.currentTheme)),
                width: showsIntro ? 400 : 360,
                onDismiss: { ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId) }
            ),
            scope: scope
        )
    }

    // MARK: - Delete

    private func requestDelete(_ projectId: UUID) {
        guard let project = projectManager.project(for: projectId) else { return }
        projectToDelete = project
        showDeleteAlert = true
    }

    private var deleteMessage: String {
        guard let projectToDelete else { return "" }
        return ProjectDeletionFacts(
            project: projectToDelete, sessions: Array(sessionsManager.sessions.values)
        ).message
    }

    private func confirmDelete() {
        guard let project = projectToDelete else { return }
        projectToDelete = nil
        if selectedProjectId == project.id { selectedProjectId = nil }
        ChatWindowManager.shared.deleteProject(id: project.id)
    }

    // MARK: - Settings search

    /// A result for a project's field opens a project (the first, if none is
    /// open); a list result goes back to the list.
    private func routeSettingsLanding(_ pending: String?) {
        guard let pending, pending.hasPrefix("projects.") else { return }
        if Self.detailAnchorIds.contains(pending) {
            if selectedProjectId == nil { selectedProjectId = sortedProjects.first?.id }
        } else {
            selectedProjectId = nil
        }
    }
}

/// The folder mark on project rows and headers.
private struct ProjectFolderTile: View {
    let theme: ThemeProtocol
    let side: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.accentColor.opacity(0.12))
                .frame(width: side, height: side)
            Image(systemName: "folder.fill")
                .font(.system(size: side * 0.42, weight: .medium))
                .foregroundColor(theme.accentColor)
        }
    }
}

// MARK: - Project page

private struct ProjectSettingsPage: View {
    let projectId: UUID
    let onBack: () -> Void
    let onDelete: () -> Void

    @Environment(\.theme) private var theme
    @ObservedObject private var projectManager = ProjectManager.shared
    @ObservedObject private var sessionsManager = ChatSessionsManager.shared
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var knowledgeManager = KnowledgeManager.shared

    @State private var name = ProjectTextDraft()
    @State private var instructions = ProjectTextDraft()
    @State private var instructionsSaveTask: Task<Void, Never>?

    var body: some View {
        if let project = projectManager.project(for: projectId) {
            VStack(spacing: 0) {
                header(project)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        generalSection(project)
                        instructionsSection
                        knowledgeSection(project)
                        folderSection(project)
                        SettingsGroup { memoryRow }
                        SettingsDestructiveZone {
                            SettingsDestructiveRow(
                                title: "Delete Project",
                                description: "Its chats are kept. Nothing on your Mac is deleted.",
                                actionTitle: "Delete",
                                anchorId: "projects.delete",
                                action: onDelete
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .settingsPageColumn()
                }
            }
            .onAppear {
                name = ProjectTextDraft(project.name)
                instructions = ProjectTextDraft(project.instructions)
            }
            .onChange(of: project.name) { name.storedChanged(to: $0) }
            .onChange(of: project.instructions) { instructions.storedChanged(to: $0) }
            .onDisappear {
                commitName()
                saveInstructions()
            }
            .task { await knowledgeManager.ensureLoaded() }
        }
    }

    // MARK: Header

    private func header(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Projects", bundle: .module)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(theme.accentColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()

            // In a narrow window the button goes under the name.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    identity(project)
                        .frame(minWidth: 0, idealWidth: 230, maxWidth: .infinity, alignment: .leading)
                    openButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    identity(project)
                    openButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .settingsPageColumn()
    }

    private func identity(_ project: Project) -> some View {
        let count = ProjectListing.activeChatCount(
            of: projectId, in: Array(sessionsManager.sessions.values))
        return HStack(spacing: 12) {
            ProjectFolderTile(theme: theme, side: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: project.name)
                    .textStyle(.title, theme: theme)
                    .foregroundColor(theme.text.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: count == 1 ? L("1 chat") : L("\(count) chats"))
                    .textStyle(.bodySmall, theme: theme)
                    .foregroundColor(theme.text.secondary)
            }
        }
    }

    private var openButton: some View {
        HeaderPrimaryButton("Open in Chat", icon: "bubble.left.and.bubble.right") {
            commitName()
            saveInstructions()
            ChatWindowManager.shared.openProject(projectId)
        }
    }

    // MARK: General

    private func generalSection(_ project: Project) -> some View {
        SettingsSection(title: "General", icon: "folder") {
            StyledSettingsTextField(
                label: "Name",
                text: $name.text,
                placeholder: "Project name",
                help: "",
                anchorId: "projects.name",
                onEditingChanged: { editing in if !editing { commitName() } }
            )
            .onSubmit(commitName)

            SettingsRow(
                title: "Default Agent",
                description: "New chats started from this project use this agent.",
                anchorId: "projects.defaultAgent"
            ) {
                agentMenu(project)
            }
        }
    }

    private func agentMenu(_ project: Project) -> some View {
        let agents = ProjectAgentOptions.agents(agentManager.agents)
        let selected = agents.first { $0.id == project.defaultAgentId }
        return Menu {
            Button {
                save { $0.defaultAgentId = nil }
            } label: {
                Text("Not set", bundle: .module)
            }
            Divider()
            ForEach(agents) { agent in
                Button {
                    save { $0.defaultAgentId = agent.id }
                } label: {
                    Text(verbatim: agent.displayName)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: selected?.displayName ?? L("Not set"))
                    .textStyle(.caption, weight: 500, theme: theme)
                    .foregroundColor(theme.text.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: theme.controlSize.compactHeight)
            .settingsControlSurface(theme)
        }
        .themedMenu()
        .fixedSize()
    }

    private func commitName() {
        guard name.isEdited else { return }
        // A project cannot be nameless: an emptied field takes the name back.
        guard let value = name.valueToSave, !value.isEmpty else {
            name = ProjectTextDraft(projectManager.project(for: projectId)?.name ?? "")
            return
        }
        save { $0.name = value }
        name.storedChanged(to: value)
    }

    // MARK: Instructions

    private var instructionsSection: some View {
        SettingsSection(title: "Instructions", icon: "list.bullet.rectangle", anchorId: "projects.instructions") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Shared context added to every chat in this project.", bundle: .module)
                    .textStyle(.footnote, theme: theme)
                    .foregroundColor(theme.text.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $instructions.text)
                    .font(.system(size: 13))
                    .foregroundColor(theme.primaryText)
                    .scrollContentBackground(.hidden)
                    .frame(height: 150)
                    .padding(6)
                    .settingsControlSurface(theme)
                    .onChange(of: instructions.text) { _ in scheduleInstructionsSave() }
            }
        }
    }

    private func scheduleInstructionsSave() {
        instructionsSaveTask?.cancel()
        guard instructions.isEdited else { return }
        instructionsSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            saveInstructions()
        }
    }

    private func saveInstructions() {
        instructionsSaveTask?.cancel()
        instructionsSaveTask = nil
        guard let value = instructions.valueToSave else { return }
        save { $0.instructions = value }
        instructions.storedChanged(to: value)
    }

    // MARK: Knowledge

    private func knowledgeSection(_ project: Project) -> some View {
        SettingsSection(title: "Knowledge", icon: "books.vertical", anchorId: "projects.knowledge") {
            Text("Collections every chat in this project can search.", bundle: .module)
                .textStyle(.footnote, theme: theme)
                .foregroundColor(theme.text.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(knowledgeManager.collections) { collection in
                Toggle(isOn: knowledgeBinding(project, collection.id)) {
                    Text(verbatim: collection.name)
                        .textStyle(.label, theme: theme)
                        .foregroundColor(theme.text.primary)
                        .lineLimit(1)
                }
                .toggleStyle(.checkbox)
            }

            HeaderSecondaryButton("New Collection", icon: "plus") {
                ManagementStateManager.shared.pendingKnowledgeCreate = .init(
                    prefillName: "\(project.name) Collection",
                    grantProjectId: project.id
                )
                ManagementStateManager.shared.selectedTab = .knowledge
            }
        }
    }

    private func knowledgeBinding(_ project: Project, _ collectionId: UUID) -> Binding<Bool> {
        Binding(
            get: { project.knowledgeCollectionIds.contains(collectionId) },
            set: { granted in
                save { project in
                    project.knowledgeCollectionIds.removeAll { $0 == collectionId }
                    if granted { project.knowledgeCollectionIds.append(collectionId) }
                }
            }
        )
    }

    // MARK: Working folder

    private func folderSection(_ project: Project) -> some View {
        let path = project.folderPath?.isEmpty == false ? project.folderPath : nil
        return SettingsSection(title: "Working Folder", icon: "folder", anchorId: "projects.workingFolder") {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    "New chats in this project open with this folder. Their agent's sandbox is turned off, since a chat uses either a folder or the sandbox.",
                    bundle: .module
                )
                .textStyle(.footnote, theme: theme)
                .foregroundColor(theme.text.tertiary)
                .fixedSize(horizontal: false, vertical: true)

                if let path {
                    Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                        .textStyle(.label, theme: theme)
                        .foregroundColor(theme.text.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }

                HStack(spacing: 8) {
                    HeaderSecondaryButton(
                        path == nil ? "Choose Folder…" : "Change", icon: "folder", action: chooseFolder)
                    if path != nil {
                        HeaderSecondaryButton("Remove folder", icon: "xmark") {
                            ProjectManager.shared.clearFolder(for: projectId)
                        }
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L("Select Working Directory")
        panel.message = L("Choose a folder new chats in this project open with")
        panel.prompt = L("Select")

        let projectId = projectId
        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                _ = await ProjectManager.shared.setFolder(url, for: projectId)
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            complete(panel.runModal())
        }
    }

    // MARK: Shared memory

    private var memoryRow: some View {
        SettingsLinkRow(
            title: "Shared Memory",
            description: "What chats in this project have learned, shared across every agent.",
            actionTitle: "Open in Memory",
            anchorId: "projects.sharedMemory"
        ) {
            ManagementStateManager.shared.pendingMemoryProjectPreview =
                MemoryNamespace.project(projectId).key
            ManagementStateManager.shared.selectedTab = .memory
        }
    }

    // MARK: Save

    /// Change the stored project (never a copy the view was built with).
    private func save(_ change: (inout Project) -> Void) {
        guard var updated = projectManager.project(for: projectId) else { return }
        let before = updated
        change(&updated)
        guard updated != before else { return }
        projectManager.update(updated)
    }
}
