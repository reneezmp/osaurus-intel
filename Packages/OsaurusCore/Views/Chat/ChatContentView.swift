//
//  ChatContentView.swift
//  OsaurusCore
//
//  M10.5 Phase 7: Standalone View struct for the entire chat content body.
//  Separated to break opaque type metadata chain in chatModeContent.
//  Single struct avoids the pairwise metadata cycle that plagued
//  ChatInputSection+ChatSidebarSection coexistence.
//

import AppKit
import SwiftUI

struct ChatContentView: View {
    @ObservedObject var windowState: ChatWindowState
    @ObservedObject var observedSession: ChatSession
    @ObservedObject var session: ChatSession
    @Binding var pendingWhatsNew: WhatsNewRelease?
    @Binding var pendingDiscoveredAgent: DiscoveredAgent?
    @Binding var focusTrigger: Int
    @Binding var isPinnedToBottom: Bool
    var filteredPickerItems: [ModelPickerItem]
    var theme: ThemeProtocol
    var keyMonitor: Any?
    var chatBackground: AnyView
    var chatHeader: AnyView
    var emptyStateView: AnyView
    var messageThread: (CGFloat, CGFloat) -> AnyView
    var promptOverlayLayer: AnyView
    var onChatOverlayActivated: () -> Void
    /// Installs / tears down the window-scoped Cmd+F (find bar) and Esc key
    /// monitor. Must run on appear/disappear here — `ChatView.body` just
    /// delegates to `chatModeContent` with no lifecycle hooks of its own
    /// (see `ChatView.setupKeyMonitor`/`cleanupKeyMonitor`), so this was the
    /// only place upstream's monitor wiring could still attach after the
    /// M10.5 Phase 7 extraction into this standalone view. It never got
    /// carried over — `.onDisappear` below was an empty stub — so Cmd+F
    /// silently had no monitor to catch it.
    var onSetupFindKeyMonitor: () -> Void
    var onCleanupFindKeyMonitor: () -> Void
    var handleChatToolbarSelectDiscovered: (Notification) -> Void
    var onRelayAgentNotify: (Notification) -> Void
    var onPickerItemsChanged: ([ModelPickerItem]) -> Void
    var onChangeSelectedProvider: (UUID?) -> Void
    var whatsNewContent: (WhatsNewRelease) -> AnyView
    var agentSheetContent: (DiscoveredAgent) -> AnyView

    // Measured header + composer heights so the message thread can get an EXPLICIT
    // height (window − header − composer) and STOP above the composer instead of
    // scrolling behind it. On Ventura the NSScrollView ignores a flexible maxHeight
    // (it inflates to its content height); only an explicit frame bounds it.
    // (Renée, 2026-06-13.)
    /// Observed so the project page and its settings rail follow renames
    /// and edits (upstream `ChatView` observes it the same way).
    @ObservedObject private var projectManager = ProjectManager.shared
    @State private var measuredHeaderHeight: CGFloat = 44
    @State private var showCreditsTopUp = false
    /// Upstream Classic: balance for the out-of-credits / credits-added notices.
    @ObservedObject private var accountService = OsaurusRouterAccountService.shared
    @State private var measuredComposerHeight: CGFloat = 100

    /// User-adjustable width of the History sidebar, persisted across launches
    /// so a chosen width sticks. Clamped to `sidebarWidthRange` on read so a
    /// stale out-of-bounds value can never wedge the layout. Upstream 035ed272.
    @AppStorage("chatSidebarWidth") private var storedSidebarWidth: Double = 240
    /// Transient width while an edge drag is in flight. Kept in view state so
    /// the resize tracks the cursor at 60fps without hitting UserDefaults on
    /// every frame; the final value is committed to `storedSidebarWidth` on
    /// drag end. `nil` means no drag is active.
    @State private var liveSidebarWidth: Double?
    /// Allowed range for the resizable sidebar. The floor keeps the header
    /// controls usable; the ceiling stops the sidebar from crowding out the
    /// chat on narrow windows.
    static let sidebarWidthRange: ClosedRange<Double> =
        Double(ChatShellLayout.sidebarWidthRange.lowerBound)...Double(ChatShellLayout.sidebarWidthRange.upperBound)

    /// Clamp a raw width to the allowed range.
    private func clampSidebarWidth(_ raw: Double) -> Double {
        min(max(raw, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
    }

    /// Effective sidebar width: the live drag value while resizing, otherwise
    /// the persisted width. Always clamped.
    private var clampedSidebarWidth: CGFloat {
        CGFloat(clampSidebarWidth(liveSidebarWidth ?? storedSidebarWidth))
    }

    /// Draggable divider on the sidebar's trailing edge (shared control with
    /// the inspector's leading edge). Upstream `ColumnResizeHandle`.
    private var sidebarResizeHandle: some View {
        ColumnResizeHandle(
            edge: .trailing,
            range: Self.sidebarWidthRange,
            storedWidth: $storedSidebarWidth,
            liveWidth: $liveSidebarWidth
        )
    }

    // MARK: Inspector (upstream #2907 part C)

    /// User-adjustable width of the right-hand inspector, persisted like the
    /// sidebar's and clamped to `inspectorWidthRange` on read.
    @AppStorage("chatInspectorWidth") private var storedInspectorWidth: Double = ChatContentView.defaultInspectorWidth
    /// Transient inspector width while its edge drag is in flight.
    @State private var liveInspectorWidth: Double?

    /// Allowed range for the resizable inspector. Same floor as the
    /// inspector's squeeze limit; the ceiling keeps the chat column readable.
    static let inspectorWidthRange: ClosedRange<Double> =
        Double(ChatShellLayout.contextWidthRange.lowerBound)...Double(ChatShellLayout.contextWidthRange.upperBound)
    /// Design width the inspector opens at before the user resizes it.
    static let defaultInspectorWidth = Double(ChatShellLayout.defaultContextWidth)

    private var clampedInspectorWidth: CGFloat {
        ChatShellLayout.clampContextWidth(CGFloat(liveInspectorWidth ?? storedInspectorWidth))
    }

    private var inspectorResizeHandle: some View {
        ColumnResizeHandle(
            edge: .leading,
            range: Self.inspectorWidthRange,
            storedWidth: $storedInspectorWidth,
            liveWidth: $liveInspectorWidth
        )
    }

    /// The inspector pane on screen, if any. Hidden on the project page,
    /// which has no chat to inspect; the requested pane stays remembered.
    nonisolated static func visibleInspectorPane(
        requested: ChatInspectorPane?,
        isProjectPageOpen: Bool
    ) -> ChatInspectorPane? {
        guard let requested, !isProjectPageOpen else { return nil }
        return requested
    }

    /// The column model for a window with `width` beside the navigation
    /// rail, which sits outside this view. In a compact window the sidebar
    /// is a drawer with its own open state. Upstream `shellLayout`.
    private func shellLayout(width: CGFloat, inspectorRequested: Bool) -> ChatShellLayout {
        let isCompact = ChatShellLayout.breakpoint(forAvailableWidth: width) == .compact
        return ChatShellLayout(
            windowWidth: width,
            sidebarRequested: isCompact ? windowState.isCompactSidebarPresented : windowState.showSidebar,
            preferredSidebarWidth: clampedSidebarWidth,
            contextRequested: inspectorRequested,
            preferredContextWidth: clampedInspectorWidth,
            railWidth: 0)
    }

    /// Compact windows: the sidebar or the inspector slides over the content
    /// above a scrim that dismisses it. Upstream `compactSidebarOverlay`;
    /// Intel's inspector (History, Project Settings) floats the same way.
    private func compactOverlay(layout: ChatShellLayout, inspectorPane: ChatInspectorPane?) -> some View {
        let sidebarOpen = layout.sidebarMode == .overlay
        let inspectorOpen = layout.contextMode == .overlay && !sidebarOpen
        return ZStack {
            if sidebarOpen || inspectorOpen {
                theme.scrimSubtle
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(theme.animationQuick()) { _ = windowState.dismissShellOverlay() }
                    }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if sidebarOpen {
                navigatorRail(width: layout.sidebarWidth)
                    .frame(width: layout.sidebarWidth)
                    .background(theme.primaryBackground)
                    .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.18), radius: 18, x: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if inspectorOpen {
                inspectorRail(pane: inspectorPane, width: layout.contextWidth)
                    .frame(width: layout.contextWidth)
                    .background(theme.primaryBackground)
                    .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.18), radius: 18, x: -4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(theme.animationQuick(), value: sidebarOpen)
        .animation(theme.animationQuick(), value: inspectorOpen)
    }

    /// Right-hand rail: this chat's inspector (History, File Changes) or,
    /// while a project is on screen, that project's settings. One toolbar
    /// toggle, one width, one resize seam.
    @ViewBuilder
    private func inspectorRail(pane: ChatInspectorPane?, width: CGFloat) -> some View {
        if windowState.isProjectPageVisible {
            if let project = projectManager.project(for: windowState.openProjectId) {
                ProjectInspectorPanel(
                    project: project,
                    currentAgentId: windowState.agentId,
                    width: width
                )
                // Intel: a fresh instance per project, like the page.
                .id(project.id)
            }
        } else if let pane {
            ChatInspectorPanel(
                windowState: windowState,
                pane: pane,
                width: width,
                sessionId: session.sessionId,
                focusSetId: $windowState.changesPanelFocusSetId,
                userPrompt: { userPromptExcerpt(for: $0) },
                // Same route as a sidebar row: the chat opens in the current
                // tab. A docked rail stays up; a floating one makes way.
                onSelectSession: { [weak windowState] data in
                    windowState?.openProjectId = nil
                    windowState?.loadSession(data)
                    windowState?.dismissShellOverlay()
                    isPinnedToBottom = true
                }
            )
        }
    }

    /// The left rail (agents, pinned chats and projects), with every window-level handoff
    /// it needs. Upstream `navigatorRail(width:)`, minus workspace and
    /// network agents (docs/CHAT_WINDOW_LAYOUT_INTEL.md).
    /// First line of the user message that led to `turnId`, for the File
    /// Changes timeline's turn headers. Upstream (`ChatView`).
    private func userPromptExcerpt(for turnId: UUID) -> String? {
        let turns = session.turns
        guard let index = turns.firstIndex(where: { $0.id == turnId }) else { return nil }
        guard let user = turns[..<index].last(where: { $0.role == .user }) else { return nil }
        let line = user.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > 120 ? String(trimmed.prefix(120)) + "…" : trimmed
    }

    private func navigatorRail(width sidebarWidth: CGFloat) -> some View {
        ChatSessionSidebar(
            agentId: windowState.agentId,
            width: sidebarWidth,
            activeSessionId: observedSession.sessionId,
            isShowingNewChat: windowState.isShowingNewChat,
            onSelect: { [weak windowState] data in
                windowState?.openProjectId = nil
                windowState?.loadSession(data)
                isPinnedToBottom = true
                windowState?.isCompactSidebarPresented = false
            },
            onDeleteProject: { [weak windowState] id in
                ChatSessionsManager.shared.deleteProject(id: id)
                // The open chat may have been a member; its next
                // auto-save must not resurrect the id.
                windowState?.syncTabSessions(withProjectId: id) { $0.projectId = nil }
                if windowState?.openProjectId == id {
                    windowState?.openProjectId = nil
                }
                windowState?.refreshSessions()
            },
            onOpenProject: { [weak windowState] project in
                windowState?.openProjectId = project.id
                windowState?.isCompactSidebarPresented = false
            },
            openProjectId: windowState.openProjectId,
            onNewChatInProject: { [weak windowState] project in
                windowState?.startNewChat(in: project)
                isPinnedToBottom = true
                windowState?.isCompactSidebarPresented = false
            },
            onStop: { [weak windowState] id in
                let shown = windowState?.session
                SessionActivityMonitor.shared.stop(sessionId: id, shown: shown?.sessionId == id ? shown : nil)
            },
            onOpenInNewTab: { [weak windowState] data in
                windowState?.openProjectId = nil
                windowState?.openSessionInNewTab(data)
                windowState?.isCompactSidebarPresented = false
            },
            onNewChatWithAgent: { [weak windowState] newAgentId in
                windowState?.showNewChat(with: newAgentId)
                isPinnedToBottom = true
                windowState?.isCompactSidebarPresented = false
            },
            onShowHistory: { [weak windowState] agentId, query in
                windowState?.showHistory(agentId.map(ChatHistoryScope.agent) ?? .everyone, query: query)
            },
            actions: ChatHistoryWindowActions(windowState: windowState, scope: .chat(windowState.windowId))
        )
    }

    private struct RailGeometry: Equatable {
        let breakpoint: ChatShellBreakpoint
        let sidebarAutoHidden: Bool
        let sidebarWidth: CGFloat
        let inspectorWidth: CGFloat
    }

    private func publishRailGeometry(_ geometry: RailGeometry) {
        windowState.updateShellBreakpoint(geometry.breakpoint)
        if windowState.isSidebarAutoHidden != geometry.sidebarAutoHidden {
            windowState.isSidebarAutoHidden = geometry.sidebarAutoHidden
        }
        if windowState.sidebarColumnWidth != geometry.sidebarWidth {
            windowState.sidebarColumnWidth = geometry.sidebarWidth
        }
        if windowState.inspectorColumnWidth != geometry.inspectorWidth {
            windowState.inspectorColumnWidth = geometry.inspectorWidth
        }
    }

    /// Composer chip while a run has gone quiet (upstream). `slow` reassures;
    /// `stalled` is a silent hang and offers Stop.
    @ViewBuilder
    private var runProgressNotice: some View {
        if observedSession.isStreaming {
            switch observedSession.runProgress.state {
            case .active:
                EmptyView()
            case .slow:
                runProgressNoticeRow(tint: theme.accentColor) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L("Still working — waiting on the model or a tool…"))
                        .font(theme.font(size: CGFloat(theme.captionSize), weight: .medium))
                        .foregroundColor(theme.primaryText)
                }
            case .stalled:
                runProgressNoticeRow(tint: theme.warningColor) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: CGFloat(theme.captionSize), weight: .semibold))
                        .foregroundColor(theme.warningColor)
                    Text(L("No response for a while — this run may be stuck."))
                        .font(theme.font(size: CGFloat(theme.captionSize), weight: .medium))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: { observedSession.stop() }) {
                        Text(L("Stop"))
                            .font(theme.font(size: CGFloat(theme.captionSize), weight: .semibold))
                            .foregroundColor(theme.warningColor)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// The agent is locked to a model that is not available: nothing sends
    /// until the model is repaired or the agent's model is changed (upstream
    /// #3423).
    private func lockedModelUnavailableNotice(_ model: String) -> some View {
        runProgressNoticeRow(tint: theme.warningColor) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(theme.font(size: 12, weight: .semibold))
                .foregroundColor(theme.warningColor)
            Text(
                String(
                    format: L(
                        "This agent's model (%@) isn't available. Repair it in the app that installed it, or change the model in the agent's settings."
                    ), model)
            )
            .font(theme.font(size: 12, weight: .medium))
            .foregroundColor(theme.primaryText)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                AppDelegate.shared?.showManagementWindow(
                    initialTab: .agents, deeplinkAgentId: observedSession.agentId)
            } label: {
                Text("Open Agent Settings", bundle: .module)
                    .font(theme.font(size: 12, weight: .medium))
                    .foregroundColor(theme.accentColor)
            }
            .buttonStyle(.plain)
        }
    }

    /// Upstream `remoteAgentNoticeRow`.
    private func runProgressNoticeRow<Content: View>(
        tint: Color,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(theme.isDark ? 0.14 : 0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 1)
            )
            .padding(.bottom, 8)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private var insufficientFundsMessage: String {
        String(
            localized:
                "Your balance is \(accountService.formattedBalance). Add credits to keep chatting.",
            bundle: .module,
            comment:
                "Message in the out-of-credits modal shown in chat; the placeholder is the current balance."
        )
    }

    /// Balance-aware copy for the post-top-up retry notice.
    private var creditsAddedRetryMessage: String {
        String(
            localized:
                "Your balance is now \(accountService.formattedBalance). Retry your last message to continue.",
            bundle: .module,
            comment:
                "Message in the credits-added retry modal shown in chat after a top-up; the placeholder is the new balance."
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let inspectorPane = Self.visibleInspectorPane(
                requested: windowState.effectiveInspectorPane,
                isProjectPageOpen: windowState.openProjectId != nil)
            let inspectorVisible =
                windowState.isProjectPageVisible ? windowState.isProjectInspectorRequested : inspectorPane != nil
            let layout = shellLayout(width: proxy.size.width, inspectorRequested: inspectorVisible)
            let sidebarDocked = layout.sidebarMode == .docked
            let inspectorDocked = layout.contextMode == .docked
            // What the docked columns take; a floating pane takes nothing.
            let sidebarWidth: CGFloat = sidebarDocked ? layout.sidebarWidth : 0
            let inspectorWidth: CGFloat = inspectorDocked ? layout.contextWidth : 0
            let railGeometry = RailGeometry(
                breakpoint: layout.breakpoint, sidebarAutoHidden: layout.sidebarStepsAside,
                sidebarWidth: sidebarWidth, inspectorWidth: inspectorWidth)
            let chromeHeight = measuredHeaderHeight + measuredComposerHeight
            let threadHeight = max(80, proxy.size.height - chromeHeight)

            HStack(alignment: .top, spacing: 0) {
                // Sidebar (navigator)
                VStack(alignment: .leading, spacing: 0) {
                    if sidebarDocked {
                        navigatorRail(width: sidebarWidth)
                    }
                }
                .frame(width: sidebarWidth, alignment: .top)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
                .overlay(alignment: .trailing) {
                    if sidebarDocked {
                        sidebarResizeHandle
                    }
                }
                .zIndex(1)

                // Main chat area
                ZStack {
                    chatBackground
                    if let project = projectManager.project(for: windowState.openProjectId) {
                        // A project is open: the main area shows upstream's
                        // project page (a folder of chats) instead of the
                        // chat thread/composer; its settings are in the
                        // right rail. `chatBackground` above stays so the
                        // window chrome is continuous.
                        ProjectDetailView(
                            project: project,
                            windowState: windowState,
                            onOpenSession: { [weak windowState] data in
                                windowState?.openProjectId = nil
                                windowState?.loadSession(data)
                                isPinnedToBottom = true
                            },
                            onNewChat: { [weak windowState] in windowState?.startNewChat(in: project) },
                            onDelete: { [weak windowState] in
                                ChatSessionsManager.shared.deleteProject(id: project.id)
                                windowState?.syncTabSessions(withProjectId: project.id) { $0.projectId = nil }
                                windowState?.openProjectId = nil
                                windowState?.refreshSessions()
                            }
                        )
                        // Intel: keyed to the project id so a switch is a
                        // full rebuild with fresh state (the instructions
                        // migration fix, 3fc23c3eb).
                        .id(project.id)
                        .transition(.opacity)
                    } else {
                    VStack(spacing: 0) {
                        chatHeader
                            .background(
                                GeometryReader { g in
                                    Color.clear.preference(
                                        key: ChatHeaderHeightKey.self, value: g.size.height)
                                }
                            )
                        if let err = observedSession.lastStreamError {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        if session.hasAnyModel || session.isDiscoveringModels || session.isHarnessAgentActive
                            || !HarnessRuntimeStore.shared.all().isEmpty
                        {
                            let _ = observedSession.turns.count
                            if observedSession.turns.isEmpty {
                                emptyStateView
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                // EXPLICIT height = window − header − composer so the
                                // thread STOPS above the composer (instead of scrolling
                                // behind it). The NSScrollView ignores a flexible
                                // maxHeight on Ventura — it inflates to its content
                                // height — so only an explicit frame bounds it.
                                // (Renée, 2026-06-13.)
                                // messageThread self-sizes to `threadHeight` and
                                // clips its scroll view internally (overlays float
                                // outside that clip). (Renée, 2026-06-13.)
                                messageThread(layout.readableWidth, threadHeight)
                                    .frame(maxWidth: .infinity)
                                    // Run-liveness notice (slow / stalled, upstream).
                                    // Intel overlays it on the thread's bottom edge:
                                    // the thread has an explicit Ventura height, so
                                    // an extra row above the composer would push it.
                                    .overlay(alignment: .bottom) {
                                        VStack(spacing: 0) {
                                            // Upstream's unsaved-history notice (#2736).
                                            ChatPersistenceNotice(sessionId: observedSession.sessionId)
                                            runProgressNotice
                                            if let locked = observedSession.lockedModelUnavailable {
                                                lockedModelUnavailableNotice(locked)
                                            }
                                        }
                                            .readableColumnRow()
                                            .animation(
                                                theme.springAnimation(),
                                                value: observedSession.runProgress.state
                                            )
                                    }
                            }
                        } else {
                            VStack(spacing: 16) {
                                ProgressView().scaleEffect(0.8)
                                Text(localized: "Discovering models…").font(theme.font(size: 13)).foregroundStyle(theme.secondaryText)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                        }
                        FloatingInputCard(
                            text: $observedSession.input,
                            selectedModel: $observedSession.selectedModel,
                            pendingAttachments: $observedSession.pendingAttachments,
                            isContinuousVoiceMode: $observedSession.isContinuousVoiceMode,
                            voiceInputState: $observedSession.voiceInputState,
                            showVoiceOverlay: $observedSession.showVoiceOverlay,
                            pickerItems: filteredPickerItems,
                            activeModelOptions: $observedSession.activeModelOptions,
                            modelControls: Binding(
                                get: { observedSession.modelControls },
                                set: { observedSession.updateModelControls($0) }
                            ),
                            imageComposerSettings: $observedSession.imageComposerSettings,
                            isStreaming: observedSession.isStreaming,
                            supportsImages: observedSession.selectedModelSupportsImages,
                            estimatedContextTokens: observedSession.estimatedContextTokens,
                            contextBreakdown: observedSession.estimatedContextBreakdown,
                            onSend: { [weak observedSession] sentText in
                                // FloatingInputCard clears the `text` binding (which
                                // is $observedSession.input) just BEFORE calling
                                // onSend, so the text has to come from here.
                                observedSession?.sendFromComposer(sentText ?? "")
                            },
                            onStop: { [weak observedSession] in observedSession?.stop() },
                            focusTrigger: focusTrigger,
                            agentId: windowState.agentId,
                            windowId: windowState.windowId,
                            isCompact: layout.usesCompactComposer,
                            // Never wired up: FloatingInputCard's built-in /clear
                            // handler falls back to a "pass a handler" toast
                            // without this. Mirrors the Cmd+N "New Chat" action
                            // (`ChatWindowState.startNewChat()`) — same
                            // save-current/flush/reset-session/refresh-sidebar
                            // behavior the toolbar button and shortcut use.
                            onClearChat: { [weak windowState] in
                                windowState?.startNewChat()
                            },
                            onGenerateTitle: { [weak observedSession] in
                                observedSession?.generateTitleFromSlashCommand()
                            },
                            onCompact: { [weak observedSession] in
                                observedSession?.compactConversation()
                            },
                            onCaptureScreenshot: { [weak observedSession] in
                                observedSession?.captureScreenshotFromSlashCommand()
                            },
                            isCompacting: observedSession.isCompacting,
                            compactionState: observedSession.compactionState,
                            suggestCompaction: observedSession.shouldSuggestCompaction,
                            canCompactConversation: observedSession.canCompactConversation,
                            autoSpeakAssistant: $observedSession.autoSpeakAssistant,
                            queuedSend: $observedSession.queuedSend,
                            onSendNow: { [weak observedSession] in observedSession?.sendNowInterrupting() },
                            onCancelQueued: { [weak observedSession] in observedSession?.cancelQueuedSend() },
                            folderState: observedSession.folderState,
                            isEmptyChat: !observedSession.hasVisibleThreadMessages,
                            onDraftChange: { [weak observedSession] in
                                observedSession?.noteComposerDraft($0)
                            },
                            onWillRehydrate: { [weak observedSession] in
                                observedSession?.promoteComposerDraft()
                            },
                            inputHistoryProvider: { [weak observedSession] in
                                guard let observedSession else { return [] }
                                return ChatInputHistory.entries(from: observedSession.turns)
                            },
                            inputHistoryKey: observedSession.sessionId,
                            sessionSpendMicro: observedSession.sessionRouterSpendMicro,
                            sessionCachedInputLabel: {
                                let stats = observedSession.sessionRouterCacheStats
                                return OsaurusRouter.formatCachedInputLabel(
                                    cachedTokens: stats.cachedInputTokens,
                                    inputTokens: stats.inputTokens
                                )
                            }(),
                            isRouterBilledSession: observedSession.isOsaurusRouterSession,
                            onAddCredits: { showCreditsTopUp = true }
                        )
                        // The card insets itself by `columnInset`, so its
                        // edges land on the thread's.
                        .frame(maxWidth: ChatShellLayout.readableColumnWidth)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                        .background(
                            GeometryReader { g in
                                Color.clear.preference(
                                    key: ChatComposerHeightKey.self, value: g.size.height)
                            }
                        )
                    }
                    }
                    // In-chat prompt cards (clarify, secret, Computer Use
                    // confirm), scoped to this chat column. `ChatView` built
                    // this layer but this view never mounted it, so a question
                    // showed only in Approvals and the sidebar (Rosy 93, BZ/AA).
                    promptOverlayLayer
                        .onAppear { observedSession.promptQueue.pruneResolved() }
                }
                // Pin the chat column to the WINDOW's height (GeometryReader) and clip,
                // so a mis-measure can never push content past the window. The thread
                // gets an explicit height (above) computed from the measured header +
                // composer, so it stops above the composer with a real scrollbar.
                // (Renée, 2026-06-13.)
                .frame(height: proxy.size.height)
                .clipped()
                .onPreferenceChange(ChatHeaderHeightKey.self) { measuredHeaderHeight = $0 }
                .onPreferenceChange(ChatComposerHeightKey.self) { measuredComposerHeight = $0 }

                // Right-hand rail (docked).
                VStack(alignment: .leading, spacing: 0) {
                    if inspectorDocked {
                        inspectorRail(pane: inspectorPane, width: inspectorWidth)
                    }
                }
                .frame(width: inspectorWidth, alignment: .top)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
                .overlay(alignment: .leading) {
                    if inspectorDocked {
                        inspectorResizeHandle
                    }
                }
                .zIndex(1)
            }
            .overlay { compactOverlay(layout: layout, inspectorPane: inspectorPane) }
            .animation(theme.animationQuick(), value: inspectorDocked)
            // Publish the geometry-driven step-aside so the toolbar toggle
            // and tab strip describe the sidebar actually on screen.
            // Intel: single-value `onChange` plus `onAppear` (macOS 13).
            .onAppear { publishRailGeometry(railGeometry) }
            // The rails' on-screen widths: the strip insets its leading and
            // trailing edges by them so the tabs span exactly the chat column
            // (#2910, #2963). `sidebarWidth` is already 0 while hidden or
            // stepped aside and live during a resize drag, so the strip never
            // lags the rail. One observer for all three: they can change
            // together, and separate ones would each publish the others' old
            // values (one-argument `onChange`, macOS 13).
            .onChange(of: railGeometry) { publishRailGeometry($0) }
            // Deliberately NO `.onDisappear` reset of these published values
            // (upstream #2963). The window root remounts `ChatView` (`.id` on
            // the session) for every tab switch / new tab, and SwiftUI runs
            // the incoming instance's publish BEFORE the outgoing instance's
            // `onDisappear`. A reset there found the value already equal, so
            // the incoming publish was skipped and the reset then zeroed it:
            // the tabs ran under the open inspector until its width next
            // changed. A window that closes takes its state with it.
        }
        .frame(
            minWidth: windowState.minimumContentSize.width,
            idealWidth: 950,
            maxWidth: .infinity,
            minHeight: windowState.minimumContentSize.height,
            idealHeight: 610,
            maxHeight: .infinity
        )
        // The native Intel chat window already supplies the real macOS corner
        // mask. A second SwiftUI mask here cuts the content inward and leaves
        // the window background visible as gray wedges at all four corners.
        // Keep the upstream rounded content treatment for Apple Silicon.
        #if OSAURUS_INTEL
        .clipShape(Rectangle())
        #else
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        #endif
        #if OSAURUS_INTEL
        // The native frame clips the full-size hosting view at the correct
        // Ventura window radius. Its default backing color is AppKit gray,
        // though, and the antialiased edge exposes a one-pixel gray crescent
        // between that frame and the themed SwiftUI content. Keep the backing
        // synchronized with the active theme so those edge pixels disappear.
        .background(
            IntelChatWindowBackingColor(
                color: NSColor(windowState.theme.primaryBackground), isDark: windowState.theme.isDark)
        )
        #endif
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: .chatToolbarBackToProject)) { notification in
            guard let targetWindowId = notification.userInfo?["windowId"] as? UUID,
                targetWindowId == windowState.windowId
            else { return }
            windowState.openProjectId = session.projectId
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatOverlayActivated)) { _ in
            focusTrigger &+= 1; isPinnedToBottom = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatToolbarSelectDiscoveredAgent)) { n in
            handleChatToolbarSelectDiscovered(n)
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatToolbarSelectRelayAgent)) { _ in }
        .onReceive(NotificationCenter.default.publisher(for: .vadStartNewSession)) { _ in }
        .onAppear {
            session.applyInitialModelSelection()
            onSetupFindKeyMonitor()
        }
        .onDisappear {
            onCleanupFindKeyMonitor()
        }
        .onChange(of: observedSession.pickerItems) { newItems in
            onPickerItemsChanged(newItems)
        }
        .onChange(of: windowState.selectedDiscoveredAgentProviderId) { providerId in
            onChangeSelectedProvider(providerId)
        }
        .environment(\.theme, windowState.theme)
        .tint(theme.accentColor)
        .sheet(isPresented: $showCreditsTopUp) {
            CreditsTopUpSheet()
                .intelSheetChrome(theme)
        }
        // Upstream Classic (stage 5c row 14): a Router 402 shows this notice;
        // "Add credits" only opens the existing top-up sheet (no purchase).
        .themedAlert(
            L("You're out of credits"),
            isPresented: $observedSession.insufficientFundsAlert,
            message: insufficientFundsMessage,
            primaryButton: .primary(L("Add credits")) { showCreditsTopUp = true },
            secondaryButton: .cancel(L("Not now"))
        )
        .themedAlert(
            L("Credits added"),
            isPresented: $observedSession.topUpRetryAlert,
            message: creditsAddedRetryMessage,
            primaryButton: .primary(L("Retry")) { session.retryInsufficientFundsTurn() },
            secondaryButton: .cancel(L("Later")) { session.clearInsufficientFundsRetryState() }
        )
        .onChange(of: accountService.balanceMicroValue) { _ in
            session.handleBalanceChangeForRetry()
        }
        .sheet(item: $pendingWhatsNew) { release in
            whatsNewContent(release)
                .intelSheetChrome(theme)
        }
        .sheet(item: $pendingDiscoveredAgent) { agent in
            agentSheetContent(agent)
                .intelSheetChrome(theme)
        }
    }
}

#if OSAURUS_INTEL
/// Keeps the chat window's backing colour and light/dark appearance in step
/// with its theme. The appearance decides how the toolbar's glass buttons draw.
struct IntelChatWindowBackingColor: NSViewRepresentable {
    let color: NSColor
    let isDark: Bool

    func makeNSView(context: Context) -> BackingColorView {
        BackingColorView(color: color, isDark: isDark)
    }

    func updateNSView(_ nsView: BackingColorView, context: Context) {
        nsView.color = color
        nsView.isDark = isDark
        nsView.apply()
    }

    final class BackingColorView: NSView {
        var color: NSColor
        var isDark: Bool

        init(color: NSColor, isDark: Bool) {
            self.color = color
            self.isDark = isDark
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            window.backgroundColor = color
            let name: NSAppearance.Name = isDark ? .darkAqua : .aqua
            if window.appearance?.name != name { window.appearance = NSAppearance(named: name) }
        }
    }
}
#endif

// Measured heights of the chat chrome, used to give the message thread an explicit
// height (window − header − composer) so it stops above the composer.
private struct ChatHeaderHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ChatComposerHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
