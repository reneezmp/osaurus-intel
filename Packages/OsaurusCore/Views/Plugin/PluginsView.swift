//
//  PluginsView.swift
//  osaurus
//
//  Manage plugins: browse repository, install, update, and configure installed plugins.
//

import Foundation
import OsaurusRepository
import SwiftUI

struct PluginsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private let repoService = PluginRepositoryService.shared

    /// Shown inside Tools & MCP → Plugins (upstream #2950): no page header,
    /// just the Installed / Browse row with its search and actions.
    var embedded: Bool = false

    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var selectedTab: PluginsTab = .installed
    @State private var searchText: String = ""
    @State private var hasAppeared = false
    @State private var isRefreshButtonLoading = false

    @State private var isRepoRefreshing = false
    @State private var isUpdatingAll = false
    @State private var updatesAvailableCount = 0
    @State private var repoLastError: String?
    @State private var missingPermissionsPerPlugin: [String: [SystemPermission]] = [:]

    @State private var filteredPlugins: [PluginState] = []
    @State private var installedPlugins: [PluginState] = []
    @State private var pluginsWithMissingPermissionsCount = 0
    #if OSAURUS_INTEL
    // Natively-loaded x86_64 plugins (this fork) — live in ~/.osaurus-intel/Tools,
    // separate from the arm64 registry. Surfaced in the Installed tab.
    @State private var nativePlugins: [PluginManager.LoadedPluginInfo] = []
    @State private var configurablePluginIds: Set<String> = []
    /// Plugin ids the repo index has a newer version for — drives the "Update"
    /// badge + action on the Installed-tab native cards (the registry list isn't
    /// observed here, so this is snapshotted into @State on each refresh).
    @State private var nativeUpdatablePluginIds: Set<String> = []
    #endif

    @State private var showSecretsSheet: Bool = false
    #if OSAURUS_INTEL
    @State private var selectedNativePlugin: PluginManager.LoadedPluginInfo?
    #endif
    @State private var secretsSheetPluginId: String?
    @State private var secretsSheetPluginName: String?
    @State private var secretsSheetPluginVersion: String?
    @State private var secretsSheetSecrets: [PluginManifest.SecretSpec] = []

    // Detail navigation
    @State private var selectedPlugin: PluginState?

    @ObservedObject private var managementState = ManagementStateManager.shared

    // Success toast
    @State private var successMessage: String?

    /// True when any detail page (registry or native) is showing — the grid
    /// hides behind it.
    private var isShowingDetail: Bool {
        #if OSAURUS_INTEL
        return selectedPlugin != nil || selectedNativePlugin != nil
        #else
        return selectedPlugin != nil
        #endif
    }

    /// Keep cards readable in the management window's compact layout, while
    /// still using multiple columns when the window has room (upstream #2220).
    private static let responsiveGrid: [GridItem] = [
        GridItem(.adaptive(minimum: 340), spacing: 20, alignment: .top)
    ]

    var body: some View {
        ZStack {
            if !isShowingDetail {
                gridContent
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }

            #if OSAURUS_INTEL
            if let np = selectedNativePlugin {
                IntelNativePluginDetailView(
                    pluginId: np.pluginId,
                    onBack: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            selectedNativePlugin = nil
                        }
                    },
                    onOpenSettings: {
                        selectedNativePlugin = nil
                        showSecretsSheetForPlugin(pluginId: np.pluginId)
                    },
                    onUninstall: {
                        let pid = np.pluginId
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            selectedNativePlugin = nil
                        }
                        Task { try? await repoService.uninstall(pluginId: pid); reload() }
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
            #endif

            if let plugin = selectedPlugin {
                PluginDetailView(
                    plugin: plugin,
                    missingPermissions: missingPermissionsPerPlugin[plugin.pluginId] ?? [],
                    onBack: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            selectedPlugin = nil
                        }
                    },
                    onUpgrade: { try await repoService.upgrade(pluginId: plugin.pluginId) },
                    onUninstall: {
                        try await repoService.uninstall(pluginId: plugin.pluginId)
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            selectedPlugin = nil
                        }
                    },
                    onInstall: { try await repoService.install(pluginId: plugin.pluginId) },
                    onChange: { reload() }
                )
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
        .onAppear {
            reload()
            if repoService.plugins.isEmpty {
                Task {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    await repoService.refresh()
                    applyPendingPluginDetailRequest()
                }
            }
            withAnimation(.easeOut(duration: 0.25).delay(0.1)) {
                hasAppeared = true
            }
            applyPendingPluginDetailRequest()
        }
        .onReceive(managementState.$pendingPluginDetailId) { _ in
            applyPendingPluginDetailRequest()
        }
        .task(id: searchText) {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await updateFilteredLists()
        }
        .onReceive(PluginRepositoryService.shared.$plugins) { newPlugins in
            if let selected = selectedPlugin,
                let updated = newPlugins.first(where: { $0.pluginId == selected.pluginId })
            {
                selectedPlugin = updated
            }
            Task { await updateFilteredLists() }
            applyPendingPluginDetailRequest(in: newPlugins)
        }
        .onReceive(PluginRepositoryService.shared.$isRefreshing) { isRepoRefreshing = $0 }
        .onReceive(PluginRepositoryService.shared.$updatesAvailableCount) { updatesAvailableCount = $0 }
        .onReceive(PluginRepositoryService.shared.$lastError) { repoLastError = $0 }
        .onReceive(PluginRepositoryService.shared.$pendingSecretsPlugin) { newValue in
            if let pluginId = newValue {
                showSecretsSheetForPlugin(pluginId: pluginId)
                repoService.pendingSecretsPlugin = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolsListChanged)) { _ in
            reload()
        }
        .sheet(isPresented: $showSecretsSheet) {
            if let pluginId = secretsSheetPluginId {
                ToolSecretsSheet(
                    pluginId: pluginId,
                    agentId: Agent.defaultId,
                    pluginName: secretsSheetPluginName ?? pluginId,
                    pluginVersion: secretsSheetPluginVersion,
                    secrets: secretsSheetSecrets,
                    onSave: { reload() }
                )
                .intelSheetChrome()
            }
        }
    }

    /// Honor a pending `osaurus://plugins-install?tool=<id>` deeplink request.
    /// switch to the right tab, open the plugin's detail view, then clear the request.
    /// called both on appear and whenever the repo's plugin list updates so the
    /// request can resolve as soon as the plugin becomes known
    private func applyPendingPluginDetailRequest(in plugins: [PluginState]? = nil) {
        guard let pluginId = managementState.pendingPluginDetailId, !pluginId.isEmpty else { return }
        let source = plugins ?? repoService.plugins
        guard let plugin = source.first(where: { $0.pluginId == pluginId }) else {
            // repo not loaded yet so leave the request in place and let the
            // `$plugins` receiver retry once it arrives
            return
        }

        // Upstream: a retired plugin has no Browse card to land on, so go to
        // the settings tab of what replaced it.
        if !Self.showsInBrowse(plugin) {
            managementState.pendingPluginDetailId = nil
            AppDelegate.shared?.showManagementWindow(
                initialTab: PluginManager.nativeSettingsTab(forSupersededPlugin: pluginId) ?? .tools)
            return
        }

        if !installedPlugins.contains(where: { $0.pluginId == pluginId }) {
            selectedTab = .browse
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            selectedPlugin = plugin
        }
        managementState.pendingPluginDetailId = nil
    }

    private func showSecretsSheetForPlugin(pluginId: String) {
        guard let loaded = PluginManager.shared.plugins.first(where: { $0.plugin.id == pluginId }),
            let secrets = loaded.plugin.manifest.secrets,
            !secrets.isEmpty
        else {
            return
        }

        secretsSheetPluginId = pluginId
        secretsSheetPluginName = loaded.plugin.manifest.name ?? pluginId
        secretsSheetPluginVersion = loaded.plugin.manifest.version
        secretsSheetSecrets = secrets
        showSecretsSheet = true
    }

    // MARK: - Grid Content

    private var gridContent: some View {
        VStack(spacing: 0) {
            Group {
                if embedded {
                    embeddedTabsRow
                } else {
                    headerBar
                }
            }
            .managerHeaderEntrance(hasAppeared: hasAppeared)

            Group {
                switch selectedTab {
                case .installed:
                    installedTabContent
                case .browse:
                    browseTabContent
                }
            }
            .opacity(hasAppeared ? 1 : 0)
        }
    }

    // MARK: - Header Bar

    /// Native (this-fork) plugin count — folded into the "Installed" tab badge.
    private var nativeInstalledCount: Int {
        #if OSAURUS_INTEL
        return nativePlugins.count
        #else
        return 0
        #endif
    }

    /// Intel: installed plugins that failed to load (quarantined included).
    /// The native section lists only loaded plugins, so these get upstream's
    /// registry card, with its error, Retry and Uninstall. So do retired
    /// plugins, which are never loaded: their card says "Built into Osaurus"
    /// and keeps Uninstall reachable (upstream's banner).
    private var failedInstalledPlugins: [PluginState] {
        installedPlugins.filter { $0.hasLoadError || Self.isRetiredInstall($0) }
    }

    nonisolated static func isRetiredInstall(_ plugin: PluginState) -> Bool {
        plugin.isInstalled && PluginManager.supersededPluginIds.contains(plugin.pluginId)
    }

    /// Upstream: a plugin Osaurus replaced is offered in Browse only while it
    /// is still installed.
    nonisolated static func showsInBrowse(_ plugin: PluginState) -> Bool {
        plugin.isInstalled || !PluginManager.supersededPluginIds.contains(plugin.pluginId)
    }

    /// Count for the "Installed" tab badge. On Intel every installed plugin is
    /// rendered by the native section, so the badge is just that count (not
    /// native + registry, which would double-count the index plugins).
    private var installedTabCount: Int {
        #if OSAURUS_INTEL
        return nativePlugins.count + failedInstalledPlugins.count
        #else
        return installedPlugins.count
        #endif
    }

    /// Embedded (Tools & MCP → Plugins) variant of `headerBar`: the tab row
    /// plus the refresh / settings actions, without a second page title.
    private var embeddedTabsRow: some View {
        HStack(spacing: 8) {
            pluginTabsRow
            headerActions
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var headerActions: some View {
        HeaderIconButton(
            "arrow.clockwise",
            isLoading: isRefreshButtonLoading,
            help: isRefreshButtonLoading ? "Refreshing..." : "Refresh repository"
        ) {
            Task {
                isRefreshButtonLoading = true
                await repoService.refresh()
                await PluginManager.shared.loadAll()
                reload()
                isRefreshButtonLoading = false
            }
        }
    }

    private var pluginTabsRow: some View {
        HeaderTabsRow(
            selection: $selectedTab,
            counts: [
                .installed: installedTabCount,
                .browse: filteredPlugins.count,
            ],
            badges: updatesAvailableCount > 0
                ? [.installed: updatesAvailableCount]
                : nil,
            searchText: $searchText,
            searchPlaceholder: "Search plugins"
        )
    }

    private var headerBar: some View {
        ManagerHeaderWithTabs(
            title: L("Plugins"),
            subtitle: L("Browse and manage plugins")
        ) {
            headerActions
        } tabsRow: {
            pluginTabsRow
        }
    }

    // MARK: - Installed Tab

    private var installedTabContent: some View {
        Group {
            if installedPlugins.isEmpty && nativeInstalledCount == 0 {
                emptyState(
                    icon: "puzzlepiece.extension",
                    title: L("No plugins installed"),
                    subtitle: searchText.isEmpty
                        ? "Browse the repository to install plugins"
                        : "Try a different search term"
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if updatesAvailableCount > 0 {
                            UpdateAllPluginsBanner(
                                count: updatesAvailableCount,
                                isUpdating: isUpdatingAll,
                                action: { Task { await updateAllPlugins() } }
                            )
                        }
                        #if OSAURUS_INTEL
                        if !nativePlugins.isEmpty {
                            nativePluginsSection
                        }
                        if !failedInstalledPlugins.isEmpty {
                            failedPluginsSection
                        }
                        #endif

                        if pluginsWithMissingPermissionsCount > 0 {
                            ToolPermissionBanner(count: pluginsWithMissingPermissionsCount)
                        }

                        // On Intel, every installed plugin is rendered by the
                        // native section above (one consistent card). The
                        // registry-card grid is Apple-Silicon only.
                        #if !OSAURUS_INTEL
                        if !installedPlugins.isEmpty {
                        LazyVGrid(columns: Self.responsiveGrid, spacing: 20) {
                            ForEach(Array(installedPlugins.enumerated()), id: \.element.id) { index, plugin in
                                PluginCard(
                                    plugin: plugin,
                                    missingPermissions: missingPermissionsPerPlugin[plugin.pluginId] ?? [],
                                    animationDelay: Double(index) * 0.05,
                                    hasAppeared: hasAppeared,
                                    onSelect: {
                                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                            selectedPlugin = plugin
                                        }
                                    },
                                    onUpgrade: { try await repoService.upgrade(pluginId: plugin.pluginId) },
                                    onUninstall: {
                                        try await repoService.uninstall(pluginId: plugin.pluginId)
                                        reload()
                                    },
                                    onChange: { reload() }
                                )
                            }
                        }
                        }  // if !installedPlugins.isEmpty
                        #endif
                    }
                    .padding(24)
                }
            }
        }
    }

    // MARK: - Native (this-fork) plugins

    #if OSAURUS_INTEL
    /// Upstream's registry cards for installed plugins that failed to load.
    private var failedPluginsSection: some View {
        LazyVGrid(columns: Self.responsiveGrid, spacing: 20) {
            ForEach(Array(failedInstalledPlugins.enumerated()), id: \.element.id) { index, plugin in
                PluginCard(
                    plugin: plugin,
                    missingPermissions: missingPermissionsPerPlugin[plugin.pluginId] ?? [],
                    animationDelay: Double(index) * 0.05,
                    hasAppeared: hasAppeared,
                    onSelect: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            selectedPlugin = plugin
                        }
                    },
                    onUpgrade: { try await repoService.upgrade(pluginId: plugin.pluginId) },
                    onUninstall: {
                        try await repoService.uninstall(pluginId: plugin.pluginId)
                        reload()
                    },
                    onChange: { reload() }
                )
            }
        }
    }

    private var nativePluginsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Self.responsiveGrid, spacing: 20) {
                ForEach(nativePlugins) { plugin in
                    NativePluginCard(
                        plugin: plugin,
                        isConfigurable: configurablePluginIds.contains(plugin.pluginId),
                        hasUpdate: nativeUpdatablePluginIds.contains(plugin.pluginId),
                        onOpenSettings: { showSecretsSheetForPlugin(pluginId: plugin.pluginId) },
                        onSelect: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                selectedNativePlugin = plugin
                            }
                        },
                        onUpgrade: {
                            try await repoService.upgrade(pluginId: plugin.pluginId)
                            reload()
                        },
                        onUninstall: {
                            let pid = plugin.pluginId
                            Task { try? await repoService.uninstall(pluginId: pid); reload() }
                        }
                    )
                }
            }
        }
    }
    #endif

    // MARK: - Browse Tab

    private var browseTabContent: some View {
        Group {
            if let errorMessage = repoLastError {
                VStack(spacing: 12) {
                    offlineBanner(message: errorMessage)
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                    browseGrid
                }
            } else if isRepoRefreshing && filteredPlugins.isEmpty {
                loadingState
            } else if filteredPlugins.isEmpty {
                emptyState(
                    icon: "puzzlepiece.extension",
                    title: searchText.isEmpty ? "No plugins available" : "No plugins match your search",
                    subtitle: searchText.isEmpty ? nil : "Try a different search term"
                )
            } else {
                browseGrid
            }
        }
    }

    private var browseGrid: some View {
        ScrollView {
            LazyVGrid(columns: Self.responsiveGrid, spacing: 20) {
                ForEach(Array(filteredPlugins.enumerated()), id: \.element.id) { index, plugin in
                    PluginCard(
                        plugin: plugin,
                        isBrowseContext: true,
                        missingPermissions: [],
                        animationDelay: Double(index) * 0.05,
                        hasAppeared: hasAppeared,
                        onSelect: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                selectedPlugin = plugin
                            }
                        },
                        onUpgrade: { try await repoService.upgrade(pluginId: plugin.pluginId) },
                        onUninstall: {
                            try await repoService.uninstall(pluginId: plugin.pluginId)
                            reload()
                        },
                        onInstall: { try await repoService.install(pluginId: plugin.pluginId) },
                        onChange: { reload() }
                    )
                }
            }
            .padding(24)
        }
    }

    // MARK: - Empty / Loading States

    private func emptyState(icon: String, title: String, subtitle: String?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40, weight: .light))
                .foregroundColor(theme.tertiaryText)

            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(theme.secondaryText)

            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(theme.tertiaryText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 60)
    }

    private var loadingState: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.2)
            Text("Loading repository...", bundle: .module)
                .font(.system(size: 14))
                .foregroundColor(theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 60)
    }

    private func offlineBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 14))
                .foregroundColor(theme.warningColor)

            Text(message)
                .font(.system(size: 13))
                .foregroundColor(theme.secondaryText)

            Spacer()

            Button(action: {
                Task {
                    isRefreshButtonLoading = true
                    await repoService.refresh()
                    isRefreshButtonLoading = false
                }
            }) {
                Text("Retry", bundle: .module)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.accentColor)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(isRepoRefreshing)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.warningColor.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(theme.warningColor.opacity(0.2), lineWidth: 1)
                )
        )
    }

    /// Upgrade every installed plugin that has an update available (#1949).
    /// Each one goes through `repoService.upgrade`, the same signed-plugin
    /// installer and signature checks as the per-card Update button, and only
    /// after the user clicks "Update all". Updates run serially so we don't
    /// hammer the plugin host or race on the plugin manager; a single failure
    /// is skipped rather than aborting the rest. Intel has no imported Claude
    /// plugins, so only the repository list applies. Shows a summary toast.
    private func updateAllPlugins() async {
        guard !isUpdatingAll else { return }
        isUpdatingAll = true
        defer { isUpdatingAll = false }

        let outdated = repoService.plugins.filter { $0.isInstalled && $0.hasUpdate }
        let total = outdated.count
        guard total > 0 else { return }

        var succeeded = 0
        for plugin in outdated {
            do {
                try await repoService.upgrade(pluginId: plugin.pluginId)
                succeeded += 1
            } catch {
                // Skip this plugin and continue with the rest.
            }
        }

        reload()
        if succeeded == total {
            showSuccess(L("Updated \(succeeded) plugins"))
        } else {
            showSuccess(L("Updated \(succeeded) of \(total) plugins"))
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

    // MARK: - Helpers

    nonisolated private static func pluginMatchesQuery(_ plugin: PluginState, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let queryLower = query.lowercased()
        return [
            plugin.pluginId.lowercased(),
            (plugin.name ?? "").lowercased(),
            (plugin.pluginDescription ?? "").lowercased(),
        ].contains { SearchService.fuzzyMatch(query: queryLower, in: $0) }
    }

    private func updateFilteredLists() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentPlugins = repoService.plugins

        let (browseResult, installedResult) =
            await Task.detached(priority: .userInitiated) {
                let browse = currentPlugins.filter {
                    Self.pluginMatchesQuery($0, query: query) && Self.showsInBrowse($0)
                }
                let installed =
                    currentPlugins
                    .filter { $0.isInstalled && Self.pluginMatchesQuery($0, query: query) }
                    .sorted { $0.displayName < $1.displayName }
                return (browse, installed)
            }.value

        guard !Task.isCancelled else { return }

        filteredPlugins = browseResult
        installedPlugins = installedResult

        #if OSAURUS_INTEL
        // On Intel, the Installed tab renders EVERY natively-loaded x86_64
        // plugin with the same native card (see installedTabContent, where the
        // registry PluginCard grid is gated out). Registry-installed plugins
        // are also natively loaded, so they appear here too — one consistent
        // card + detail, and no first-paint flicker (this list comes straight
        // from PluginManager and doesn't wait on the repo refresh).
        nativePlugins = PluginManager.shared.nativelyLoadedPlugins()
        // Plugins with keys open upstream's key sheet (`ToolSecretsSheet`).
        configurablePluginIds = Set(
            PluginManager.shared.plugins
                .filter { !($0.plugin.manifest.secrets ?? []).isEmpty }
                .map { $0.plugin.id })
        nativeUpdatablePluginIds = Set(currentPlugins.filter { $0.hasUpdate }.map { $0.pluginId })
        #endif

        var permissionCount = 0
        var missingPerms: [String: [SystemPermission]] = [:]
        for plugin in installedResult {
            var toolNames = (plugin.capabilities?.tools ?? []).map { $0.name }
            #if OSAURUS_INTEL
            let refused = Set(ToolRegistry.shared.toolNamesNotLoaded(toolNames))
            toolNames.removeAll { refused.contains($0) }
            #endif
            var missing = Set<SystemPermission>()
            for name in toolNames {
                if let info = ToolRegistry.shared.policyInfo(for: name) {
                    for (perm, granted) in info.systemPermissionStates where !granted {
                        missing.insert(perm)
                    }
                }
            }
            if !missing.isEmpty {
                missingPerms[plugin.pluginId] = Array(missing).sorted { $0.rawValue < $1.rawValue }
                permissionCount += 1
            }
        }
        missingPermissionsPerPlugin = missingPerms
        pluginsWithMissingPermissionsCount = permissionCount
    }

    private func reload() {
        updatesAvailableCount = repoService.updatesAvailableCount
        Task { await updateFilteredLists() }
    }
}

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        PluginsView()
    }
#endif

// MARK: - Plugin Card (Grid)

private struct PluginCard: View {
    @Environment(\.theme) private var theme
    let plugin: PluginState
    /// In the Browse tab an already-installed plugin reads "Installed"; in the
    /// Installed tab it reads "Loaded" (it's loaded + active), matching the
    /// native-plugin cards there.
    var isBrowseContext: Bool = false
    let missingPermissions: [SystemPermission]
    let animationDelay: Double
    let hasAppeared: Bool
    let onSelect: () -> Void
    var onUpgrade: (() async throws -> Void)?
    var onUninstall: (() async throws -> Void)?
    var onInstall: (() async throws -> Void)?
    var onChange: (() -> Void)?

    @State private var isHovered = false
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var showKeyMismatch = false
    @State private var hasMissingSecrets = false
    @State private var cachedSecrets: [PluginManifest.SecretSpec] = []
    @State private var showSecretsSheet = false

    private var hasMissingPermissions: Bool { !missingPermissions.isEmpty }
    private var pluginColor: Color {
        plugin.hasLoadError
            ? .red
            : hasMissingPermissions || hasMissingSecrets
                ? .orange
                : theme.accentColor
    }

    private func handleInstallError(_ error: Error) {
        if let installError = error as? PluginInstallError, case .authorKeyMismatch = installError {
            showKeyMismatch = true
        } else {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 12) {
                // Header row: icon + name + menu
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(
                                LinearGradient(
                                    colors: [pluginColor.opacity(0.15), pluginColor.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(
                            systemName: plugin.hasLoadError
                                ? "exclamationmark.triangle.fill"
                                : "puzzlepiece.extension.fill"
                        )
                        .font(.system(size: 18))
                        .foregroundColor(pluginColor)
                    }
                    .frame(width: 36, height: 36)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(plugin.displayName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if let version = plugin.installedVersion ?? plugin.latestVersion {
                                Text("v\(version.description)", bundle: .module)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(theme.tertiaryText)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(theme.tertiaryBackground))
                            }

                            statusBadge

                            #if OSAURUS_INTEL
                            if plugin.requiresAppleSilicon {
                                HStack(spacing: 2) {
                                    Image(systemName: "apple.logo").font(.system(size: 8))
                                    Text("Apple Silicon", bundle: .module)
                                        .font(.system(size: 9, weight: .medium))
                                }
                                .foregroundColor(theme.tertiaryText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(theme.tertiaryBackground))
                                .help("arm64-only build — can't run on the Intel fork")
                            }
                            #endif
                        }
                    }

                    Spacer(minLength: 8)

                    cardMenu
                }

                // Description
                if PluginsView.isRetiredInstall(plugin) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label {
                            Text("Built into Osaurus", bundle: .module)
                        } icon: {
                            Image(systemName: "checkmark.seal.fill")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.accentColor)
                        Text(
                            "This plugin's functionality is now built into Osaurus. Its tools are no longer loaded. You can uninstall this plugin.",
                            bundle: .module
                        )
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let description = plugin.pluginDescription {
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)

                // Compact stats row
                HStack(spacing: 0) {
                    if let caps = plugin.capabilities {
                        let toolCount = caps.tools?.count ?? 0
                        let skillCount = caps.skills?.count ?? 0
                        if toolCount > 0 {
                            statItem(icon: "wrench.and.screwdriver", text: "\(toolCount)")
                        }
                        if toolCount > 0 && skillCount > 0 {
                            statDot
                        }
                        if skillCount > 0 {
                            statItem(icon: "lightbulb", text: "\(skillCount)")
                        }
                    }

                    if plugin.capabilities?.tools?.count ?? 0 > 0 || plugin.capabilities?.skills?.count ?? 0 > 0 {
                        if plugin.authors != nil || plugin.license != nil {
                            statDot
                        }
                    }

                    if let authors = plugin.authors, !authors.isEmpty {
                        statItem(icon: "person", text: authors.joined(separator: ", "))
                    }
                    if plugin.authors != nil && plugin.license != nil {
                        statDot
                    }
                    if let license = plugin.license {
                        statItem(icon: "doc.text", text: license)
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(16)
            .background(cardBackground)
            .overlay(hoverGradient)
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
        .onAppear {
            if let loaded = PluginManager.shared.plugins.first(where: { $0.plugin.id == plugin.pluginId }) {
                cachedSecrets = loaded.plugin.manifest.secrets ?? []
            }
            updateSecretsStatus()
        }
        .themedAlert(
            "Error",
            isPresented: $showError,
            message: errorMessage ?? "Unknown error",
            primaryButton: .primary("OK") {}
        )
        .themedAlert(
            "Signing Key Changed",
            isPresented: $showKeyMismatch,
            message:
                "The signing key for \"\(plugin.displayName)\" has changed. Uninstall the plugin and reinstall it to accept the new key.",
            primaryButton: .destructive("Uninstall") {
                guard let onUninstall else { return }
                Task {
                    do {
                        try await onUninstall()
                        onChange?()
                    } catch {
                        errorMessage = error.localizedDescription
                        showError = true
                    }
                }
            },
            secondaryButton: .cancel("Cancel")
        )
        .sheet(isPresented: $showSecretsSheet) {
            ToolSecretsSheet(
                pluginId: plugin.pluginId,
                agentId: Agent.defaultId,
                pluginName: plugin.displayName,
                pluginVersion: plugin.installedVersion?.description,
                secrets: cachedSecrets,
                onSave: {
                    updateSecretsStatus()
                    onChange?()
                }
            )
            .intelSheetChrome()
        }
    }

    // MARK: - Status Badge

    @ViewBuilder
    private var statusBadge: some View {
        if plugin.hasLoadError {
            StatusCapsuleBadge(icon: "exclamationmark.triangle.fill", text: "Error", color: .red)
        } else if hasMissingSecrets {
            StatusCapsuleBadge(icon: "key.fill", text: "Key Required", color: theme.warningColor)
        } else if hasMissingPermissions {
            StatusCapsuleBadge(icon: "lock.shield", text: "Permission", color: theme.warningColor)
        } else if plugin.hasUpdate {
            StatusCapsuleBadge(icon: "arrow.up.circle.fill", text: "Update", color: .orange)
        } else if plugin.isInstalled {
            StatusCapsuleBadge(
                icon: "checkmark.circle.fill",
                text: isBrowseContext ? "Installed" : "Loaded",
                color: .green
            )
        }
    }

    // MARK: - Card Menu

    /// Whether the three-dots menu should offer "Install". On Intel we cannot
    /// load an arm64-only plugin, so suppress the action for those (the Apple
    /// Silicon build still installs them normally).
    private var canInstall: Bool {
        guard !plugin.isInstalled else { return false }
        #if OSAURUS_INTEL
        return !plugin.requiresAppleSilicon
        #else
        return true
        #endif
    }

    @ViewBuilder
    private var cardMenu: some View {
        if plugin.isInstalling {
            ProgressView()
                .scaleEffect(0.7)
                .frame(width: 24, height: 24)
        } else {
            Menu {
                Button(action: onSelect) {
                    Label {
                        Text("View Details", bundle: .module)
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                }
                if plugin.hasUpdate, let onUpgrade {
                    Button {
                        Task {
                            do { try await onUpgrade() } catch { handleInstallError(error) }
                        }
                    } label: {
                        Label {
                            Text("Update", bundle: .module)
                        } icon: {
                            Image(systemName: "arrow.up.circle.fill")
                        }
                    }
                }
                if !cachedSecrets.isEmpty {
                    Button {
                        showSecretsSheet = true
                    } label: {
                        Label(
                            hasMissingSecrets ? "Configure Secrets" : "Edit Secrets",
                            systemImage: "key.fill"
                        )
                    }
                }
                if canInstall, let onInstall {
                    Button {
                        Task {
                            do { try await onInstall() } catch { handleInstallError(error) }
                        }
                    } label: {
                        Label {
                            Text("Install", bundle: .module)
                        } icon: {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                    }
                }
                if plugin.isInstalled, let onUninstall {
                    Divider()
                    Button(role: .destructive) {
                        Task {
                            do { try await onUninstall() } catch {
                                errorMessage = error.localizedDescription
                                showError = true
                            }
                        }
                    } label: {
                        Label {
                            Text("Uninstall", bundle: .module)
                        } icon: {
                            Image(systemName: "trash")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(theme.tertiaryBackground))
            }
            .themedMenu()
            .frame(width: 24)
        }
    }

    // MARK: - Stats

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

    // MARK: - Card Styling

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(theme.cardBackground)
    }

    private var cardBorder: some View {
        let installedHealthy =
            plugin.isInstalled && !plugin.hasLoadError
            && !hasMissingPermissions && !hasMissingSecrets
        return RoundedRectangle(cornerRadius: 12)
            .strokeBorder(
                isHovered
                    ? pluginColor.opacity(0.25)
                    : installedHealthy ? Color.green.opacity(0.2) : theme.cardBorder,
                lineWidth: isHovered ? 1.5 : 1
            )
    }

    private var hoverGradient: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(
                LinearGradient(
                    colors: [
                        pluginColor.opacity(isHovered ? 0.06 : 0),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    private func updateSecretsStatus() {
        guard !cachedSecrets.isEmpty else {
            hasMissingSecrets = false
            return
        }
        let specs = cachedSecrets
        let pluginId = plugin.pluginId
        let agentIds = AgentManager.shared.agents.map(\.id)
        Task {
            hasMissingSecrets = await PluginSecretsStatus.anyAgentMissing(
                specs: specs,
                pluginId: pluginId,
                agentIds: agentIds
            )
        }
    }
}

// MARK: - Plugin Detail View

private struct PluginDetailView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var agentManager = AgentManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    let plugin: PluginState
    let missingPermissions: [SystemPermission]
    let onBack: () -> Void
    let onUpgrade: () async throws -> Void
    let onUninstall: () async throws -> Void
    let onInstall: () async throws -> Void
    let onChange: () -> Void

    @State private var hasAppeared = false
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var showKeyMismatch = false
    @State private var showSecretsSheet = false
    @State private var showDeleteConfirm = false
    /// Confirmation gate for the failed-plugin Retry button — keeps
    /// "tap Retry" separate from "unquarantine + reload" so a user
    /// can't accidentally crash-loop the host on a still-broken
    /// plugin.
    @State private var showRetryConfirm = false
    @State private var readmeContent: String?
    @State private var changelogContent: String?
    @State private var hasMissingSecrets = false
    @State private var cachedSecrets: [PluginManifest.SecretSpec] = []

    private var loadedPlugin: PluginManager.LoadedPlugin? {
        PluginManager.shared.loadedPlugin(for: plugin.pluginId)
    }

    private var pluginColor: Color {
        plugin.hasLoadError ? .red : theme.accentColor
    }

    private func handleInstallError(_ error: Error) {
        if let installError = error as? PluginInstallError, case .authorKeyMismatch = installError {
            showKeyMismatch = true
        } else {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            detailHeaderBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heroHeader
                        .padding(.bottom, 8)

                    if plugin.hasLoadError {
                        errorSection
                    }

                    if hasMissingSecrets && !plugin.hasLoadError {
                        secretsBanner
                    }

                    if !missingPermissions.isEmpty && !plugin.hasLoadError {
                        permissionsBanner
                    }

                    if readmeContent != nil {
                        readmeSection
                    }

                    capabilitiesSection

                    #if OSAURUS_INTEL
                    intelToolDetailsSection
                    #endif

                    if plugin.isInstalled && !plugin.hasLoadError {
                        routesSection
                    }

                    if changelogContent != nil {
                        changelogSection
                    }

                    externalLinksSection
                }
                .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .opacity(hasAppeared ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: hasAppeared)
        .onAppear {
            loadPluginData()
            withAnimation { hasAppeared = true }
        }
        .themedAlert(
            "Error",
            isPresented: $showError,
            message: errorMessage ?? "Unknown error",
            primaryButton: .primary("OK") {}
        )
        .themedAlert(
            "Signing Key Changed",
            isPresented: $showKeyMismatch,
            message:
                "The signing key for \"\(plugin.displayName)\" has changed. Uninstall the plugin and reinstall it to accept the new key.",
            primaryButton: .destructive("Uninstall") {
                Task {
                    do {
                        try await onUninstall()
                        onChange()
                    } catch {
                        errorMessage = error.localizedDescription
                        showError = true
                    }
                }
            },
            secondaryButton: .cancel("Cancel")
        )
        .themedAlert(
            "Uninstall Plugin",
            isPresented: $showDeleteConfirm,
            message: "Are you sure you want to uninstall \"\(plugin.displayName)\"? This action cannot be undone.",
            primaryButton: .destructive("Uninstall") {
                Task {
                    do {
                        try await onUninstall()
                    } catch {
                        errorMessage = error.localizedDescription
                        showError = true
                    }
                }
            },
            secondaryButton: .cancel("Cancel")
        )
        .themedAlert(
            "Retry plugin load?",
            isPresented: $showRetryConfirm,
            message:
                "The host quarantined this plugin after it caused a crash during load. Retrying re-runs the same dylib against the same host build, so if the underlying bug (most often a misaligned `osr_host_api` mirror in the plugin) is unfixed it will crash again. Use this only after the plugin has been rebuilt or re-installed. Otherwise, use Uninstall to remove it.",
            primaryButton: .destructive("Retry Anyway") {
                PluginManager.removeFromQuarantine(plugin.pluginId)
                Task {
                    await PluginManager.shared.loadAll(forceReload: true)
                    onChange()
                }
            },
            secondaryButton: .cancel("Cancel")
        )
        .sheet(isPresented: $showSecretsSheet) {
            ToolSecretsSheet(
                pluginId: plugin.pluginId,
                agentId: Agent.defaultId,
                pluginName: plugin.displayName,
                pluginVersion: plugin.installedVersion?.description,
                secrets: cachedSecrets,
                onSave: {
                    updateSecretsStatus()
                    onChange()
                }
            )
            .intelSheetChrome()
        }
    }

    // MARK: - Header Bar

    private var detailHeaderBar: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Plugins", bundle: .module)
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundColor(theme.accentColor)
            }
            .buttonStyle(PlainButtonStyle())

            Spacer()

            HStack(spacing: 6) {
                if plugin.isInstalled {
                    Button {
                        showDeleteConfirm = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(theme.errorColor)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(theme.errorColor.opacity(0.1)))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .localizedHelp("Uninstall")
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(
            theme.secondaryBackground
                .overlay(
                    Rectangle()
                        .fill(theme.primaryBorder)
                        .frame(height: 1),
                    alignment: .bottom
                )
        )
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        HStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(
                        LinearGradient(
                            colors: [pluginColor.opacity(0.2), pluginColor.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(pluginColor.opacity(0.3), lineWidth: 2)
                Image(
                    systemName: plugin.hasLoadError
                        ? "exclamationmark.triangle.fill"
                        : "puzzlepiece.extension.fill"
                )
                .font(.system(size: 28))
                .foregroundColor(pluginColor)
            }
            .frame(width: 72, height: 72)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(plugin.displayName)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(theme.primaryText)

                    if let version = plugin.installedVersion ?? plugin.latestVersion {
                        Text("v\(version.description)", bundle: .module)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.tertiaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(theme.tertiaryBackground))
                    }
                }

                if let description = plugin.pluginDescription {
                    Text(description)
                        .font(.system(size: 13))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(3)
                }

                HStack(spacing: 12) {
                    if let authors = plugin.authors, !authors.isEmpty {
                        heroStatBadge(
                            icon: "person",
                            text: authors.joined(separator: ", "),
                            color: theme.tertiaryText
                        )
                    }
                    if let license = plugin.license {
                        heroStatBadge(icon: "doc.text", text: license, color: theme.tertiaryText)
                    }
                    if let caps = plugin.capabilities {
                        let toolCount = caps.tools?.count ?? 0
                        let skillCount = caps.skills?.count ?? 0
                        if toolCount > 0 {
                            heroStatBadge(
                                icon: "wrench.and.screwdriver",
                                text: toolCount == 1 ? L("1 tool") : L("\(toolCount) tools"),
                                color: .orange
                            )
                        }
                        if skillCount > 0 {
                            heroStatBadge(
                                icon: "lightbulb",
                                text: skillCount == 1 ? L("1 skill") : L("\(skillCount) skills"),
                                color: .cyan
                            )
                        }
                    }
                    if loadedPlugin?.webConfig != nil {
                        heroStatBadge(icon: "globe", text: "Web App", color: .purple)
                    }
                }
            }

            Spacer(minLength: 0)

            VStack(spacing: 8) {
                if plugin.isInstalling {
                    ProgressView()
                        .scaleEffect(0.9)
                        .frame(width: 100, height: 36)
                } else if plugin.hasUpdate {
                    Button {
                        Task {
                            do { try await onUpgrade() } catch { handleInstallError(error) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 12))
                            Text("Update", bundle: .module).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange))
                    }
                    .buttonStyle(PlainButtonStyle())
                } else if !plugin.isInstalled {
                    let blockedOnIntel: Bool = {
                        #if OSAURUS_INTEL
                        return plugin.requiresAppleSilicon
                        #else
                        return false
                        #endif
                    }()
                    if blockedOnIntel {
                        // M9 Phase B (Intel): arm64-only plugin — can't dlopen on
                        // an x86_64 process. Show why instead of a dead Install.
                        HStack(spacing: 5) {
                            Image(systemName: "apple.logo").font(.system(size: 11))
                            Text("Apple Silicon required", bundle: .module)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(theme.secondaryText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.secondaryBackground))
                        .help(
                            "This plugin ships an arm64-only build, so it can't run on the Intel fork."
                        )
                    } else {
                        Button {
                            Task {
                                do { try await onInstall() } catch { handleInstallError(error) }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down.circle.fill").font(.system(size: 12))
                                Text("Install", bundle: .module).font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(theme.accentColor))
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }

                if plugin.isInstalled && !plugin.hasLoadError,
                    let webConfig = loadedPlugin?.webConfig
                {
                    Button {
                        let port = loadServerPort()
                        // Browsers cannot set the X-Osaurus-Agent-Id header
                        // on top-level navigation; pass the agent id via the
                        // `osr_agent` query param so the server accepts the
                        // initial GET. The injected `window.__osaurus.fetch`
                        // helper then carries it forward to subsequent calls.
                        let agentId = Agent.defaultId.uuidString
                        let url = URL(
                            string:
                                "http://127.0.0.1:\(port)/plugins/\(plugin.pluginId)\(webConfig.mount)?osr_agent=\(agentId)"
                        )!
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "globe").font(.system(size: 12))
                            Text("Open Web App", bundle: .module).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(theme.accentColor)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(theme.accentColor.opacity(0.1))
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
    }

    private func heroStatBadge(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundColor(color)
    }

    // MARK: - Error Section

    private var errorSection: some View {
        Group {
            if let loadError = plugin.loadError {
                if loadError.hasPrefix(PluginManager.PluginLoadError.consentRequiredPrefix) {
                    detailCard {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 20))
                                .foregroundColor(theme.warningColor)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Approval Required", bundle: .module)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(theme.primaryText)
                                Text("This plugin needs your approval before it can load.", bundle: .module)
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.secondaryText)
                            }

                            Spacer()

                            Button {
                                Task {
                                    do {
                                        try PluginManager.shared.grantConsent(pluginId: plugin.pluginId)
                                        await PluginManager.shared.loadAll()
                                        onChange()
                                    } catch {
                                        errorMessage = error.localizedDescription
                                        showError = true
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.shield.fill").font(.system(size: 10))
                                    Text("Approve", bundle: .module).font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 6).fill(theme.accentColor))
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                } else {
                    detailCard {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(.red)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Failed to load plugin", bundle: .module)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.red)
                                Text(loadError)
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.secondaryText)
                                    .lineLimit(5)
                            }

                            Spacer()

                            Button {
                                showRetryConfirm = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise").font(.system(size: 11))
                                    Text("Retry", bundle: .module).font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.blue))
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
            }
        }
    }

    // MARK: - Secrets Banner

    private var secretsBanner: some View {
        detailCard {
            HStack(spacing: 12) {
                Image(systemName: "key.fill")
                    .font(.system(size: 20))
                    .foregroundColor(theme.warningColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("API Keys Required", bundle: .module)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    Text("This plugin requires credentials to function properly.", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                }

                Spacer()

                Button {
                    showSecretsSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "key.fill").font(.system(size: 10))
                        Text("Configure", bundle: .module).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(theme.accentColor))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    // MARK: - Permissions Banner

    private var permissionsBanner: some View {
        detailCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 20))
                        .foregroundColor(theme.warningColor)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("System Permissions Required", bundle: .module)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                        Text("Grant the following permissions to use all features:", bundle: .module)
                            .font(.system(size: 12))
                            .foregroundColor(theme.secondaryText)
                    }

                    Spacer()
                }

                HStack(spacing: 8) {
                    ForEach(missingPermissions, id: \.rawValue) { perm in
                        Button {
                            SystemPermissionService.shared.requestPermission(perm)
                            onChange()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: perm.systemIconName).font(.system(size: 11))
                                Text("Grant \(perm.displayName)", bundle: .module).font(
                                    .system(size: 11, weight: .medium)
                                )
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(theme.accentColor))
                        }
                        .buttonStyle(PlainButtonStyle())
                    }

                    Spacer()

                    Button {
                        if let firstPerm = missingPermissions.first {
                            SystemPermissionService.shared.openSystemSettings(for: firstPerm)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gear").font(.system(size: 10))
                            Text("Open Settings", bundle: .module).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(theme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
    }

    // MARK: - README Section

    private var readmeSection: some View {
        detailSection(title: "README", icon: "doc.text.fill") {
            if let content = readmeContent {
                MarkdownMessageView(text: content, baseWidth: 600)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func loadServerPort() -> Int {
        let url = OsaurusPaths.serverConfigFile()
        guard let data = try? Data(contentsOf: url),
            let config = try? JSONDecoder().decode(ServerConfiguration.self, from: data)
        else { return 1337 }
        return config.port
    }

    // MARK: - Capabilities Section

    @ViewBuilder
    private var capabilitiesSection: some View {
        let specTools = plugin.capabilities?.tools ?? []
        let specSkills = plugin.capabilities?.skills ?? []
        if !specTools.isEmpty || !specSkills.isEmpty {
            detailSection(title: "Capabilities", icon: "wrench.and.screwdriver.fill") {
                PluginProvidesSummary(tools: specTools, skills: specSkills)
            }
        }
    }

    #if OSAURUS_INTEL
    /// Rich per-tool descriptions for an installed native plugin, read from its
    /// on-disk manifest (the same source the "Native — this fork" detail uses),
    /// so the registry detail page is as informative as the native one.
    @ViewBuilder
    private var intelToolDetailsSection: some View {
        if let declared = loadedPlugin?.plugin.manifest.capabilities.tools, !declared.isEmpty {
            let refused = ToolRegistry.shared.toolNamesNotLoaded(declared.map(\.id))
            let tools = declared.filter { !refused.contains($0.id) }
            detailSection(title: "Tools (\(tools.count))", icon: "wrench.and.screwdriver") {
                VStack(alignment: .leading, spacing: 10) {
                    RefusedToolsNote(names: refused)
                    ForEach(tools, id: \.id) { tool in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tool.id)
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(theme.primaryText)
                            if !tool.description.isEmpty {
                                Text(tool.description)
                                    .font(.caption)
                                    .foregroundColor(theme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
    #endif

    // MARK: - Routes Section

    @ViewBuilder
    private var routesSection: some View {
        if let loaded = loadedPlugin, !loaded.routes.isEmpty {
            detailSection(title: "HTTP Routes", icon: "arrow.left.arrow.right") {
                PluginRoutesSummary(pluginId: plugin.pluginId, routes: loaded.routes)
            }
        }
    }

    // MARK: - Changelog Section

    private var changelogSection: some View {
        detailSection(title: "Changelog", icon: "clock.arrow.circlepath") {
            if let content = changelogContent {
                ScrollView {
                    Text(content)
                        .font(.system(size: 12))
                        .foregroundColor(theme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 300)
            }
        }
    }

    // MARK: - External Links Section

    @ViewBuilder
    private var externalLinksSection: some View {
        if let loaded = loadedPlugin,
            let links = loaded.plugin.manifest.docs?.links,
            !links.isEmpty
        {
            detailSection(title: "Links", icon: "link") {
                HStack(spacing: 12) {
                    ForEach(links, id: \.url) { link in
                        Button {
                            if let url = URL(string: link.url) {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "link").font(.system(size: 10))
                                Text(link.label).font(.system(size: 12, weight: .medium))
                            }
                            .foregroundColor(theme.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(theme.accentColor.opacity(0.1))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Section Helpers

    private func detailSection<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.primaryText)
            }

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(theme.cardBorder, lineWidth: 1)
                )
        )
    }

    private func detailCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(theme.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(theme.cardBorder, lineWidth: 1)
                    )
            )
    }

    // MARK: - Data Loading

    private func loadPluginData() {
        if let loaded = PluginManager.shared.plugins.first(where: { $0.plugin.id == plugin.pluginId }) {
            cachedSecrets = loaded.plugin.manifest.secrets ?? []
        }
        updateSecretsStatus()

        if let loaded = loadedPlugin {
            if let path = loaded.readmePath {
                readmeContent = try? String(contentsOf: path, encoding: .utf8)
            }
            if let path = loaded.changelogPath {
                changelogContent = try? String(contentsOf: path, encoding: .utf8)
            }
        }
    }

    private func updateSecretsStatus() {
        guard !cachedSecrets.isEmpty else {
            hasMissingSecrets = false
            return
        }
        let specs = cachedSecrets
        let pluginId = plugin.pluginId
        let agentIds = agentManager.agents.map(\.id)
        Task {
            hasMissingSecrets = await PluginSecretsStatus.anyAgentMissing(
                specs: specs,
                pluginId: pluginId,
                agentIds: agentIds
            )
        }
    }
}

// MARK: - Plugin Secrets Status

/// Off-main required-secret check for plugin cards and the detail view.
/// Cards run this on every appear while the grid scrolls, so the keychain
/// lookups must never land on the main thread.
enum PluginSecretsStatus {
    static func anyAgentMissing(
        specs: [PluginManifest.SecretSpec],
        pluginId: String,
        agentIds: [UUID]
    ) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            agentIds.contains { agentId in
                !ToolSecretsKeychain.hasAllRequiredSecrets(specs: specs, for: pluginId, agentId: agentId)
            }
        }.value
    }
}

// MARK: - Shared Components

struct StatusCapsuleBadge: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9, weight: .bold))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.12)))
        .foregroundColor(color)
        .fixedSize()
    }
}

private struct PluginCapabilitiesBadge: View {
    @Environment(\.theme) private var theme

    let toolCount: Int
    let skillCount: Int

    var body: some View {
        if toolCount > 0 || skillCount > 0 {
            HStack(spacing: 4) {
                if toolCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 9))
                        Text("\(toolCount)", bundle: .module)
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                if toolCount > 0 && skillCount > 0 {
                    Text("+")
                        .font(.system(size: 9))
                        .foregroundColor(theme.tertiaryText)
                }
                if skillCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "lightbulb")
                            .font(.system(size: 9))
                        Text("\(skillCount)", bundle: .module)
                            .font(.system(size: 11, weight: .medium))
                    }
                }
            }
            .foregroundColor(theme.secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(theme.tertiaryBackground))
        }
    }
}

private struct PluginProvidesSummary: View {
    @Environment(\.theme) private var theme

    let tools: [RegistryCapabilities.ToolSummary]
    let skills: [RegistryCapabilities.SkillSummary]

    var body: some View {
        if !tools.isEmpty || !skills.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                PluginFlowLayout(spacing: 6) {
                    ForEach(tools, id: \.name) { tool in
                        HStack(spacing: 4) {
                            Image(systemName: "function")
                                .font(.system(size: 9))
                            Text(tool.name)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(theme.tertiaryBackground))
                        .foregroundColor(theme.primaryText)
                        .help(tool.description)
                    }

                    ForEach(skills, id: \.name) { skill in
                        HStack(spacing: 4) {
                            Image(systemName: "lightbulb")
                                .font(.system(size: 9))
                            Text(skill.name)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(theme.accentColor.opacity(0.12)))
                        .foregroundColor(theme.primaryText)
                        .help(skill.description)
                    }
                }
            }
        }
    }
}

// MARK: - Flow Layout for Tool Tags

private struct PluginFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                proposal: .unspecified
            )
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)

            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }

            positions.append(CGPoint(x: currentX, y: currentY))
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: currentY + lineHeight), positions)
    }
}

// MARK: - Routes Summary

private struct PluginRoutesSummary: View {
    @Environment(\.theme) private var theme

    let pluginId: String
    let routes: [PluginManifest.RouteSpec]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(routes, id: \.id) { route in
                HStack(spacing: 8) {
                    Text(route.methods.joined(separator: ", "))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(theme.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(theme.accentColor.opacity(0.12))
                        )

                    Text("/plugins/\(pluginId)\(route.path)", bundle: .module)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)

                    Spacer()

                    Text(route.auth.rawValue)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(authColor(route.auth))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(authColor(route.auth).opacity(0.12))
                        )
                }
            }
        }
    }

    private func authColor(_ auth: PluginManifest.RouteAuth) -> Color {
        switch auth {
        case .none: return .green
        case .verify: return .orange
        case .owner: return .blue
        }
    }
}

// MARK: - Native Plugins Browse (Tools & MCP → Plugins)

/// Upstream #2950 shows the plugin browser as the third tab of Tools & MCP.
/// On Intel it is Intel's own plugin manager (native x86_64 plugins, update,
/// settings, uninstall) without its page header; the Plugins sidebar tab
/// still shows the full page.
struct NativePluginsBrowseView: View {
    var body: some View {
        PluginsView(embedded: true)
    }
}

// MARK: - Update All Plugins Banner

/// Full-width banner at the top of the Installed tab whenever one or more
/// installed plugins have an update available (#1949). A single click upgrades
/// every outdated plugin through the signed-plugin installer.
struct UpdateAllPluginsBanner: View {
    @Environment(\.theme) private var theme
    let count: Int
    let isUpdating: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(theme.accentColor.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 16))
                    .foregroundColor(theme.accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(
                    count == 1
                        ? L("1 plugin has an update available")
                        : L("\(count) plugins have an update available")
                )
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)
                Text("Update them all at once", bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.secondaryText)
            }

            Spacer()

            Button(action: action) {
                HStack(spacing: 4) {
                    if isUpdating {
                        ProgressView()
                            .scaleEffect(0.6)
                            .frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "arrow.up.circle")
                            .font(.system(size: 11))
                    }
                    Text(isUpdating ? "Updating..." : "Update all", bundle: .module)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(theme.accentColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.accentColor.opacity(0.1))
                )
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(isUpdating)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.accentColor.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(theme.accentColor.opacity(0.2), lineWidth: 1)
                )
        )
    }
}
