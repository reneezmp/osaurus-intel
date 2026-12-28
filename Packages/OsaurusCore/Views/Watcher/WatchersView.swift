//
//  WatchersView.swift
//  osaurus
//
//  Management view for creating, editing, and viewing file system watchers.
//

import AppKit
import SwiftUI

// MARK: - Watchers View

struct WatchersView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var watcherManager = WatcherManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var isCreating = false
    @State private var editingWatcher: Watcher?
    @State private var hasAppeared = false
    @State private var successMessage: String?
    @State private var toastType: SimpleToastType = .success

    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerView
                .opacity(hasAppeared ? 1 : 0)
                .offset(y: hasAppeared ? 0 : -10)
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: hasAppeared)

            // Content
            ZStack {
                if watcherManager.watchers.isEmpty {
                    SettingsEmptyState(
                        icon: "eye.fill",
                        title: L("Create Your First Watcher"),
                        subtitle: L("Monitor folders for changes and trigger work tasks automatically."),
                        examples: [
                            .init(
                                icon: "arrow.down.circle",
                                title: L("Downloads Organizer"),
                                description: "Auto-sort files into folders by type"
                            ),
                            .init(
                                icon: "camera",
                                title: L("Screenshot Manager"),
                                description: "Rename and organize screenshots"
                            ),
                            .init(
                                icon: "externaldrive.connected.to.line.below",
                                title: L("Dropbox Automation"),
                                description: "Process shared files on change"
                            ),
                        ],
                        primaryAction: .init(title: "Create Watcher", icon: "plus", handler: { isCreating = true }),
                        hasAppeared: hasAppeared
                    )
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(minimum: 300), spacing: 20),
                                GridItem(.flexible(minimum: 300), spacing: 20),
                            ],
                            spacing: 20
                        ) {
                            ForEach(Array(watcherManager.watchers.enumerated()), id: \.element.id) {
                                index,
                                watcher in
                                WatcherCard(
                                    watcher: watcher,
                                    isRunning: watcherManager.isRunning(watcher.id),
                                    animationDelay: Double(index) * 0.05,
                                    hasAppeared: hasAppeared,
                                    onToggle: { enabled in
                                        watcherManager.setEnabled(watcher.id, enabled: enabled)
                                    },
                                    onRunNow: {
                                        guard Agent.canRunAutomations(watcher.agentId) else {
                                            showNeedsAgent(watcher.name)
                                            return
                                        }
                                        watcherManager.runNow(watcher.id)
                                        showSuccess("Triggered \"\(watcher.name)\"")
                                    },
                                    onEdit: {
                                        editingWatcher = watcher
                                    },
                                    onDelete: {
                                        watcherManager.delete(id: watcher.id)
                                        showSuccess("Deleted \"\(watcher.name)\"")
                                    }
                                )
                            }
                        }
                        .padding(24)
                        .settingsPageColumn()
                    }
                    .opacity(hasAppeared ? 1 : 0)
                }

                // Success toast
                if let message = successMessage {
                    VStack {
                        Spacer()
                        ThemedToastView(message, type: toastType)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .padding(.bottom, 20)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .sheet(isPresented: $isCreating) {
            WatcherEditorSheet(
                mode: .create,
                onSave: { watcher in
                    watcherManager.create(
                        name: watcher.name,
                        instructions: watcher.instructions,
                        agentId: watcher.agentId,
                        parameters: watcher.parameters,
                        watchPath: watcher.watchPath,
                        watchBookmark: watcher.watchBookmark,
                        isEnabled: watcher.isEnabled,
                        recursive: watcher.recursive,
                        responsiveness: watcher.responsiveness
                    )
                    isCreating = false
                    showSuccess("Created \"\(watcher.name)\"")
                },
                onCancel: {
                    isCreating = false
                }
            )
            .intelSheetChrome()
        }
        .sheet(item: $editingWatcher) { watcher in
            WatcherEditorSheet(
                mode: .edit(watcher),
                onSave: { updated in
                    watcherManager.update(updated)
                    editingWatcher = nil
                    showSuccess("Updated \"\(updated.name)\"")
                },
                onCancel: {
                    editingWatcher = nil
                }
            )
            .intelSheetChrome()
        }
        .onAppear {
            watcherManager.refresh()
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) {
                hasAppeared = true
            }
        }
    }

    // MARK: - Header

    private var headerView: some View {
        ManagerHeaderWithActions(
            title: L("Watchers"),
            subtitle: L("Monitor folders for changes and trigger work tasks automatically"),
            count: watcherManager.watchers.isEmpty ? nil : watcherManager.watchers.count
        ) {
            HeaderIconButton("arrow.clockwise", help: "Refresh watchers") {
                watcherManager.refresh()
            }
            HeaderPrimaryButton("Create Watcher", icon: "plus") {
                isCreating = true
            }
        }
    }

    // MARK: - Success Toast

    /// Said when "Run Now" can't run: an automation needs an agent.
    private func showNeedsAgent(_ name: String) {
        showSuccess(String(format: L("\"%@\" can't run yet. Edit it and choose an agent."), name), type: .warning)
    }

    private func showSuccess(_ message: String, type: SimpleToastType = .success) {
        toastType = type
        withAnimation(theme.springAnimation()) {
            successMessage = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation(theme.animationQuick()) {
                successMessage = nil
            }
        }
    }
}

// MARK: - Watcher Card

private struct WatcherCard: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared

    let watcher: Watcher
    let isRunning: Bool
    let animationDelay: Double
    let hasAppeared: Bool
    let onToggle: (Bool) -> Void
    let onRunNow: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var agent: Agent? {
        guard let agentId = watcher.agentId else { return nil }
        return agentManager.agent(for: agentId)
    }

    private var watcherColor: Color {
        let hue = StableHue.hue(for: watcher.name)
        return Color(hue: hue, saturation: 0.6, brightness: 0.8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        if isRunning {
                            Circle()
                                .fill(theme.accentColor.opacity(0.2))
                            ProgressView()
                                .scaleEffect(0.5)
                        } else {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [watcherColor.opacity(0.15), watcherColor.opacity(0.05)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )

                            Circle()
                                .strokeBorder(watcherColor.opacity(0.4), lineWidth: 2)

                            Text(watcher.name.prefix(1).uppercased())
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundColor(watcherColor)
                        }
                    }
                    .frame(width: 36, height: 36)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(watcher.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                                .lineLimit(1)

                            statusBadge
                        }

                        Text(watcher.displayWatchPath)
                            .font(.system(size: 11))
                            .foregroundColor(theme.secondaryText)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                }

                // Instructions excerpt
                if !watcher.instructions.isEmpty {
                    Text(watcher.instructions)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)

                compactStats

                AgentWatcherActionMenu(
                    watcher: watcher,
                    isRunning: isRunning,
                    onEdit: onEdit,
                    onRunNow: onRunNow,
                    onToggle: onToggle,
                    onDelete: onDelete
                )
            }
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(cardBackground)
            .overlay(hoverGradient)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(cardBorder)
            .shadow(
                color: isRunning
                    ? theme.accentColor.opacity(0.15) : Color.black.opacity(isHovered ? 0.08 : 0.04),
                radius: isHovered ? 10 : 5,
                x: 0,
                y: isHovered ? 3 : 2
            )
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Edit \(watcher.name)")
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovered)
        .opacity(hasAppeared ? 1 : 0)
        .offset(y: hasAppeared ? 0 : 20)
        .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(animationDelay), value: hasAppeared)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
    }

    // MARK: - Card Background

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(theme.cardBackground)
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(
                isHovered
                    ? watcherColor.opacity(0.25)
                    : (isRunning ? theme.accentColor.opacity(0.3) : theme.cardBorder),
                lineWidth: isRunning || isHovered ? 1.5 : 1
            )
    }

    private var hoverGradient: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(
                LinearGradient(
                    colors: [
                        watcherColor.opacity(isHovered ? 0.06 : 0),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    // MARK: - Status Badge

    @ViewBuilder
    private var statusBadge: some View {
        if isRunning {
            badgeLabel("Running", color: theme.accentColor)
        } else if !Agent.canRunAutomations(watcher.agentId) {
            badgeLabel("Needs an agent", color: theme.warningColor)
        } else if watcher.isEnabled {
            badgeLabel("Watching", color: theme.successColor)
        } else {
            badgeLabel("Paused", color: .orange)
        }
    }

    private func badgeLabel(_ text: String, color: Color) -> some View {
        Text(LocalizedStringKey(text), bundle: .module)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.12)))
    }

    // MARK: - Compact Stats

    @ViewBuilder
    private var compactStats: some View {
        HStack(spacing: 0) {
            statItem(icon: "bolt.fill", text: "Work")
            statDot

            statItem(
                icon: "folder.fill",
                text: watcher.recursive ? "Recursive" : "Shallow"
            )

            if let lastTriggered = watcher.lastTriggeredAt {
                statDot
                statItem(icon: "clock", text: relativeTimeString(for: lastTriggered))
            }

            if let agentName = agent?.name, agent?.isBuiltIn == false {
                statDot
                statItem(icon: "person.fill", text: agentName)
            }

            Spacer(minLength: 0)
        }
    }

    private func statItem(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .medium))
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .foregroundColor(theme.tertiaryText)
    }

    private var statDot: some View {
        Circle()
            .fill(theme.tertiaryText.opacity(0.4))
            .frame(width: 3, height: 3)
            .padding(.horizontal, 8)
    }

    private func relativeTimeString(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Watcher Editor Sheet

struct WatcherEditorSheet: View {
    enum Mode {
        case create
        case edit(Watcher)
    }

    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared

    let mode: Mode
    let onSave: (Watcher) -> Void
    let onCancel: () -> Void
    var initialAgentId: UUID? = nil

    @State private var name = ""
    @State private var instructions = ""
    @State private var selectedAgentId: UUID?
    @State private var isEnabled = true
    @State private var recursive = false
    @State private var responsiveness: Responsiveness = .balanced
    @State private var selectedWatchPath: String?
    @State private var selectedWatchBookmark: Data?
    @State private var hasAppeared = false

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var existingId: UUID? {
        if case .edit(let watcher) = mode { return watcher.id }
        return nil
    }

    private var existingCreatedAt: Date? {
        if case .edit(let watcher) = mode { return watcher.createdAt }
        return nil
    }

    private var existingLastTriggeredAt: Date? {
        if case .edit(let watcher) = mode { return watcher.lastTriggeredAt }
        return nil
    }

    private var existingLastChatSessionId: UUID? {
        if case .edit(let watcher) = mode { return watcher.lastChatSessionId }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    watcherNameField
                    watchedFolderSection
                    instructionsSection
                    agentSection
                    monitoringSection
                }
                .padding(24)
            }

            footerView
        }
        .frame(width: 580, height: 640)
        .background(theme.primaryBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(theme.primaryBorder.opacity(0.5), lineWidth: 1)
        )
        .opacity(hasAppeared ? 1 : 0)
        .scaleEffect(hasAppeared ? 1 : 0.95)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: hasAppeared)
        .onAppear {
            if case .edit(let watcher) = mode {
                loadWatcher(watcher)
            } else if let agentId = initialAgentId {
                selectedAgentId = agentId
            } else {
                let own = agentManager.agents.filter { !$0.isBuiltIn }
                if own.count == 1 { selectedAgentId = own[0].id }
            }
            withAnimation {
                hasAppeared = true
            }
        }
    }

    // MARK: - Header

    private var headerView: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                theme.accentColor.opacity(0.2),
                                theme.accentColor.opacity(0.05),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: isEditing ? "pencil.circle.fill" : "eye.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                theme.accentColor,
                                theme.accentColor.opacity(0.7),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(isEditing ? "Edit Watcher" : "Create Watcher")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(theme.primaryText)

                Text(
                    isEditing
                        ? "Modify your file system watcher" : "Set up a folder monitor"
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
            }

            Spacer()

            Toggle("", isOn: $isEnabled)
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                .controlSize(.small)
                .labelsHidden()

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(theme.tertiaryBackground)
                    )
            }
            .buttonStyle(PlainButtonStyle())
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background(
            theme.secondaryBackground
                .overlay(
                    LinearGradient(
                        colors: [
                            theme.accentColor.opacity(0.03),
                            Color.clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
    }

    // MARK: - Watcher Name Field

    private var watcherNameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Name", bundle: .module)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.secondaryText)

            WatcherTextField(
                placeholder: "e.g., Downloads Organizer",
                text: $name,
                icon: "textformat"
            )
        }
    }

    // MARK: - Watched Folder Section

    private var hasWatchFolder: Bool { selectedWatchPath != nil }

    private var watchedFolderSection: some View {
        WatcherEditorSection(title: "Watched Folder", icon: "folder.badge.gearshape") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(
                                hasWatchFolder
                                    ? theme.accentColor.opacity(0.1) : theme.tertiaryBackground
                            )
                        Image(
                            systemName: hasWatchFolder
                                ? "folder.fill" : "folder.badge.questionmark"
                        )
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(
                            hasWatchFolder ? theme.accentColor : theme.tertiaryText
                        )
                    }
                    .frame(width: 36, height: 36)

                    if let path = selectedWatchPath {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(theme.primaryText)
                                .lineLimit(1)
                            Text(path)
                                .font(.system(size: 10))
                                .foregroundColor(theme.tertiaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else {
                        Text("No folder selected", bundle: .module)
                            .font(.system(size: 13))
                            .foregroundColor(theme.placeholderText)
                    }

                    Spacer()

                    if hasWatchFolder {
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) {
                                selectedWatchPath = nil
                                selectedWatchBookmark = nil
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundColor(theme.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: selectWatchFolder) {
                        Text("Browse", bundle: .module)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.accentColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(theme.accentColor.opacity(0.1))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .settingsControlSurface(theme)

                Text("The AI will be triggered when files in this folder change.", bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
        }
    }

    private func selectWatchFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L("Select Folder to Watch")
        panel.prompt = L("Select")

        guard panel.runModal() == .OK, let url = panel.url else { return }

        #if OSAURUS_INTEL
        // M13 follow-up (Renée 2026-06-04): the Intel app is not sandboxed, so
        // `.withSecurityScope` bookmark creation throws (same bug fixed for the
        // chat + schedule folder pickers). WatcherManager already watches by raw
        // path (`resolveWatchPath` falls back to `watchPath` when the bookmark
        // is nil; FSEvents uses `URL(fileURLWithPath:)`), and the on-change
        // dispatch carries `folderPath` which ExecutionContext attaches directly
        // on Intel — so a nil bookmark is fully functional here.
        withAnimation(.easeOut(duration: 0.2)) {
            selectedWatchPath = url.path
            selectedWatchBookmark = nil
        }
        #else
        do {
            let bookmark = try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            withAnimation(.easeOut(duration: 0.2)) {
                selectedWatchPath = url.path
                selectedWatchBookmark = bookmark
            }
        } catch {
            print("[WatcherEditor] Failed to create watch bookmark: \(error)")
        }
        #endif
    }

    // MARK: - Instructions Section

    private var instructionsSection: some View {
        WatcherEditorSection(title: "Instructions", icon: "text.alignleft") {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if instructions.isEmpty {
                        Text(
                            "What should the AI do when changes are detected?",
                            bundle: .module
                        )
                        .font(.system(size: 13))
                        .foregroundColor(theme.placeholderText)
                        .padding(.top, 12)
                        .padding(.leading, 16)
                        .allowsHitTesting(false)
                    }

                    TextEditor(text: $instructions)
                        .font(.system(size: 13))
                        .foregroundColor(theme.primaryText)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 100, maxHeight: 150)
                        .padding(12)
                }
                .settingsControlSurface(theme)

                Text(
                    "The AI will receive these instructions along with a list of changed files.",
                    bundle: .module
                )
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
            }
        }
    }

    // MARK: - Monitoring Section

    private var monitoringSection: some View {
        WatcherEditorSection(title: "Monitoring", icon: "gear") {
            VStack(alignment: .leading, spacing: 14) {
                // Recursive toggle (compact inline)
                HStack(spacing: 8) {
                    Image(
                        systemName: recursive
                            ? "arrow.triangle.2.circlepath" : "arrow.right"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(
                        recursive ? theme.accentColor : theme.tertiaryText
                    )
                    .frame(width: 16)

                    Text("Recursive monitoring", bundle: .module)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)

                    Spacer()

                    Toggle("", isOn: $recursive)
                        .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                        .controlSize(.small)
                        .labelsHidden()
                }

                // Responsiveness picker
                VStack(alignment: .leading, spacing: 8) {
                    Text("Responsiveness", bundle: .module)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.secondaryText)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 78), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(Responsiveness.allCases, id: \.self) { level in
                            Button(level.displayName) {
                                responsiveness = level
                            }
                            .buttonStyle(WatcherResponsivenessButtonStyle(
                                isSelected: responsiveness == level
                            ))
                            .accessibilityLabel(level.displayName)
                            .accessibilityValue(
                                responsiveness == level ? "Selected" : "Not selected"
                            )
                        }
                    }

                    Text(responsiveness.displayDescription)
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                        .animation(.easeOut(duration: 0.15), value: responsiveness)
                }
            }
        }
    }

    // MARK: - Agent Section

    private var agentSection: some View {
        WatcherEditorSection(title: "Agent", icon: "person.circle.fill") {
            VStack(alignment: .leading, spacing: 8) {
                WatcherAgentPicker(
                    selectedAgentId: $selectedAgentId,
                    agents: agentManager.agents.filter { !$0.isBuiltIn }
                )
                .frame(maxWidth: .infinity)

                if !Agent.canRunAutomations(selectedAgentId) {
                    Text(
                        agentManager.agents.contains { !$0.isBuiltIn }
                            ? L("Schedules and watchers run with an agent you created. Choose one to save.")
                            : L("Schedules and watchers need an agent you created. Create one in Settings, Agents.")
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.warningColor)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("The agent determines the AI's behavior and available tools.", bundle: .module)
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Footer

    private var footerView: some View {
        HStack(spacing: 12) {
            // Says why Save is off; the agent section can be out of sight.
            if !Agent.canRunAutomations(selectedAgentId) {
                Text(L("Choose an agent"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.warningColor)
            }
            Spacer()

            Button(action: onCancel) { Text("Cancel", bundle: .module) }
                .buttonStyle(WatcherSecondaryButtonStyle())

            Button(isEditing ? "Save Changes" : "Create Watcher") {
                saveWatcher()
            }
            .buttonStyle(WatcherPrimaryButtonStyle())
            .disabled(
                name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || selectedWatchPath == nil
                    || !Agent.canRunAutomations(selectedAgentId)
            )
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(
            theme.secondaryBackground
                .overlay(
                    Rectangle()
                        .fill(theme.primaryBorder)
                        .frame(height: 1),
                    alignment: .top
                )
        )
    }

    // MARK: - Helpers

    private func loadWatcher(_ watcher: Watcher) {
        name = watcher.name
        instructions = watcher.instructions
        selectedAgentId = watcher.agentId
        isEnabled = watcher.isEnabled
        recursive = watcher.recursive
        responsiveness = watcher.responsiveness
        selectedWatchPath = watcher.watchPath
        selectedWatchBookmark = watcher.watchBookmark
    }

    private func saveWatcher() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedInstructions.isEmpty, selectedWatchPath != nil,
            Agent.canRunAutomations(selectedAgentId)
        else {
            return
        }

        let watcher = Watcher(
            id: existingId ?? UUID(),
            name: trimmedName,
            instructions: trimmedInstructions,
            agentId: selectedAgentId,
            watchPath: selectedWatchPath,
            watchBookmark: selectedWatchBookmark,
            isEnabled: isEnabled,
            recursive: recursive,
            responsiveness: responsiveness,
            lastTriggeredAt: existingLastTriggeredAt,
            lastChatSessionId: existingLastChatSessionId,
            createdAt: existingCreatedAt ?? Date(),
            updatedAt: Date()
        )

        onSave(watcher)
    }
}

// MARK: - Responsiveness Button

/// Ventura renders menu-backed `Picker` labels through the system control
/// appearance, which can lose contrast under custom themes. These plain SwiftUI
/// buttons keep every monitoring mode visible before it is selected.
private struct WatcherResponsivenessButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(isSelected ? theme.primaryBackground : theme.primaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        isSelected
                            ? theme.accentColor.opacity(configuration.isPressed ? 0.78 : 1)
                            : theme.tertiaryBackground
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isSelected ? theme.accentColor : theme.inputBorder,
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
    }
}

// MARK: - Editor Section

private struct WatcherEditorSection<Content: View>: View {
    @Environment(\.theme) private var theme

    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        SettingsTitledCard(theme: theme, title: title, content: content)
    }
}

// MARK: - Text Field

private struct WatcherTextField: View {
    @Environment(\.theme) private var theme

    let placeholder: String
    @Binding var text: String
    let icon: String?

    @State private var isFocused = false

    var body: some View {
        HStack(spacing: 10) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(
                        isFocused ? theme.accentColor : theme.tertiaryText
                    )
                    .frame(width: 16)
            }

            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 13))
                        .foregroundColor(theme.placeholderText)
                        .allowsHitTesting(false)
                }

                TextField(
                    "",
                    text: $text,
                    onEditingChanged: { editing in
                        withAnimation(.easeOut(duration: 0.15)) {
                            isFocused = editing
                        }
                    }
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(theme.primaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(
                            isFocused
                                ? theme.accentColor.opacity(0.5)
                                : theme.inputBorder,
                            lineWidth: isFocused ? 1.5 : 1
                        )
                )
        )
    }
}

// MARK: - Agent Picker

private struct WatcherAgentPicker: View {
    @Environment(\.theme) private var theme
    @Binding var selectedAgentId: UUID?
    let agents: [Agent]

    @State private var isHovering = false
    @State private var showingPopover = false

    private var selectedAgent: Agent? {
        if let id = selectedAgentId {
            return agents.first(where: { $0.id == id })
        }
        return nil
    }

    private var selectedAgentName: String {
        selectedAgent?.name ?? L("Choose an agent")
    }

    private func agentColor(for name: String) -> Color {
        let hue = StableHue.hue(for: name)
        return Color(hue: hue, saturation: 0.6, brightness: 0.8)
    }

    var body: some View {
        Button(action: { showingPopover.toggle() }) {
            HStack(spacing: 12) {
                Circle()
                    .fill(agentColor(for: selectedAgentName).opacity(0.2))
                    .frame(width: 32, height: 32)
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(agentColor(for: selectedAgentName))
                    )

                Text(selectedAgentName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                Spacer(minLength: 0)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                isHovering || showingPopover
                                    ? theme.accentColor.opacity(0.5)
                                    : theme.inputBorder,
                                lineWidth: isHovering || showingPopover ? 1.5 : 1
                            )
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                // No "Default" row: a watcher never runs with the built-in agent.
                if !agents.isEmpty {
                    ForEach(agents, id: \.id) { agent in
                        WatcherAgentOptionRow(
                            agent: agent,
                            isSelected: selectedAgentId == agent.id,
                            action: {
                                selectedAgentId = agent.id
                                showingPopover = false
                            }
                        )
                    }
                }
            }
            .padding(8)
            .frame(minWidth: 320)
            .background(theme.cardBackground)
        }
    }
}

private struct WatcherAgentOptionRow: View {
    @Environment(\.theme) private var theme

    let agent: Agent
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var displayName: String {
        agent.name
    }

    private var displayDescription: String {
        agent.description
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)

                    if !displayDescription.isEmpty {
                        Text(displayDescription)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovering ? theme.tertiaryBackground : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Button Styles

private struct WatcherPrimaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(theme.action.primary.default.foreground)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.action.primary.default.background)
            )
            .opacity(configuration.isPressed ? 0.8 : 1.0)
    }
}

private struct WatcherSecondaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(theme.primaryText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.tertiaryBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(theme.inputBorder, lineWidth: 1)
                    )
            )
            .opacity(configuration.isPressed ? 0.8 : 1.0)
    }
}

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        WatchersView()
    }
#endif
