import AppKit
import OsaurusRepository
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared Helpers

// `fileprivate` to avoid a module-scope redeclaration clash with the
// `agentColorFor` in `ChatEmptyState.swift`. Both become visible in the
// same Intel module once AgentsView is un-body-swapped (M11 Phase
// 11.A.4); scoping this one to the file keeps them from colliding while
// preserving identical behavior. Upstream ships it internal, but the
// clash is Intel-specific (the Intel build compiles a different file
// set into one module).
func agentColorFor(_ name: String) -> Color {
    // Stable across launches (`hashValue` is randomised per process).
    return Color(hue: StableHue.hue(for: name), saturation: 0.6, brightness: 0.8)
}

private func formatModelName(_ model: String) -> String {
    if let last = model.split(separator: "/").last {
        return String(last)
    }
    return model
}

// MARK: - Agents View

struct AgentsView: View {
    /// Shared spring used for grid ↔ detail navigation. Centralized so the
    /// transition feels identical whether the user opens a local agent, a
    /// remote agent, or a freshly-duplicated one.
    fileprivate static let navTransition = Animation.spring(response: 0.35, dampingFraction: 0.85)

    /// Two-column grid layout reused by the main agent grid and the
    /// "Paired Remote Agents" section in the empty state.
    fileprivate static let gridColumns: [GridItem] = [
        GridItem(.flexible(minimum: 300), spacing: 20),
        GridItem(.flexible(minimum: 300), spacing: 20),
    ]

    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var remoteAgentManager = RemoteAgentManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    /// One-shot deep-link target: when set on construction (e.g. from the chat
    /// header's gear button), the matching local agent is opened in detail
    /// view as soon as the tab appears. Consumed exactly once via
    /// `consumedDeeplinkAgentId` so subsequent navigation back to the grid
    /// doesn't re-fire the auto-select.
    let deeplinkAgentId: UUID?

    /// Settings-search landing target; Advanced-tab anchors open an agent (#3697).
    @Environment(\.settingsLandingPending) private var settingsLandingPending

    @State private var selectedAgent: Agent?
    @State private var selectedRemoteAgentId: UUID?
    @State private var isCreating = false
    @State private var isReordering = false
    /// Agent Templates gallery sheet (W-agent-templates).
    @State private var isShowingTemplates = false
    @State private var isShowingBundleImport = false
    @State private var hasAppeared = false
    @State private var successMessage: String?
    @State private var sandboxCleanupNotice: SandboxCleanupNotice?
    @State private var consumedDeeplinkAgentId: UUID?
    /// What the Set Up Agent wizard is working on: a saved agent (Run
    /// Setup, first-open prompt) or a template draft (Use Template).
    /// Upstream #3172.
    @State private var setupSubject: AgentSetupSubject?
    @ObservedObject private var setupState = SetupStateStore.shared
    @ObservedObject private var managementState = ManagementStateManager.shared

    init(deeplinkAgentId: UUID? = nil) {
        self.deeplinkAgentId = deeplinkAgentId
    }

    private var customAgents: [Agent] {
        agentManager.agents.filter { !$0.isBuiltIn }
    }

    private var remoteAgents: [RemoteAgent] {
        remoteAgentManager.remoteAgents
    }

    /// Token fingerprinting the visible cell set. Drives `gridDiffAnimation`
    /// so SwiftUI snapshot-diffs the grid when agents are added/removed.
    private var gridChangeToken: String {
        let local = customAgents.map { $0.id.uuidString }.joined(separator: ",")
        let remote = remoteAgents.map { $0.id.uuidString }.joined(separator: ",")
        return "\(local)|\(remote)"
    }

    var body: some View {
        ZStack {
            if selectedAgent == nil && selectedRemoteAgentId == nil {
                gridContent
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }

            if let agent = selectedAgent {
                // `.id(agent.id)` below makes SwiftUI tear down + recreate the
                // detail view when the user switches agents, so all editable
                // state reloads via onAppear without manual onChange wiring.
                AgentDetailView(
                    agent: agent,
                    onBack: {
                        withAnimation(Self.navTransition) { selectedAgent = nil }
                    },
                    onDelete: { p in
                        withAnimation(Self.navTransition) { selectedAgent = nil }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            deleteAgent(p)
                        }
                    },
                    onSwitchAgent: { newAgent in selectedAgent = newAgent },
                    showSuccess: showSuccess
                )
                .id(agent.id)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if let remoteId = selectedRemoteAgentId {
                RemoteAgentDetailView(
                    remoteId: remoteId,
                    onBack: {
                        withAnimation(Self.navTransition) { selectedRemoteAgentId = nil }
                    },
                    onRemoved: {
                        withAnimation(Self.navTransition) { selectedRemoteAgentId = nil }
                        showSuccess("Removed remote agent")
                    },
                    onChat: { _ in ChatWindowManager.shared.toggleLastFocused() }
                )
                .id(remoteId)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if let message = successMessage {
                VStack {
                    Spacer()
                    ThemedToastView(message, type: .success)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, 20)
                }
                .zIndex(100)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .onReceive(ManagementStateManager.shared.$pendingCreateAgent) { pending in
            // Deep-link from the chat navigator's New Agent button: land
            // straight in the Create Agent sheet. One-shot. Upstream.
            guard pending else { return }
            ManagementStateManager.shared.pendingCreateAgent = false
            withAnimation(Self.navTransition) {
                selectedAgent = nil
            }
            isCreating = true
        }
        .sheet(isPresented: $isCreating) {
            AgentEditorSheet(
                onSave: { agent in
                    agentManager.add(agent)
                    isCreating = false
                    showSuccess("Created \"\(agent.name)\"")
                },
                onCancel: {
                    isCreating = false
                }
            )
            .intelSheetChrome()
        }
        .sheet(isPresented: $isShowingTemplates) {
            AgentTemplatesGalleryView(
                onClose: { isShowingTemplates = false },
                onUse: { template in
                    // One sheet at a time: close the gallery, then open the
                    // wizard on a draft (nothing is saved until Create Agent).
                    isShowingTemplates = false
                    DispatchQueue.main.async { useTemplate(template) }
                }
            )
            .intelSheetChrome()
        }
        .sheet(item: $setupSubject) { subject in
            AgentSetupWizardView(
                subject: subject,
                onClose: { setupSubject = nil },
                onFinished: { agent in
                    if subject.isDraft {
                        showSuccess("Created \"\(agent.name)\"")
                    }
                }
            )
            .intelSheetChrome()
        }
        .onReceive(managementState.$pendingAgentSetupId) { pending in
            guard let pending else { return }
            managementState.pendingAgentSetupId = nil
            withAnimation(Self.navTransition) { selectedAgent = nil }
            setupSubject = .saved(pending)
        }
        .onReceive(managementState.$pendingSetupSubject) { _ in
            resumeParkedSetupIfNeeded()
        }
        .sheet(isPresented: $isShowingBundleImport) {
            BundleImportSheet(onClose: { isShowingBundleImport = false })
                .intelSheetChrome()
        }
        .sheet(isPresented: $isReordering) {
            AgentReorderSheet()
                .intelSheetChrome()
        }
        .themedAlert(
            sandboxCleanupNotice?.title ?? "Sandbox Cleanup",
            isPresented: Binding(
                get: { sandboxCleanupNotice != nil },
                set: { newValue in
                    if !newValue { sandboxCleanupNotice = nil }
                }
            ),
            message: sandboxCleanupNotice?.message,
            primaryButton: .primary("OK") { sandboxCleanupNotice = nil }
        )
        .onAppear {
            agentManager.refresh()
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) {
                hasAppeared = true
            }
            consumeDeeplinkIfPossible()
            routeSettingsLanding(settingsLandingPending)
            // The wizard parks itself here when it sends the user to another
            // tab. Coming back rebuilds this view, so the publisher has
            // already fired by now and the value has to be read directly.
            resumeParkedSetupIfNeeded()
        }
        .onChange(of: settingsLandingPending) { pending in
            routeSettingsLanding(pending)
        }
        .onChange(of: selectedAgent?.id) { id in
            ManagementStateManager.shared.openAgentId = id
        }
        .onChange(of: agentManager.agents) { _ in
            // Agent list may load asynchronously after the view appears.
            consumeDeeplinkIfPossible()
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentDetailDeeplink)) { note in
            // Notification-tap deep-link router (spec §3.3). Resolves
            // the target agent and surfaces it; `AgentDetailView`
            // observes the same notification to flip its inner tab
            // selection so this view stays single-purpose.
            guard let info = note.userInfo,
                let agentId = info["agentId"] as? UUID,
                let target = agentManager.agents.first(where: { $0.id == agentId })
            else { return }
            withAnimation(Self.navTransition) {
                selectedRemoteAgentId = nil
                selectedAgent = target
            }
        }
    }

    // MARK: - Setup wizard

    /// Use Template: open the setup wizard on an UNSAVED draft. The agent is
    /// created only when the wizard's Create Agent passes the readiness
    /// check, so a template this Mac cannot honour never yields a broken
    /// agent. The template's requested model stays on the draft even when it
    /// is missing, so the Model step can show it instead of silently falling
    /// back; a `preferred` policy makes that step advisory. Upstream #3172.
    private func useTemplate(_ template: AgentTemplate) {
        var entry = template.resolvedEntry()
        if case .available = template.modelResolution() {} else if let requested = template.agent.model.valueOrNil {
            entry.model = .value(requested)
        }
        var draft = ConfigApplier.draftAgent(from: entry).agent
        // Keep the author's folder as a hint so the Working Folder step shows
        // when this Mac cannot read it.
        if let hint = entry.workingFolder.valueOrNil, draft.workingFolderPath == nil {
            draft.workingFolderPath = (hint as NSString).expandingTildeInPath
        }
        if let actions = template.quickActions { draft.chatQuickActions = actions }
        // Lets the setup check find the template's MCP servers and plugins,
        // which add no tool names to the draft when missing here.
        draft.sourceTemplateName = template.name
        draft.sourceTemplateID = template.id
        setupSubject = .draft(draft, template: template)
    }

    /// Reopen a wizard that stepped aside for another tab, with whatever
    /// the user had already filled in.
    private func resumeParkedSetupIfNeeded() {
        guard case .agent(let parked)? = managementState.pendingSetupSubject else { return }
        managementState.pendingSetupSubject = nil
        withAnimation(Self.navTransition) { selectedAgent = nil }
        setupSubject = parked
    }

    // MARK: - Grid Content

    private var gridContent: some View {
        VStack(spacing: 0) {
            headerView
                .opacity(hasAppeared ? 1 : 0)
                .offset(y: hasAppeared ? 0 : -10)
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: hasAppeared)

            // First-agent onboarding stays reachable as long as the user has no
            // *local* agents — even if they've already paired a remote agent.
            // That way the "Create Your First Agent" CTA never silently
            // disappears just because someone else's agent is sitting in the
            // grid. When both lists exist, we fall through to the normal grid.
            if customAgents.isEmpty {
                ScrollView {
                    VStack(spacing: 24) {
                        SettingsEmptyState(
                            icon: "theatermasks.fill",
                            title: L("Create Your First Agent"),
                            subtitle: L("Custom AI assistants with unique prompts, tools, and styles."),
                            examples: [
                                .init(
                                    icon: "calendar",
                                    title: L("Daily Planner"),
                                    description: L("Manage your schedule")
                                ),
                                .init(
                                    icon: "message.fill",
                                    title: L("Message Assistant"),
                                    description: L("Draft and send texts")
                                ),
                                .init(icon: "map.fill", title: L("Local Guide"), description: L("Find places nearby")),
                            ],
                            primaryAction: .init(
                                title: L("Create Agent"),
                                icon: "plus",
                                handler: { isCreating = true }
                            ),
                            hasAppeared: hasAppeared
                        )

                        if !remoteAgents.isEmpty {
                            remoteAgentsSection
                                .padding(.horizontal, 24)
                                .padding(.bottom, 24)
                        }
                    }
                }
                .opacity(hasAppeared ? 1 : 0)
            } else {
                ScrollView {
                    LazyVGrid(columns: Self.gridColumns, spacing: 20) {
                        ForEach(Array(customAgents.enumerated()), id: \.element.id) { index, agent in
                            AgentCard(
                                agent: agent,
                                isActive: agentManager.activeAgentId == agent.id,
                                animationDelay: Double(index) * 0.05,
                                hasAppeared: hasAppeared,
                                onSelect: {
                                    withAnimation(Self.navTransition) { selectedAgent = agent }
                                },
                                onDuplicate: { duplicateAgent(agent) },
                                needsSetup: setupState.needsSetup(agent.id),
                                onRunSetup: { setupSubject = .saved(agent.id) },
                                onDelete: { deleteAgent(agent) }
                            )
                            .gridDiffCell()
                        }

                        // Remote (paired) agents follow local ones with their own
                        // "Remote" treatment. Tap → RemoteAgentDetailView; the
                        // underlying chat plumbing lives in RemoteProviderManager
                        // (created at pair time) so the chat window already lists
                        // this agent in its picker.
                        ForEach(Array(remoteAgents.enumerated()), id: \.element.id) { index, remote in
                            remoteCardCell(remote: remote, indexInGrid: customAgents.count + index)
                                .gridDiffCell()
                        }
                    }
                    .padding(24)
                    .gridDiffAnimation(token: gridChangeToken)
                }
                .opacity(hasAppeared ? 1 : 0)
            }
        }
    }

    /// Standalone "Paired Remote Agents" group rendered below the empty-state
    /// CTA when the user has zero local agents but does have remotes paired.
    /// Keeps remotes discoverable without obscuring the create-first-agent
    /// onboarding above.
    private var remoteAgentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
                AgentSheetSectionLabel("Paired Remote Agents")
                Spacer()
            }

            LazyVGrid(columns: Self.gridColumns, spacing: 20) {
                ForEach(Array(remoteAgents.enumerated()), id: \.element.id) { index, remote in
                    remoteCardCell(remote: remote, indexInGrid: index)
                        .gridDiffCell()
                }
            }
            .gridDiffAnimation(token: gridChangeToken)
        }
    }

    /// Single source of truth for how a `RemoteAgentCard` is wired in either
    /// the main grid or the standalone remote section.
    private func remoteCardCell(remote: RemoteAgent, indexInGrid: Int) -> some View {
        RemoteAgentCard(
            remote: remote,
            animationDelay: Double(indexInGrid) * 0.05,
            hasAppeared: hasAppeared,
            onSelect: {
                withAnimation(Self.navTransition) { selectedRemoteAgentId = remote.id }
            },
            onChat: { ChatWindowManager.shared.toggleLastFocused() },
            onRemove: {
                _ = remoteAgentManager.remove(id: remote.id)
                showSuccess("Removed remote agent")
            }
        )
    }

    // MARK: - Header

    private var headerView: some View {
        let totalCount = customAgents.count + remoteAgents.count
        return ManagerHeaderWithActions(
            title: L("Agents"),
            subtitle: L("Create custom assistant personalities with unique behaviors"),
            count: totalCount == 0 ? nil : totalCount
        ) {
            HeaderIconButton("arrow.clockwise", help: "Refresh agents") {
                agentManager.refresh()
            }
            if !customAgents.isEmpty {
                HeaderIconButton("list.bullet.indent", help: "Reorder agents") {
                    isReordering = true
                }
            }
            HeaderSecondaryButton(L("Templates"), icon: "square.on.square.dashed") {
                isShowingTemplates = true
            }
            HeaderSecondaryButton(L("Bundles"), icon: "shippingbox") {
                isShowingBundleImport = true
            }
            HeaderPrimaryButton("Create Agent", icon: "plus") {
                isCreating = true
            }
        }
    }

    // MARK: - Success Toast

    private func showSuccess(_ message: String) {
        withAnimation(theme.springAnimation()) {
            successMessage = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation(theme.animationQuick()) {
                successMessage = nil
            }
        }
    }

    // MARK: - Deeplink

    /// Auto-selects a non-built-in agent when the tab was opened with a
    /// deeplink target (e.g. via the chat header's gear button). Runs at
    /// most once per construction.
    private func consumeDeeplinkIfPossible() {
        guard let target = deeplinkAgentId,
            consumedDeeplinkAgentId != target,
            let agent = agentManager.agents.first(where: { $0.id == target }),
            !agent.isBuiltIn
        else { return }
        consumedDeeplinkAgentId = target
        withAnimation(Self.navTransition) {
            selectedRemoteAgentId = nil
            selectedAgent = agent
        }
    }

    /// Settings-search landing: an Advanced-tab result opens the current (or
    /// first custom) agent, whose detail view then selects its Advanced tab and
    /// scrolls to the anchor (upstream #3697).
    private func routeSettingsLanding(_ pending: String?) {
        guard AgentAdvancedSettingsLanding.matches(pending) || AgentAbilitiesSettingsLanding.matches(pending),
            selectedAgent == nil,
            let target = AgentAdvancedSettingsLanding.targetAgent(
                openAgentId: ManagementStateManager.shared.openAgentId,
                customAgents: customAgents
            )
        else { return }
        selectedRemoteAgentId = nil
        withAnimation(Self.navTransition) { selectedAgent = target }
    }

    // MARK: - Actions

    private func deleteAgent(_ agent: Agent) {
        Task { @MainActor in
            let result = await agentManager.delete(id: agent.id)
            guard result.deleted else {
                ToastManager.shared.errorLocalized("Failed to delete agent", message: "Please try again.")
                return
            }
            showSuccess(L("Deleted \"\(agent.name)\""))
            sandboxCleanupNotice = result.sandboxCleanupNotice
        }
    }

    private func duplicateAgent(_ agent: Agent) {
        let baseName = "\(agent.name) Copy"
        let existingNames = Set(customAgents.map { $0.name })
        var newName = baseName
        var counter = 1

        while existingNames.contains(newName) {
            counter += 1
            newName = "\(agent.name) Copy \(counter)"
        }

        let duplicated = AgentManager.duplicateRecord(from: agent, name: newName)

        // Intel: `AgentStore` is a no-op stub here, so saving through it made
        // Duplicate report success while nothing was written. Persist
        // through the Intel AgentManager instead.
        agentManager.add(duplicated)
        showSuccess("Duplicated as \"\(newName)\"")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(Self.navTransition) {
                selectedAgent = duplicated
            }
        }
    }

}

// MARK: - Agent Card

private struct AgentCard: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var scheduleManager = ScheduleManager.shared
    @ObservedObject private var watcherManager = WatcherManager.shared

    let agent: Agent
    let isActive: Bool
    let animationDelay: Double
    let hasAppeared: Bool
    let onSelect: () -> Void
    let onDuplicate: () -> Void
    /// First-run setup still pending (`SetupStateStore`).
    var needsSetup: Bool = false
    /// Opens the Set Up Agent wizard for this agent.
    var onRunSetup: () -> Void = {}
    let onDelete: () -> Void

    init(
        agent: Agent,
        isActive: Bool,
        animationDelay: Double,
        hasAppeared: Bool,
        onSelect: @escaping () -> Void,
        onDuplicate: @escaping () -> Void,
        needsSetup: Bool = false,
        onRunSetup: @escaping () -> Void = {},
        onDelete: @escaping () -> Void
    ) {
        self.needsSetup = needsSetup
        self.onRunSetup = onRunSetup
        self.agent = agent
        self.isActive = isActive
        self.animationDelay = animationDelay
        self.hasAppeared = hasAppeared
        self.onSelect = onSelect
        self.onDuplicate = onDuplicate
        self.onDelete = onDelete
    }

    @State private var isHovered = false
    @State private var showDeleteConfirm = false

    private var agentColor: Color { agentColorFor(agent.name) }

    private var scheduleCount: Int {
        scheduleManager.scheduleCount(forAgentId: agent.id)
    }

    private var watcherCount: Int {
        watcherManager.watcherCount(forAgentId: agent.id)
    }

    private var automationCount: Int { scheduleCount + watcherCount }

    /// Number of explicitly-enabled tools. `nil` when the agent has never
    /// engaged the capability picker (legacy / fresh agent that uses the
    /// global registry implicitly), so the UI can read "all" instead of "0".
    private var enabledToolCount: Int? {
        agentManager.effectiveEnabledToolNames(for: agent.id)?.count
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    AgentAvatarView(
                        mascotId: agent.avatar,
                        name: agent.name,
                        tint: agentColor,
                        diameter: 36,
                        customImageURL: agent.customAvatarURL
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(agent.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                                .lineLimit(1)

                            if isActive {
                                Text("Active", bundle: .module)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(theme.successColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule()
                                            .fill(theme.successColor.opacity(0.12))
                                    )
                            }
                            if needsSetup {
                                Text("Needs setup", bundle: .module)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(theme.warningColor)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule()
                                            .fill(theme.warningColor.opacity(0.12))
                                    )
                                    .help(L("Run Setup from the card menu to finish configuring this agent"))
                            }
                        }

                        // Always render the description line so card heights line
                        // up across the grid — placeholder when the agent has none.
                        Text(
                            agent.displayDescription.isEmpty
                                ? L("No description")
                                : agent.displayDescription
                        )
                        .font(.system(size: 11))
                        .foregroundColor(
                            agent.displayDescription.isEmpty ? theme.tertiaryText : theme.secondaryText
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                    }

                    Spacer(minLength: 8)

                    Menu {
                        Button(action: onSelect) {
                            Label {
                                Text("Open", bundle: .module)
                            } icon: {
                                Image(systemName: "arrow.right.circle")
                            }
                        }
                        Button(action: onDuplicate) {
                            Label {
                                Text("Duplicate", bundle: .module)
                            } icon: {
                                Image(systemName: "doc.on.doc")
                            }
                        }
                        Button(action: onRunSetup) {
                            Label {
                                Text("Run Setup", bundle: .module)
                            } icon: {
                                Image(systemName: "checklist")
                            }
                        }
                        Divider()
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label {
                                Text("Delete", bundle: .module)
                            } icon: {
                                Image(systemName: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(theme.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(
                                Circle()
                                    .fill(theme.tertiaryBackground)
                            )
                    }
                    .themedMenu()
                    .frame(width: 24)
                }

                // System-prompt preview slot — always 2-line tall to keep
                // card rhythm uniform. Italic placeholder when empty.
                if agent.systemPrompt.isEmpty {
                    Text("No system prompt", bundle: .module)
                        .font(.system(size: 12).italic())
                        .foregroundColor(theme.tertiaryText)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(agent.systemPrompt)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)
                // Provenance sits on its own line above the stats: that band
                // is the same width on every card, so a long template name
                // can neither crowd the agent name nor squeeze the stat chips.
                if let source = agent.sourceTemplateName, !source.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "square.on.square.dashed")
                            .font(.system(size: 9, weight: .semibold))
                        Text(L("From the \(source) template"))
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundColor(theme.infoColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(theme.infoColor.opacity(0.12)))
                    .help(L("Created from the \(source) template"))
                    .padding(.bottom, 6)
                }
                compactStats
            }
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .top)
            .padding(16)
            .background(cardBackground)
            .overlay(hoverGradient)
            .overlay(alignment: .bottomTrailing) { hoverChevron }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(cardBorder)
            .shadow(
                color: Color.black.opacity(isHovered ? 0.08 : 0.04),
                radius: isHovered ? 10 : 5,
                x: 0,
                y: isHovered ? 3 : 2
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovered)
        .opacity(hasAppeared ? 1 : 0)
        .offset(y: hasAppeared ? 0 : 20)
        .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(animationDelay), value: hasAppeared)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
        .themedAlert(
            L("Delete Agent"),
            isPresented: $showDeleteConfirm,
            message:
                L(
                    "Are you sure you want to delete \"\(agent.name)\"? This action cannot be undone. Any sandbox resources provisioned for this agent, and its chats and memory (pinned facts, episodes, transcripts), will also be removed."
                ),
            primaryButton: .destructive("Delete", action: onDelete),
            secondaryButton: .cancel("Cancel")
        )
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
                    ? agentColor.opacity(0.25)
                    : (isActive ? agentColor.opacity(0.3) : theme.cardBorder),
                lineWidth: isActive || isHovered ? 1.5 : 1
            )
    }

    private var hoverGradient: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(
                LinearGradient(
                    colors: [
                        agentColor.opacity(isHovered ? 0.06 : 0),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    // MARK: - Compact Stats

    /// Always-on metadata strip. Builds the chips eagerly so we can intersperse
    /// `statDot` separators without nested `if` chains.
    private var compactStats: some View {
        HStack(spacing: 0) {
            let chips = buildStatChips()
            ForEach(Array(chips.enumerated()), id: \.offset) { index, chip in
                if index > 0 { statDot }
                statItem(icon: chip.icon, text: chip.text)
            }
            Spacer(minLength: 0)
        }
    }

    private struct StatChip {
        let icon: String
        let text: String
    }

    private func buildStatChips() -> [StatChip] {
        var chips: [StatChip] = []

        // Model: always shown, "Default" when the agent inherits the global one.
        let modelText = agent.defaultModel.map(formatModelName) ?? L("Default")
        chips.append(.init(icon: "cube", text: modelText))

        // Capabilities: hide when 0 in `.auto` mode (means "all available"
        // until the user explicitly picks a subset). The "· Auto" / "· Custom"
        // suffix surfaces the discovery mode at a glance so the user can tell
        // a customized agent from one that's running on defaults without
        // opening the detail view.
        let mode = agentManager.effectiveToolSelectionMode(for: agent.id)
        if let count = enabledToolCount, count > 0 || mode != .auto {
            let modeLabel = mode == .auto ? L("Auto") : L("Custom")
            chips.append(.init(icon: "wrench.and.screwdriver", text: "\(count) · \(modeLabel)"))
        }

        // Automation: schedules + watchers, shown when non-zero.
        if automationCount > 0 {
            chips.append(.init(icon: "clock.badge.checkmark", text: "\(automationCount)"))
        }

        // Updated: relative time so it stays meaningful at a glance.
        chips.append(
            .init(icon: "clock", text: agent.updatedAt.formatted(.relative(presentation: .named)))
        )

        return chips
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

    /// Subtle "open" affordance that fades in on hover. Pinned to the
    /// card's bottom-trailing corner so it never collides with the menu.
    private var hoverChevron: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(agentColor)
            .frame(width: 22, height: 22)
            .background(Circle().fill(agentColor.opacity(0.12)))
            .padding(10)
            .opacity(isHovered ? 1 : 0)
            .scaleEffect(isHovered ? 1 : 0.85)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}

// MARK: - Detail Tab

private enum DetailTab: String, CaseIterable {
    case configure
    /// Abilities overview: the verified Intel capability switches in one place.
    case abilities
    case capabilities
    /// Intel's subagent surface explains the available Claude Code route and
    /// the upstream helpers that require newer hardware/runtime support.
    case subagents
    case network
    /// Host-side peer grants. Intel keeps the route visible while the secure pairing stack is ported.
    case connections
    /// Agent-scoped channel routing. The global Channels backend is tracked separately.
    case channels
    case sandbox
    case automation
    case memory
    /// Grouped private-database surface matching upstream (`DatabaseWorkspaceView`:
    /// Overview / Tables / Saved Views / History). The built-in agent gets an explanation.
    case database
    /// Upstream #3697: generation overrides, feature switches and the Danger Zone
    /// (Delete All Data / Delete Agent). Appearance merged into `configure`.
    case advanced
    /// Agent DB feature (spec §5.5 / §7). Visible only when
    /// `Agent.settings.dbEnabled == true`; the tab strip filters
    /// these out via `Self.allTabsForAgent`. Order in the strip
    /// follows the canonical iteration order on `allCases`.
    case home
    case schema
    case data
    case views
    case activity

    /// DetailTabs that belong to the Agent DB feature. Hidden from
    /// the tab strip unless the agent has `settings.dbEnabled`.
    static let dbTabs: Set<DetailTab> = [.home, .schema, .data, .views, .activity]

    /// Tabs visible for `agent`, in canonical order. We render the
    /// schema/data/activity trio at the end so they sit visually
    /// adjacent to memory — both surface "what does this agent
    /// remember?" but along different axes.
    static func allTabsForAgent(_ agent: Agent) -> [DetailTab] {
#if OSAURUS_INTEL
        _ = agent
        // Intel surfaces the private database through the single `.database`
        // tab (DatabaseWorkspaceView). The legacy Home/Schema/Data/Views/
        // Activity tabs stay hidden; their Intel views are placeholders.
        return DetailTab.allCases.filter { !dbTabs.contains($0) }
#else
        if agent.settings.dbEnabled {
            return DetailTab.allCases
        }
        return DetailTab.allCases.filter { !dbTabs.contains($0) }
#endif
    }

    var label: String {
        switch self {
        case .configure: return "Configure"
        case .abilities: return "Overview"
        case .capabilities: return "Tools"
        case .subagents: return "Subagents"
        case .network: return "Network"
        case .connections: return "Remote Connections"
        case .channels: return "Channels"
        case .sandbox: return "Sandbox"
        case .automation: return "Automation"
        case .memory: return "Memory"
        case .database: return "Database"
        case .advanced: return "Advanced"
        case .home: return "Home"
        case .schema: return "Schema"
        case .data: return "Data"
        case .views: return "Views"
        case .activity: return "Activity"
        }
    }

    var icon: String {
        switch self {
        case .configure: return "gear"
        case .abilities: return "switch.2"
        case .capabilities: return "wrench.and.screwdriver"
        case .subagents: return "person.2.wave.2"
        case .network: return "network"
        case .connections: return "person.badge.key"
        case .channels: return "bubble.left.and.bubble.right"
        case .sandbox: return "shippingbox"
        case .automation: return "clock.badge.checkmark"
        case .memory: return "brain.head.profile"
        case .database: return "cylinder.split.1x2"
        case .advanced: return "slider.horizontal.3"
        case .home: return "house"
        case .schema: return "tablecells"
        case .data: return "square.grid.3x1.below.line.grid.1x2"
        case .views: return "eye"
        case .activity: return "waveform.path.ecg"
        }
    }

    var helperText: String {
        switch self {
        case .configure: return "Identity, model, behavior, avatar, empty state, and theme."
        case .abilities: return "Everything this agent can do on this Mac."
        case .capabilities: return "Pick which tools this agent can use."
        case .subagents: return "Delegated work and external agent runtimes available to this agent."
        case .network: return "Bonjour discovery and relay tunnel."
        case .connections: return "Peers granted access to this agent — usage and revocation."
        case .channels: return "Where this agent replies on connected channels — and where it may start messages of its own."
        case .sandbox: return "Run commands in a macOS sandbox, confined to this agent's workspace."
        case .automation: return "Schedules and file watchers for autonomous behavior."
        case .memory: return "Conversation history, pinned facts, and episode summaries."
        case .database: return "Everything this agent stores — browse tables, saved views, and history."
        case .advanced: return "Generation overrides, feature switches, and deleting data or the agent."
        case .home:
            return "Dashboard of pinned views — the agent's own home screen."
        case .schema:
            return "Tables, columns, indexes the agent has created in its private database."
        case .data:
            return "Browse, inspect, and export the rows stored in the agent's database."
        case .views:
            return "Saved SQL views the agent reuses across runs."
        case .activity:
            return "Run history and the audit trail of every write the agent has done."
        }
    }
}

private enum DetailTabGroup: String, CaseIterable {
    case general
    case abilities
    case connections
    case automation
    case memory
    case advanced

    var label: String {
        switch self {
        case .general: return "General"
        case .abilities: return "Abilities"
        case .connections: return "Connections"
        case .automation: return "Automation"
        case .memory: return "Memory"
        case .advanced: return "Advanced"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gear"
        case .abilities: return "wrench.and.screwdriver"
        case .connections: return "network"
        case .automation: return "clock.badge.checkmark"
        case .memory: return "brain.head.profile"
        case .advanced: return "slider.horizontal.3"
        }
    }

    var builtInTabs: [DetailTab] {
        switch self {
        case .general: return [.configure]
        case .abilities: return [.abilities, .capabilities, .subagents, .sandbox]
        case .connections: return [.network, .connections, .channels]
        case .automation: return [.automation]
        case .memory: return [.memory, .database]
        case .advanced: return [.advanced]
        }
    }

    static func group(for tab: DetailTab) -> DetailTabGroup {
        allCases.first(where: { $0.builtInTabs.contains(tab) }) ?? .general
    }
}

private extension AgentDatabaseSection {
    var label: String {
        switch self {
        case .overview: return "Overview"
        case .tables: return "Tables"
        case .savedViews: return "Saved Views"
        case .history: return "History"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .tables: return "tablecells"
        case .savedViews: return "eye"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

private enum AgentTab: Hashable {
    case builtIn(DetailTab)
    case plugin(String)
    /// Tab for a plugin that the host tried to load but couldn't —
    /// either failed during dlopen/init/handshake, or quarantined on
    /// the previous launch. Surfaces the structured error from
    /// `PluginManager.loadError(for:)` and a Retry button so the user
    /// can act on the crash without dropping into a terminal.
    case failedPlugin(String)
}

// MARK: - Agent Detail View

struct AgentDetailView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var scheduleManager = ScheduleManager.shared
    @ObservedObject private var watcherManager = WatcherManager.shared
    /// Reference held for the "Enable Relay" alert callback only.
    /// Tunnel-status observation lives in `AgentDetailRelaySection` /
    /// `AgentRelayBaseURLProvider` so this view doesn't re-render on
    /// every relay heartbeat.
    private let relayManager = RelayTunnelManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    let agent: Agent
    let onBack: () -> Void
    let onDelete: (Agent) -> Void
    let onSwitchAgent: (Agent) -> Void
    let showSuccess: (String) -> Void

    init(
        agent: Agent,
        onBack: @escaping () -> Void,
        onDelete: @escaping (Agent) -> Void,
        onSwitchAgent: @escaping (Agent) -> Void,
        showSuccess: @escaping (String) -> Void
    ) {
        self.agent = agent
        self.onBack = onBack
        self.onDelete = onDelete
        self.onSwitchAgent = onSwitchAgent
        self.showSuccess = showSuccess
    }

    // MARK: - Editable State

    @State private var name: String = ""
    @State private var description: String = ""
    @State private var systemPrompt: String = ""
    @State private var temperature: String = ""
    @State private var maxTokens: String = ""
    /// Saved advanced generation settings (`W-agent-generation-overrides`,
    /// upstream #3233). Written only by the editor's Save; never autosaved
    /// from half-typed text.
    @State private var generationSettings: AgentGenerationSettings?
    @State private var selectedThemeId: UUID?
    @State private var chatQuickActions: [AgentQuickAction]?
    /// The Action Bar switch (upstream #3695): hiding keeps `chatQuickActions`.
    @State private var chatQuickActionsHidden: Bool?
    @State private var showResetQuickActionsConfirm = false
    @State private var editingQuickActionId: UUID?
    @State private var pluginInstructionsMap: [String: String] = [:]
    @State private var disableTools: Bool = false
    @State private var disableMemory: Bool = false
    /// Local mirror of `Agent.settings.dbEnabled` (spec §5.5). The
    /// Features section binds a toggle to this; `debouncedSave`
    /// folds it back into the persisted `AgentSettings` block.
    @State private var dbEnabled: Bool = false
    @State private var webSearchEnabled: Bool = false
    /// Manual override for `Agent.chatGreeting`. Empty-after-trim becomes
    /// `nil` on save so the chat empty state falls through to the
    /// time-of-day default.
    @State private var chatGreetingDraft: String = ""
    /// Manual override for `Agent.chatSubtitle`. Uses the same
    /// trim-empty-to-nil semantics as `chatGreetingDraft`.
    @State private var chatSubtitleDraft: String = ""
    /// Bound to the `Delete Data` confirmation dialog. We require an
    /// explicit confirmation because deleting an agent's DB throws
    /// away its only copy (the encrypted `db.sqlite`) of the data it
    /// has accumulated — no Trash, no undo.
    @State private var showDeleteDBConfirmation: Bool = false

    // MARK: - Bundle export/import state (spec §11.1)

    /// Pending export destination — `nil` when no export is in flight.
    /// Bound to the passphrase sheet so the user types the seal
    /// passphrase after picking a destination.
    @State private var bundleExportDestination: URL? = nil
    /// Pending import source URL the user picked from `NSOpenPanel`,
    /// awaiting passphrase entry.
    @State private var bundleImportSource: URL? = nil
    /// Passphrase typed into the active sheet. Cleared on dismiss.
    @State private var bundlePassphraseInput: String = ""
    /// Confirmation passphrase typed during export, to catch typos
    /// before we burn through PBKDF2 600k iterations sealing a key
    /// the user has no hope of remembering.
    @State private var bundleConfirmPassphraseInput: String = ""
    /// Held after a successful unpack — drives the review-before-
    /// activate sheet (manifest contents + Activate / Discard).
    @State private var bundleImportPreview: AgentBundleService.ImportPreview? = nil
    /// `true` while the bundle service is running export/unpack
    /// asynchronously. Disables both bundle buttons to avoid
    /// double-clicks.
    @State private var isBundleBusy: Bool = false
    /// Most-recent error message from a bundle operation. Surfaced
    /// via `ThemedAlertDialog` (reusing the existing alert host).
    @State private var bundleErrorMessage: String? = nil
    @State private var bundleSuccessMessage: String? = nil
    @State private var autoSpeak: Bool = false
    @State private var ttsVoice: String = ""
    @State private var avatar: String? = nil
    /// Forces the avatar strip to redraw after replacing the image at the
    /// stable per-agent file URL.  Without it Ventura can retain the old
    /// decoded image until some unrelated interaction invalidates the view.
    @State private var avatarRevision: Int = 0
    /// Drives the title-bar agent picker popover. Tapping the avatar / name in the
    /// header bar reveals the list of other custom agents so the user can jump
    /// between them without bouncing back to the Agents grid every time.
    @State private var showingAgentSwitcher: Bool = false

    /// Drives the share-agent sheet (cross-device deeplink invite flow).
    @State private var showingShareSheet: Bool = false

    /// Settings-search landing target (upstream #3697): Advanced-tab anchors open
    /// that tab, then the page scrolls to the control.
    @Environment(\.settingsLandingPending) private var settingsLandingPending
    @State private var landingAnchors: Set<String> = []

    // MARK: - UI State

    @State private var selectedTab: AgentTab = .builtIn(.configure)
    @State private var selectedDatabaseSubtab: AgentDatabaseSection = .overview
    /// Optional saved-view name to focus when the user lands on the
    /// Views tab via the notification deep-link (spec §3.3). Passed
    /// through to `ViewsTabView`, which uses it as an initial
    /// `selection`. Cleared back to `nil` once the user navigates
    /// elsewhere so re-entering the tab manually doesn't keep
    /// snapping back to the old view.
    @State private var pendingFocusedViewName: String? = nil
    /// Optional table name to pre-select when the user lands on the
    /// Data tab via the Schema-tab "Browse" deep-link. Same lifecycle
    /// as `pendingFocusedViewName`.
    @State private var pendingFocusedTableName: String? = nil
    @State private var hasAppeared = false
    @State private var saveIndicator: String?
    @State private var saveDebounceTask: Task<Void, Never>?
    @State private var showDeleteConfirm = false
    @State private var showRelayConfirmation = false
    @State private var copiedRelayURL = false
    @State private var copiedRouteURL: String?
    @State private var pickerItems: [ModelPickerItem] = []
    @State private var showModelPicker = false
    @State private var selectedModel: String?
    @State private var claudeCodeConfig: ClaudeCodeAgentConfig = .default
    @State private var agentRuntime: AgentRuntime = .builtIn
    @ObservedObject private var harnessRuntimeStore = HarnessRuntimeStore.shared
    @State private var showCreateSchedule = false
    @State private var showCreateWatcher = false
    @State private var editingSchedule: Schedule?
    @State private var editingWatcher: Watcher?
    @State private var pinnedFacts: [PinnedFact] = []
    @State private var episodes: [Episode] = []
    /// Routes the "Delete All Data" confirmation to the window's alert host.
    @Environment(\.themedAlertScope) private var alertScope
    @State private var sessionTurnCounts: [UUID: Int] = [:]
    @State private var showAllSummaries = false
    @State private var isInitialLoadComplete = false
    @State private var agentSecrets: [AgentSecretEntry] = []
    @State private var editingSecretEntryId: AgentSecretEntry.ID?

    /// Pending plugin id for the failed-plugin Retry / Uninstall
    /// confirmation alerts. Kept separate so the two destructive
    /// dialogs don't race each other. Both are gated through alerts
    /// so a user can't crash-loop the host by mashing Retry on a
    /// still-broken plugin.
    @State private var pendingFailedPluginRetry: String?
    @State private var pendingFailedPluginUninstall: String?
    /// Bumped on `.toolsListChanged` so plugin tabs re-evaluate after async
    /// `PluginManager.loadAll()` — `PluginManager` is not Observable, so without
    /// this the tab strip can stay empty if the user opened this view before
    /// plugins finished loading.
    @State private var loadedPluginsRefreshNonce: UInt = 0

    /// Per-agent slices of the cross-manager data this detail screen
    /// renders. Refreshed by `refreshDetailCaches()` so the body
    /// doesn't have to re-filter the source arrays on every publish.
    @State private var linkedSchedules: [Schedule] = []
    @State private var linkedWatchers: [Watcher] = []
    @State private var chatSessions: [ChatSessionData] = []
    @State private var agentPlugins: [PluginManager.LoadedPlugin] = []
    /// Abilities context readout (upstream #2306/#2323): the priced draft, the
    /// last change in tokens (shown briefly), and the task that hides it.
    @State private var abilityContextPreview: AgentAbilityContextPreview?
    @State private var abilityContextDelta: Int?
    @State private var abilityContextDeltaDismissTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var agentFailedPlugins: [PluginManager.FailedPlugin] = []
    private var currentAgent: Agent {
        agentManager.agent(for: agent.id) ?? agent
    }

    private var agentColor: Color { agentColorFor(name) }

    /// Recompute the per-agent caches consumed by the tab strip and
    /// sub-sections. Called from `.onAppear`, `.onChange(of: agent.id)`,
    /// `loadedPluginsRefreshNonce` flips, and the `.schedulesChanged` /
    /// `.watchersChanged` notifications; `chatSessions` also follows `$sessions`.
    private func refreshDetailCaches() {
        linkedSchedules = scheduleManager.schedules.filter { $0.agentId == agent.id }
        linkedWatchers = watcherManager.watchers.filter { $0.agentId == agent.id }
        chatSessions = ChatSessionsManager.shared.sessions(for: agent.id)
        agentPlugins = PluginManager.shared.plugins.filter(pluginAppearsInAgentDetailTabs)
        agentFailedPlugins = PluginManager.shared.failedPlugins.values
            .filter(failedPluginAppearsInAgentDetailTabs)
            .sorted { $0.pluginId < $1.pluginId }
    }

    /// Whether this loaded plugin should get its own tab on this agent's detail
    /// screen. Keep in sync with `agentPlugins` / `.toolsListChanged` invalidation.
    private func pluginAppearsInAgentDetailTabs(_ loaded: PluginManager.LoadedPlugin) -> Bool {
        let manifest = loaded.plugin.manifest
        return manifestExposesAgentSurface(manifest, pluginId: loaded.plugin.id)
            || !loaded.routes.isEmpty
            || loaded.webConfig != nil
    }

    /// Same predicate, but applied to the cached `lastKnownManifest`
    /// of a failed plugin. Failed plugins don't have a `LoadedPlugin`
    /// (no routes/web config materialized), so we only check the
    /// manifest-derived signals; `nil` manifest counts as "show
    /// anyway" — a quarantined plugin the host couldn't decode is
    /// still actionable (Retry / report the crash).
    private func failedPluginAppearsInAgentDetailTabs(_ failed: PluginManager.FailedPlugin) -> Bool {
        guard let manifest = failed.lastKnownManifest else { return true }
        return manifestExposesAgentSurface(manifest, pluginId: failed.pluginId)
            || (manifest.capabilities.routes?.isEmpty == false)
            || (manifest.capabilities.web != nil)
    }

    /// Per-agent surface signals available from the manifest alone
    /// (no `LoadedPlugin` required). Shared by the loaded-plugin and
    /// failed-plugin filters so a failed plugin shows up under the
    /// SAME conditions a successful load would have shown it.
    private func manifestExposesAgentSurface(_ manifest: PluginManifest, pluginId: String) -> Bool {
        let hasConfig = manifest.capabilities.config != nil
        let hasInstructions =
            manifest.instructions != nil
            || currentAgent.pluginInstructions?[pluginId] != nil
        let hasSecrets = !(manifest.secrets ?? []).isEmpty
        return hasConfig || hasInstructions || hasSecrets
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .builtIn(.capabilities):
            AgentCapabilityManagerView(agentId: agent.id, onDismiss: nil)
                .environment(\.theme, themeManager.currentTheme)
                .id(selectedTab)
        case .builtIn(.home):
            HomeTabView(agentId: agent.id)
                .environment(\.theme, themeManager.currentTheme)
                .id(selectedTab)
        case .builtIn(.schema):
            SchemaTabView(agentId: agent.id)
                .environment(\.theme, themeManager.currentTheme)
                .id(selectedTab)
        case .builtIn(.data):
            DataTabView(
                agentId: agent.id,
                initialSelectedTable: pendingFocusedTableName
            )
            .environment(\.theme, themeManager.currentTheme)
            .id(selectedTab)
        case .builtIn(.views):
            ViewsTabView(
                agentId: agent.id,
                initialFocusedViewName: pendingFocusedViewName
            )
            .environment(\.theme, themeManager.currentTheme)
            .id(selectedTab)
        case .builtIn(.activity):
            ActivityTabView(agentId: agent.id)
                .environment(\.theme, themeManager.currentTheme)
                .id(selectedTab)
        case .builtIn(.database) where agent.id != Agent.defaultId:
            // The private database workspace owns its own scrolling (the
            // table grid needs full height), like upstream.
            DatabaseWorkspaceView(
                agentId: agent.id,
                isEnabled: dbEnabled,
                isRemoteProvider: isUsingRemoteProvider,
                initialSection: selectedDatabaseSubtab,
                initialTableName: pendingFocusedTableName,
                initialViewName: pendingFocusedViewName,
                isBundleBusy: isBundleBusy,
                onEnable: {
                    dbEnabled = true
                    debouncedSave()
                },
                onExportBundle: { beginBundleExport() },
                onImportBundle: { beginBundleImport() },
                onDeleteData: { showDeleteDBConfirmation = true }
            )
            .environment(\.theme, themeManager.currentTheme)
            .id(selectedTab)
        default:
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        scrollableTabContent
                    }
                    .padding(24)
                    .id(selectedTab)
                    // The anchor views call this from their own onAppear, so the
                    // scroll happens once the control exists inside THIS
                    // ScrollView (CI, Rosy builds 93/94).
                    .environment(
                        \.settingsLandingReveal,
                        { id in revealLanding(id, proxy: proxy) }
                    )
                }
                .animation(nil, value: selectedTab)
                // Settings-search landing (upstream #3697): scroll to the
                // anchored control once it has rendered on this tab.
                .onPreferenceChange(SettingsLandingAnchorsKey.self) { anchors in
                    landingAnchors = anchors
                    scrollToLanding(settingsLandingPending, anchors: anchors, proxy: proxy)
                }
                .onChange(of: settingsLandingPending) { id in
                    scrollToLanding(id, anchors: landingAnchors, proxy: proxy)
                }
            }
        }
    }

    /// `anchors` comes from the preference callback itself: `landingAnchors`
    /// was assigned a line earlier and still reads as the old (empty) set in
    /// the same pass, so the first scroll after opening Advanced never ran.
    private func scrollToLanding(_ id: String?, anchors: Set<String>, proxy: ScrollViewProxy) {
        guard let id = SettingsLandingScroll.target(pending: id, rendered: anchors) else { return }
        revealLanding(id, proxy: proxy)
    }

    private func revealLanding(_ id: String, proxy: ScrollViewProxy) {
        // The detail page slides in on a spring (~0.6 s) and the first scroll
        // landed mid-transition, before the content had its final size, so it
        // did nothing. Retry while the landing is still pending (BU) and the
        // person hasn't scrolled away.
        for delay in SettingsLandingScroll.retryDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard SettingsHighlightCoordinator.shared.mayScroll(to: id) else { return }
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var bodyCore: some View {
        VStack(spacing: 0) {
            detailHeaderBar

            // Next Run panel (spec §9.4) sits above the tab strip for any
            // user-created agent that has self-scheduling switched on. The
            // panel renders one of three banner shapes — paused, scheduled,
            // or idle — and is the only place Pause/Resume is reachable
            // at-a-glance. The mode picker itself moved into the Configure
            // tab; a read-only mode chip here links back to it. With
            // self-scheduling off the agent never manages a next-run slot,
            // so the whole panel is hidden (upstream #1318).
            if agent.id != Agent.defaultId, currentAgent.settings.selfSchedulingEnabled {
                NextRunPanelView(agentId: agent.id)
                    .environment(\.theme, theme)
            }

            VStack(alignment: .leading, spacing: 0) {
                // The grouped strip owns its padding + the sub-row's
                // full-bleed background, so it sits flush here.
                tabBar

                Divider()
                    .foregroundColor(theme.primaryBorder)

                // Capabilities + Schema/Data/Activity host their own scrolling
                // (NSTableView / NSOutlineView). Rendering them directly —
                // without the outer ScrollView the other tabs share — keeps
                // their tables flush and avoids nested scrolling.
                tabContent
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .opacity(hasAppeared ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: hasAppeared)
        .onAppear {
            loadAgentData()
            loadMemoryData()
            loadAgentSecrets()
            selectedModel = currentAgent.defaultModel
            if AgentAdvancedSettingsLanding.matches(settingsLandingPending) {
                selectedTab = .builtIn(.advanced)
            } else if AgentAbilitiesSettingsLanding.matches(settingsLandingPending) {
                selectedTab = .builtIn(.abilities)
            }
            refreshDetailCaches()
            DispatchQueue.main.async {
                isInitialLoadComplete = true
            }
            withAnimation { hasAppeared = true }
        }
        .onChange(of: agent.id) { _ in
            refreshDetailCaches()
        }
        .onChange(of: settingsLandingPending) { pending in
            if AgentAdvancedSettingsLanding.matches(pending) {
                selectedTab = .builtIn(.advanced)
            } else if AgentAbilitiesSettingsLanding.matches(pending) {
                selectedTab = .builtIn(.abilities)
            }
        }
        // Re-price the Abilities readout whenever a budget input changes: the
        // local toggles, the saved agent, the capability revision or the
        // loaded plugins. The short debounce inside keeps bulk flips cheap.
        .task(id: abilityPreviewTrigger) {
            await refreshAbilityContextPreview()
        }
        .onDisappear {
            abilityContextDeltaDismissTask?.cancel()
        }
        // A change made in chat (the model picker) lands in the manager, not
        // here: follow it so a later save here can't write the old value back
        // over it (upstream #3291). Intel's temperature and max tokens are
        // typed fields saved on a debounce, so they follow only when the live
        // value differs from what the field already parses to.
        .onChange(of: currentAgent.defaultModel) { value in
            selectedModel = value
        }
        .onChange(of: currentAgent.temperature) { value in
            if Float(temperature) != value { temperature = value.map { String($0) } ?? "" }
        }
        .onChange(of: currentAgent.maxTokens) { value in
            if Int(maxTokens) != value { maxTokens = value.map { String($0) } ?? "" }
        }
        .onChange(of: currentAgent.generationSettings) { value in
            if generationSettings != value { generationSettings = value }
        }
        // Tools / Memory can change outside this form (Diagnostics' Enable, the
        // setup wizard, the phone): follow them so the switch shows the stored
        // state the recorder reads.
        .onChange(of: currentAgent.disableTools) { value in
            if (value ?? false) != disableTools { disableTools = value ?? false }
        }
        .onChange(of: currentAgent.disableMemory) { value in
            if (value ?? false) != disableMemory { disableMemory = value ?? false }
        }
        .onChange(of: loadedPluginsRefreshNonce) { _ in
            refreshDetailCaches()
        }
        .onReceive(NotificationCenter.default.publisher(for: .schedulesChanged)) { _ in
            refreshDetailCaches()
        }
        // `$sessions` fires in willSet; one main-actor hop reads the new list,
        // so a chat deleted anywhere leaves History here too (#3467).
        .onReceive(ChatSessionsManager.shared.$sessions.dropFirst()) { _ in
            Task { @MainActor in chatSessions = ChatSessionsManager.shared.sessions(for: agent.id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .watchersChanged)) { _ in
            refreshDetailCaches()
        }
        .onChange(of: dbEnabled) { newValue in
            // Watch the local `@State dbEnabled` (driven by the Configure
            // tab toggle), not `agent.settings.dbEnabled` — the prop is
            // frozen at view construction and would never fire. If the
            // user just turned the DB feature off while sitting on a
            // DB-only tab, snap back to Configure so they're not
            // stranded on a tab whose data has just been deleted.
            if !newValue,
                case .builtIn(let dt) = selectedTab,
                DetailTab.dbTabs.contains(dt)
            {
                selectedTab = .builtIn(.configure)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentDetailDeeplink)) { note in
            handleAgentDetailDeeplink(note)
        }
        .onChange(of: selectedTab) { newValue in
            // Drop any leftover notification-driven focus when the
            // user navigates to a tab the focus doesn't apply to.
            // The focused-name state is set together with
            // `selectedTab` in the deeplink handler above so it
            // survives this transition exactly once.
            switch newValue {
            case .builtIn(.views):
                pendingFocusedTableName = nil
            case .builtIn(.data):
                pendingFocusedViewName = nil
            default:
                pendingFocusedViewName = nil
                pendingFocusedTableName = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolsListChanged)) { _ in
            handleToolsListChanged()
        }
        .onReceive(ModelPickerItemCache.shared.$items) { options in
            pickerItems = options
        }
    }

    /// Extracted from the `.onReceive(.agentDetailDeeplink)` closure to
    /// dodge Swift 6.3's type-checker overflow on the long modifier
    /// chain (M10.5 lesson #5). Routes a tab + entity deep-link to the
    /// right inner tab.
    private func handleAgentDetailDeeplink(_ note: Notification) {
        guard let info = note.userInfo,
            let targetId = info["agentId"] as? UUID,
            targetId == agent.id
        else { return }
        if let tabRaw = info["tab"] as? String,
            let route = AgentDetailTabRoute.resolve(tabRaw),
            let tab = DetailTab(rawValue: route.tabRawValue),
            DetailTab.allTabsForAgent(currentAgent).contains(tab)
        {
            pendingFocusedViewName = info["viewRef"] as? String
            pendingFocusedTableName = info["tableRef"] as? String
            if tab == .database {
                selectedDatabaseSubtab = route.databaseSection ?? .overview
            }
            selectedTab = .builtIn(tab)
        }
    }

    /// Extracted from the `.onReceive(.toolsListChanged)` closure to
    /// dodge Swift 6.3's "unable to type-check this expression in
    /// reasonable time" error on the long modifier chain (same remedy
    /// as M10.5 lesson #5). Re-evaluates which plugin tab should be
    /// shown after a plugin loads/unloads/promotes-from-failed.
    private func handleToolsListChanged() {
        loadedPluginsRefreshNonce &+= 1
        switch selectedTab {
        case .plugin(let pid):
            let stillVisible = PluginManager.shared.plugins.contains {
                $0.plugin.id == pid && pluginAppearsInAgentDetailTabs($0)
            }
            if !stillVisible {
                // After a Retry succeeds, a previously failed plugin
                // promotes from `failedPlugins` to `plugins`. We
                // intentionally let that flow drop the user back to
                // Configure here too, so they SEE the success
                // message and aren't sitting on a stale view.
                selectedTab = .builtIn(.configure)
            }
        case .failedPlugin(let pid):
            // The plugin loaded successfully on Retry → switch to
            // its real tab so the user lands on the happy path.
            if let loaded = PluginManager.shared.plugins.first(where: { $0.plugin.id == pid }),
                pluginAppearsInAgentDetailTabs(loaded)
            {
                selectedTab = .plugin(pid)
            } else if PluginManager.shared.failedPlugins[pid] == nil {
                // Plugin no longer present in either bucket
                // (uninstalled while the failed tab was open).
                selectedTab = .builtIn(.configure)
            }
        case .builtIn:
            break
        }
    }

    private var bodyWithSheets: some View {
        bodyCore
            .sheet(
                isPresented: Binding(
                    get: { bundleExportDestination != nil },
                    set: { if !$0 { bundleExportDestination = nil } }
                )
            ) {
                bundleExportPassphraseSheet
            }
            .sheet(
                isPresented: Binding(
                    get: { bundleImportSource != nil },
                    set: { if !$0 { bundleImportSource = nil } }
                )
            ) {
                bundleImportPassphraseSheet
            }
            .sheet(
                isPresented: Binding(
                    get: { bundleImportPreview != nil },
                    set: { if !$0 { discardBundlePreview() } }
                )
            ) {
                bundleImportReviewSheet
            }
    }

    private var bodyWithAlerts: some View {
        bodyWithSheets
            .themedAlert(
                L("Reset Action Bar?"),
                isPresented: $showResetQuickActionsConfirm,
                message: L(
                    "This removes this agent's \(chatQuickActions?.count ?? 0) actions and shows the built-in prompts instead. It can't be undone."
                ),
                primaryButton: .destructive(L("Reset")) { resetQuickActions() },
                secondaryButton: .cancel(L("Cancel"))
            )
            .themedAlert(
                L("Bundle operation failed"),
                isPresented: Binding(
                    get: { bundleErrorMessage != nil },
                    set: { if !$0 { bundleErrorMessage = nil } }
                ),
                message: bundleErrorMessage ?? "",
                primaryButton: .primary("OK") { bundleErrorMessage = nil }
            )
            .themedAlert(
                L("Bundle ready"),
                isPresented: Binding(
                    get: { bundleSuccessMessage != nil },
                    set: { if !$0 { bundleSuccessMessage = nil } }
                ),
                message: bundleSuccessMessage ?? "",
                primaryButton: .primary("OK") { bundleSuccessMessage = nil }
            )
            .themedAlert(
                L("Delete Agent"),
                isPresented: $showDeleteConfirm,
                message:
                    L(
                        "Are you sure you want to delete \"\(currentAgent.name)\"? This action cannot be undone. Any sandbox resources provisioned for this agent, and its chats and memory (pinned facts, episodes, transcripts), will also be removed."
                    ),
                primaryButton: .destructive(L("Delete")) { onDelete(currentAgent) },
                secondaryButton: .cancel(L("Cancel"))
            )
            .themedAlert(
                L("Delete this agent's database?"),
                isPresented: $showDeleteDBConfirmation,
                message: L("This permanently deletes every table, row, and saved view this agent has stored, and its database history. The agent and its settings stay. This cannot be undone."),
                primaryButton: .destructive(L("Delete Database")) { deleteAgentDatabaseData() },
                secondaryButton: .cancel(L("Cancel"))
            )
            .themedAlert(
                L("Expose Agent to Internet?"),
                isPresented: $showRelayConfirmation,
                message:
                    L(
                        "This will create a public URL for this agent via agent.osaurus.ai. Anyone with the URL can send requests to your local server. Your access keys still protect the API endpoints."
                    ),
                primaryButton: .destructive(L("Enable Relay")) {
                    relayManager.setTunnelEnabled(true, for: agent.id)
                },
                secondaryButton: .cancel(L("Cancel"))
            )
            .themedAlert(
                L("Retry plugin load?"),
                isPresented: Binding(
                    get: { pendingFailedPluginRetry != nil },
                    set: { if !$0 { pendingFailedPluginRetry = nil } }
                ),
                message:
                    L(
                        "The host quarantined this plugin after it caused a crash during load. Retrying re-runs the same dylib against the same host build, so if the underlying bug (most often a misaligned `osr_host_api` mirror in the plugin) is unfixed it will crash again. Use this only after you have rebuilt or re-installed the plugin."
                    ),
                primaryButton: .destructive(L("Retry Anyway")) {
                    if let pid = pendingFailedPluginRetry {
                        confirmRetryFailedPlugin(pid)
                    }
                    pendingFailedPluginRetry = nil
                },
                secondaryButton: .cancel(L("Cancel"))
            )
            .themedAlert(
                L("Uninstall plugin?"),
                isPresented: Binding(
                    get: { pendingFailedPluginUninstall != nil },
                    set: { if !$0 { pendingFailedPluginUninstall = nil } }
                ),
                message:
                    L(
                        "This permanently deletes the plugin's installed dylib, manifest, and per-agent secrets from disk. The host will stop attempting to load it on every launch — the only way to escape a crash-looping plugin without editing files by hand. You can reinstall it later from the Tools manager."
                    ),
                primaryButton: .destructive(L("Uninstall")) {
                    if let pid = pendingFailedPluginUninstall {
                        confirmUninstallFailedPlugin(pid)
                    }
                    pendingFailedPluginUninstall = nil
                },
                secondaryButton: .cancel(L("Cancel"))
            )
    }

    var body: some View {
        bodyWithAlerts
            .sheet(isPresented: $showCreateSchedule) {
                ScheduleEditorSheet(
                    mode: .create,
                    onSave: { schedule in
                        ScheduleManager.shared.create(
                            name: schedule.name,
                            instructions: schedule.instructions,
                            agentId: schedule.agentId,
                            parameters: schedule.parameters,
                            folderPath: schedule.folderPath,
                            folderBookmark: schedule.folderBookmark,
                            frequency: schedule.frequency,
                            isEnabled: schedule.isEnabled
                        )
                        showCreateSchedule = false
                        showSuccess("Created schedule \"\(schedule.name)\"")
                    },
                    onCancel: { showCreateSchedule = false },
                    initialAgentId: agent.id
                )
                .intelSheetChrome()
            }
            .sheet(item: $editingSchedule) { schedule in
                ScheduleEditorSheet(
                    mode: .edit(schedule),
                    onSave: { updated in
                        ScheduleManager.shared.update(updated)
                        editingSchedule = nil
                        showSuccess("Updated schedule \"\(updated.name)\"")
                    },
                    onCancel: { editingSchedule = nil }
                )
                .intelSheetChrome()
            }
            .sheet(isPresented: $showCreateWatcher) {
                WatcherEditorSheet(
                    mode: .create,
                    onSave: { watcher in
                        watcherManager.create(
                            name: watcher.name,
                            instructions: watcher.instructions,
                            agentId: watcher.agentId,
                            watchPath: watcher.watchPath,
                            watchBookmark: watcher.watchBookmark,
                            isEnabled: watcher.isEnabled,
                            recursive: watcher.recursive,
                            responsiveness: watcher.responsiveness
                        )
                        showCreateWatcher = false
                        showSuccess("Created watcher \"\(watcher.name)\"")
                    },
                    onCancel: { showCreateWatcher = false },
                    initialAgentId: agent.id
                )
                .intelSheetChrome()
            }
            .sheet(item: $editingWatcher) { watcher in
                WatcherEditorSheet(
                    mode: .edit(watcher),
                    onSave: { updated in
                        WatcherManager.shared.update(updated)
                        editingWatcher = nil
                        showSuccess("Updated watcher \"\(updated.name)\"")
                    },
                    onCancel: { editingWatcher = nil }
                )
                .intelSheetChrome()
            }
    }

    // MARK: - Detail Header Bar

    /// Compact identity bar: back, avatar + name + optional description, actions.
    /// Tapping the identity block opens the agent switcher popover; editing the
    /// name / description happens inside the Configure tab's Identity section.
    /// Upstream's shared chrome (`AgentDetailChrome.swift`, #1656).
    private var detailHeaderBar: some View {
        AgentDetailHeaderBar(
            onBack: onBack,
            identity: { identityButton },
            status: {
                if saveIndicator == nil, let source = currentAgent.sourceTemplateName, !source.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "square.on.square.dashed")
                            .font(.system(size: 10))
                        Text(L("From the \(source) template"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(theme.tertiaryText)
                    .help(L("Created from the \(source) template"))
                }
                if let indicator = saveIndicator {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                        Text(indicator)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(theme.successColor)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            },
            actions: {
                HStack(spacing: 6) {
                    AgentDetailHeaderActionButton(
                        icon: "square.and.arrow.up",
                        tint: theme.accentColor,
                        help: "Share Agent",
                        action: { showingShareSheet = true }
                    )
                    // Upstream #3697: Delete All Data / Delete Agent live in a
                    // ⋯ menu, with their existing confirmations.
                    Menu {
                        Button(role: .destructive) {
                            presentDeleteAllData()
                        } label: {
                            Label {
                                Text("Delete All Data…", bundle: .module)
                            } icon: {
                                Image(systemName: "eraser")
                            }
                        }
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label {
                                Text("Delete Agent…", bundle: .module)
                            } icon: {
                                Image(systemName: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(theme.secondaryText)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(theme.secondaryText.opacity(0.12)))
                    }
                    .themedMenu()
                    .frame(width: 28)
                    .localizedHelp("More")
                }
            }
        )
        .sheet(isPresented: $showingShareSheet) {
            ShareAgentSheet(agent: currentAgent)
                .intelSheetChrome()
        }
    }

    /// Compact tappable identity block (avatar + name + optional description) inside
    /// the header bar. Tap opens an agent switcher so the user can jump straight to
    /// another agent's detail view. Editing the name / description happens inside the
    /// Configure tab's "Identity" section, not here — the title bar is for navigation.
    private var identityButton: some View {
        Button {
            showingAgentSwitcher = true
        } label: {
            AgentDetailIdentityLabel(
                mascotId: avatar,
                name: name,
                tint: agentColor,
                subtitle: description,
                showsChevron: true,
                customImageURL: currentAgent.customAvatarURL
            )
            // Intel: re-render when a custom avatar is replaced in place.
            .id("\(currentAgent.customAvatarFilename ?? "mascot")-\(avatarRevision)")
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .localizedHelp("Switch agent")
        .popover(isPresented: $showingAgentSwitcher, arrowEdge: .bottom) {
            agentSwitcherPopover
        }
    }

    /// Quick-navigation popover listing every custom local agent. Upstream
    /// also lists paired remote agents; their detail view is not on Intel yet
    /// (`W-workspaces-sharing`), so Intel passes none. Built-in / Default
    /// agent is excluded — it has its own settings surface and isn't in the grid.
    private var agentSwitcherPopover: some View {
        AgentSwitcherPopover(
            localAgents: agentManager.agents.filter { !$0.isBuiltIn },
            remoteAgents: [],
            currentLocalAgentId: agent.id,
            currentRemoteAgentId: nil,
            onSelectLocal: { other in
                showingAgentSwitcher = false
                onSwitchAgent(other)
            },
            onSelectRemote: { _ in showingAgentSwitcher = false },
            onDismiss: { showingAgentSwitcher = false }
        )
        .environment(\.theme, themeManager.currentTheme)
    }

    // MARK: - Tab Bar

    private func tabBadgeCount(for tab: AgentTab) -> Int? {
        switch tab {
        case .builtIn(let dt):
            switch dt {
            case .configure, .abilities, .capabilities, .subagents, .network, .connections,
                .channels, .sandbox, .database, .advanced, .home, .schema, .data, .views, .activity:
                return nil
            case .automation:
                let count = linkedSchedules.count + linkedWatchers.count
                return count > 0 ? count : nil
            case .memory:
                let count = chatSessions.count
                return count > 0 ? count : nil
            }
        case .plugin:
            return nil
        case .failedPlugin:
            // Suppress the badge so the warning icon (set in the strip)
            // is the only visual signal for the failed state — adding
            // a count on top would compete for attention.
            return nil
        }
    }

    /// Two-level navigation: five stable groups on top, the active
    /// group's tabs as pills below. `AgentDetailGroupedTabStrip` owns the
    /// chrome; this view only maps the agent's tab sources into groups.
    /// The Abilities group carries the context readout at the trailing edge
    /// of its sub-tab bar (upstream #2306/#2323).
    private var tabBar: some View {
        AgentDetailGroupedTabStrip(
            groups: tabGroups,
            selection: Binding(
                get: { selectedTab },
                set: {
                    SettingsHighlightCoordinator.shared.cancel()
                    selectedTab = $0
                }
            ),
            trailingAccessory:
                isAbilitiesGroupSelected
                ? AnyView(
                    AgentAbilityContextPreviewBar(
                        preview: abilityContextPreview,
                        delta: abilityContextDelta,
                        enabledCount: abilityFlagValues.filter { $0 }.count,
                        totalCount: abilityFlagValues.count
                    )
                )
                : nil
        )
    }

    /// The readout is an Abilities-group status, not destination content:
    /// it stays visible for the built-in and plugin tabs of the group.
    private var isAbilitiesGroupSelected: Bool {
        switch selectedTab {
        case .builtIn(.abilities), .builtIn(.capabilities), .builtIn(.subagents),
            .builtIn(.sandbox), .plugin, .failedPlugin:
            return true
        default:
            return false
        }
    }

    /// Everything that changes the priced context. Equatable so `.task(id:)`
    /// restarts only on a real change.
    private struct AbilityPreviewTrigger: Equatable {
        var draft: AgentAbilityContextPreview.Draft
        var agent: Agent
        var capabilityRevision: UInt64
        var pluginsNonce: UInt
        var isAbilitiesGroup: Bool
    }

    private var abilityDraft: AgentAbilityContextPreview.Draft {
        AgentAbilityContextPreview.Draft(
            toolsEnabled: !disableTools,
            memoryEnabled: !disableMemory,
            dbEnabled: dbEnabled,
            webSearchEnabled: webSearchEnabled,
            model: selectedModel
        )
    }

    private var abilityPreviewTrigger: AbilityPreviewTrigger {
        AbilityPreviewTrigger(
            draft: abilityDraft,
            agent: currentAgent,
            capabilityRevision: agentManager.currentCapabilityRevision(),
            pluginsNonce: loadedPluginsRefreshNonce,
            isAbilitiesGroup: isAbilitiesGroupSelected
        )
    }

    /// Recompose only when a budget input changes, and only while the
    /// Abilities group is on screen. Compose reads the agent store and the
    /// tool registry, so it runs from here and never from a view body.
    @MainActor
    private func refreshAbilityContextPreview() async {
        guard isAbilitiesGroupSelected else { return }
        try? await Task.sleep(nanoseconds: 140_000_000)
        guard !Task.isCancelled else { return }
        let next = AgentAbilityContextPreview.compute(agentId: agent.id, draft: abilityDraft)
        if let previous = abilityContextPreview {
            let delta = next.highTokens - previous.highTokens
            if delta != 0 {
                abilityContextDelta = delta
                abilityContextDeltaDismissTask?.cancel()
                abilityContextDeltaDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_600_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        abilityContextDelta = nil
                    }
                }
            }
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.9)) {
            abilityContextPreview = next
        }
    }

    /// On/off values behind the popover's "N of M abilities on" counter. The
    /// built-in agent only has the switches it can use.
    private var abilityFlagValues: [Bool] {
        let manager = agentManager
        let id = agent.id
        var flags: [Bool] = [!disableTools]
        if id != Agent.defaultId {
            let settings = currentAgent.settings
            flags += [
                !disableMemory,
                settings.renderChartEnabled,
                settings.speakEnabled,
                settings.artifactsEnabled,
                settings.taskChecklistEnabled,
                settings.clarifyEnabled,
                settings.calculatorEnabled,
                settings.redactionToolsEnabled,
                settings.searchMemoryEnabled,
                settings.selfSchedulingEnabled,
                dbEnabled,
            ]
        } else {
            flags.append(!disableMemory)
        }
        flags += [
            webSearchEnabled,
            manager.effectiveImageEnabled(for: id),
            manager.effectiveVideoEnabled(for: id),
            manager.effectiveAppleScriptEnabled(for: id),
            manager.effectiveBrowserUseEnabled(for: id),
        ]
        return flags
    }

    private func tabItem(for tab: DetailTab) -> AgentDetailTabItem<AgentTab> {
        AgentDetailTabItem(
            id: .builtIn(tab),
            label: tab.label,
            icon: tab.icon,
            badgeCount: tabBadgeCount(for: .builtIn(tab)),
            help: tab.helperText
        )
    }

    /// Built-in tabs mapped into their groups, with agent plugins (and
    /// failed plugins) appended to the Abilities group. Group badges
    /// surface the automation count and the memory-session count; a
    /// failed plugin marks the Abilities group with the warning tint so
    /// the problem is visible before the group is opened.
    private var tabGroups: [AgentDetailTabGroup<AgentTab>] {
        // IMPORTANT: read from `currentAgent`, not the captured `agent`
        // prop, which is frozen at view construction.
        let allowed = Set(DetailTab.allTabsForAgent(currentAgent))
        return DetailTabGroup.allCases.map { group in
            var items = group.builtInTabs.filter { allowed.contains($0) }.map(tabItem(for:))
            if group == .abilities {
                for loaded in agentPlugins {
                    items.append(
                        AgentDetailTabItem(
                            id: .plugin(loaded.plugin.id),
                            label: loaded.plugin.manifest.name ?? loaded.plugin.id,
                            icon: "puzzlepiece.extension",
                            badgeCount: tabBadgeCount(for: .plugin(loaded.plugin.id))
                        )
                    )
                }
                // Failed plugins surface AFTER successfully loaded ones so
                // the warning pills cluster on the trailing edge. Each shows
                // a structured error + Retry via `failedPluginTabContent`.
                for failed in agentFailedPlugins {
                    items.append(
                        AgentDetailTabItem(
                            id: .failedPlugin(failed.pluginId),
                            label: failedPluginTabLabel(for: failed),
                            icon: "exclamationmark.triangle.fill",
                            isWarning: true
                        )
                    )
                }
            }
            let badge: Int? = {
                switch group {
                case .automation:
                    let count = linkedSchedules.count + linkedWatchers.count
                    return count > 0 ? count : nil
                case .memory:
                    let count = chatSessions.count
                    return count > 0 ? count : nil
                case .general, .abilities, .connections, .advanced:
                    return nil
                }
            }()
            return AgentDetailTabGroup(
                id: group.rawValue,
                label: group.label,
                icon: group.icon,
                items: items,
                badgeCount: badge,
                isWarning: group == .abilities && !agentFailedPlugins.isEmpty
            )
        }
    }

    private func tabHelperText(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
                .foregroundColor(theme.tertiaryText)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(theme.tertiaryText)
        }
        .padding(.bottom, 4)
    }

    // MARK: - Tab Content

    /// Configure tab content. The Capabilities, Customization, and Network
    /// tabs handle their own concerns now, so this tab leads with the three
    /// fields that DEFINE an agent and tucks the rarely-touched knobs behind
    /// the Advanced disclosure.
    ///
    ///   PRIMARY: Identity, System Prompt, Model.
    ///   ADVANCED: Generation overrides (Temperature, Max Tokens) and the
    ///   Disable Tools / Disable Memory toggles.
    @ViewBuilder
    private var configureTabContent: some View {
        tabHelperText(DetailTab.configure.helperText)
        identitySection
        runtimeSection
        // Upstream #3175: a harness agent has no Osaurus model; Claude Code's
        // own options replace the model section, a Pi runtime has none.
        switch selectedHarness {
        case nil:
            defaultModelSection
        case .resolved(let runtime) where runtime.kind == .claudeCode:
            claudeCodeSection
        case .resolved, .missing:
            EmptyView()
        }
        systemPromptSection
        if agent.id != Agent.defaultId {
            workingFolderSection
        }
        voiceSection
        if agent.id != Agent.defaultId {
            scheduleSection
        }
        // Upstream #3697: Appearance merged into General.
        avatarSection
        emptyStateSection
        themeSection
    }

    /// Upstream #3697 Advanced tab: generation overrides and the feature
    /// switches that used to sit in General's Advanced disclosure, then the
    /// Danger Zone (also reachable from the header's ⋯ menu).
    @ViewBuilder
    private var advancedTabContent: some View {
        tabHelperText(DetailTab.advanced.helperText)
        generationOverridesSection
        disableTogglesSection
        dangerZoneSection
    }

    /// Routed by `selectedTab` from the body. Capabilities is rendered
    /// directly (it has its own scroll); every other tab body is enumerated
    /// here so the outer ScrollView can wrap it uniformly.
    @ViewBuilder
    private var scrollableTabContent: some View {
        switch selectedTab {
        case .builtIn(.configure):
            configureTabContent
        case .builtIn(.abilities):
            abilitiesOverviewContent
        case .builtIn(.subagents):
            subagentsTabContent
        case .builtIn(.advanced):
            advancedTabContent
        case .builtIn(.network):
            networkTabContent
        case .builtIn(.connections):
            remoteConnectionsTabContent
        case .builtIn(.channels):
            channelsTabContent
        case .builtIn(.sandbox):
            intelSandboxTabContent
        case .builtIn(.automation):
            automationTabContent
        case .builtIn(.memory):
            memoryTabContent
        case .builtIn(.database):
            intelDatabaseTabContent
        case .builtIn(.home),
            .builtIn(.schema),
            .builtIn(.data),
            .builtIn(.views),
            .builtIn(.activity):
            // Routed at the body level outside the ScrollView (the
            // DB tabs host their own scrolling); the
            // ScrollView-wrapping path would force a fixed sizing.
            EmptyView()
        case .builtIn(.capabilities):
            // Routed at the body level outside the ScrollView; nothing to
            // render here. This branch keeps the switch exhaustive.
            EmptyView()
        case .plugin(let pid):
            pluginTabContent(for: pid)
        case .failedPlugin(let pid):
            failedPluginTabContent(for: pid)
        }
    }

    /// Editable identity card — name, description, and "Created" footer. Lives at
    /// the top of the Configure tab now that the title bar's avatar/dropdown is
    /// dedicated to switching between agents.
    /// Default working folder (upstream #25): new chats with this agent open
    /// in it unless their project has its own folder.
    private var workingFolderSection: some View {
        let path = agentManager.agent(for: agent.id)?.workingFolderPath
        return AgentDetailSection(title: L("Default Working Folder"), icon: "folder") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: path == nil ? "folder.badge.questionmark" : "folder.fill")
                        .foregroundColor(path == nil ? theme.tertiaryText : theme.accentColor)
                    Text(path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? L("None"))
                        .font(.system(size: 12, design: path == nil ? .default : .monospaced))
                        .foregroundColor(path == nil ? theme.tertiaryText : theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button {
                        chooseWorkingFolder()
                    } label: {
                        Text("Choose…", bundle: .module)
                    }
                    .buttonStyle(ThemedBorderedButtonStyle())
                    .controlSize(.small)
                    if path != nil {
                        Button(role: .destructive) {
                            agentManager.setWorkingFolder(path: nil, for: agent.id)
                        } label: {
                            Text("Clear", bundle: .module)
                        }
                        .buttonStyle(ThemedBorderedButtonStyle())
                        .controlSize(.small)
                    }
                }
                Text(
                    "New chats with this agent open in this folder, unless their project has its own. You can also set it from the folder chip in chat.",
                    bundle: .module
                )
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
                claudePermissionToggle(
                    title: "Read Only",
                    description:
                        "The agent can read and search its working folder but can't write, edit, copy, undo, redact, commit, or run commands there. Plugins, MCP tools, AppleScript, Shortcuts, and Computer Use are not held to this.",
                    isOn: Binding(
                        get: { currentAgent.settings.workingFolderReadOnly },
                        set: { enabled in setAgentToolSetting(\.workingFolderReadOnly, enabled) }
                    )
                )
                .padding(.top, 4)
            }
        }
    }

    private func chooseWorkingFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("Use Folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        agentManager.setWorkingFolder(path: url.standardizedFileURL.path, for: agent.id)
        RecentFoldersStore.shared.record(path: url.standardizedFileURL.path)
    }

    private var identitySection: some View {
        AgentDetailSection(title: "Identity", icon: "person.crop.circle") {
            VStack(alignment: .leading, spacing: 10) {
                StyledTextField(
                    placeholder: "e.g., Code Assistant",
                    text: $name,
                    icon: "textformat"
                )

                StyledTextField(
                    placeholder: "Brief description (optional)",
                    text: $description,
                    icon: "text.alignleft"
                )

                if agent.id != Agent.defaultId {
                    HStack(alignment: .top, spacing: 8) {
                        if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            AgentDescriptionHint()
                        }
                        Spacer(minLength: 8)
                        AgentDescriptionSuggestButton(
                            systemPrompt: systemPrompt,
                            agentModel: AgentManager.shared.effectiveModel(for: agent.id),
                            onSuggestion: { description = $0 }
                        )
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(theme.tertiaryText)
                    Text(
                        "Created \(agent.createdAt.formatted(date: .abbreviated, time: .omitted))",
                        bundle: .module
                    )
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.tertiaryText)
                }
                .padding(.top, 2)

            }
            .onChange(of: name) { _ in debouncedSave() }
            .onChange(of: description) { _ in debouncedSave() }
        }
    }

    @ViewBuilder
    private var abilitiesOverviewContent: some View {
        tabHelperText(DetailTab.abilities.helperText)
        AgentDetailSection(title: L("Model Access"), icon: "switch.2") {
            VStack(spacing: 10) {
                abilityToggleRow(
                    title: "Tools",
                    description: "Let the agent use its assigned tools and Knowledge collections.",
                    icon: "wrench.and.screwdriver",
                    isOn: toolsSwitch,
                    destination: .capabilities
                )
                abilityToggleRow(
                    title: "Memory",
                    description: "Pull relevant memories into prompts and save new ones as you chat.",
                    icon: "brain.head.profile",
                    isOn: memorySwitch,
                    destination: .memory
                )
                if agent.id != Agent.defaultId {
                    memoryScopeRow
                }
            }
        }

        IntelKnowledgeGrantSection(
            agentId: agent.id,
            theme: theme
        )

        AgentDetailSection(title: L("Web"), icon: "globe") {
            abilityToggleRow(
                title: "Web Search",
                description: "Let the agent search through the providers configured in Settings > Web Search.",
                icon: "magnifyingglass",
                isOn: Binding(
                    get: { webSearchEnabled },
                    set: { webSearchEnabled = $0; debouncedSave() }
                ),
                destination: nil
            )
        }

        // Upstream groups Charts and the Speak Tool under Output.
        AgentDetailSection(title: L("Output"), icon: "speaker.wave.2") {
            if agent.id != Agent.defaultId {
                abilityToggleRow(
                    title: "Charts",
                    description: "Render data as inline chart cards.",
                    icon: "chart.bar.xaxis",
                    isOn: Binding(
                        get: { currentAgent.settings.renderChartEnabled },
                        set: { enabled in setAgentToolSetting(\.renderChartEnabled, enabled) }
                    ),
                    destination: nil
                )
            }
            if agent.id == Agent.defaultId {
                abilityUnavailableRow(
                    title: "Speak Tool",
                    description: "The built-in agent doesn't get the speak tool. Create an agent to use it, or use the speaker button on any reply.",
                    icon: "speaker.wave.2"
                )
            } else {
                abilityToggleRow(
                    title: "Speak Tool",
                    description: "Give the agent a tool it can call to read a reply aloud when you ask. For always-speak, use Auto Speak Responses in the Voice section.",
                    icon: "speaker.wave.2",
                    isOn: Binding(
                        get: { currentAgent.settings.speakEnabled },
                        set: { setSpeakEnabled($0) }
                    ),
                    destination: nil
                )
            }
        }

        IntelMediaAbilitySection(
            agentId: agent.id,
            theme: theme
        )

        IntelAppleScriptAbilitySection(
            agentId: agent.id,
            theme: theme
        )

        IntelComputerUseAbilitySection(
            agentId: agent.id,
            theme: theme
        )

        IntelBrowserUseAbilitySection(
            agentId: agent.id,
            theme: theme
        )

        IntelSpawnAbilitySection(
            agentId: agent.id,
            theme: theme
        )

        // Per-agent built-in tool switches (upstream #3307): a lean surface
        // by default, specialist tools opt in.
        if agent.id != Agent.defaultId {
            AgentDetailSection(title: L("Built-in Tools"), icon: "wrench.and.screwdriver") {
                abilityToggleRow(
                    title: "Calculator",
                    description: "Give the agent an exact-arithmetic tool. Turn it on for agents that work with numbers, such as budgets or data analysis.",
                    icon: "plusminus",
                    isOn: Binding(
                        get: { currentAgent.settings.calculatorEnabled },
                        set: { enabled in setAgentToolSetting(\.calculatorEnabled, enabled) }
                    ),
                    destination: nil
                )
                abilityToggleRow(
                    title: "Redaction Tools",
                    description: "Find and mask names, emails, phone numbers, and other personal data in files of the working folder.",
                    icon: "eye.slash",
                    isOn: Binding(
                        get: { currentAgent.settings.redactionToolsEnabled },
                        set: { enabled in setAgentToolSetting(\.redactionToolsEnabled, enabled) }
                    ),
                    destination: nil
                )
                abilityToggleRow(
                    title: "Task Checklist",
                    description: "Let the agent track multi-step work with a checklist and mark it complete.",
                    icon: "checklist",
                    isOn: Binding(
                        get: { currentAgent.settings.taskChecklistEnabled },
                        set: { enabled in setAgentToolSetting(\.taskChecklistEnabled, enabled) }
                    ),
                    destination: nil
                )
                abilityToggleRow(
                    title: "Clarify",
                    description: "Let the agent stop and ask you a question when a request is ambiguous.",
                    icon: "questionmark.bubble",
                    isOn: Binding(
                        get: { currentAgent.settings.clarifyEnabled },
                        set: { enabled in setAgentToolSetting(\.clarifyEnabled, enabled) }
                    ),
                    destination: nil
                )
                abilityToggleRow(
                    title: "Artifacts",
                    description: "Let the agent share files and generated content as artifacts in the chat.",
                    icon: "doc.richtext",
                    isOn: Binding(
                        get: { currentAgent.settings.artifactsEnabled },
                        set: { enabled in setAgentToolSetting(\.artifactsEnabled, enabled) }
                    ),
                    destination: nil
                )
            }
        }

        // Upstream's "Memory & Recall" group.
        if agent.id != Agent.defaultId {
            AgentDetailSection(title: L("Memory & Recall"), icon: "magnifyingglass") {
                abilityToggleRow(
                    title: "Memory Recall",
                    description: "Let the agent search its own memory mid-conversation to pull up past details on demand, and save a fact when you ask it to remember something. Separate from Memory above, which only auto-injects and saves.",
                    icon: "magnifyingglass",
                    isOn: Binding(
                        get: { currentAgent.settings.searchMemoryEnabled },
                        set: { enabled in setAgentToolSetting(\.searchMemoryEnabled, enabled) }
                    ),
                    destination: nil
                )
            }
        }

        AgentDetailSection(title: L("Autonomy & Data"), icon: "clock.arrow.circlepath") {
            VStack(spacing: 10) {
                if agent.id == Agent.defaultId {
                    abilityUnavailableRow(
                        title: "Self-scheduling",
                        description: "The built-in agent doesn't schedule itself. Create an agent to use it; schedules and folder watchers are under Automation.",
                        icon: "calendar.badge.clock"
                    )
                } else {
                    abilityToggleRow(
                        title: "Self-scheduling",
                        description: "Let the agent schedule its own follow-up runs and send you notifications. How often it may run is set under Configure → Scheduling. Each run uses the agent's cloud model.",
                        icon: "calendar.badge.clock",
                        isOn: Binding(
                            get: { currentAgent.settings.selfSchedulingEnabled },
                            set: { setSelfScheduling($0) }
                        ),
                        destination: .configure
                    )
                }
                if agent.id == Agent.defaultId {
                    abilityUnavailableRow(
                        title: "Database",
                        description: "The built-in agent has no private database. Create an agent to use one.",
                        icon: "cylinder"
                    )
                } else {
                    abilityToggleRow(
                        title: "Database",
                        description: "An encrypted database on this Mac that the agent can build and query with db_* tools.",
                        icon: "cylinder",
                        isOn: Binding(
                            get: { dbEnabled },
                            set: { dbEnabled = $0; debouncedSave() }
                        ),
                        destination: .database
                    )
                    if dbEnabled {
                        databasePrivacyNote
                    }
                }
            }
        }

        AgentDetailSection(title: L("Code Execution"), icon: "terminal") {
            intelCodeExecutionRow
        }
    }

    /// W-seatbelt-sandbox stage 5: the Overview switch for the host sandbox.
    /// Off by default; the Sandbox tab has the network, background-process
    /// and plugin switches.
    @ViewBuilder
    private var intelCodeExecutionRow: some View {
        if agent.isBuiltIn || !SeatbeltSandbox.isSupported {
            abilityUnavailableRow(
                title: "Autonomous Execution",
                description: agent.isBuiltIn
                    ? "The Default agent does not use the sandbox. Create a custom agent to run commands in a sandbox."
                    : "This Mac cannot run the sandbox (sandbox-exec was not found). Claude Code can use a selected chat folder instead.",
                icon: "shippingbox"
            )
        } else {
            abilityToggleRow(
                title: "Autonomous Execution",
                description:
                    "Run commands in a sandbox on this Mac, limited to this agent's workspace folder. Off by default; more options are in the Sandbox tab.",
                icon: "shippingbox",
                isOn: Binding(
                    get: { agentManager.effectiveAutonomousExec(for: agent.id)?.enabled ?? false },
                    set: { enabled in
                        updateAutonomousExec(from: agentManager.effectiveAutonomousExec(for: agent.id)) {
                            $0.enabled = enabled
                        }
                    }
                ),
                destination: .sandbox
            )
        }
    }

    @ViewBuilder
    private var subagentsTabContent: some View {
        tabHelperText(DetailTab.subagents.helperText)
        AgentDetailSection(title: L("Claude Code"), icon: "terminal") {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    "Claude Code runs as the selected agent model. Attach a Folder in chat to give it a working directory and its configured file and shell tools.",
                    bundle: .module
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                abilityUnavailableRow(
                    title: "Native subagents",
                    description: "Computer Use is unavailable on this Intel build. Subagent delegation, Browser Use, image, video, and AppleScript are configured in this agent's Abilities tab.",
                    icon: "person.2.wave.2"
                )
            }
        }
    }

    /// W-seatbelt-sandbox stage 5: the agent's sandbox switches on the host
    /// backend. Every switch defaults to off; the sandbox only ever restricts.
    @ViewBuilder
    private var intelSandboxTabContent: some View {
        tabHelperText(DetailTab.sandbox.helperText)
        AgentDetailSection(title: L("Sandbox"), icon: "shippingbox") {
            if agent.isBuiltIn {
                abilityUnavailableRow(
                    title: "Sandboxed execution",
                    description: "The Default agent does not use the sandbox. Create a custom agent to turn it on.",
                    icon: "terminal"
                )
            } else if !SeatbeltSandbox.isSupported {
                abilityUnavailableRow(
                    title: "Sandboxed execution",
                    description: "This Mac cannot run the sandbox (sandbox-exec was not found). Claude Code can work in a selected chat folder with the permissions configured under General.",
                    icon: "terminal"
                )
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    intelSandboxWorkspaceRow
                    intelSandboxToggles(execConfig: agentManager.effectiveAutonomousExec(for: agent.id))
                    secretsSubsection
                }
            }
        }
    }

    @ViewBuilder
    private func intelSandboxToggles(execConfig: AutonomousExecConfig?) -> some View {
        let config = execConfig ?? .default
        VStack(alignment: .leading, spacing: 12) {
            sandboxToggleRow(
                title: "Autonomous Execution",
                subtitle:
                    "Let this agent run commands on this Mac, confined to its own workspace folder. Each command asks for approval unless you set it to Auto.",
                isOn: config.enabled
            ) { enabled in
                updateAutonomousExec(from: execConfig) { $0.enabled = enabled }
            }
            if config.enabled {
                sandboxToggleRow(
                    title: "Network Access",
                    subtitle:
                        "Let this agent's commands connect to the internet. The macOS sandbox cannot limit which sites, so keep this off unless a task needs it.",
                    isOn: config.sandboxNetworkEnabled
                ) { allowed in
                    updateAutonomousExec(from: execConfig) { $0.sandboxNetworkEnabled = allowed }
                }
                sandboxToggleRow(
                    title: "Background Processes",
                    subtitle:
                        "Let commands keep running in the background (for example a local server). They stop when the run ends, when the sandbox stops, or when Osaurus quits.",
                    isOn: config.backgroundProcessEnabled
                ) { allowed in
                    updateAutonomousExec(from: execConfig) { $0.backgroundProcessEnabled = allowed }
                }
                sandboxToggleRow(
                    title: "Plugin Creation",
                    subtitle:
                        "Let this agent package its own tools as plugins. Plugin tools run in the same sandbox and ask for approval.",
                    isOn: config.pluginCreate
                ) { allowed in
                    updateAutonomousExec(from: execConfig) { $0.pluginCreate = allowed }
                }
            }
        }
    }

    /// Reveals the agent's sandbox home in Finder (the folder the sandbox
    /// tools use: `SandboxToolRegistrar.hostAgentName`).
    private var intelSandboxWorkspaceRow: some View {
        let name = SandboxToolRegistrar.hostAgentName(for: agent.id.uuidString)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Workspace Folder", bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                Text("Browse and edit this agent's sandbox home folder.", bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
            Spacer()
            Button {
                OsaurusPaths.revealInFinder(OsaurusPaths.containerAgentDir(name))
            } label: {
                Text("Open in Finder", bundle: .module)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(theme.accentColor.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(theme.accentColor.opacity(0.2), lineWidth: 1))
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func abilityToggleRow(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        icon: String,
        isOn: Binding<Bool>,
        destination: DetailTab?
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.accentColor)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(theme.accentColor.opacity(0.10)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(description, bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let destination {
                    Button {
                        selectedTab = .builtIn(destination)
                    } label: {
                        Text("Configure", bundle: .module)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(theme.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.inputBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1))
    }

    /// Intel addition: how far this agent's memory reaches. Shared (the
    /// default, and what nil means) is today's behavior; "This agent only"
    /// limits recall and `search_memory` to rows this agent wrote.
    private var memoryScopeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9).fill(theme.accentColor.opacity(0.10)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Memory Scope", bundle: .module)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    Text(
                        "Shared lets the agent search every agent's memory. This agent only limits recall and search to what this agent saved itself. Your Identity profile stays shared, and a project's knowledge stays available to every agent in that project.",
                        bundle: .module
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            ThemedSegmentedPicker(
                selection: Binding(
                    get: { currentAgent.memoryScope ?? .shared },
                    set: { scope in
                        agentManager.setMemoryScope(scope, for: agent.id)
                        showSaveIndicator()
                    }
                ),
                options: [
                    (value: AgentMemoryScope.shared, title: "Shared (all agents)"),
                    (value: AgentMemoryScope.thisAgentOnly, title: "This agent only"),
                ],
                fontSize: 11
            )
            .environment(\.theme, theme)
            .frame(maxWidth: 340)
            .disabled(!memorySwitch.wrappedValue)
            .settingsLandingAnchor("agents.memory.scope")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.inputBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1))
    }

    private func abilityLinkRow(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        icon: String,
        destination: DetailTab
    ) -> some View {
        Button { selectedTab = .builtIn(destination) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9).fill(theme.accentColor.opacity(0.10)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title, bundle: .module)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    Text(description, bundle: .module)
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.inputBackground))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func abilityUnavailableRow(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        icon: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.tertiaryText)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(theme.tertiaryBackground))
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                Text(description, bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text("Unavailable", bundle: .module)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(theme.tertiaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(theme.tertiaryBackground))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.inputBackground.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1))
    }

    /// Customization → Empty State. Provides user-authored Greeting, Message,
    /// and Action Bar controls.
    private var emptyStateSection: some View {
        AgentDetailSection(title: "Empty State", icon: "sparkles") {
            manualEmptyStateBody
                .onChange(of: chatGreetingDraft) { _ in debouncedSave() }
                .onChange(of: chatSubtitleDraft) { _ in debouncedSave() }
        }
    }

    /// Manual side: Greeting / Message / Action Bar. The Action Bar's
    /// own group header (icon + label + Default/Custom badge + enable
    /// toggle, rendered by `quickActionsModeGroup`) is the only header
    /// — we no longer wrap it in an outer "Action Bar" Text since
    /// there's just one quick-actions block now that work mode is gone.
    private var manualEmptyStateBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Greeting", bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                StyledTextField(
                    placeholder: "Welcome back, friend",
                    text: $chatGreetingDraft,
                    icon: "text.cursor"
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Message", bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                StyledTextField(
                    placeholder: "How can I help today?",
                    text: $chatSubtitleDraft,
                    icon: "text.cursor"
                )
            }

            actionBarBlock
        }
    }

    private var avatarSection: some View {
        AgentDetailSection(title: "Avatar", icon: "person.crop.circle") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    if currentAgent.customAvatarURL != nil {
                        customAvatarPreview
                    }
                    customAvatarUploadButton
                    avatarOption(mascotId: nil)
                    ForEach(AgentMascot.allCases) { mascot in
                        avatarOption(mascotId: mascot.id)
                    }
                    Spacer(minLength: 0)
                }

                Text("Upload a custom image, pick a mascot, or fall back to the agent's first letter.", bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
        }
    }

    /// Square tile rendering the live custom avatar; tap clears it.
    private var customAvatarPreview: some View {
        Button {
            let oldURL = currentAgent.customAvatarURL
            agentManager.clearCustomAvatar(for: agent.id)
            if let url = oldURL {
                AvatarImageCache.shared.invalidate(url: url)
            }
            avatar = nil
            avatarRevision &+= 1
        } label: {
            AgentAvatarView(
                mascotId: nil,
                name: name,
                tint: agentColor,
                diameter: 40,
                customImageURL: currentAgent.customAvatarURL,
                monogramFontSize: 16,
                borderWidth: 1.5
            )
            .id("\(currentAgent.customAvatarFilename ?? "monogram")-\(avatarRevision)")
            .overlay(
                Circle()
                    .strokeBorder(theme.accentColor, lineWidth: 2)
                    .padding(-3)
            )
            .overlay(alignment: .topTrailing) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                    .background(Circle().fill(theme.primaryBackground))
                    .offset(x: 4, y: -4)
            }
        }
        .buttonStyle(.plain)
        .localizedHelp("Remove custom avatar")
    }

    /// "Upload…" tile: opens an NSOpenPanel and writes the selected image
    /// (downscaled to 256×256 PNG) as this agent's custom avatar.
    private var customAvatarUploadButton: some View {
        Button(action: presentCustomAvatarPicker) {
            ZStack {
                Circle()
                    .fill(theme.secondaryBackground.opacity(theme.isDark ? 0.4 : 0.5))
                Circle()
                    .strokeBorder(theme.inputBorder, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
            }
            .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .localizedHelp("Upload custom image")
    }

    @MainActor
    private func presentCustomAvatarPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .image]
        panel.prompt = L("Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let original = NSImage(contentsOf: url) else { return }
        let downscaled = downscaleAvatar(original, maxDimension: 256)
        guard let pngData = pngData(from: downscaled) else { return }
        guard agentManager.setCustomAvatar(pngData, ext: "png", for: agent.id) else { return }
        // A custom image takes precedence over a mascot. Keep this view's
        // draft aligned with the persisted agent so the old mascot cannot
        // remain selected, then force Ventura to decode the replaced file.
        avatar = nil
        avatarRevision &+= 1
        // Bust the cache for this agent's avatar URL so the new bytes show
        // up immediately in inline chat + sidebar without an mtime race.
        if let updated = agentManager.agent(for: agent.id), let newURL = updated.customAvatarURL {
            AvatarImageCache.shared.invalidate(url: newURL)
        }
    }

    /// Downscale `image` so its longer edge is at most `maxDimension` while
    /// preserving aspect ratio. Source images are typically much larger; this
    /// keeps disk + memory bounded and decode-time cheap on each redraw.
    private func downscaleAvatar(_ image: NSImage, maxDimension: CGFloat) -> NSImage {
        let srcSize = image.size
        guard srcSize.width > 0, srcSize.height > 0 else { return image }
        let scale = min(1.0, maxDimension / max(srcSize.width, srcSize.height))
        guard scale < 1.0 else { return image }
        let target = NSSize(width: floor(srcSize.width * scale), height: floor(srcSize.height * scale))
        let result = NSImage(size: target)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(origin: .zero, size: target),
            from: NSRect(origin: .zero, size: srcSize),
            operation: .copy,
            fraction: 1.0
        )
        result.unlockFocus()
        return result
    }

    private func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private func avatarOption(mascotId: String?) -> some View {
        let isSelected = avatar == mascotId
        return Button {
            let oldURL = currentAgent.customAvatarURL
            if oldURL != nil {
                agentManager.clearCustomAvatar(for: agent.id)
                if let oldURL {
                    AvatarImageCache.shared.invalidate(url: oldURL)
                }
                avatarRevision &+= 1
            }
            avatar = mascotId
            saveAgent()
        } label: {
            AgentAvatarView(
                mascotId: mascotId,
                name: name,
                tint: agentColor,
                diameter: 40,
                monogramFontSize: 16,
                borderWidth: 1.5
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        isSelected ? theme.accentColor : Color.clear,
                        lineWidth: 2
                    )
                    .padding(-3)
            )
        }
        .buttonStyle(.plain)
        .help(Text(mascotId.map { "Mascot: \($0)" } ?? "Initial", bundle: .module))
    }

    @ViewBuilder
    private var networkTabContent: some View {
        tabHelperText(DetailTab.network.helperText)
        bonjourSection
        AgentDetailSection(title: L("Relay"), icon: "network") {
            dependencyEmptyState(
                icon: "wifi.slash",
                title: "Relay tunnel unavailable",
                hint: "Public relay sharing depends on the Secure Channel pairing and relay services. The route is reserved here and will become interactive when that Intel backend lands."
            )
        }
        AgentDetailSection(title: L("Shared With"), icon: "person.2.fill") {
            dependencyEmptyState(
                icon: "person.2",
                title: "Not shared with any workspace",
                hint: "Workspace sharing depends on the workspace and shared-agent host services. This section will list those workspaces without changing its navigation location."
            )
        }
    }

    @ViewBuilder
    private var remoteConnectionsTabContent: some View {
        tabHelperText(DetailTab.connections.helperText)
        AgentDetailSection(title: L("Remote Connections"), icon: "person.badge.key") {
            dependencyEmptyState(
                icon: "antenna.radiowaves.left.and.right.slash",
                title: "No connections yet",
                hint: "Peer grants require the Secure Channel pairing, invite, and access-revocation stack. This page is ready to receive those records when the Intel port is complete."
            )
        }
    }

    @ViewBuilder
    private var channelsTabContent: some View {
        tabHelperText(DetailTab.channels.helperText)
        AgentDetailSection(
            title: L("Replies"),
            icon: "arrowshape.turn.up.left",
            subtitle: L("Channels where this agent answers incoming messages.")
        ) {
            dependencyEmptyState(
                icon: "bubble.left.and.bubble.right",
                title: "No channel replies",
                hint: "The global Channels service is not yet part of the Intel build. When it lands, reply assignments configured there will appear here automatically."
            )
        }
        AgentDetailSection(
            title: L("Messages It Can Start"),
            icon: "paperplane",
            subtitle: L("Destinations where this agent may begin a conversation.")
        ) {
            dependencyEmptyState(
                icon: "paperplane",
                title: "No destinations yet",
                hint: "Proactive destinations depend on the same Channels and outbox policy backend. The Add Destination action will be connected here when that settings surface is restored."
            )
        }
    }

    @ViewBuilder
    private var sandboxTabContent: some View {
        tabHelperText(DetailTab.sandbox.helperText)
        sandboxSection
    }

    @ViewBuilder
    private var automationTabContent: some View {
        tabHelperText(DetailTab.automation.helperText)
        schedulesSection
        watchersSection
    }

    @ViewBuilder
    private var memoryTabContent: some View {
        tabHelperText(DetailTab.memory.helperText)
        historySection
        pinnedFactsSection
        episodesSection
    }

    /// Only reached for the built-in agent: custom agents get the full
    /// `DatabaseWorkspaceView` from `tabContent`.
    @ViewBuilder
    private var intelDatabaseTabContent: some View {
        tabHelperText(DetailTab.database.helperText)
        AgentDetailSection(title: L("Database"), icon: "cylinder") {
            dependencyEmptyState(
                icon: "cylinder.split.1x2",
                title: "The built-in agent has no private database",
                hint: "Create your own agent and turn on its Database ability to give it an encrypted database it can build and query."
            )
        }
    }

    private var intelDatabaseSubtabBar: some View {
        HStack(spacing: 4) {
            ForEach(AgentDatabaseSection.allCases, id: \.self) { tab in
                let active = selectedDatabaseSubtab == tab
                Button {
                    selectedDatabaseSubtab = tab
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10, weight: active ? .semibold : .regular))
                        Text(tab.label)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                    }
                    .foregroundColor(active ? theme.accentColor : theme.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule().fill(active ? theme.accentColor.opacity(0.10) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 4)
    }

    private func dependencyEmptyState(
        icon: String,
        title: LocalizedStringKey,
        hint: LocalizedStringKey
    ) -> some View {
        AgentSectionEmptyState(icon: icon, title: title, hint: hint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
    }

    // MARK: - Configure Tab Sections

    private var systemPromptSection: some View {
        AgentDetailSection(title: "System Prompt", icon: "brain") {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if systemPrompt.isEmpty {
                        Text("Enter instructions for this agent...", bundle: .module)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(theme.placeholderText)
                            .padding(.top, 12)
                            .padding(.leading, 16)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $systemPrompt)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 160, maxHeight: 300)
                        .padding(12)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )

                Text(
                    "Instructions that define this agent's behavior. Leave empty to use global settings.",
                    bundle: .module
                )
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
            }
            .onChange(of: systemPrompt) { _ in debouncedSave() }
        }
    }

    /// Primary "what model does this agent use?" picker. Lives at the top of the
    /// Configure tab next to System Prompt and Capabilities — the three things users
    /// reach for most. Temperature / Max Tokens overrides moved into the Advanced
    /// disclosure below.
    private var defaultModelSection: some View {
        AgentDetailSection(title: "Model", icon: "cube.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showModelPicker.toggle()
                } label: {
                    HStack(spacing: 8) {
                        if let model = selectedModel {
                            Text(formatModelName(model))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(theme.primaryText)
                                .lineLimit(1)
                        } else {
                            Text("Default (from global settings)", bundle: .module)
                                .font(.system(size: 13))
                                .foregroundColor(theme.placeholderText)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(theme.tertiaryText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(theme.inputBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(theme.inputBorder, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
                    ModelPickerView(
                        options: pickerItems,
                        selectedModel: Binding(
                            get: { selectedModel },
                            set: { newModel in
                                selectedModel = newModel
                                agentManager.updateDefaultModel(for: agent.id, model: newModel)
                                showSaveIndicator()
                            }
                        ),
                        agentId: agent.id,
                        onDismiss: { showModelPicker = false }
                    )
                }

                Button {
                    selectedModel = nil
                    agentManager.updateDefaultModel(for: agent.id, model: nil)
                    showSaveIndicator()
                } label: {
                    Label(localized: "Reset to default", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(selectedModel == nil ? theme.tertiaryText : theme.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(theme.secondaryBackground.opacity(selectedModel == nil ? 0.45 : 0.8))
                        )
                }
                .buttonStyle(.plain)
                .help(Text("Use the global default model for new chats", bundle: .module))

                // Lock Model (upstream #3423): custom agents only; a lock needs
                // a model to lock to.
                if !currentAgent.isBuiltIn {
                    let isLocked = currentAgent.modelLocked == true
                    let hasModel = selectedModel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    claudePermissionToggle(
                        title: "Lock Model",
                        description: "Chats with this agent always use this model and hide the model picker.",
                        isOn: Binding(
                            get: { isLocked },
                            set: { locked in
                                agentManager.updateModelLocked(for: agent.id, locked: locked)
                                showSaveIndicator()
                            }
                        )
                    )
                    .disabled(!isLocked && !hasModel)
                    .settingsLandingAnchor("agents.model.locked")
                }
            }
        }
    }

    /// Claude Code owns its own tool loop, so host-file permissions live beside
    /// the model picker. Every enabled control is consumed on the next turn.
    private var claudeCodeSection: some View {
        AgentDetailSection(title: L("Claude Code Options"), icon: "terminal") {
            VStack(alignment: .leading, spacing: 14) {
                labeledMenuPicker(
                    L("Claude model"),
                    selection: Binding(
                        get: { claudeCodeConfig.resolvedModel },
                        set: { model in
                            claudeCodeConfig.model = model
                            debouncedSave()
                        }
                    ),
                    options: ClaudeCodeModel.allCases.map { (value: $0.rawValue, title: $0.rawValue.capitalized) }
                        + (ClaudeCodeModel(rawValue: claudeCodeConfig.resolvedModel) == nil
                            ? [(value: claudeCodeConfig.resolvedModel, title: claudeCodeConfig.resolvedModel)]
                            : [])
                )
                .settingsLandingAnchor("agents.claudeCode.model")

                HStack(spacing: 0) {
                    claudeCodeModeButton(.agent, label: "Agent")
                    claudeCodeModeButton(.textOnly, label: "Text only")
                }
                .padding(3)
                .background(Capsule().fill(theme.secondaryBackground))
                .frame(maxWidth: 240)

                Text(
                    claudeCodeConfig.mode == .agent
                        ? "Claude Code can inspect files in the selected chat folder. Wider access is opt-in below."
                        : "Claude Code answers as a text model with all of its built-in tools disabled.",
                    bundle: .module
                )
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)

                labeledMenuPicker(
                    L("Claude effort"),
                    selection: Binding(
                        get: { claudeCodeConfig.resolvedEffort?.rawValue ?? "" },
                        set: { effort in
                            claudeCodeConfig.effort = effort.isEmpty ? nil : effort
                            debouncedSave()
                        }
                    ),
                    options: [(value: "", title: L("Default"))]
                        + ClaudeCodeEffort.allCases.map { (value: $0.rawValue, title: $0.displayName) }
                )
                .settingsLandingAnchor("agents.claudeCode.effort")

                if claudeCodeConfig.mode == .agent {
                    claudePermissionToggle(
                        title: "Allow file changes",
                        description: "Auto-approve Edit, Write, and NotebookEdit inside the chat folder, or the chat's private scratch folder when none is set.",
                        isOn: Binding(
                            get: { claudeCodeConfig.allowWrites },
                            set: { claudeCodeConfig.allowWrites = $0; debouncedSave() }
                        )
                    )
                    claudePermissionToggle(
                        title: "Allow shell commands",
                        description: "Auto-approve Bash and Monitor under your macOS account. Osaurus can't confine shell commands to the chat folder, and this is not the Osaurus sandbox. When off, Claude isn't offered any tool that runs commands.",
                        isOn: Binding(
                            get: { claudeCodeConfig.allowShell },
                            set: { claudeCodeConfig.allowShell = $0; debouncedSave() }
                        )
                    )
                    claudePermissionToggle(
                        title: "Use Osaurus Tools",
                        description: "Give Claude the tools this agent has in Osaurus (its plugins, apps, and MCP servers, plus osaurus_inspect and osaurus_help), with this agent's approvals. Needs the Osaurus server running.",
                        isOn: Binding(
                            get: { claudeCodeConfig.osaurusTools },
                            set: {
                                claudeCodeConfig.osaurusTools = $0
                                if !$0 { claudeCodeConfig.allowOsaurusConfigWrites = false }
                                debouncedSave()
                            }
                        )
                    )
                    .settingsLandingAnchor("agents.claudeCode.osaurusTools")
                    claudePermissionToggle(
                        title: "Allow Osaurus configuration changes",
                        description: agent.id == Agent.defaultId
                            ? "Also attach osaurus_config, which changes agents, providers, models, plugins, and MCP servers."
                            : "Only the Default agent can change Osaurus configuration.",
                        isOn: Binding(
                            get: { claudeCodeConfig.allowOsaurusConfigWrites && agent.id == Agent.defaultId },
                            set: { claudeCodeConfig.allowOsaurusConfigWrites = $0; debouncedSave() }
                        )
                    )
                    .disabled(!claudeCodeConfig.osaurusTools || agent.id != Agent.defaultId)
                }
            }
            .settingsLandingAnchor("agents.claudeCode")
        }
    }

    // MARK: - Runtime (upstream #3175)

    private var selectedHarness: HarnessSelection? {
        guard let id = agentRuntime.harnessId else { return nil }
        if let runtime = harnessRuntimeStore.runtimes.first(where: { $0.id == id }) {
            return .resolved(runtime)
        }
        return .missing(id)
    }

    private var runtimeOptions: [(value: AgentRuntime, title: String)] {
        var options: [(value: AgentRuntime, title: String)] = [
            (value: .builtIn, title: L("Osaurus (built-in)"))
        ]
        options += harnessRuntimeStore.runtimes.map { (value: .harness($0.id), title: $0.displayName) }
        if case .missing(let id) = selectedHarness {
            options.append((value: .harness(id), title: L("Missing runtime")))
        }
        return options
    }

    /// A themed menu with its title in front, as the native form `Picker` drew it.
    private func labeledMenuPicker<Value: Hashable>(
        _ title: String, selection: Binding<Value>, options: [(value: Value, title: String)]
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(theme.primaryText)
            ThemedMenuPicker(selection: selection, options: options)
                .accessibilityLabel(Text(title))
        }
    }

    /// Where the agent runs: Osaurus's own loop, or a harness the user
    /// registered. Choosing is always explicit: a new agent starts on the
    /// built-in loop and nothing here picks a runtime for it.
    private var runtimeSection: some View {
        AgentDetailSection(title: L("Runtime"), icon: "terminal") {
            VStack(alignment: .leading, spacing: 10) {
                labeledMenuPicker(
                    L("Runs on"),
                    selection: Binding(
                        get: { agentRuntime },
                        set: { runtime in
                            agentRuntime = runtime
                            agentManager.updateRuntime(runtime, for: agent.id)
                            showSaveIndicator()
                        }
                    ),
                    options: runtimeOptions
                )
                .settingsLandingAnchor("agents.runtime")

                runtimeExplanation

                Button {
                    ManagementStateManager.shared.selectedTab = .agentRuntimes
                } label: {
                    HStack(spacing: 4) {
                        Text("Manage Runtimes", bundle: .module)
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundColor(theme.accentColor)
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .onAppear { harnessRuntimeStore.loadIfNeeded() }
    }

    @ViewBuilder
    private var runtimeExplanation: some View {
        switch selectedHarness {
        case nil:
            runtimeNote(
                L("Osaurus runs this agent itself, on its model, with its tools, memory, and sandbox.")
            )
        case .missing:
            runtimeNote(
                L("The runtime this agent used was deleted, so its chats can't start. Pick another runtime or switch back to built-in."),
                isWarning: true
            )
        case .resolved(let runtime):
            VStack(alignment: .leading, spacing: 6) {
                runtimeNote(
                    String(
                        format: L(
                            "%@ runs this agent's chats as a process on this Mac, with its own model, tools, and conversation history. Osaurus sends each message and shows the reply; Osaurus abilities, memory, and the sandbox don't apply."
                        ),
                        runtime.displayName
                    )
                )
                if runtime.kind == .piRPC {
                    runtimeNote(
                        L("Osaurus can't confine this runtime's tools. Narrow them with --tools in the runtime's arguments.")
                    )
                    if !runtime.wantsSystemPromptFile {
                        runtimeNote(
                            L("The system prompt below reaches it only when the runtime's arguments include {system_prompt_file}.")
                        )
                    }
                }
            }
        }
    }

    private func runtimeNote(_ text: String, isWarning: Bool = false) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundColor(isWarning ? theme.warningColor : theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func claudeCodeModeButton(_ mode: ClaudeCodeMode, label: LocalizedStringKey) -> some View {
        let selected = claudeCodeConfig.mode == mode
        return Button {
            claudeCodeConfig.mode = mode
            debouncedSave()
        } label: {
            Text(label, bundle: .module)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(selected ? .white : theme.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? theme.accentColor : Color.clear))
        }
        .buttonStyle(.plain)
    }

    private func claudePermissionToggle(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(description, bundle: .module)
                    .font(.system(size: 10))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
        }
    }

    // MARK: - Scheduling

    /// Self-scheduling bounds (upstream #9.4 presets). The Abilities switch
    /// owns on/off; these cards choose how often the agent may run itself.
    private var scheduleSection: some View {
        AgentDetailSection(title: L("Scheduling"), icon: "calendar.badge.clock") {
            VStack(alignment: .leading, spacing: 10) {
                if currentAgent.settings.selfSchedulingEnabled {
                    Text(
                        "How often this agent is allowed to run itself in the background. The agent picks its own next time within these bounds.",
                        bundle: .module
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 8) {
                        ForEach(Self.selectableScheduleModes, id: \.self) { mode in
                            scheduleModeCard(mode: mode)
                        }
                    }
                } else {
                    Text(
                        "Self-scheduling is off. Turn it on under Overview → Autonomy & Data to let the agent schedule its own runs. Schedules and folder watchers you create yourself are under Automation.",
                        bundle: .module
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Presets offered in the picker; `.manual` is "off", owned by the switch.
    private static let selectableScheduleModes: [AgentScheduleMode] =
        AgentScheduleMode.allCases.filter { $0 != .manual }

    @ViewBuilder
    private func scheduleModeCard(mode: AgentScheduleMode) -> some View {
        let isSelected = (currentAgent.settings.schedule.mode == mode)
        Button {
            selectScheduleMode(mode)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 16))
                    .foregroundColor(isSelected ? theme.accentColor : theme.tertiaryText)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(Self.scheduleModeTitle(mode))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                        Text(Self.scheduleModeTagline(mode))
                            .font(.system(size: 11))
                            .foregroundColor(theme.secondaryText)
                    }
                    Text(Self.scheduleModePresetSummary(mode))
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? theme.accentColor.opacity(0.08) : theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(isSelected ? theme.accentColor.opacity(0.6) : theme.inputBorder, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectScheduleMode(_ newMode: AgentScheduleMode) {
        guard var current = agentManager.agent(for: agent.id) else { return }
        guard current.settings.schedule.mode != newMode else { return }
        current.settings.schedule = AgentScheduleSettings.defaults(for: newMode)
        current.updatedAt = Date()
        agentManager.update(current)
        showSaveIndicator()
    }

    /// The Self-scheduling master switch (upstream behaviour): turning it on
    /// from the "manual" preset picks Ambient so real bounds apply; turning it
    /// off cancels a pending self-scheduled wake the user could no longer see.
    /// The Speak Tool switch (upstream `speakEnabled`), written directly.
    private func setSpeakEnabled(_ enabled: Bool) {
        guard var current = agentManager.agent(for: agent.id), !current.isBuiltIn else { return }
        guard current.settings.speakEnabled != enabled else { return }
        current.settings.speakEnabled = enabled
        current.updatedAt = Date()
        agentManager.update(current)
        showSaveIndicator()
    }

    /// Charts / Memory Recall switches (upstream `renderChartEnabled`,
    /// `searchMemoryEnabled`), written directly like the Speak Tool.
    private func setAgentToolSetting(_ key: WritableKeyPath<AgentSettings, Bool>, _ enabled: Bool) {
        guard var current = agentManager.agent(for: agent.id), !current.isBuiltIn else { return }
        guard current.settings[keyPath: key] != enabled else { return }
        current.settings[keyPath: key] = enabled
        current.updatedAt = Date()
        agentManager.update(current)
        showSaveIndicator()
    }

    private func setSelfScheduling(_ enabled: Bool) {
        guard var current = agentManager.agent(for: agent.id), !current.isBuiltIn else { return }
        guard current.settings.selfSchedulingEnabled != enabled else { return }
        current.settings.selfSchedulingEnabled = enabled
        if enabled, current.settings.schedule.mode == .manual {
            current.settings.schedule = AgentScheduleSettings.defaults(for: .ambient)
        }
        current.updatedAt = Date()
        agentManager.update(current)
        if enabled {
            NotificationService.shared.requestAuthorizationIfNeeded()
        } else {
            try? LocalAgentBridge.shared.cancelNextRun(agentId: agent.id)
        }
        showSaveIndicator()
    }

    nonisolated static func scheduleModeTitle(_ mode: AgentScheduleMode) -> String {
        switch mode {
        case .ambient: return L("Ambient")
        case .reactive: return L("Reactive")
        case .project: return L("Project")
        case .manual: return L("Manual")
        }
    }

    nonisolated static func scheduleModeTagline(_ mode: AgentScheduleMode) -> String {
        switch mode {
        case .ambient: return L("Background helper")
        case .reactive: return L("Quick reflexes")
        case .project: return L("Deep work")
        case .manual: return L("Self-scheduling off")
        }
    }

    /// Plain-English summary of `AgentScheduleSettings.defaults(for:)`.
    nonisolated static func scheduleModePresetSummary(_ mode: AgentScheduleMode) -> String {
        switch mode {
        case .ambient:
            return L("Up to 6 runs/day · at most once an hour · quiet 10pm–7am.")
        case .reactive:
            return L("Up to 48 runs/day · as often as every 5 min · no quiet hours.")
        case .project:
            return L("Up to 4 runs/day · at most once an hour · quiet 10pm–7am.")
        case .manual:
            return L("The agent only runs when you ask. Scheduled API calls from the agent are rejected.")
        }
    }

    /// Power-user generation overrides, on the Advanced tab (upstream #3697) so
    /// General leads with identity + model + system prompt for the 90% case.
    private var generationOverridesSection: some View {
        AgentDetailSection(title: L("Generation Overrides"), icon: "slider.horizontal.3") {
            // Upstream #3233 / #3246: an explicit Save (so half-typed text never
            // erases a saved value) and Inherit/Custom rows. Temperature and
            // Max Tokens live here too; they stay on the agent, not in
            // `generationSettings`.
            AgentGenerationSettingsEditor(
                modelID: selectedModel ?? agentManager.effectiveModel(for: agent.id),
                savedTemperature: Float(temperature),
                savedMaxTokens: Int(maxTokens),
                savedSettings: generationSettings,
                onSave: { values in
                    temperature = values.temperature.map { String($0) } ?? ""
                    maxTokens = values.maxTokens.map { String($0) } ?? ""
                    generationSettings = values.settings
                    // Pass the values: reading the @State just written, from inside
                    // this child's closure, can still see the old copy (upstream
                    // #3233 passes them for the same reason).
                    saveAgent(generationValues: values)
                }
            )
        }
        .settingsLandingAnchor("agents.generation.overrides")
    }

    // MARK: - Voice

    /// Auto-speak toggle + per-agent voice override. Content lives in
    /// `AgentDetailVoiceSection` so `TTSService.shared` observation
    /// stays local to that subview.
    private var voiceSection: some View {
        AgentDetailVoiceSection(
            theme: theme,
            autoSpeak: $autoSpeak,
            ttsVoice: $ttsVoice,
            onSave: debouncedSave
        )
    }

    // MARK: - Tool Selection

    /// Tools switch: reads the stored record, writes it straight to the manager
    /// (the Orchestrator has no stored flag, so it keeps the local mirror).
    private var toolsSwitch: Binding<Bool> {
        Binding(
            get: { agent.isBuiltIn ? !disableTools : currentAgent.toolsEnabled },
            set: { enabled in
                disableTools = !enabled
                if agent.isBuiltIn { debouncedSave() } else { agentManager.setToolsEnabled(enabled, for: agent.id) }
            }
        )
    }

    /// Memory switch: one source of truth with what recording and Diagnostics
    /// read (`Agent.disableMemory`), written immediately.
    private var memorySwitch: Binding<Bool> {
        Binding(
            get: { agent.isBuiltIn ? !disableMemory : currentAgent.memoryEnabled },
            set: { enabled in
                disableMemory = !enabled
                if agent.isBuiltIn { debouncedSave() } else { agentManager.setMemoryEnabled(enabled, for: agent.id) }
            }
        )
    }

    /// The Advanced tab's switches are labelled "Disable ...": ON means the
    /// feature is OFF. `toolsSwitch`/`memorySwitch` mean "enabled" (Abilities),
    /// so these invert them (Rosy build 93, BT regression).
    private var disableToolsSwitch: Binding<Bool> {
        Binding(
            get: { AgentFeatureSwitchMapping.disableIsOn(featureEnabled: toolsSwitch.wrappedValue) },
            set: { toolsSwitch.wrappedValue = AgentFeatureSwitchMapping.featureEnabled(disableIsOn: $0) }
        )
    }

    private var disableMemorySwitch: Binding<Bool> {
        Binding(
            get: { AgentFeatureSwitchMapping.disableIsOn(featureEnabled: memorySwitch.wrappedValue) },
            set: { memorySwitch.wrappedValue = AgentFeatureSwitchMapping.featureEnabled(disableIsOn: $0) }
        )
    }

    private var disableTogglesSection: some View {
        AgentDetailSection(title: "Features", icon: "switch.2") {
            VStack(alignment: .leading, spacing: 10) {
                featureToggleRow(
                    title: "Disable Tools",
                    subtitle: "No tools or pre-flight context will be sent to the model.",
                    isOn: disableToolsSwitch
                )
                featureToggleRow(
                    title: "Disable Memory",
                    subtitle: "Memory will not be injected into prompts or recorded.",
                    isOn: disableMemorySwitch
                )
                databaseFeatureRow
                if agent.id != Agent.defaultId {
                    IntelKnowledgeGrantSection(
                        agentId: agent.id,
                        theme: theme
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var databaseFeatureRow: some View {
        if agent.id == Agent.defaultId {
            abilityUnavailableRow(
                title: "Private Database",
                description: "The built-in agent has no private database. Create an agent to use one.",
                icon: "cylinder"
            )
        } else {
            featureToggleRow(
                title: "Private Database",
                subtitle: "Give this agent an encrypted database it can build and query. Raw SQL and migrations ask before running.",
                isOn: $dbEnabled
            )
            if dbEnabled {
                databasePrivacyNote
            }
        }
    }

    /// Intel runs only cloud models, so be explicit about what leaves the
    /// Mac when the database ability is on.
    private var databasePrivacyNote: some View {
        Text(
            "The table layout is sent with every request, and rows the agent reads or writes pass through its cloud provider. The database file stays encrypted on this Mac.",
            bundle: .module
        )
        .font(.system(size: 11))
        .foregroundColor(theme.tertiaryText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Whether the agent's effective model resolves to a connected
    /// remote provider. Used by the privacy disclaimer under the
    /// Database toggle (spec §5.5.5) so the warning only shows when
    /// the schema actually crosses the wire. Local models stay
    /// silent.
    private var isUsingRemoteProvider: Bool {
        guard let model = AgentManager.shared.effectiveModel(for: agent.id) else {
            return false
        }
        return RemoteProviderManager.shared.findService(forModel: model) != nil
    }

    // MARK: - Bundle export/import (spec §11.1)

    @ViewBuilder
    private var bundleExportPassphraseSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Seal Bundle", bundle: .module)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Text(
                "Choose a passphrase (≥ 8 characters) to encrypt this agent's bundle. You'll need the same passphrase to import it on another Mac.",
                bundle: .module
            )
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
            bundleSecureField("Passphrase", text: $bundlePassphraseInput)
            bundleSecureField("Confirm passphrase", text: $bundleConfirmPassphraseInput)
            HStack {
                Spacer()
                Button(localized: "Cancel") {
                    bundleExportDestination = nil
                    bundlePassphraseInput = ""
                    bundleConfirmPassphraseInput = ""
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .controlSize(.small)
                Button(localized: "Export") {
                    performBundleExport()
                }
                .buttonStyle(ThemedBorderedButtonStyle(prominent: true))
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    bundlePassphraseInput.count < 8
                        || bundlePassphraseInput != bundleConfirmPassphraseInput
                )
            }
        }
        .padding(20)
        .frame(width: 380)
        .bundleSheetChrome(theme: themeManager.currentTheme)
    }

    @ViewBuilder
    private var bundleImportPassphraseSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open Bundle", bundle: .module)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(theme.primaryText)
            if let url = bundleImportSource {
                Text(url.lastPathComponent)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(theme.tertiaryText)
            }
            Text("Enter the passphrase used when the bundle was exported.", bundle: .module)
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
            bundleSecureField("Passphrase", text: $bundlePassphraseInput)
            HStack {
                Spacer()
                Button(localized: "Cancel") {
                    bundleImportSource = nil
                    bundlePassphraseInput = ""
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .controlSize(.small)
                Button(localized: "Unlock") {
                    performBundleImport()
                }
                .buttonStyle(ThemedBorderedButtonStyle(prominent: true))
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(bundlePassphraseInput.count < 8)
            }
        }
        .padding(20)
        .frame(width: 380)
        .bundleSheetChrome(theme: themeManager.currentTheme)
    }

    @ViewBuilder
    private var bundleImportReviewSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review Bundle", bundle: .module)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(theme.primaryText)
            if let preview = bundleImportPreview {
                bundleManifestSummary(preview.manifest)
                bundleReviewNotes(preview)
            }
            Text(
                "Activate copies the agent into ~/.osaurus/agents/<id>/, rekeys its database to your local key, and registers the agent for use. Discard wipes the unpacked scratch directory and changes nothing on disk.",
                bundle: .module
            )
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(localized: "Discard", role: .destructive) {
                    discardBundlePreview()
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .controlSize(.small)
                Button(localized: "Activate") {
                    activateBundlePreview()
                }
                .buttonStyle(ThemedBorderedButtonStyle(prominent: true))
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .bundleSheetChrome(theme: themeManager.currentTheme)
    }

    /// Themed secure field: the native rounded-border style draws unreliably
    /// on Ventura sheets.
    private func bundleSecureField(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        SecureField("", text: text)
            .themedPlaceholder(Text(title, bundle: .module), isShown: text.wrappedValue.isEmpty)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundColor(theme.primaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(theme.inputBackground)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.inputBorder, lineWidth: 1))
            )
    }

    /// What activation will change, shown before the user commits.
    @ViewBuilder
    private func bundleReviewNotes(_ preview: AgentBundleService.ImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replaced = preview.replacesAgentName {
                Label(
                    L("Replaces your existing agent “\(replaced)” and its database."),
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundColor(theme.warningColor)
            }
            switch preview.identityNote {
            case .collidesWithLocalAgent(let name)?:
                Label(
                    L("Its address is already used by “\(name)”, so it arrives without one. Assign a new address in Identity."),
                    systemImage: "person.badge.key"
                )
                .foregroundColor(theme.secondaryText)
            case .mintedOnAnotherDevice?:
                // Upstream (`W-identity-mobile` stage 7).
                Label(
                    L(
                        "This agent's address was created on another device. It keeps that address, so existing pairings keep working — but if the other device is still serving it, the relay will route to whichever device connected last."
                    ),
                    systemImage: "laptopcomputer.and.iphone"
                )
                .foregroundColor(theme.secondaryText)
            case .legacyV1?:
                Label(
                    L(
                        "This agent uses a legacy (non device-scoped) address. It is kept as-is; rotate the key later to move it to the current layout."
                    ),
                    systemImage: "key"
                )
                .foregroundColor(theme.secondaryText)
            case nil:
                EmptyView()
            }
            if !preview.capabilityNotes.isEmpty {
                Text(L("Arrives with: \(preview.capabilityNotes.joined(separator: ", "))."))
                    .foregroundColor(theme.secondaryText)
            }
        }
        .font(.system(size: 11))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func bundleManifestSummary(_ manifest: AgentBundleManifest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(localized: "Agent:").font(.system(size: 11, weight: .semibold))
                Text(manifest.agentName).font(.system(size: 11))
            }
            if !manifest.agentDescription.isEmpty {
                Text(manifest.agentDescription)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Text(localized: "Tables: \(manifest.schemaTables)").font(.system(size: 11))
                Text(localized: "Views: \(manifest.savedViews)").font(.system(size: 11))
                Spacer()
            }
            .foregroundColor(theme.secondaryText)
            Text(localized: "Exported on \(manifest.exportedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 10))
                .foregroundColor(theme.tertiaryText)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground)
        )
    }

    private func beginBundleExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = []
        panel.nameFieldStringValue = currentAgent.displayName
        panel.canCreateDirectories = true
        panel.title = L("Export Bundle")
        panel.message = String(
            localized: "Pick a folder for the .osaurus-agent bundle.",
            bundle: .module
        )
        guard panel.runModal() == .OK, let url = panel.url else { return }
        bundleExportDestination = url.deletingLastPathComponent()
        bundlePassphraseInput = ""
        bundleConfirmPassphraseInput = ""
    }

    private func beginBundleImport() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = []
        panel.title = L("Import Bundle")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        bundleImportSource = url
        bundlePassphraseInput = ""
    }

    private func performBundleExport() {
        guard let destination = bundleExportDestination else { return }
        let passphrase = bundlePassphraseInput
        bundleExportDestination = nil
        bundlePassphraseInput = ""
        bundleConfirmPassphraseInput = ""
        isBundleBusy = true
        let agentId = currentAgent.id
        Task {
            do {
                let result = try await AgentBundleService.shared.exportBundle(
                    agentId: agentId,
                    passphrase: passphrase,
                    destinationDirectory: destination
                )
                await MainActor.run {
                    isBundleBusy = false
                    bundleSuccessMessage = "Bundle saved to \(result.bundleURL.lastPathComponent)."
                }
            } catch {
                await MainActor.run {
                    isBundleBusy = false
                    bundleErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func performBundleImport() {
        guard let source = bundleImportSource else { return }
        let passphrase = bundlePassphraseInput
        bundleImportSource = nil
        bundlePassphraseInput = ""
        isBundleBusy = true
        Task {
            do {
                let preview = try await AgentBundleService.shared.openBundleForReview(
                    url: source,
                    passphrase: passphrase
                )
                await MainActor.run {
                    isBundleBusy = false
                    bundleImportPreview = preview
                }
            } catch {
                await MainActor.run {
                    isBundleBusy = false
                    bundleErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func activateBundlePreview() {
        guard let preview = bundleImportPreview else { return }
        bundleImportPreview = nil
        isBundleBusy = true
        Task {
            do {
                let imported = try await AgentBundleService.shared.activate(preview: preview)
                await MainActor.run {
                    isBundleBusy = false
                    agentManager.refresh()
                    bundleSuccessMessage = "Imported \(imported.displayName)."
                }
            } catch {
                await MainActor.run {
                    isBundleBusy = false
                    bundleErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func discardBundlePreview() {
        guard let preview = bundleImportPreview else { return }
        bundleImportPreview = nil
        Task { await AgentBundleService.shared.discard(preview: preview) }
    }

    /// Wipe per-agent persisted DB + scheduler state for this agent.
    /// Lives here (rather than on `AgentManager`) because the feature
    /// surface is otherwise self-contained: the agent itself is
    /// kept and the toggle stays on, so the next write will simply
    /// re-create the DB lazily.
    private func deleteAgentDatabaseData() {
        let agentId = agent.id
        // The agent itself stays, so we close + drop the disk files
        // and forget any cached per-agent serial queue. The next DB
        // write reopens lazily and the agent rebuilds its own
        // tables from scratch — exactly the cold-start path.
        // begin/end so open Database views reload once the wipe settles.
        AgentMutationActivity.shared.begin(agentId)
        defer { AgentMutationActivity.shared.end(agentId) }
        do {
            try AgentDatabaseStore.shared.deleteOnDisk(for: agentId)
        } catch {
            _ = ToastManager.shared.error(
                L("Couldn't delete the database"), message: error.localizedDescription)
            return
        }
        do {
            try SchedulerDatabase.shared.deleteAllForAgent(agentId)
        } catch {
            print(
                "[Configure] Failed to delete scheduler rows for \(agentId): \(error)"
            )
        }
        LocalAgentBridge.shared.forget(agentId: agentId)
        AgentManager.shared.clearStorageWarning(for: agentId)
        showSuccess("Deleted the agent's database")
    }

    private func featureToggleRow(title: LocalizedStringKey, subtitle: LocalizedStringKey, isOn: Binding<Bool>)
        -> some View
    {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                Text(subtitle, bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                .labelsHidden()
                .onChange(of: isOn.wrappedValue) { _ in debouncedSave() }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(theme.inputBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Plugin Tab Content

    @ViewBuilder
    private func pluginTabContent(for pid: String) -> some View {
        if let loaded = PluginManager.shared.loadedPlugin(for: pid) {
            let pluginName = loaded.plugin.manifest.name ?? pid
            tabHelperText(String(format: L("Configure %@ settings for this agent."), pluginName))

            if loaded.plugin.manifest.instructions != nil || pluginInstructionsMap[pid] != nil {
                pluginInstructionsCard(for: loaded)
            }

            if let configSpec = loaded.plugin.manifest.capabilities.config {
                AgentDetailSection(title: L("Configuration"), icon: "slider.horizontal.3") {
                    PluginConfigView(
                        pluginId: pid,
                        agentId: agent.id,
                        configSpec: configSpec,
                        plugin: loaded.plugin
                    )
                }
            }

            if !loaded.routes.isEmpty {
                pluginRoutesCard(for: loaded)
            }

            pluginDiagnosticsCard(for: pid)
        }
    }

    /// One-shot warnings emitted by `PluginOnceLogger` for this plugin
    /// (NULL on_chunk callback, agent-scope override attempts, missing
    /// agent context on background threads, oversized config_set, etc.).
    /// Surfaces them in the plugin detail UI so authors don't have to
    /// grep `Console.app` to find ABI misuse the host has already
    /// flagged. Hidden when the plugin has no warnings yet.
    @ViewBuilder
    private func pluginDiagnosticsCard(for pluginId: String) -> some View {
        let entries = PluginOnceLogger.entries(forPlugin: pluginId)
        if !entries.isEmpty {
            AgentDetailSection(title: L("Diagnostics"), icon: "exclamationmark.triangle") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        String(
                            format: L("Host emitted %d one-shot warning%@ for this plugin."),
                            entries.count,
                            entries.count == 1 ? "" : "s"
                        )
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.secondaryText)
                    .padding(.horizontal, 16)

                    // Most-recent first so the latest issue is at the
                    // top — matches how console viewers usually order.
                    ForEach(entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.message)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(theme.primaryText)
                                .textSelection(.enabled)
                            Text(entry.date.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 10))
                                .foregroundColor(theme.tertiaryText)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(theme.cardBackground.opacity(0.4))
                        )
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    /// Tab label for a failed plugin. Prefers the manifest display
    /// name when we managed to decode the manifest before the failure,
    /// falling back to the plugin id. Suffix `(Failed)` keeps the
    /// failure unambiguous in the tab strip.
    private func failedPluginTabLabel(for failed: PluginManager.FailedPlugin) -> String {
        let base = failed.lastKnownManifest?.name ?? failed.pluginId
        return "\(base) (Failed)"
    }

    /// Tab body for a plugin in `PluginManager.failedPlugins`. Names
    /// the likely cause (misaligned `osr_host_api` mirror), shows the
    /// install path with a Reveal-in-Finder shortcut, and surfaces
    /// two confirmation-gated actions: Retry (re-runs the same dylib,
    /// will crash again if unfixed) and Uninstall (wipes the plugin
    /// directory and secrets — the escape hatch).
    @ViewBuilder
    private func failedPluginTabContent(for pid: String) -> some View {
        let display = PluginManager.shared.failedPlugins[pid]?.lastKnownManifest?.name ?? pid
        let error =
            PluginManager.shared.loadError(for: pid)
            ?? "The host failed to load this plugin and the underlying error was not captured."
        let installPath = PluginInstallManager.toolsPluginDirectory(pluginId: pid).path

        tabHelperText(
            String(format: L("\u{201C}%@\u{201D} could not be loaded for this agent."), display)
        )

        AgentDetailSection(title: L("Plugin failed to load"), icon: "exclamationmark.triangle.fill") {
            VStack(alignment: .leading, spacing: 14) {
                failedPluginField(label: "Error") {
                    Text(error)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(theme.cardBackground.opacity(0.6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(Color.orange.opacity(0.4), lineWidth: 1)
                                )
                        )
                }

                failedPluginField(label: "Plugin id") {
                    Text(pid)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .textSelection(.enabled)
                }

                failedPluginField(
                    label: "Install path",
                    trailing: { revealInFinderButton(path: installPath) }
                ) {
                    Text(installPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }

                failedPluginField(label: "Most likely cause") {
                    Text(
                        "The plugin's `osr_host_api` mirror struct does not match the host's v6 layout — most often the v5 `log_structured` slot is skipped, which shifts every later slot by 8 bytes. The plugin then dispatches `host->free_string` to the wrong host trampoline and `libc free()` aborts on a non-malloc pointer, killing the host. See `docs/plugins/HOST_API.md → Mirror Struct Audit` and `docs/plugins/ABI_VERSIONS.md` for the pinned offsets and the documented v1..v6 evolution.",
                        bundle: .module
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    failedPluginActionButton(
                        title: "Retry Load",
                        icon: "arrow.clockwise",
                        tint: theme.primaryText,
                        background: theme.cardBackground.opacity(0.6),
                        border: theme.tertiaryText.opacity(0.4),
                        helpText: "Re-load this plugin. Will crash again if the underlying bug is unfixed."
                    ) {
                        pendingFailedPluginRetry = pid
                    }

                    failedPluginActionButton(
                        title: "Uninstall Plugin",
                        icon: "trash",
                        tint: .red,
                        background: Color.red.opacity(0.15),
                        border: Color.red.opacity(0.5),
                        helpText: "Permanently delete this plugin from disk so the host stops trying to load it."
                    ) {
                        pendingFailedPluginUninstall = pid
                    }

                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }

        pluginDiagnosticsCard(for: pid)
    }

    /// Labeled section block used inside `failedPluginTabContent`.
    /// `trailing` is rendered to the right of the label (e.g. the
    /// "Reveal in Finder" button on the install-path row).
    @ViewBuilder
    private func failedPluginField<Trailing: View, Content: View>(
        label: LocalizedStringKey,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label, bundle: .module)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
                    .textCase(.uppercase)
                Spacer()
                trailing()
            }
            content()
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func failedPluginField<Content: View>(
        label: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        failedPluginField(label: label, trailing: { EmptyView() }, content: content)
    }

    private func revealInFinderButton(path: String) -> some View {
        Button {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .font(.system(size: 10, weight: .semibold))
                Text("Reveal in Finder", bundle: .module)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundColor(theme.accentColor)
        }
        .buttonStyle(.plain)
    }

    private func failedPluginActionButton(
        title: LocalizedStringKey,
        icon: String,
        tint: Color,
        background: Color,
        border: Color,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title, bundle: .module)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(background))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border, lineWidth: 1))
            .foregroundColor(tint)
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    /// Drops the `pid` quarantine entry (and the stale
    /// `.currently_loading` marker) then triggers a forced reload of
    /// all plugins. Only invoked from the `pendingFailedPluginRetry`
    /// alert's primary button so the user has explicitly acknowledged
    /// that the plugin may crash again.
    private func confirmRetryFailedPlugin(_ pid: String) {
        PluginManager.removeFromQuarantine(pid)
        Task {
            await PluginManager.shared.loadAll(forceReload: true)
        }
    }

    /// Routes through `PluginRepositoryService.uninstall` so secrets,
    /// skills, and the install directory are cleaned up the same way
    /// the Tools manager would handle a normal uninstall. Also wipes
    /// the quarantine entry so a future re-install starts clean.
    private func confirmUninstallFailedPlugin(_ pid: String) {
        PluginManager.removeFromQuarantine(pid)
        Task {
            try? await PluginRepositoryService.shared.uninstall(pluginId: pid)
        }
    }

    @ViewBuilder
    private func pluginInstructionsCard(for loaded: PluginManager.LoadedPlugin) -> some View {
        let pid = loaded.plugin.id
        let manifestDefault = loaded.plugin.manifest.instructions ?? ""

        AgentDetailSection(title: L("Instructions"), icon: "text.bubble") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Customize how the AI uses this plugin.", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)

                    Spacer()

                    if let current = pluginInstructionsMap[pid],
                        !manifestDefault.isEmpty,
                        current.trimmingCharacters(in: .whitespacesAndNewlines)
                            != manifestDefault.trimmingCharacters(in: .whitespacesAndNewlines)
                    {
                        Button {
                            pluginInstructionsMap[pid] = manifestDefault
                            debouncedSave()
                        } label: {
                            Text("Reset to Default", bundle: .module)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(theme.accentColor)
                    }
                }

                ZStack(alignment: .topLeading) {
                    if (pluginInstructionsMap[pid] ?? "").isEmpty {
                        Text("Custom instructions for this plugin...", bundle: .module)
                            .font(.system(size: 12))
                            .foregroundColor(theme.placeholderText)
                            .padding(.top, 10)
                            .padding(.leading, 14)
                            .allowsHitTesting(false)
                    }

                    TextEditor(
                        text: Binding(
                            get: { pluginInstructionsMap[pid] ?? manifestDefault },
                            set: { pluginInstructionsMap[pid] = $0 }
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 80, maxHeight: 160)
                    .padding(10)
                }
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )
            }
            .onChange(of: pluginInstructionsMap) { _ in debouncedSave() }
        }
    }

    /// Per-plugin route list. `AgentRelayBaseURLProvider` localizes
    /// the `RelayTunnelManager.shared` observation needed to resolve
    /// the public `<base>/plugins/<id>` URL when the tunnel is live.
    @ViewBuilder
    private func pluginRoutesCard(for loaded: PluginManager.LoadedPlugin) -> some View {
        AgentRelayBaseURLProvider(agentId: agent.id, pluginId: loaded.plugin.id) { tunnelBaseURL in
            self.pluginRoutesCardContent(for: loaded, tunnelBaseURL: tunnelBaseURL)
        }
    }

    @ViewBuilder
    private func pluginRoutesCardContent(
        for loaded: PluginManager.LoadedPlugin,
        tunnelBaseURL: String?
    ) -> some View {
        let pid = loaded.plugin.id

        AgentDetailSection(title: L("Route Endpoints"), icon: "arrow.left.arrow.right") {
            VStack(alignment: .leading, spacing: 16) {
                if let baseURL = tunnelBaseURL {
                    routeBaseURLRow(
                        label: "Public URL",
                        url: baseURL,
                        dotColor: theme.successColor
                    )
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 10))
                            .foregroundColor(theme.tertiaryText)
                        Text("Enable relay in the Sandbox tab to get a public URL.", bundle: .module)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(loaded.routes.enumerated()), id: \.element.id) { idx, route in
                        if idx > 0 {
                            Divider().opacity(0.3)
                        }
                        routeRow(route: route, pluginId: pid, baseURL: tunnelBaseURL)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.tertiaryBackground.opacity(0.3))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )
            }
        }
    }

    private func routeBaseURLRow(label: String, url: String, dotColor: Color) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)

            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(theme.tertiaryText)
                .frame(width: 60, alignment: .leading)

            Text(url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(theme.accentColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            Spacer(minLength: 4)

            routeCopyButton(url: url)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(dotColor.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(dotColor.opacity(0.15), lineWidth: 1)
                )
        )
    }

    private func routeRow(route: PluginManifest.RouteSpec, pluginId: String, baseURL: String?) -> some View {
        let fullPath = "/plugins/\(pluginId)\(route.path)"
        let fullURL = baseURL.map { "\($0)\(route.path)" }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(route.methods.joined(separator: ", "))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(routeMethodColor(route.methods.first ?? "GET"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(routeMethodColor(route.methods.first ?? "GET").opacity(0.12))
                    )

                Text(fullPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)

                Spacer()

                Text(route.auth.rawValue)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(routeAuthColor(route.auth))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(routeAuthColor(route.auth).opacity(0.12))
                    )

                if let url = fullURL {
                    routeCopyButton(url: url)
                }
            }

            if let desc = route.description, !desc.isEmpty {
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func routeCopyButton(url: String) -> some View {
        let isCopied = copiedRouteURL == url
        return Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url, forType: .string)
            copiedRouteURL = url
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if copiedRouteURL == url { copiedRouteURL = nil }
            }
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(isCopied ? theme.successColor : theme.tertiaryText)
                .frame(width: 20, height: 20)
                .background(Circle().fill(theme.tertiaryBackground.opacity(0.5)))
        }
        .buttonStyle(PlainButtonStyle())
        .help(isCopied ? Text(localized: "Copied") : Text(localized: "Copy URL"))
    }

    private func routeMethodColor(_ method: String) -> Color {
        switch method.uppercased() {
        case "GET": return .green
        case "POST": return .blue
        case "PUT", "PATCH": return .orange
        case "DELETE": return .red
        default: return theme.accentColor
        }
    }

    private func routeAuthColor(_ auth: PluginManifest.RouteAuth) -> Color {
        switch auth {
        case .none: return .green
        case .verify: return .orange
        case .owner: return .blue
        }
    }

    // MARK: - Sandbox Tab Sections

    @ViewBuilder
    private var sandboxSection: some View {
        let sandboxAvailable = SandboxManager.State.shared.availability.isAvailable
        let sandboxRunning = SandboxManager.State.shared.status == .running
        let execConfig = agentManager.effectiveAutonomousExec(for: agent.id)

        let subtitle: String = {
            if sandboxRunning { return L("Running") }
            if sandboxAvailable { return L("Not Running") }
            return L("Unavailable")
        }()

        AgentDetailSection(title: L("Sandbox"), icon: "shippingbox", subtitle: subtitle) {
            VStack(alignment: .leading, spacing: 16) {
                if !sandboxAvailable {
                    AgentSectionEmptyState(
                        icon: "shippingbox",
                        title: "Sandbox unavailable",
                        hint:
                            "Container-based execution requires macOS 26 or later. Native plugins continue to work normally on this device."
                    )
                } else if !sandboxRunning {
                    workspaceFolderRow
                    AgentSectionEmptyState(
                        icon: "shippingbox",
                        title: "Sandbox not running",
                        hint:
                            "Start the sandbox container from the Sandbox status bar to enable autonomous execution and plugin creation."
                    )
                    secretsSubsection
                } else {
                    workspaceFolderRow
                    sandboxExecToggles(execConfig: execConfig)
                    secretsSubsection
                }
            }
        }
    }

    /// Row inside the agent's Sandbox section that reveals the agent's
    /// host-side workspace folder in Finder. The folder is the same one
    /// bind-mounted into the guest at `/workspace/agents/<linuxName>/`,
    /// so any edit the user makes from Finder is visible to the agent
    /// immediately. `OsaurusPaths.revealInFinder` lazily creates the
    /// directory so agents that have never executed inside the
    /// sandbox still get a usable folder.
    private var workspaceFolderRow: some View {
        let linuxName = SandboxAgentProvisioner.linuxName(for: agent.id.uuidString)
        let workspaceURL = OsaurusPaths.containerAgentDir(linuxName)
        let isProvisioned = SandboxManager.State.shared.status != .notProvisioned

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Workspace Folder", bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                Text(
                    "Browse and edit files in this agent's /workspace/agents/… home.",
                    bundle: .module
                )
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
            }
            Spacer()
            Button {
                OsaurusPaths.revealInFinder(workspaceURL)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Open in Finder", bundle: .module)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(theme.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.accentColor.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(theme.accentColor.opacity(0.2), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(!isProvisioned)
            .opacity(isProvisioned ? 1 : 0.45)
            .help(
                isProvisioned
                    ? "Reveal this agent's sandbox home folder in Finder."
                    : "Set up the sandbox to enable the workspace."
            )
        }
    }

    @ViewBuilder
    private func sandboxExecToggles(execConfig: AutonomousExecConfig?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sandboxToggleRow(
                title: "Autonomous Execution",
                subtitle: "Allow agent to run arbitrary commands in the sandbox",
                isOn: execConfig?.enabled ?? false
            ) { enabled in
                updateAutonomousExec(from: execConfig) { $0.enabled = enabled }
            }

            if execConfig?.enabled == true {
                sandboxToggleRow(
                    title: "Plugin Creation",
                    subtitle: "Agent can create its own tools as plugins",
                    isOn: execConfig?.pluginCreate ?? false
                ) { create in
                    updateAutonomousExec(from: execConfig) { $0.pluginCreate = create }
                }
            }
        }
    }

    private func sandboxToggleRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        isOn: Bool,
        onChange: @escaping (Bool) -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                Text(subtitle, bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: onChange))
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                .labelsHidden()
        }
    }

    private func updateAutonomousExec(
        from current: AutonomousExecConfig?,
        _ mutate: (inout AutonomousExecConfig) -> Void
    ) {
        var config = current ?? .default
        mutate(&config)
        Task { @MainActor in
            do {
                try await agentManager.updateAutonomousExec(config, for: agent.id)
            } catch {
                ToastManager.shared.error(
                    L("Failed to update sandbox access"),
                    message: error.localizedDescription
                )
            }
        }
    }

    @ViewBuilder
    private var secretsSubsection: some View {
        let savedCount = agentSecrets.filter { !$0.isNew }.count

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AgentSheetSectionLabel("SECRETS")
                if savedCount > 0 {
                    Text("\(savedCount)", bundle: .module)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(theme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(theme.tertiaryBackground))
                }
                Spacer()
                addSecretButton
            }

            Text(
                "Secrets are injected as environment variables when this agent runs commands or plugins in the sandbox.",
                bundle: .module
            )
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)

            if agentSecrets.isEmpty {
                Text("No secrets configured", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundColor(theme.tertiaryText)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(agentSecrets.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            Divider().background(theme.primaryBorder)
                        }
                        AgentSecretRow(
                            entry: entry,
                            isEditing: editingSecretEntryId == entry.id,
                            theme: theme,
                            onCommit: { commitAgentSecret(entryId: entry.id, key: $0, value: $1) },
                            onDelete: { deleteAgentSecret(entryId: entry.id, key: entry.key) },
                            onStartEditing: { editingSecretEntryId = entry.id }
                        )
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var addSecretButton: some View {
        Button(action: addAgentSecret) {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                Text("Add", bundle: .module)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(theme.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(theme.accentColor.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(theme.accentColor.opacity(0.2), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    @ViewBuilder
    private var bonjourSection: some View {
        AgentDetailSection(title: "Bonjour", icon: "antenna.radiowaves.left.and.right") {
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    "Advertise this agent on your local network via Bonjour so nearby devices can discover it automatically.",
                    bundle: .module
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Network Discovery", bundle: .module)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.primaryText)
                        Text("Broadcast this agent as a \(BonjourAdvertiser.serviceType) service", bundle: .module)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                    }

                    Spacer()

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { currentAgent.bonjourEnabled },
                            set: { newValue in
                                var updated = currentAgent
                                updated.bonjourEnabled = newValue
                                agentManager.update(updated)
                                showSaveIndicator()
                            }
                        )
                    )
                    .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                    .labelsHidden()
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )

                if currentAgent.bonjourEnabled {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(theme.warningColor)
                        Text("Your server is exposed to the local network while Bonjour is enabled.", bundle: .module)
                            .font(.system(size: 11))
                            .foregroundColor(theme.secondaryText)
                    }
                }
            }
        }
    }

    /// Relay tunnel toggle + live status. Live reads happen inside
    /// `AgentDetailRelaySection`, the only place observing
    /// `RelayTunnelManager.shared`.
    @ViewBuilder
    private var relaySection: some View {
        let hasIdentity = currentAgent.agentAddress != nil && currentAgent.agentIndex != nil
        if hasIdentity {
            AgentDetailRelaySection(
                theme: theme,
                agentId: agent.id,
                agentAddress: currentAgent.agentAddress,
                showRelayConfirmation: $showRelayConfirmation,
                copiedRelayURL: $copiedRelayURL
            )
        }
    }

    /// Single quick-actions block surfaced under Custom in the merged
    /// Empty State section. Now that work mode is gone, there's only
    /// one list — `chatQuickActions` — so we label the group "Action
    /// Bar" rather than "Chat" to match the surrounding section copy.
    private var actionBarBlock: some View {
        quickActionsModeGroup(
            label: "Action Bar",
            icon: "bolt.fill",
            actions: $chatQuickActions,
            defaults: AgentQuickAction.defaultChatQuickActions
        )
    }

    private func quickActionsModeGroup(
        label: String,
        icon: String,
        actions: Binding<[AgentQuickAction]?>,
        defaults: [AgentQuickAction]
    ) -> some View {
        // A list saved empty by an older build still reads as hidden.
        let enabled = chatQuickActionsHidden != true && actions.wrappedValue?.isEmpty != true
        let resolved = actions.wrappedValue ?? defaults
        let isCustomized = actions.wrappedValue?.isEmpty == false

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)

                Text(!enabled ? "Hidden" : isCustomized ? "\(resolved.count) custom" : "Default")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.tertiaryText)

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(
                        get: { enabled },
                        set: { newEnabled in
                            // Only flips the flag, so the list survives (#3695).
                            chatQuickActionsHidden = newEnabled ? nil : true
                            // A list saved empty by an older build has nothing to
                            // restore; showing the bar again shows the defaults.
                            if newEnabled, actions.wrappedValue?.isEmpty == true { actions.wrappedValue = nil }
                            editingQuickActionId = nil
                            debouncedSave()
                        }
                    )
                )
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                .labelsHidden()
                .controlSize(.small)
            }

            if enabled {
                VStack(spacing: 0) {
                    ForEach(Array(resolved.enumerated()), id: \.element.id) { index, action in
                        if index > 0 {
                            Divider().background(theme.primaryBorder)
                        }
                        quickActionRow(
                            action: action,
                            index: index,
                            actions: actions,
                            isCustomized: isCustomized
                        )
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 12) {
                    Button {
                        if actions.wrappedValue == nil {
                            actions.wrappedValue = defaults
                        }
                        let newAction = AgentQuickAction(icon: "star", text: "", prompt: "")
                        actions.wrappedValue!.append(newAction)
                        editingQuickActionId = newAction.id
                        debouncedSave()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Add", bundle: .module)
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundColor(theme.accentColor)
                    }
                    .buttonStyle(PlainButtonStyle())

                    if isCustomized {
                        Button {
                            showResetQuickActionsConfirm = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 10))
                                Text("Reset to Defaults", bundle: .module)
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundColor(theme.secondaryText)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }

                    Spacer()
                }
            }
        }
    }

    private func quickActionRow(
        action: AgentQuickAction,
        index: Int,
        actions: Binding<[AgentQuickAction]?>,
        isCustomized: Bool
    ) -> some View {
        let isEditing = editingQuickActionId == action.id

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: action.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(action.text.isEmpty ? "Untitled" : action.text)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(action.text.isEmpty ? theme.placeholderText : theme.primaryText)
                        .lineLimit(1)
                    Text(action.prompt.isEmpty ? "No prompt" : action.prompt)
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                        .lineLimit(1)
                }

                Spacer()

                if isCustomized {
                    HStack(spacing: 4) {
                        Button {
                            editingQuickActionId = isEditing ? nil : action.id
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(isEditing ? theme.accentColor : theme.tertiaryText)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(PlainButtonStyle())

                        if index > 0 {
                            Button {
                                moveQuickAction(in: actions, from: index, direction: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(theme.tertiaryText)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }

                        if index < (actions.wrappedValue?.count ?? 0) - 1 {
                            Button {
                                moveQuickAction(in: actions, from: index, direction: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(theme.tertiaryText)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }

                        Button {
                            deleteQuickAction(in: actions, at: index)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(theme.tertiaryText)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture {
                if isCustomized {
                    editingQuickActionId = isEditing ? nil : action.id
                }
            }

            if isEditing, isCustomized {
                VStack(spacing: 10) {
                    Divider().background(theme.primaryBorder)

                    HStack(spacing: 10) {
                        StyledTextField(
                            placeholder: "SF Symbol name",
                            text: quickActionBinding(in: actions, for: action.id, keyPath: \.icon),
                            icon: "star"
                        )
                        .frame(width: 160)

                        StyledTextField(
                            placeholder: "Display text",
                            text: quickActionBinding(in: actions, for: action.id, keyPath: \.text),
                            icon: "textformat"
                        )
                    }

                    StyledTextField(
                        placeholder: "Prompt prefix (e.g. 'Explain ')",
                        text: quickActionBinding(in: actions, for: action.id, keyPath: \.prompt),
                        icon: "text.cursor"
                    )
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isEditing)
    }

    private func quickActionBinding(
        in actions: Binding<[AgentQuickAction]?>,
        for id: UUID,
        keyPath: WritableKeyPath<AgentQuickAction, String>
    ) -> Binding<String> {
        Binding(
            get: {
                actions.wrappedValue?.first(where: { $0.id == id })?[keyPath: keyPath] ?? ""
            },
            set: { newValue in
                if let idx = actions.wrappedValue?.firstIndex(where: { $0.id == id }) {
                    actions.wrappedValue?[idx][keyPath: keyPath] = newValue
                    // An edited starter is the person's now: a re-import leaves it.
                    actions.wrappedValue?[idx].source = nil
                    debouncedSave()
                }
            }
        )
    }

    private func resetQuickActions() {
        chatQuickActions = nil
        editingQuickActionId = nil
        debouncedSave()
    }

    private func moveQuickAction(in actions: Binding<[AgentQuickAction]?>, from index: Int, direction: Int) {
        guard var list = actions.wrappedValue else { return }
        let newIndex = index + direction
        guard newIndex >= 0, newIndex < list.count else { return }
        list.swapAt(index, newIndex)
        actions.wrappedValue = list
        debouncedSave()
    }

    private func deleteQuickAction(in actions: Binding<[AgentQuickAction]?>, at index: Int) {
        guard actions.wrappedValue != nil else { return }
        let deletedId = actions.wrappedValue![index].id
        actions.wrappedValue!.remove(at: index)
        if editingQuickActionId == deletedId {
            editingQuickActionId = nil
        }
        debouncedSave()
    }

    private var themeSection: some View {
        AgentDetailSection(title: "Visual Theme", icon: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 12) {
                themePickerGrid

                Text("Optionally assign a visual theme to this agent.", bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
            }
        }
    }

    @ViewBuilder
    private var themePickerGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            ThemeOptionCard(
                name: "Default",
                colors: [theme.accentColor, theme.primaryBackground, theme.successColor],
                isSelected: selectedThemeId == nil,
                onSelect: {
                    selectedThemeId = nil; saveAgent()
                }
            )

            ForEach(themeManager.installedThemes, id: \.metadata.id) { customTheme in
                ThemeOptionCard(
                    name: customTheme.metadata.name,
                    colors: [
                        Color(themeHex: customTheme.colors.accentColor),
                        Color(themeHex: customTheme.colors.primaryBackground),
                        Color(themeHex: customTheme.colors.successColor),
                    ],
                    isSelected: selectedThemeId == customTheme.metadata.id,
                    onSelect: {
                        selectedThemeId = customTheme.metadata.id; saveAgent()
                    }
                )
            }
        }
    }

    // MARK: - Automation Tab Sections

    private var schedulesSection: some View {
        AgentDetailSection(
            title: L("Schedules"),
            icon: "clock.fill",
            subtitle: linkedSchedules.isEmpty ? L("None") : "\(linkedSchedules.count)"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if linkedSchedules.isEmpty {
                    AgentSectionEmptyState(
                        icon: "clock.badge.questionmark",
                        title: "No schedules yet",
                        hint:
                            "Schedule this agent to run on a recurring cadence — perfect for daily briefings or automated check-ins.",
                        actionLabel: "Create Schedule",
                        action: { showCreateSchedule = true }
                    )
                } else {
                    ForEach(linkedSchedules) { schedule in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(schedule.isEnabled ? theme.successColor : theme.tertiaryText)
                                .frame(width: 8, height: 8)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(schedule.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(theme.primaryText)

                                HStack(spacing: 8) {
                                    Text(schedule.frequency.displayDescription)
                                        .font(.system(size: 11))
                                        .foregroundColor(theme.secondaryText)

                                    if let nextRun = schedule.nextRunDescription {
                                        Text("Next: \(nextRun)", bundle: .module)
                                            .font(.system(size: 10))
                                            .foregroundColor(theme.tertiaryText)
                                    }
                                }
                            }

                            Spacer()

                            AgentScheduleActionMenu(
                                schedule: schedule,
                                isRunning: scheduleManager.isRunning(schedule.id),
                                onEdit: { editingSchedule = schedule },
                                onRunNow: {
                                    switch scheduleManager.runNow(schedule.id) {
                                    case .started:
                                        showSuccess("Started \"\(schedule.name)\"")
                                    case .alreadyRunning:
                                        showSuccess("\"\(schedule.name)\" is already running")
                                    case .notFound:
                                        break
                                    }
                                },
                                onToggle: { enabled in
                                    scheduleManager.setEnabled(schedule.id, enabled: enabled)
                                },
                                onDelete: {
                                    scheduleManager.delete(id: schedule.id)
                                    showSuccess("Deleted \"\(schedule.name)\"")
                                }
                            )

                            Text(schedule.isEnabled ? "Active" : "Paused")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(schedule.isEnabled ? theme.successColor : theme.tertiaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(
                                            (schedule.isEnabled ? theme.successColor : theme.tertiaryText).opacity(0.1)
                                        )
                                )
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(theme.inputBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(theme.inputBorder, lineWidth: 1)
                                )
                        )
                    }

                    Button {
                        showCreateSchedule = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 11))
                            Text("Create Schedule", bundle: .module)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(theme.accentColor)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
    }

    private var watchersSection: some View {
        AgentDetailSection(
            title: L("Watchers"),
            icon: "eye.fill",
            subtitle: linkedWatchers.isEmpty ? L("None") : "\(linkedWatchers.count)"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if linkedWatchers.isEmpty {
                    AgentSectionEmptyState(
                        icon: "eye.slash",
                        title: "No watchers yet",
                        hint: "Watch a folder for new files — the agent runs automatically whenever something changes.",
                        actionLabel: "Create Watcher",
                        action: { showCreateWatcher = true }
                    )
                } else {
                    ForEach(linkedWatchers) { watcher in
                        watcherRow(watcher)
                    }

                    Button {
                        showCreateWatcher = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 11))
                            Text("Create Watcher", bundle: .module)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(theme.accentColor)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
    }

    private func watcherRow(_ watcher: Watcher) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(watcher.isEnabled ? theme.successColor : theme.tertiaryText)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(watcher.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)

                HStack(spacing: 8) {
                    if let path = watcher.watchPath {
                        Text(path)
                            .font(.system(size: 11))
                            .foregroundColor(theme.secondaryText)
                            .lineLimit(1)
                    }

                    if let lastTriggered = watcher.lastTriggeredAt {
                        Text("Last: \(lastTriggered.formatted(date: .abbreviated, time: .shortened))", bundle: .module)
                            .font(.system(size: 10))
                            .foregroundColor(theme.tertiaryText)
                    }
                }
            }

            Spacer()

            AgentWatcherActionMenu(
                watcher: watcher,
                isRunning: watcherManager.isRunning(watcher.id),
                onEdit: { editingWatcher = watcher },
                onRunNow: {
                    watcherManager.runNow(watcher.id)
                    showSuccess("Started \"\(watcher.name)\"")
                },
                onToggle: { enabled in
                    watcherManager.setEnabled(watcher.id, enabled: enabled)
                },
                onDelete: {
                    watcherManager.delete(id: watcher.id)
                    showSuccess("Deleted \"\(watcher.name)\"")
                }
            )

            Text(watcher.isEnabled ? "Active" : "Paused")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(watcher.isEnabled ? theme.successColor : theme.tertiaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill((watcher.isEnabled ? theme.successColor : theme.tertiaryText).opacity(0.1))
                )
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(theme.inputBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Memory Tab Sections

    private var historySection: some View {
        AgentDetailSection(
            title: L("History"),
            icon: "clock.arrow.circlepath",
            subtitle: "\(chatSessions.count) chat\(chatSessions.count == 1 ? "" : "s")"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(theme.accentColor)
                            Text("RECENT CHATS", bundle: .module)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(theme.secondaryText)
                                .tracking(0.3)
                        }
                        Spacer()
                        Button {
                            _ = ChatWindowManager.shared.createWindow(agentId: agent.id)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus")
                                    .font(.system(size: 9, weight: .semibold))
                                Text("New Chat", bundle: .module)
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundColor(theme.accentColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }

                    if chatSessions.isEmpty {
                        AgentSectionEmptyState(
                            icon: "bubble.left.and.bubble.right.fill",
                            title: "No chats yet",
                            hint:
                                "Start a conversation to build this agent's memory — history, pinned facts, and episode summaries all flow from here.",
                            actionLabel: "New Chat",
                            action: { _ = ChatWindowManager.shared.createWindow(agentId: agent.id) }
                        )
                    } else {
                        ForEach(chatSessions.prefix(5)) { session in
                            ClickableHistoryRow {
                                ChatWindowManager.shared.createWindow(
                                    agentId: agent.id,
                                    sessionData: session
                                )
                            } content: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(session.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(theme.primaryText)
                                            .lineLimit(1)

                                        Text(session.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 10))
                                            .foregroundColor(theme.tertiaryText)
                                    }
                                    Spacer()
                                    HStack(spacing: 4) {
                                        let turnCount =
                                            sessionTurnCounts[session.id]
                                            ?? session.turns.count
                                        Text(turnCount == 1 ? L("1 turn") : L("\(turnCount) turns"))
                                            .font(.system(size: 10))
                                            .foregroundColor(theme.tertiaryText)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 8, weight: .medium))
                                            .foregroundColor(theme.tertiaryText)
                                    }
                                }
                            }
                        }
                        if chatSessions.count > 5 {
                            Text("and \(chatSessions.count - 5) more...", bundle: .module)
                                .font(.system(size: 11))
                                .foregroundColor(theme.tertiaryText)
                                .padding(.leading, 4)
                        }
                    }
                }

            }
        }
    }

    private var pinnedFactsSection: some View {
        AgentDetailSection(
            title: L("Pinned Facts"),
            icon: "pin.fill",
            subtitle: pinnedFacts.isEmpty ? L("None") : "\(pinnedFacts.count)"
        ) {
            if pinnedFacts.isEmpty {
                AgentSectionEmptyState(
                    icon: "pin.slash",
                    title: "No pinned facts yet",
                    hint:
                        "Facts are promoted from session distillations once they accumulate enough salience. Keep chatting and they'll show up here."
                )
            } else {
                PinnedFactsPanel(
                    facts: pinnedFacts,
                    onDelete: { factId in
                        deletePinnedFact(factId)
                    }
                )
            }
        }
    }

    private var episodesSection: some View {
        AgentDetailSection(
            title: L("Episodes"),
            icon: "doc.text",
            subtitle: episodes.isEmpty ? L("None") : "\(episodes.count)"
        ) {
            if episodes.isEmpty {
                AgentSectionEmptyState(
                    icon: "doc.text.magnifyingglass",
                    title: "No episodes yet",
                    hint:
                        "After each chat, the agent distills the conversation into a short summary. Episodes accumulate here so the agent can recall past sessions."
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    let displayed = showAllSummaries ? episodes : Array(episodes.prefix(10))

                    ForEach(Array(displayed.enumerated()), id: \.element.id) { index, episode in
                        if index > 0 {
                            Divider().opacity(0.5)
                        }
                        EpisodeRow(episode: episode)
                    }

                    if episodes.count > 10 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAllSummaries.toggle()
                            }
                        } label: {
                            Text(showAllSummaries ? "Show Less" : "View All \(episodes.count) Episodes")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(theme.accentColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.top, 8)
                    }
                }
            }
        }
    }

    /// Danger Zone on the Advanced tab (upstream #2355 / #3697). Both actions
    /// reuse the ⋯ menu's confirmations: `presentDeleteAllData` is the only
    /// place data is deleted (through `AgentDataWiper`), and Delete Agent opens
    /// the existing `showDeleteConfirm` alert.
    private var dangerZoneSection: some View {
        SettingsDestructiveZone {
            SettingsDestructiveRow(
                title: "Delete All Data",
                description: "Remove this agent's chats and memory. The agent itself stays.",
                actionTitle: "Delete Data…",
                severity: .warning,
                anchorId: "agents.deleteData"
            ) {
                presentDeleteAllData()
            }
            SettingsDestructiveRow(
                title: "Delete Agent",
                description: "Remove this agent and any sandbox resources it uses. This can't be undone.",
                actionTitle: "Delete Agent…",
                anchorId: "agents.delete"
            ) {
                showDeleteConfirm = true
            }
        }
    }

    /// Confirmation alert with per-category checkboxes so the user picks
    /// exactly what to wipe. Uses `customContent` because the dialog stays up
    /// while the deletion runs (buttons disabled, spinner on the destructive one).
    private func presentDeleteAllData() {
        let selection = AgentDataWipeSelection()
        let requestId = UUID()
        let scope = alertScope
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: L("Delete Agent Data"),
                message: nil,
                // Never rendered (customContent owns the button row); the
                // absence of a cancel-role button means a click on the dimmed
                // overlay can't dismiss the dialog mid-deletion.
                buttons: [.destructive(L("Delete Selected")) {}],
                customContent: AnyView(
                    AgentDataWipeDialogContent(
                        selection: selection,
                        message: L(
                            "Choose what to permanently delete for \"\(currentAgent.name)\". The agent itself stays. This can't be undone."
                        ),
                        chatCount: chatSessions.count,
                        factCount: pinnedFacts.count,
                        episodeCount: episodes.count,
                        onCancel: {
                            ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                        },
                        onDelete: {
                            await performDeleteAllData(selection)
                            ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                        }
                    )
                ),
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }

    private func performDeleteAllData(_ selection: AgentDataWipeSelection) async {
        let wipeChats = selection.chats
        let wipeFacts = selection.pinnedFacts
        let wipeEpisodes = selection.episodes
        guard wipeChats || wipeFacts || wipeEpisodes else { return }
        let agentId = agent.id
        let agentScope = agentId.uuidString
        if wipeChats {
            await ChatSessionsManager.shared.deleteAll(for: agentId)
        }
        // Memory DB deletes run off the main actor (same rationale as
        // `loadMemoryData`). Embeddings are columns of these rows on Intel, so
        // there is no separate vector index to drop (upstream's
        // `MemorySearchService.deleteAgentIndex`). #3717: a failed delete is
        // reported instead of shown as success.
        let outcome = await Task.detached(priority: .userInitiated) {
            AgentDataWiper.wipeMemory(
                agentScope: agentScope,
                wipeFacts: wipeFacts,
                wipeEpisodes: wipeEpisodes,
                wipeChats: wipeChats
            )
        }.value
        guard agentId == agent.id else { return }
        refreshDetailCaches()
        loadMemoryData()
        if outcome.allSucceeded {
            showSuccess(L("Selected data deleted"))
        } else {
            _ = ToastManager.shared.error(
                L("Failed to delete selected memory data"),
                message: outcome.failureSummary
            )
        }
    }

    private func deletePinnedFact(_ factId: String) {
        do {
            try MemoryDatabase.shared.deletePinnedFact(id: factId)
        } catch {
            _ = ToastManager.shared.error(
                L("Failed to delete pinned fact"),
                message: error.localizedDescription
            )
            return
        }
        loadMemoryData()
        showSuccess("Pinned fact deleted")
    }

    // MARK: - Data Loading

    private func loadAgentData() {
        // The navigation selection can predate a change made in chat (#3291).
        let agent = currentAgent
        name = agent.name
        description = agent.description
        systemPrompt = agent.systemPrompt
        temperature = agent.temperature.map { String($0) } ?? ""
        maxTokens = agent.maxTokens.map { String($0) } ?? ""
        generationSettings = agent.generationSettings
        selectedThemeId = agent.themeId
        chatQuickActions = agent.chatQuickActions
        chatQuickActionsHidden = agent.chatQuickActionsHidden
        chatGreetingDraft = agent.chatGreeting ?? ""
        chatSubtitleDraft = agent.chatSubtitle ?? ""
        disableTools = agent.disableTools ?? false
        disableMemory = agent.disableMemory ?? false
        dbEnabled = agent.settings.dbEnabled
        webSearchEnabled = agent.settings.webSearchEnabled
        claudeCodeConfig = agentManager.effectiveClaudeCodeConfig(for: agent.id)
        agentRuntime = agentManager.effectiveRuntime(for: agent)
        autoSpeak = agent.autoSpeak ?? false
        ttsVoice = agent.ttsVoice ?? ""
        avatar = agent.avatar
        var instrMap: [String: String] = [:]
        let overrides = agent.pluginInstructions ?? [:]
        for loaded in PluginManager.shared.plugins {
            let pid = loaded.plugin.id
            if let text = overrides[pid] ?? loaded.plugin.manifest.instructions {
                instrMap[pid] = text
            }
        }
        pluginInstructionsMap = instrMap
    }

    private func loadMemoryData() {
        // Every database call here dispatch-syncs onto the DB's serial queue;
        // when that queue is busy with background writes the wait has hung
        // the appear path. Read off the main actor and publish back — same
        // pattern as `loadAgentSecrets`.
        let agentId = agent.id
        Task {
            let (facts, loadedEpisodes, counts) = await Task.detached(priority: .userInitiated) {
                let db = MemoryDatabase.shared
                if !db.isOpen { try? db.open() }
                let facts = (try? db.loadPinnedFacts(agentId: agentId.uuidString, limit: 200)) ?? []
                let loadedEpisodes =
                    (try? db.loadEpisodes(agentId: agentId.uuidString, limit: 100)) ?? []
                // Counts come from `sessions.turn_count` directly so the row's
                // "N turns" label is accurate without hydrating each session's
                // turn array (which only happens on click — the prior root cause
                // of the persistent "0 turns" display).
                let agentFilter: UUID? = (agentId == Agent.defaultId) ? nil : agentId
                let counts = ChatHistoryDatabase.shared.turnCounts(forAgent: agentFilter)
                return (facts, loadedEpisodes, counts)
            }.value
            guard agentId == agent.id else { return }
            pinnedFacts = facts
            episodes = loadedEpisodes
            sessionTurnCounts = counts
        }
    }

    // MARK: - Agent Secrets

    private func loadAgentSecrets() {
        let stored = AgentSecretsKeychain.getAllSecrets(agentId: agent.id)
        agentSecrets =
            stored
            .map { AgentSecretEntry(key: $0.key, value: $0.value, isNew: false) }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
    }

    private func addAgentSecret() {
        let entry = AgentSecretEntry(key: "", value: "", isNew: true)
        agentSecrets.append(entry)
        editingSecretEntryId = entry.id
    }

    private func commitAgentSecret(entryId: AgentSecretEntry.ID, key: String, value: String) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedKey.isEmpty, !trimmedValue.isEmpty else {
            withAnimation(.easeInOut(duration: 0.15)) {
                agentSecrets.removeAll { $0.id == entryId }
            }
            editingSecretEntryId = nil
            return
        }

        if let existing = agentSecrets.first(where: { $0.id == entryId }),
            !existing.isNew, existing.key != trimmedKey
        {
            AgentSecretsKeychain.deleteSecret(id: existing.key, agentId: agent.id)
        }

        AgentSecretsKeychain.saveSecret(trimmedValue, id: trimmedKey, agentId: agent.id)

        if let idx = agentSecrets.firstIndex(where: { $0.id == entryId }) {
            agentSecrets[idx] = AgentSecretEntry(key: trimmedKey, value: trimmedValue, isNew: false)
        }
        editingSecretEntryId = nil
    }

    private func deleteAgentSecret(entryId: AgentSecretEntry.ID, key: String) {
        if !key.isEmpty {
            AgentSecretsKeychain.deleteSecret(id: key, agentId: agent.id)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            agentSecrets.removeAll { $0.id == entryId }
        }
        if editingSecretEntryId == entryId {
            editingSecretEntryId = nil
        }
    }

    // MARK: - Save

    @MainActor
    private func debouncedSave() {
        guard isInitialLoadComplete else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            saveAgent()
        }
    }

    /// What a save writes for the generation fields: the editor's validated
    /// values when it just saved, else the live record's own (never the local
    /// text mirrors, which a chat-side "Make default" can leave behind).
    nonisolated static func generationFields(
        current: Agent, applying values: AgentGenerationDraft.Values?
    ) -> AgentGenerationDraft.Values {
        values
            ?? .init(
                temperature: current.temperature, maxTokens: current.maxTokens,
                settings: current.generationSettings)
    }

    @MainActor
    private func saveAgent(generationValues: AgentGenerationDraft.Values? = nil) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        let effectivePluginInstructions: [String: String]? = {
            let overrides = pluginInstructionsMap.filter { pid, text in
                let manifest = PluginManager.shared.loadedPlugin(for: pid)?.plugin.manifest.instructions ?? ""
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
                    != manifest.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return overrides.isEmpty ? nil : overrides
        }()

        let current = currentAgent
        let generation = Self.generationFields(current: current, applying: generationValues)
        // The capability picker writes `manualToolNames` and
        // `toolSelectionMode` directly via `AgentManager.update*` calls (so they
        // save instantly without going through this debounced path). We therefore
        // pass through `current.*` values rather than this view's local mirrors,
        // which only get refreshed via `loadAgentData()`. Otherwise the debounced
        // save could lose a picker change made between load and save.
        let updated = Agent(
            id: agent.id,
            name: trimmedName,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            themeId: selectedThemeId,
            // The model picker saves straight to the manager; never write a
            // stale local copy back over it (#3291).
            defaultModel: current.defaultModel,
            // Lock Model saves straight to the manager too (#3423).
            modelLocked: current.modelLocked,
            temperature: generation.temperature,
            maxTokens: generation.maxTokens,
            generationSettings: generation.settings,
            chatQuickActions: chatQuickActions,
            chatQuickActionsHidden: chatQuickActionsHidden,
            chatGreeting: {
                let trimmed = chatGreetingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }(),
            chatSubtitle: {
                let trimmed = chatSubtitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }(),
            isBuiltIn: false,
            createdAt: agent.createdAt,
            updatedAt: Date(),
            agentIndex: current.agentIndex,
            agentAddress: current.agentAddress,
            // Saving must keep the derivation path, or a v2 agent's key no
            // longer matches its address (upstream; stage 7).
            agentDeviceScope: current.agentDeviceScope,
            autonomousExec: current.autonomousExec,
            claudeCode: claudeCodeConfig,
            // The runtime is chosen elsewhere (onboarding, the chat); never
            // write a stale copy back over it (upstream #3175).
            runtime: current.runtime,
            pluginInstructions: effectivePluginInstructions,
            bonjourEnabled: current.bonjourEnabled,
            toolSelectionMode: current.toolSelectionMode,
            manualToolNames: current.manualToolNames,
            // The Tools/Memory switches write the manager directly; carry the
            // live values so a stale local mirror can't turn them back.
            disableTools: current.isBuiltIn ? (disableTools ? true : nil) : current.disableTools,
            disableMemory: current.isBuiltIn ? (disableMemory ? true : nil) : current.disableMemory,
            memoryScope: current.memoryScope,
            avatar: avatar,
            customAvatarFilename: current.customAvatarFilename,
            autoSpeak: autoSpeak ? true : nil,
            ttsVoice: ttsVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : ttsVoice,
            settings: Self.editorSettings(
                preserving: current.settings, dbEnabled: dbEnabled, webSearchEnabled: webSearchEnabled),
            order: current.order,
            workingFolderBookmark: current.workingFolderBookmark,
            workingFolderPath: current.workingFolderPath,
            sourceTemplateName: current.sourceTemplateName,
            sourceTemplateID: current.sourceTemplateID,
            generatedDescription: current.generatedDescription,
            generatedDescriptionPromptHash: current.generatedDescriptionPromptHash
        )

        agentManager.update(updated)
        showSaveIndicator()
    }

    /// The settings a debounced editor save writes: the live record with only
    /// the fields this form holds locally. Every other switch is written
    /// directly to the manager and must pass through unchanged.
    nonisolated static func editorSettings(
        preserving current: AgentSettings, dbEnabled: Bool, webSearchEnabled: Bool
    ) -> AgentSettings {
        var settings = current
        settings.dbEnabled = dbEnabled
        settings.webSearchEnabled = webSearchEnabled
        return settings
    }

    @MainActor
    private func showSaveIndicator() {
        withAnimation(.easeOut(duration: 0.2)) {
            saveIndicator = "Saved"
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation(.easeOut(duration: 0.3)) {
                saveIndicator = nil
            }
        }
    }
}

// MARK: - Intel Knowledge grants

/// Per-agent Knowledge opt-in and collection allow-list. This is deliberately
/// rendered in the compiled Intel agent editor rather than hidden behind a
/// JSON-only setting: the same AgentManager methods are the execution-time
/// boundary used by `KnowledgeToolScope`.
@MainActor
private struct IntelKnowledgeGrantSection: View {
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var knowledgeManager = KnowledgeManager.shared

    let agentId: UUID
    let theme: ThemeProtocol

    @State private var enabled = false
    @State private var selectedIds: Set<UUID> = []
    @State private var didLoad = false

    private var availableCollections: [KnowledgeCollection] {
        knowledgeManager.collections.filter(\.isEnabled)
    }

    var body: some View {
        AgentDetailSection(title: "Knowledge", icon: "books.vertical") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Allow Knowledge tools", bundle: .module)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.primaryText)
                        Text(
                            "Lets this agent search and read only the collections selected below.",
                            bundle: .module
                        )
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { enabled },
                            set: { newValue in
                                enabled = newValue && !selectedIds.isEmpty
                                persist()
                            }
                        )
                    )
                    .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                    .labelsHidden()
                    .disabled(selectedIds.isEmpty)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )

                if availableCollections.isEmpty {
                    Text(
                        "No enabled Knowledge collections are available yet. Add one in the Knowledge tab first.",
                        bundle: .module
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(availableCollections) { collection in
                            collectionRow(collection)
                        }
                    }
                }
            }
            .onAppear(perform: load)
            .onChange(of: agentId) { _ in load() }
        }
    }

    private func collectionRow(_ collection: KnowledgeCollection) -> some View {
        let granted = selectedIds.contains(collection.id)
        return Button {
            if granted {
                selectedIds.remove(collection.id)
            } else {
                selectedIds.insert(collection.id)
            }
            if selectedIds.isEmpty { enabled = false }
            persist()
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(granted ? theme.accentColor : theme.tertiaryText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.primaryText)
                    if !collection.summary.isEmpty {
                        Text(collection.summary)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func load() {
        selectedIds = Set(agentManager.knowledgeCollectionIds(for: agentId))
        enabled = agentManager.knowledgeEnabled(for: agentId) && !selectedIds.isEmpty
        didLoad = true
    }

    private func persist() {
        guard didLoad else { return }
        agentManager.updateKnowledgeSettings(
            enabled: enabled,
            collectionIds: Array(selectedIds),
            for: agentId
        )
    }
}

// MARK: - Agent Data Wipe Dialog

/// Selection state for the "Delete All Data" confirmation. A reference type
/// so the alert accessory (checkboxes) and the destructive button's closure
/// observe the same instance after `ThemedAlertCenter` captures the request.
private final class AgentDataWipeSelection: ObservableObject {
    @Published var chats = true
    @Published var pinnedFacts = true
    @Published var episodes = true
}

/// Body of the "Delete Agent Data" alert: message, per-category checkboxes,
/// and its own Cancel / Delete Selected row. While the deletion runs the
/// checkboxes and both buttons disable and the destructive button shows a
/// spinner; `onDelete` dismisses the dialog when finished (upstream #2355).
private struct AgentDataWipeDialogContent: View {
    @Environment(\.theme) private var theme
    @ObservedObject var selection: AgentDataWipeSelection
    let message: String
    let chatCount: Int
    let factCount: Int
    let episodeCount: Int
    let onCancel: () -> Void
    let onDelete: () async -> Void

    @State private var isDeleting = false
    @State private var hoveredButton: String?

    private var nothingSelected: Bool {
        !selection.chats && !selection.pinnedFacts && !selection.episodes
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(theme.secondaryText)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 12) {
                row(L("Chat history"), count: chatCount, isOn: $selection.chats)

                Text(L("Memory").uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(theme.secondaryText)
                    .tracking(0.3)
                    .padding(.top, 10)

                row(L("Pinned facts"), count: factCount, isOn: $selection.pinnedFacts)
                row(L("Episodes"), count: episodeCount, isOn: $selection.episodes)

                Text(
                    "Chat history also removes the raw transcripts memory keeps for this agent.",
                    bundle: .module
                )
                .font(.system(size: 10))
                .foregroundColor(theme.tertiaryText)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .disabled(isDeleting)
            .opacity(isDeleting ? 0.6 : 1)

            Rectangle()
                .fill(theme.primaryBorder.opacity(0.3))
                .frame(height: 1)
                .padding(.top, 16)

            HStack(spacing: 12) {
                cancelButton
                deleteButton
            }
            .padding(.top, 16)
        }
    }

    private func row(_ title: String, count: Int, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: isOn) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)
            }
            // Ventura draws `.checkbox` poorly; use the themed Intel style.
            .toggleStyle(ThemedCheckboxToggleStyle())

            Spacer()

            Text(verbatim: "\(count)")
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private var cancelButton: some View {
        let isHovered = hoveredButton == "cancel" && !isDeleting
        return Button {
            onCancel()
        } label: {
            Text(L("Cancel"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(theme.tertiaryBackground.opacity(isHovered ? 0.8 : 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isHovered ? theme.primaryBorder : theme.cardBorder, lineWidth: 1)
                )
        }
        .buttonStyle(PlainButtonStyle())
        .keyboardShortcut(.cancelAction)
        .disabled(isDeleting)
        .opacity(isDeleting ? 0.5 : 1)
        .onHover { hoveredButton = $0 ? "cancel" : nil }
    }

    private var deleteButton: some View {
        let disabled = isDeleting || nothingSelected
        let isHovered = hoveredButton == "delete" && !disabled
        let labelColor: Color = theme.isDark ? theme.primaryBackground : .white
        return Button {
            guard !isDeleting else { return }
            isDeleting = true
            Task { await onDelete() }
        } label: {
            HStack(spacing: 6) {
                if isDeleting {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(L("Delete Selected"))
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(labelColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(theme.errorColor.opacity(isHovered ? 0.9 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(PlainButtonStyle())
        .keyboardShortcut(.defaultAction)
        .disabled(disabled)
        .opacity(disabled && !isDeleting ? 0.5 : 1)
        .onHover { hoveredButton = $0 ? "delete" : nil }
    }
}

// MARK: - Agent Detail Voice Section

/// Auto-speak toggle + per-agent voice override. Owns the
/// `TTSService.shared` observation so high-frequency model-state
/// updates don't invalidate the whole `AgentDetailView` body.
private struct AgentDetailVoiceSection: View {
    @ObservedObject private var ttsService = TTSService.shared
    let theme: ThemeProtocol
    @Binding var autoSpeak: Bool
    @Binding var ttsVoice: String
    let onSave: () -> Void

    /// Intel: the voice list follows the active engine — installed system
    /// voices, or a free-form name for an OpenAI-compatible server.
    @State private var provider: TTSProvider = TTSConfigurationStore.load().provider
    @State private var systemVoices: [SystemVoiceCatalog.Entry] = []

    private var ttsVoiceOptions: [(value: String, title: String)] {
        var options = [(value: "", title: L("Default (global)"))]
        if !ttsVoice.isEmpty, !systemVoices.contains(where: { $0.id == ttsVoice }) {
            options.append((value: ttsVoice, title: SystemVoiceCatalog.displayName(for: ttsVoice)))
        }
        options += systemVoices.map { (value: $0.id, title: SystemVoiceCatalog.label(for: $0)) }
        return options
    }

    var body: some View {
        AgentDetailSection(title: L("Voice"), icon: "speaker.wave.2") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto Speak Responses", bundle: .module)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.primaryText)
                        Text(
                            "Read every reply aloud automatically after streaming completes. For on-request only, use the Speak Tool feature instead.",
                            bundle: .module
                        )
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                    }
                    Spacer()
                    Toggle("", isOn: $autoSpeak)
                        .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                        .labelsHidden()
                        .onChange(of: autoSpeak) { _ in onSave() }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )

                HStack {
                    Text("Voice", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                    Spacer()
                    if provider == .system {
                        ThemedMenuPicker(selection: $ttsVoice, options: ttsVoiceOptions)
                            .accessibilityLabel(Text("Voice", bundle: .module))
                            .frame(maxWidth: 280)
                        .onChange(of: ttsVoice) { _ in onSave() }
                    } else {
                        TextField(L("Default (global)"), text: $ttsVoice)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .font(.system(size: 12))
                            .frame(maxWidth: 200)
                            .onChange(of: ttsVoice) { _ in onSave() }
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )

                Button {
                    NotificationCenter.default.post(name: .openTTSSettingsRequested, object: nil)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Open Voice Settings", bundle: .module)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(theme.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear {
            provider = TTSConfigurationStore.load().provider
            if systemVoices.isEmpty { systemVoices = SystemVoiceCatalog.availableVoices() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ttsConfigurationChanged)) { _ in
            provider = TTSConfigurationStore.load().provider
        }
    }
}

// MARK: - Agent Detail Relay Section

/// Relay tunnel toggle + live status badge. Localizes
/// `RelayTunnelManager.shared` observation so per-second tunnel
/// ticks don't invalidate `AgentDetailView`.
private struct AgentDetailRelaySection: View {
    @ObservedObject private var relayManager = RelayTunnelManager.shared
    let theme: ThemeProtocol
    let agentId: UUID
    let agentAddress: String?
    @Binding var showRelayConfirmation: Bool
    @Binding var copiedRelayURL: Bool

    var body: some View {
        let status = relayManager.agentStatuses[agentId] ?? .disconnected
        let isEnabled = relayManager.isTunnelEnabled(for: agentId)

        AgentDetailSection(title: "Relay", icon: "globe") {
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    "Expose this agent to the public internet via a relay tunnel so external services can reach it.",
                    bundle: .module
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)

                HStack(spacing: 12) {
                    relayStatusDot(status)
                        .frame(width: 20)

                    VStack(alignment: .leading, spacing: 3) {
                        if let address = agentAddress {
                            let truncated = String(address.prefix(8)) + "..." + String(address.suffix(4))
                            Text(truncated)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(theme.tertiaryText)
                        }

                        if case .connected(let url) = status {
                            HStack(spacing: 4) {
                                Text(url)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(theme.accentColor)
                                    .lineLimit(1)

                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url, forType: .string)
                                    copiedRelayURL = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                        copiedRelayURL = false
                                    }
                                } label: {
                                    Image(systemName: copiedRelayURL ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundColor(copiedRelayURL ? theme.successColor : theme.tertiaryText)
                                }
                                .buttonStyle(PlainButtonStyle())
                                .localizedHelp("Copy relay URL")
                            }
                        }

                        if case .error(let msg) = status {
                            Text(msg)
                                .font(.system(size: 10))
                                .foregroundColor(theme.errorColor)
                        }
                    }

                    Spacer()

                    relayStatusBadge(status)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { isEnabled },
                            set: { newValue in
                                if newValue {
                                    showRelayConfirmation = true
                                } else {
                                    relayManager.setTunnelEnabled(false, for: agentId)
                                }
                            }
                        )
                    )
                    .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                    .labelsHidden()
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.inputBorder, lineWidth: 1)
                        )
                )
            }
        }
    }

    @ViewBuilder
    private func relayStatusDot(_ status: AgentRelayStatus) -> some View {
        switch status {
        case .disconnected:
            Circle()
                .fill(theme.tertiaryText.opacity(0.4))
                .frame(width: 8, height: 8)
        case .connecting:
            Circle()
                .fill(theme.warningColor)
                .frame(width: 8, height: 8)
                .overlay(
                    Circle()
                        .fill(theme.warningColor.opacity(0.3))
                        .frame(width: 16, height: 16)
                )
        case .connected:
            Circle()
                .fill(theme.successColor)
                .frame(width: 8, height: 8)
        case .error:
            Circle()
                .fill(theme.errorColor)
                .frame(width: 8, height: 8)
        case .servedElsewhere:
            Circle()
                .fill(theme.warningColor.opacity(0.6))
                .frame(width: 8, height: 8)
        }
    }

    private func relayStatusBadge(_ status: AgentRelayStatus) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .disconnected: return ("Disconnected", theme.tertiaryText)
            case .connecting: return ("Connecting", theme.warningColor)
            case .connected: return ("Connected", theme.successColor)
            case .error: return ("Error", theme.errorColor)
            case .servedElsewhere: return (L("Served From Another Device"), theme.warningColor)
            }
        }()
        return Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.1)))
    }
}

// MARK: - Agent Relay Base URL Provider

/// Resolves the agent's live `<base>/plugins/<pid>` tunnel URL
/// (or `nil` when disconnected) and hands it to `content`. Used by
/// `pluginRoutesCard` to keep the relay observation off the parent.
private struct AgentRelayBaseURLProvider<Content: View>: View {
    @ObservedObject private var relayManager = RelayTunnelManager.shared
    let agentId: UUID
    let pluginId: String
    @ViewBuilder let content: (String?) -> Content

    var body: some View {
        let tunnelBaseURL: String? = {
            if case .connected(let baseURL) = relayManager.agentStatuses[agentId] {
                return "\(baseURL)/plugins/\(pluginId)"
            }
            return nil
        }()
        content(tunnelBaseURL)
    }
}

// MARK: - Clickable History Row

private struct ClickableHistoryRow<Content: View>: View {
    @Environment(\.theme) private var theme

    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            isHovered
                                ? theme.tertiaryBackground.opacity(0.7)
                                : theme.inputBackground.opacity(0.5)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Agent Editor Sheet (Smart Create)

private struct AgentEditorSheet: View {
    @ObservedObject private var themeManager = ThemeManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    let onSave: (Agent) -> Void
    let onCancel: () -> Void

    @State private var selectedTemplate: AgentStarterTemplate = .blank
    @State private var name: String = ""
    /// Flips to `true` the first time the user types into the name field.
    /// Until then, switching presets is allowed to overwrite the name with
    /// the new preset's default — so toggling between Writer/Coder/etc. keeps
    /// the suggested name in sync. Once the user types their own value, the
    /// name is theirs and presets stop touching it.
    @State private var nameUserEdited: Bool = false
    @State private var descriptionText: String = ""
    @State private var selectedAvatar: String? = nil
    @State private var systemPrompt: String = ""
    @State private var selectedModel: String?
    @State private var pickerItems: [ModelPickerItem] = []
    @State private var showModelPicker: Bool = false
    @State private var showAddModelWarning: Bool = false
    @State private var hasAppeared: Bool = false

    /// When true, the form column is replaced in place by an embedded
    /// `AgentCapabilityManagerView` operating in draft mode. Toggling this
    /// is purely a within-sheet view swap — no agent is created, no parent
    /// navigation occurs.
    @State private var inlineCustomize: Bool = false

    /// Draft capability state. Seeded on first appear from the live registries
    /// (matching what `AgentManager.seedEnabledCapabilitiesIfNeeded` would have
    /// written on first picker open) and then mutated in place by the embedded
    /// picker. Baked into the saved Agent's `manualToolNames` so the seed step
    /// is a no-op for newly created agents.
    @State private var draftMode: ToolSelectionMode = .auto
    @State private var draftToolNames: Set<String> = []
    @State private var draftSeeded: Bool = false
    /// Optional Apple app families to provision at creation, picked in the
    /// same Customize… tool picker (one group per app; Abilities → Tools
    /// after the fact). Empty by default; macOS is asked for permission
    /// only once an app is on.
    @State private var draftAppleApps: Set<AppleApp> = []

    @FocusState private var nameFocused: Bool

    private var agentColor: Color { agentColorFor(name) }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView

            ZStack {
                if inlineCustomize {
                    capabilitiesPane
                        .transition(
                            .asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .trailing).combined(with: .opacity)
                            )
                        )
                } else {
                    HStack(spacing: 0) {
                        formColumn
                            .frame(width: 500)
                        Divider()
                        previewColumn
                            .frame(maxWidth: .infinity)
                    }
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .leading).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        )
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.primaryBackground)
            .clipped()

            footerView
        }
        .frame(width: 860, height: 580)
        .background(theme.primaryBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(theme.primaryBorder.opacity(0.5), lineWidth: 1)
        )
        .opacity(hasAppeared ? 1 : 0)
        .scaleEffect(hasAppeared ? 1 : 0.97)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: hasAppeared)
        .onAppear {
            withAnimation { hasAppeared = true }
            seedDraftIfNeeded()
            // Slight delay so the sheet is fully presented before focus lands.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                nameFocused = true
            }
        }
        .onReceive(ModelPickerItemCache.shared.$items) { pickerItems = $0 }
        .themedAlert(
            L("Leave without creating this agent?"),
            isPresented: $showAddModelWarning,
            message: L(
                "Adding a provider switches to the Providers tab and closes this window. Create the agent first to keep what you entered."
            ),
            buttons: [
                .cancel(L("Keep Editing")),
                .destructive(L("Discard and Add Provider")) { openProvidersTab() },
            ],
            presentationStyle: .contained
        )
    }

    /// True once the user has put anything into the form that closing the
    /// sheet would throw away.
    private var hasUnsavedDraft: Bool {
        nameUserEdited
            || !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || selectedTemplate != .blank
            || selectedAvatar != nil
    }

    /// "Add Provider" in the picker switches the Management window to the Providers
    /// tab, which tears down `AgentsView` and this sheet with it. Warn first
    /// when there is a draft to lose.
    private func handleAddProvider() {
        showModelPicker = false
        Task { @MainActor in
            try? await Task.sleepForPopoverDismiss()
            if hasUnsavedDraft {
                showAddModelWarning = true
            } else {
                openProvidersTab()
            }
        }
    }

    private func openProvidersTab() {
        AppDelegate.shared?.showManagementWindow(initialTab: .providers)
    }

    /// Embedded picker pane shown when the user clicks "Customize…". Operates
    /// in draft mode so toggles update local @State only — nothing is
    /// persisted until the user clicks "Create Agent" in the footer.
    /// `compact: true` drops the picker's own title row + bottom rule so it
    /// reads as a continuation of the editor's header rather than a stacked
    /// secondary chrome.
    private var capabilitiesPane: some View {
        AgentCapabilityManagerView(
            draftMode: $draftMode,
            draftTools: $draftToolNames,
            draftAppleApps: $draftAppleApps,
            onDismiss: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
                    inlineCustomize = false
                }
            },
            compact: true
        )
        .environment(\.theme, theme)
    }

    /// One-shot seed of the draft sets to the same defaults
    /// `seedEnabledCapabilitiesIfNeeded` would have written. Idempotent: only
    /// runs once per sheet open so re-renders don't clobber user edits.
    private func seedDraftIfNeeded() {
        guard !draftSeeded else { return }
        draftSeeded = true
        draftToolNames = Set(ToolRegistry.shared.listDynamicTools().map(\.name))
    }

    // MARK: Form column

    private var formColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                templatesStrip
                nameField
                descriptionField
                avatarField
                modelField
                capabilitiesField
                promptField
            }
            .padding(20)
        }
    }

    private var templatesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            AgentSheetSectionLabel("Start From")
            HStack(spacing: 6) {
                ForEach(AgentStarterTemplate.allCases) { template in
                    templateChip(template)
                }
            }
        }
    }

    private func templateChip(_ template: AgentStarterTemplate) -> some View {
        let isSelected = selectedTemplate == template
        return Button {
            applyTemplate(template)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: template.icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(LocalizedStringKey(template.label), bundle: .module)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundColor(isSelected ? theme.accentColor : theme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? theme.accentColor.opacity(0.12) : theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(
                                isSelected ? theme.accentColor.opacity(0.35) : theme.inputBorder,
                                lineWidth: 1
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            AgentSheetSectionLabel("Name")
            StyledTextField(
                placeholder: "e.g., Code Assistant",
                text: $name,
                icon: "textformat"
            )
            .focused($nameFocused)
            // Distinguish "user typed something the preset wouldn't have"
            // from "preset just wrote its defaultName here". Only the former
            // locks the name. Equality covers the harmless case where the
            // user types the exact preset name themselves.
            .onChange(of: name) { newValue in
                if newValue != selectedTemplate.defaultName {
                    nameUserEdited = true
                }
            }
        }
    }

    /// Optional purpose (upstream #157): it helps the Orchestrator and agent
    /// pickers, but never blocks creation.
    private var descriptionField: some View {
        VStack(alignment: .leading, spacing: 6) {
            AgentSheetSectionLabel("Description")
            StyledTextField(
                placeholder: "Brief description (optional)",
                text: $descriptionText,
                icon: "text.alignleft"
            )
            HStack(alignment: .top, spacing: 8) {
                if descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    AgentDescriptionHint()
                }
                Spacer(minLength: 8)
                AgentDescriptionSuggestButton(
                    systemPrompt: systemPrompt,
                    agentModel: selectedModel,
                    onSuggestion: { descriptionText = $0 }
                )
            }
        }
    }

    private var avatarField: some View {
        VStack(alignment: .leading, spacing: 6) {
            AgentSheetSectionLabel("Avatar")
            HStack(spacing: 10) {
                avatarChip(mascotId: nil)
                ForEach(AgentMascot.allCases) { mascot in
                    avatarChip(mascotId: mascot.id)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func avatarChip(mascotId: String?) -> some View {
        let isSelected = selectedAvatar == mascotId
        return Button {
            selectedAvatar = mascotId
        } label: {
            AgentAvatarView(
                mascotId: mascotId,
                name: name,
                tint: agentColor,
                diameter: 36,
                monogramFontSize: 14,
                borderWidth: 1.5
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        isSelected ? theme.accentColor : Color.clear,
                        lineWidth: 2
                    )
                    .padding(-3)
            )
        }
        .buttonStyle(.plain)
        .help(Text(mascotId.map { "Mascot: \($0)" } ?? "Initial", bundle: .module))
    }

    private var modelField: some View {
        VStack(alignment: .leading, spacing: 6) {
            AgentSheetSectionLabel("Default Model")
            Button {
                showModelPicker.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "cube.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(selectedModel == nil ? theme.tertiaryText : theme.accentColor)
                    if let model = selectedModel {
                        Text(formatModelName(model))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                    } else {
                        Text("Default (from global settings)", bundle: .module)
                            .font(.system(size: 13))
                            .foregroundColor(theme.placeholderText)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(theme.tertiaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.inputBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(PlainButtonStyle())
            .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
                ModelPickerView(
                    options: pickerItems,
                    selectedModel: $selectedModel,
                    agentId: nil,
                    onDismiss: { showModelPicker = false },
                    onAddProvider: handleAddProvider
                )
            }
        }
    }

    /// Capabilities row in the create sheet. Mirrors the Auto-discover affordance
    /// from the picker but renders against the draft sets so the count line
    /// stays honest as the user toggles things in the embedded picker pane.
    /// "Customize…" performs an inline view swap (no save) — the embedded
    /// picker writes back to the same draft bindings, so closing it and
    /// reopening it preserves all selections.
    private var capabilitiesField: some View {
        let isAuto = draftMode == .auto
        return VStack(alignment: .leading, spacing: 6) {
            AgentSheetSectionLabel("Tools")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: isAuto ? "sparkles" : "list.bullet.rectangle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(isAuto ? theme.accentColor : theme.secondaryText)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle().fill(
                                isAuto
                                    ? theme.accentColor.opacity(0.12)
                                    : theme.inputBackground
                            )
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-discover relevant tools", bundle: .module)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                        Text(capabilitiesSubtitle)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { draftMode == .auto },
                            set: { draftMode = $0 ? .auto : .manual }
                        )
                    )
                    .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                    .labelsHidden()
                }

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
                        inlineCustomize = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Customize…", bundle: .module)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(theme.tertiaryText)
                    }
                    .foregroundColor(theme.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(theme.accentColor.opacity(0.10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(
                                        theme.accentColor.opacity(0.25),
                                        lineWidth: 1
                                    )
                            )
                    )
                }
                .buttonStyle(.plain)
                .localizedHelp("Pick which tools this agent can use")
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1)
                    )
            )
        }
    }

    /// Honest one-liner for the Capabilities row: counts come from the draft
    /// sets, so editing inside the embedded picker is reflected as soon as
    /// the user returns to the form.
    private var capabilitiesSubtitle: String {
        let toolCount = draftToolNames.count
        let modeBlurb =
            draftMode == .auto
            ? L("Loaded on demand from your assigned set.")
            : L("All assigned tools are sent every turn.")
        let countLabel = toolCount == 1 ? L("1 tool assigned") : L("\(toolCount) tools assigned")
        if draftAppleApps.isEmpty {
            return "\(countLabel) · \(modeBlurb)"
        }
        let apps = AppleApp.sorted(draftAppleApps).map(\.displayName).joined(separator: ", ")
        return "\(countLabel) · \(L("Apple apps: \(apps)")) · \(modeBlurb)"
    }

    private var promptField: some View {
        VStack(alignment: .leading, spacing: 6) {
            AgentSheetSectionLabel("System Prompt")
            ZStack(alignment: .topLeading) {
                if systemPrompt.isEmpty {
                    Text("Enter instructions for this agent…", bundle: .module)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(theme.placeholderText)
                        .padding(.top, 12)
                        .padding(.leading, 16)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $systemPrompt)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 120, maxHeight: 180)
                    .padding(12)
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1)
                    )
            )
            Text(
                "Capabilities, generation overrides, and theme are editable after creation in the Configure tab.",
                bundle: .module
            )
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
        }
    }

    // MARK: Preview column

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "eye")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
                AgentSheetSectionLabel("Preview")
            }

            previewCard

            Text(
                "This is how your agent will look in the grid.",
                bundle: .module
            )
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.secondaryBackground.opacity(0.4))
    }

    private var previewCard: some View {
        let displayName = name.isEmpty ? L("Untitled Agent") : name
        let modelText = selectedModel.map(formatModelName) ?? L("Default")
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                AgentAvatarView(
                    mascotId: selectedAvatar,
                    name: name,
                    tint: agentColor,
                    diameter: 36
                )
                .animation(.spring(response: 0.3), value: name)
                .animation(.spring(response: 0.3), value: selectedAvatar)

                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)
                    Text("No description", bundle: .module)
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if systemPrompt.isEmpty {
                Text("No system prompt", bundle: .module)
                    .font(.system(size: 12).italic())
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(systemPrompt)
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .lineLimit(2)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: "cube")
                    .font(.system(size: 9, weight: .medium))
                Text(modelText)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundColor(theme.tertiaryText)
        }
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .top)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(theme.cardBorder, lineWidth: 1)
                )
        )
        .shadow(color: Color.black.opacity(0.04), radius: 5, x: 0, y: 2)
    }

    // MARK: Header / Footer

    private var headerView: some View {
        AgentSheetHeader(
            icon: "person.crop.circle.badge.plus",
            title: "Create Agent",
            subtitle: "Pick a starter, name it, write a prompt",
            onClose: onCancel
        )
    }

    private var footerView: some View {
        AgentSheetFooter(
            primary: AgentSheetFooter.Action(
                label: "Create Agent",
                isEnabled: canSave,
                handler: { saveAgent() }
            ),
            secondary: AgentSheetFooter.Action(
                label: "Cancel",
                handler: onCancel
            ),
            hint: "+ Enter to create"
        )
    }

    // MARK: Actions

    /// Apply a starter template's prompt to the form. The name follows the
    /// preset until the user types their own value (tracked by
    /// `nameUserEdited`); after that, presets stop touching the name. Picking
    /// `.blank` resets the name back to empty, which is the right "blank
    /// slate" behavior when the user is just sampling presets.
    private func applyTemplate(_ template: AgentStarterTemplate) {
        selectedTemplate = template
        systemPrompt = template.systemPrompt
        if !nameUserEdited {
            name = template.defaultName
        }
    }

    @MainActor
    private func saveAgent() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        // Bake the (possibly user-edited) draft sets directly into the new
        // agent so `seedEnabledCapabilitiesIfNeeded` is a no-op on first
        // Capabilities-tab open. The auto-grow path keeps these sets fresh
        // when new plugins are installed later.
        var agent = Agent(
            id: UUID(),
            name: trimmedName,
            description: AgentDescriptionPolicy.normalized(descriptionText),
            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            themeId: nil,
            defaultModel: selectedModel,
            temperature: nil,
            maxTokens: nil,
            isBuiltIn: false,
            createdAt: Date(),
            updatedAt: Date(),
            toolSelectionMode: draftMode,
            manualToolNames: Array(draftToolNames),
            avatar: selectedAvatar
        )
        agent.settings.enabledAppleApps = draftAppleApps

        onSave(agent)
    }
}

// MARK: - Theme Option Card

private struct ThemeOptionCard: View {
    @Environment(\.theme) private var theme

    let name: String
    let colors: [Color]
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(0 ..< min(3, colors.count), id: \.self) { index in
                        Circle()
                            .fill(colors[index])
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(0.2), lineWidth: 0.5)
                            )
                    }
                }

                Text(name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                isSelected ? theme.accentColor : theme.inputBorder,
                                lineWidth: isSelected ? 2 : 1
                            )
                    )
            )
            .scaleEffect(isHovered ? 1.02 : 1.0)
            .animation(.spring(response: 0.2), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Agent Secret Entry

fileprivate struct AgentSecretEntry: Identifiable, Equatable {
    let id = UUID()
    var key: String
    var value: String
    var isNew: Bool
}

// MARK: - Agent Secret Row

fileprivate struct AgentSecretRow: View {
    let entry: AgentSecretEntry
    let isEditing: Bool
    let theme: ThemeProtocol
    let onCommit: (_ key: String, _ value: String) -> Void
    let onDelete: () -> Void
    let onStartEditing: () -> Void

    @State private var editKey: String = ""
    @State private var editValue: String = ""
    @State private var showValue = false
    @State private var isHovering = false

    private var isEditable: Bool { isEditing || entry.isNew }

    var body: some View {
        HStack(spacing: 10) {
            if isEditable {
                editableContent
            } else {
                readOnlyContent
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isHovering ? theme.primaryBackground.opacity(0.5) : Color.clear)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovering)
        .onAppear {
            editKey = entry.key
            editValue = entry.value
        }
    }

    // MARK: - Subviews

    private var editableContent: some View {
        HStack(spacing: 10) {
            secretField(placeholder: "SECRET_NAME", text: $editKey, weight: .medium, secure: false)
                .frame(maxWidth: 200)
            secretField(placeholder: L("value"), text: $editValue, secure: !showValue)
            visibilityButton
            iconButton("checkmark", color: .white, bg: theme.accentColor) {
                onCommit(editKey, editValue)
            }
            deleteButton
        }
    }

    private var readOnlyContent: some View {
        HStack(spacing: 10) {
            Text(entry.key)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(theme.primaryText)
                .frame(maxWidth: 200, alignment: .leading)

            Group {
                if showValue {
                    Text(entry.value)
                        .foregroundColor(theme.secondaryText)
                } else {
                    Text(String(repeating: "\u{2022}", count: min(entry.value.count, 24)))
                        .foregroundColor(theme.tertiaryText)
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .lineLimit(1)

            Spacer()
            visibilityButton

            if isHovering {
                iconButton(
                    "pencil",
                    color: theme.secondaryText,
                    bg: theme.tertiaryBackground,
                    action: onStartEditing
                )
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                deleteButton
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
    }

    // MARK: - Field & Button Helpers

    @ViewBuilder
    private func secretField(
        placeholder: String,
        text: Binding<String>,
        weight: Font.Weight = .regular,
        secure: Bool
    ) -> some View {
        Group {
            if secure {
                SecureField("", text: text)
                    .themedPlaceholder(Text(verbatim: placeholder), isShown: text.wrappedValue.isEmpty)
            } else {
                TextField("", text: text)
                    .themedPlaceholder(Text(verbatim: placeholder), isShown: text.wrappedValue.isEmpty)
            }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 12, weight: weight, design: .monospaced))
        .foregroundColor(theme.primaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(theme.inputBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(theme.accentColor.opacity(0.4), lineWidth: 1)
                )
        )
    }

    private var visibilityButton: some View {
        iconButton(
            showValue ? "eye.slash.fill" : "eye.fill",
            color: theme.tertiaryText,
            bg: theme.tertiaryBackground
        ) { showValue.toggle() }
        .help(showValue ? Text(localized: "Hide value") : Text(localized: "Show value"))
    }

    private var deleteButton: some View {
        iconButton(
            "trash",
            color: theme.errorColor,
            bg: theme.errorColor.opacity(0.1),
            action: onDelete
        )
        .localizedHelp("Delete secret")
    }

    private func iconButton(
        _ icon: String,
        color: Color,
        bg: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(bg))
        }
        .buttonStyle(PlainButtonStyle())
    }
}

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        AgentsView()
    }
#endif

private extension View {
    /// Bundle sheets are separate windows: inject the theme and the Intel
    /// caret/appearance repair, or Ventura draws white-on-white controls.
    func bundleSheetChrome(theme: ThemeProtocol) -> some View {
        background(theme.primaryBackground)
            .environment(\.theme, theme)
            .intelControlRendering(theme: theme)
    }
}

// MARK: - Images & Video (`W-media-generation`)

/// Per-agent switches, models and policies for the `image` / `video` tools.
/// Upstream keeps these in each agent's Subagents tab (Intel has no
/// subagents); custom agents only, as upstream. Models come from connected
/// Venice providers and the Osaurus Cloud media catalog.
private struct IntelMediaAbilitySection: View {
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var pickerCache = ModelPickerItemCache.shared

    let agentId: UUID
    let theme: ThemeProtocol

    private var settings: AgentSettings? { agentManager.agent(for: agentId)?.settings }

    private var imageModels: [MediaModelInfo] {
        pickerCache.items.imageGenerationDelegateCandidates.compactMap(\.mediaModel)
    }

    private func videoModels(_ kind: MediaGenerationKind) -> [MediaModelInfo] {
        pickerCache.items.videoGenerationDelegateCandidates.compactMap(\.mediaModel).filter { $0.kind == kind }
    }

    var body: some View {
        AgentDetailSection(title: L("Images & Video"), icon: "photo.on.rectangle") {
            VStack(alignment: .leading, spacing: 10) {
                if agentId == Agent.defaultId {
                    note(
                        "The built-in agent doesn't generate images or video. Create an agent to use them, or pick an image or video model in a chat's model picker."
                    )
                } else {
                    toggleRow(
                        title: L("Image Generation"),
                        description: L(
                            "Let the agent create images with an Osaurus Cloud or Venice image model. Each image is billed and asks you first."
                        ),
                        icon: "photo",
                        isOn: settings?.imageEnabled ?? false,
                        set: { update { $0.imageEnabled = $1 }($0) }
                    )
                    if settings?.imageEnabled == true {
                        controlRow(L("Model")) {
                            targetMenu(
                                current: settings?.imageGenerationTarget, candidates: imageModels,
                                set: { target in update { s, _ in s.imageGenerationTarget = target }(true) })
                        }
                        controlRow(L("Permission")) {
                            permissionMenu(
                                current: settings?.imagePermission ?? .ask, options: [.ask, .deny],
                                set: { policy in update { s, _ in s.imagePermission = policy }(true) })
                        }
                    }
                    toggleRow(
                        title: L("Video Generation"),
                        description: L(
                            "Let the agent create short videos from text or one image. The price is quoted before each job is queued."
                        ),
                        icon: "video",
                        isOn: settings?.videoEnabled ?? false,
                        set: { update { $0.videoEnabled = $1 }($0) }
                    )
                    if settings?.videoEnabled == true {
                        controlRow(L("Text-to-video model")) {
                            targetMenu(
                                current: settings?.textToVideoTarget, candidates: videoModels(.textToVideo),
                                set: { target in update { s, _ in s.textToVideoTarget = target }(true) })
                        }
                        controlRow(L("Image-to-video model")) {
                            targetMenu(
                                current: settings?.imageToVideoTarget, candidates: videoModels(.imageToVideo),
                                set: { target in update { s, _ in s.imageToVideoTarget = target }(true) })
                        }
                        controlRow(L("Permission")) {
                            permissionMenu(
                                current: settings?.videoPermission ?? .ask, options: MediaToolPermission.allCases,
                                set: { policy in update { s, _ in s.videoPermission = policy }(true) })
                        }
                    }
                    // Upstream's on-device image kind (MLX): shown, never hidden.
                    toggleRow(
                        title: L("On-device image model"),
                        description: L(
                            "Let the agent generate and edit images with a local model using the `image` tool."
                        ),
                        icon: "cpu",
                        isOn: false,
                        disabled: true,
                        set: { _ in }
                    )
                    .help(L("Not available on Intel — requires Apple Silicon"))
                    if imageModels.isEmpty, videoModels(.textToVideo).isEmpty, videoModels(.imageToVideo).isEmpty {
                        note(
                            "No image or video models yet. Add a Venice provider under Cloud Models, or sign in to Osaurus Cloud."
                        )
                    }
                }
            }
        }
    }

    /// Returns a setter that applies `change` to this agent's settings and saves.
    private func update(_ change: @escaping (inout AgentSettings, Bool) -> Void) -> (Bool) -> Void {
        { value in
            guard var agent = agentManager.agent(for: agentId), !agent.isBuiltIn else { return }
            change(&agent.settings, value)
            agent.updatedAt = Date()
            agentManager.update(agent)
        }
    }

    private func note(_ text: String) -> some View {
        Text(LocalizedStringKey(text), bundle: .module)
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggleRow(
        title: String, description: String, icon: String, isOn: Bool, disabled: Bool = false,
        set: @escaping (Bool) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.accentColor)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(theme.accentColor.opacity(0.10)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(description)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { isOn }, set: set))
                .labelsHidden()
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                .accessibilityLabel(Text(title))
                .disabled(disabled)
        }
        .opacity(disabled ? 0.55 : 1)
    }

    private func controlRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.secondaryText)
            Spacer(minLength: 12)
            control()
        }
        .padding(.leading, 46)
    }

    private func targetMenu(
        current: MediaModelTarget?, candidates: [MediaModelInfo], set: @escaping (MediaModelTarget?) -> Void
    ) -> some View {
        let currentModel = current.flatMap { target in candidates.first { $0.target == target } }
        let label: String = {
            guard let current else { return L("Choose automatically") }
            return currentModel.map(Self.label) ?? "\(current.modelID) (\(L("unavailable")))"
        }()
        return menu(label: label) {
            Button(L("Choose automatically")) { set(nil) }
            ForEach(candidates, id: \.id) { model in
                Button(Self.label(model)) { set(model.target) }
            }
        }
    }

    private func permissionMenu(
        current: MediaToolPermission, options: [MediaToolPermission], set: @escaping (MediaToolPermission) -> Void
    ) -> some View {
        menu(label: current.displayName) {
            ForEach(options, id: \.self) { policy in
                Button(policy.displayName) { set(policy) }
            }
        }
    }

    private func menu<Items: View>(label: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(theme.secondaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.tertiaryBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.inputBorder, lineWidth: 1))
            )
        }
        .themedMenu()
        .fixedSize()
    }

    /// Upstream's row label: name · provider · from price.
    private static func label(_ model: MediaModelInfo) -> String {
        var parts = [model.displayName, model.providerName]
        if let minimum = model.pricing?.minimumUSD {
            parts.append("from \(OsaurusRouter.formatUSDAsCredits(minimum))")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - AppleScript (`W-applescript-agent`)

/// Per-agent switch, execution mode and model for `applescript` /
/// `mac_query`. Upstream keeps these in the agent's Subagents tab with an
/// on-device model picker; on Intel the helper runs on a cloud chat model
/// (docs/SUBAGENTS_INTEL.md, layer 3). Custom agents only, as upstream.
private struct IntelAppleScriptAbilitySection: View {
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var pickerCache = ModelPickerItemCache.shared

    let agentId: UUID
    let theme: ThemeProtocol

    private var settings: AgentSettings? { agentManager.agent(for: agentId)?.settings }

    var body: some View {
        AgentDetailSection(title: L("AppleScript"), icon: "applescript") {
            VStack(alignment: .leading, spacing: 10) {
                if agentId == Agent.defaultId {
                    note("The built-in agent doesn't automate Mac apps. Create an agent to use AppleScript.")
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "applescript")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.accentColor)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 9).fill(theme.accentColor.opacity(0.10)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Mac Automation"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                            Text(
                                L(
                                    "Let the agent control Mac apps (Finder, Safari, Mail, Notes, Music, System Events…) by writing and running AppleScript. Reading runs on its own; changes follow the setting below."
                                )
                            )
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { settings?.appleScriptEnabled ?? false },
                                set: { value in update { $0.appleScriptEnabled = value } }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                        .accessibilityLabel(Text(L("Mac Automation")))
                    }
                    if settings?.appleScriptEnabled == true {
                        controlRow(L("Scripts that change things")) {
                            menu(label: (settings?.appleScriptExecutionMode ?? .default).displayName) {
                                ForEach(AppleScriptExecutionMode.allCases, id: \.self) { mode in
                                    Button(mode.displayName) { update { $0.appleScriptExecutionMode = mode } }
                                }
                            }
                        }
                        note((settings?.appleScriptExecutionMode ?? .default).caption)
                        controlRow(L("Model")) {
                            menu(label: modelLabel) {
                                Button(L("Use the chat's model")) { update { $0.appleScriptModelId = nil } }
                                ForEach(pickerCache.items.filter(\.isLikelyChatCapable), id: \.id) { item in
                                    Button("\(item.displayName) · \(item.source.displayName)") {
                                        update { $0.appleScriptModelId = item.id }
                                    }
                                }
                            }
                        }
                        note(
                            "What the scripts read (app data, file names, page text) goes to the chosen model's provider. macOS asks once per app before Osaurus can control it."
                        )
                    }
                }
            }
        }
    }

    private var modelLabel: String {
        guard let id = settings?.appleScriptModelId, !id.isEmpty else { return L("Use the chat's model") }
        if let item = pickerCache.items.first(where: { $0.id == id }) { return item.displayName }
        return "\(id) (\(L("unavailable")))"
    }

    private func update(_ change: (inout AgentSettings) -> Void) {
        guard var agent = agentManager.agent(for: agentId), !agent.isBuiltIn else { return }
        change(&agent.settings)
        agent.updatedAt = Date()
        agentManager.update(agent)
    }

    private func note(_ text: String) -> some View {
        Text(LocalizedStringKey(text), bundle: .module)
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func controlRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.secondaryText)
            Spacer(minLength: 12)
            control()
        }
        .padding(.leading, 46)
    }

    private func menu<Items: View>(label: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(theme.secondaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.tertiaryBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.inputBorder, lineWidth: 1))
            )
        }
        .themedMenu()
        .fixedSize()
    }
}

// MARK: - Browser Use (`W-browser-use`)

/// Per-agent switch and model for `browser_use`. Upstream keeps these in the
/// agent's Subagents tab; custom agents only. The model is upstream's
/// per-capability override (`subagentModelOverrides["browser_use"]`), so the
/// shared resolver reads it; unset means the chat's model.
private struct IntelBrowserUseAbilitySection: View {
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var pickerCache = ModelPickerItemCache.shared

    let agentId: UUID
    let theme: ThemeProtocol

    private static let capabilityId = SubagentCapabilityRegistry.browserUse.id
    private var settings: AgentSettings? { agentManager.agent(for: agentId)?.settings }

    var body: some View {
        AgentDetailSection(title: L("Browser Use"), icon: "globe") {
            VStack(alignment: .leading, spacing: 10) {
                if agentId == Agent.defaultId {
                    note("The built-in agent never gets browser access. Create an agent to use Browser Use.")
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "globe")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.accentColor)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 9).fill(theme.accentColor.opacity(0.10)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Browser Use"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                            Text(
                                L(
                                    "Let the agent browse the web in its own browser session: open pages, read them, fill forms. Typing and anything consequential ask you first."
                                )
                            )
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { settings?.browserUseEnabled ?? false },
                                set: { value in update { $0.browserUseEnabled = value } }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                        .accessibilityLabel(Text(L("Browser Use")))
                    }
                    if settings?.browserUseEnabled == true {
                        HStack(spacing: 12) {
                            Text(L("Model"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(theme.secondaryText)
                            Spacer(minLength: 12)
                            modelMenu
                        }
                        .padding(.leading, 46)
                        if !BrowserProfileStore.isolatesAgents {
                            note(
                                "On this Mac (macOS 13) every agent shares one browser profile, so sign-ins made by one agent are visible to the others."
                            )
                        }
                        note("Page content goes to the chosen model's provider. Sessions are listed in Settings → Browser Use.")
                    }
                }
            }
        }
    }

    private var modelMenu: some View {
        let current = settings?.subagentModelOverrides[Self.capabilityId]
        let label: String = {
            guard let current, !current.isEmpty else { return L("Use the chat's model") }
            return pickerCache.items.first(where: { $0.id == current })?.displayName ?? "\(current) (\(L("unavailable")))"
        }()
        return Menu {
            Button(L("Use the chat's model")) { update { $0.subagentModelOverrides[Self.capabilityId] = nil } }
            ForEach(pickerCache.items.filter(\.isLikelyChatCapable), id: \.id) { item in
                Button("\(item.displayName) · \(item.source.displayName)") {
                    update { $0.subagentModelOverrides[Self.capabilityId] = item.id }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(theme.secondaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.tertiaryBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.inputBorder, lineWidth: 1))
            )
        }
        .themedMenu()
        .fixedSize()
    }

    private func update(_ change: (inout AgentSettings) -> Void) {
        guard var agent = agentManager.agent(for: agentId), !agent.isBuiltIn else { return }
        change(&agent.settings)
        agent.updatedAt = Date()
        agentManager.update(agent)
    }

    private func note(_ text: String) -> some View {
        Text(LocalizedStringKey(text), bundle: .module)
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
