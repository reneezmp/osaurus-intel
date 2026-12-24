//
//  ManagementView.swift
//  osaurus
//
//  Main settings/management interface with sidebar navigation.
//  Provides access to all configuration panels: models, tools, themes, etc.
//

import Foundation
import OsaurusRepository
import SwiftUI

// MARK: - Management View

struct ManagementView: View {

    // MARK: State Objects

    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var stateManager = ManagementStateManager.shared
    @ObservedObject private var pairCoordinator = IncomingPairCoordinator.shared
    // Single fan-in for every sidebar-badge data source. Replaced
    // direct `@ObservedObject` references to ModelManager,
    // RemoteProviderManager, AgentManager, PluginRepositoryService,
    // SandboxPluginLibrary, and SpeechModelManager — each of which
    // would otherwise re-render the entire settings shell on every
    // publish (e.g. per model-download progress chunk). The store
    // throttles these into a single coalesced snapshot and hoists
    // the expensive Memory SQLite / Keychain probes off the body.
    @ObservedObject private var badgeStore = ManagementBadgeStore.shared

    @EnvironmentObject private var updater: UpdaterViewModel

    // MARK: Local State

    @State private var hasAppeared = false
    @State private var searchText = ""
    @ObservedObject private var highlightCoordinator = SettingsHighlightCoordinator.shared

    /// Captured at sheet-presentation time so the sheet body keeps a stable
    /// reference even after the coordinator clears `pendingInvite` on dismiss.
    @State private var presentingInvite: AgentInvite?

    // MARK: Properties

    let deeplinkModelId: String?
    let deeplinkFile: String?

    private var theme: ThemeProtocol { themeManager.currentTheme }

    // MARK: Initialization

    init(
        initialTab: ManagementTab? = nil,
        deeplinkModelId: String? = nil,
        deeplinkFile: String? = nil
    ) {
        // Use provided initialTab if any, otherwise fall back to the last selected tab in this session.
        if let tab = initialTab {
            ManagementStateManager.shared.selectedTab = tab
        }
        self.deeplinkModelId = deeplinkModelId
        self.deeplinkFile = deeplinkFile
    }

    // MARK: Body

    var body: some View {
        sidebarNavigation
            // The floor is clamped to the window's screen by `WindowManager`
            // so a small display can still show the whole window (#2761).
            .frame(
                minWidth: stateManager.minimumContentSize.width,
                maxWidth: .infinity,
                minHeight: stateManager.minimumContentSize.height,
                maxHeight: .infinity
            )
            .background(theme.primaryBackground)
            .environment(\.theme, themeManager.currentTheme)
            .tint(theme.accentColor)
            .intelControlRendering(theme: themeManager.currentTheme)
            .themedAlertScope(.management)
            // The `.environment(\.theme, ...)` applied above propagates
            // to descendants of `sidebarNavigation` but NOT to siblings
            // — and SwiftUI treats `.overlay()` content as a sibling
            // of the modified view, not a child. Without an explicit
            // env injection here, `ThemedAlertHost`'s
            // `@Environment(\.theme)` falls back to `LightTheme()`
            // (the env key's default value at Theme.swift:849), which
            // produced the white-background-on-dark-window alert
            // surfaced during M11 Phase 11.A.1 click-through on
            // 2026-06-01. Mirror the theme env onto the overlay
            // explicitly so the dialog inherits the active theme.
            .overlay(
                ThemedAlertHost(scope: .management)
                    .environment(\.theme, themeManager.currentTheme)
            )
            .onAppear(perform: handleAppear)
            .onChange(of: stateManager.selectedTab) { newTab in handleTabChange(to: newTab) }
            .onChange(of: searchText) { newText in handleSearchChange(to: newText) }
            // A leftover search would cover the agent page being opened.
            .onChange(of: stateManager.pendingAgentDetailId) { id in
                if id != nil { searchText = "" }
            }
            // The pairing deeplink router publishes an invite here when an
            // `osaurus://...?pair=...` URL is opened. Forwarding it through
            // a local @State (`presentingInvite`) gives the sheet a stable
            // identity to bind to even after the coordinator nils out, and
            // lets us route the user to the Agents tab on success.
            .onChange(of: pairCoordinator.pendingInvite) { newValue in
                if let invite = newValue {
                    presentingInvite = invite
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { presentingInvite != nil },
                    set: { newValue in
                        if !newValue {
                            presentingInvite = nil
                            pairCoordinator.pendingInvite = nil
                        }
                    }
                )
            ) {
                if let invite = presentingInvite {
                    IncomingPairSheet(
                        invite: invite,
                        onCompleted: { _ in
                            stateManager.selectedTab = .agents
                        }
                    )
                    .intelSheetChrome()
                }
            }
    }
}

// MARK: - Subviews

private extension ManagementView {

    var sidebarNavigation: some View {
        SidebarNavigation(
            selection: selectedTabBinding,
            searchText: $searchText,
            sections: sidebarSections
        ) { tabId in
            Group {
                // A live query takes over the content pane with cross-tab
                // results (upstream #49); selecting one navigates to its tab
                // and clears the query.
                if isSearching {
                    SettingsSearchResultsView(query: searchText) { entry in
                        handleResultSelected(entry)
                    }
                } else {
                    contentView(for: tabId)
                }
            }
            .opacity(hasAppeared ? 1 : 0)
            // Propagate the pending landing anchor so the matched control glows.
            .environment(\.settingsLandingPending, highlightCoordinator.pending)
        } footer: {
            updateButton
        }
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func handleResultSelected(_ entry: SettingsSearchEntry) {
        searchText = ""
        if entry.tab == .voice, let subTab = entry.subTab {
            stateManager.voiceSubTabRequest = subTab
        }
        if entry.tab == .privacy, let subTab = entry.subTab {
            stateManager.privacySubTabRequest = subTab
        }
        if entry.tab == .tools, let subTab = entry.subTab {
            stateManager.pendingToolsSubTab = subTab
        }
        if entry.tab == .server, let subTab = entry.subTab {
            stateManager.serverSectionRequest = subTab
        }
        withAnimation(.easeOut(duration: 0.2)) {
            stateManager.selectedTab = entry.tab
        }
        guard !entry.isTabLevel else { return }
        // Let the destination tab render before it looks for the anchor.
        DispatchQueue.main.async {
            highlightCoordinator.request(entry.id)
        }
    }

    var updateButton: some View {
        SidebarUpdateButton(
            updateAvailable: updater.updateAvailable,
            availableVersion: updater.availableVersion,
            action: updater.checkForUpdates
        )
    }

    /// Binding that converts between ManagementTab and String for SidebarNavigation.
    var selectedTabBinding: Binding<String> {
        Binding(
            get: { stateManager.selectedTab.rawValue },
            set: { newValue in
                if let tab = ManagementTab(rawValue: newValue) {
                    // Picking a tab drops a search landing still on its way.
                    highlightCoordinator.cancel()
                    stateManager.selectedTab = tab
                }
            }
        )
    }

    @ViewBuilder
    func contentView(for tabId: String) -> some View {
        let tab = ManagementTab(rawValue: tabId)
        switch tab {
        case .models:
            ModelDownloadView(
                deeplinkModelId: deeplinkModelId,
                deeplinkFile: deeplinkFile
            )
        case .approvals:
            ApprovalsView()
        case .tasks:
            TasksView()
        case .providers:
            RemoteProvidersView()
        case .modelDefaults:
            ModelDefaultsView()
        case .credits:
            CreditsView()
        case .connect:
            OsaurusConnectView()
        case .agents:
            AgentsView()
        case .agentRuntimes:
            AgentRuntimesView()
        case .orchestrator:
            OrchestratorSettingsView()
        case .plugins:
            PluginsView()
        case .sandbox:
            SandboxView()
        case .tools:
            ToolsManagerView()
        case .search:
            SearchView()
        case .skills:
            SkillsView()
        case .commands:
            SlashCommandsView()
        case .knowledge:
            KnowledgeView()
        case .memory:
            MemoryView()
        case .schedules:
            SchedulesView()
        case .watchers:
            WatchersView()
        case .voice:
            VoiceView()
        case .themes:
            ThemesView()
        case .insights:
            InsightsView()
        case .server:
            ServerView()
        case .permissions:
            PermissionsView()
        case .privacy:
            PrivacyView()
        case .identity:
            IdentityView()
        case .keys:
            KeysView()
        case .storage, .settings:
            // Upstream #2950: Storage lives in General → Advanced →
            // Data & Storage; `.storage` is kept for old deep links.
            ConfigurationView()
        case .chat:
            ChatSettingsView()
        case .browser:
            BrowserSettingsView()
        case .computerUse:
            ComputerUseSettingsView()
        case .none:
            Text("Unknown tab", bundle: .module)
        }
    }
}

// MARK: - Sidebar Items

private extension ManagementView {

    /// Sidebar items grouped into labeled sections. Grouping/order lives on
    /// `ManagementSection`; this just maps each section's tabs to sidebar
    /// rows and attaches badges + the disabled/help treatment. Empty
    /// sections are dropped by `SidebarNavigation` itself, so there's no
    /// need to special-case that here.
    var sidebarSections: [SidebarSectionData] {
        ManagementSection.allCases.map { section in
            SidebarSectionData(
                id: section.id,
                title: section.title,
                items: section.tabs.map(sidebarItem(for:)),
                isCollapsible: section == .developerTools
            )
        }
    }

    func sidebarItem(for tab: ManagementTab) -> SidebarItemData {
        var item = tab.sidebarItem(
            badge: badgeCount(for: tab),
            badgeHighlight: badgeHighlight(for: tab)
        )
        // On Intel, tabs whose entire backing subsystem is amputated
        // (Models) stay listed — clustered together under
        // the "Not Available on This Mac" section — but render disabled so
        // users get a discoverable explainer instead of a working button
        // that opens an empty placeholder. `SidebarItemView` applies
        // `.disabled(true)` + `.opacity(0.45)` + `.help(...)`. Apple
        // Silicon never flips this branch because `isAvailableOnIntel`
        // always returns `true` there by definition.
        if !tab.isAvailableOnIntel {
            item.isDisabled = true
            item.disabledHelp = L("Not available on Intel — requires Apple Silicon")
        }
        return item
    }

    func badgeCount(for tab: ManagementTab) -> Int? {
        guard let count = badgeStore.snapshot.counts[tab] else { return nil }
        return count > 0 ? count : nil
    }

    func badgeHighlight(for tab: ManagementTab) -> Bool {
        badgeStore.snapshot.highlights.contains(tab)
    }
}

// MARK: - Event Handlers

private extension ManagementView {

    func handleAppear() {
        // Delay fade-in to prevent initial layout jank
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeOut(duration: 0.2)) {
                hasAppeared = true
            }
        }
        // Update checks start from launch once chat is visible
        // (AppDelegate, upstream 66ea84b91), not from Settings.
    }

    func handleTabChange(to newTab: ManagementTab) {
        // Picking a tab (from the sidebar or a search result) ends the search.
        _ = newTab
        if !searchText.isEmpty {
            searchText = ""
        }
    }

    func handleSearchChange(to newValue: String) {
        // Cross-tab results replace the content pane while searching, so no
        // tab switch is needed (upstream #49 replaced the old jump to General).
        // A new search drops the previous result's landing.
        if !newValue.isEmpty { highlightCoordinator.cancel() }
    }
}

// MARK: - Preview

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        ManagementView()
    }
#endif
