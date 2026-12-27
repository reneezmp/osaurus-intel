//
//  ServerSettingsTabContent.swift
//  osaurus
//
//  Server → Settings panel. Two-pane layout with a sticky action bar:
//
//   ┌──────────────┬──────────────────────────────────────────┐
//   │ Sidebar      │  [Validation banner — only on errors]    │
//   │ (grouped     │                                          │
//   │  anchors,    │  ScrollView of section cards             │
//   │  pure nav)   │                                          │
//   ├──────────────┴──────────────────────────────────────────┤
//   │ [● Unsaved]  [⟳ Restart required]    [Reset] [Save]     │
//   └─────────────────────────────────────────────────────────┘
//
//  Click an anchor → `ScrollViewReader.scrollTo(...)`. Save / Reset
//  live in the full-width sticky `ServerSettingsActionBar` at the
//  bottom of the window so they're always in the user's eye line and
//  feel anchored to the entire panel, not just the content pane. The
//  restart-required signal lives as a chip in that same bar (not a
//  top banner) since it's "state about what happens when you Save".
//

import AppKit
@preconcurrency import MLXLMCommon
import SwiftUI


#if !OSAURUS_INTEL
struct ServerSettingsTabContent: View {
    @EnvironmentObject var server: ServerController
    @ObservedObject private var themeManager = ThemeManager.shared

    /// Local working copy — saved to disk only on "Save Changes" so
    /// typing in a text field doesn't restart the NIO server every
    /// keystroke.
    @State private var draft: VMLXServerRuntimeSettings = .init()

    /// Companion edit state for legacy fields that still live on
    /// `ServerConfiguration` (model eviction policy, idle residency,
    /// max body sizes).
    @State private var draftLegacy: ServerConfiguration = .default

    @State private var hasLoaded: Bool = false
    @State private var saving: Bool = false
    @State private var successMessage: String?
    @State private var activeSection: ServerSettingsSection = .connection

    private var theme: ThemeProtocol { themeManager.currentTheme }

    /// Fields that require a NIO restart or a host-side rebind.
    private var pendingRestart: Bool {
        draft.network.port != server.runtimeSettings.network.port
            || draft.network.host != server.runtimeSettings.network.host
            || draft.network.corsOrigins != server.runtimeSettings.network.corsOrigins
            || draftLegacy.modelEvictionPolicy != server.configuration.modelEvictionPolicy
            || draftLegacy.maxRequestBodyBytes != server.configuration.maxRequestBodyBytes
            || draftLegacy.maxPairingBodyBytes != server.configuration.maxPairingBodyBytes
    }

    private var hasUnsavedChanges: Bool {
        draft != server.runtimeSettings
            || draftLegacy.modelEvictionPolicy != server.configuration.modelEvictionPolicy
            || draftLegacy.globalProxyURL != server.configuration.globalProxyURL
            || draftLegacy.modelIdleResidencyPolicy != server.configuration.modelIdleResidencyPolicy
            || draftLegacy.maxRequestBodyBytes != server.configuration.maxRequestBodyBytes
            || draftLegacy.maxPairingBodyBytes != server.configuration.maxPairingBodyBytes
    }

    private var validationIssues: [VMLXServerSettingsIssue] {
        draft.validationIssues()
    }

    /// True when the current draft would force a server-side rebind on
    /// save AND the server is actually running. Drives the inline
    /// "Restart required" chip in `ServerSettingsActionBar`.
    private var requiresRestart: Bool { pendingRestart && server.isRunning }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ServerSettingsSidebarNav(selection: $activeSection)
                        .frame(width: 220)

                    contentPane
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                ServerSettingsActionBar(
                    hasUnsavedChanges: hasUnsavedChanges,
                    requiresRestart: requiresRestart,
                    saving: saving,
                    onSave: { Task { await save() } },
                    onReset: resetToDefaults
                )
            }

            if let message = successMessage {
                ThemedToastView(message, type: .success)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 70)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            draft = server.runtimeSettings
            draftLegacy = server.configuration
        }
        .onChange(of: server.runtimeSettings) { newValue in
            if !hasUnsavedChanges { draft = newValue }
        }
        .onChange(of: server.configuration) { newValue in
            if !hasUnsavedChanges { draftLegacy = newValue }
        }
    }

    // MARK: - Content pane

    private var contentPane: some View {
        VStack(spacing: 0) {
            validationBanner
            sectionScroll
        }
    }

    /// Top-of-content validation banner. Restart-required state is
    /// shown inline in `ServerSettingsActionBar`, so the top region is
    /// reserved for actionable error detail only.
    @ViewBuilder
    private var validationBanner: some View {
        if !validationIssues.isEmpty {
            ServerSettingsValidationBanner(issues: validationIssues)
                .padding(EdgeInsets(top: 18, leading: 24, bottom: 6, trailing: 24))
        }
    }

    private var sectionScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ConnectionSection(draft: $draft)
                        .id(ServerSettingsSection.connection)
                    GlobalProxySection(draft: $draftLegacy)
                        .id(ServerSettingsSection.globalProxy)
                    AuthenticationSection(draft: $draft)
                        .id(ServerSettingsSection.authentication)
                    GenerationDefaultsSection(draft: $draft)
                        .id(ServerSettingsSection.sampling)
                    ConcurrencySection(draft: $draft)
                        .id(ServerSettingsSection.concurrency)
                    CacheSection(draft: $draft)
                        .id(ServerSettingsSection.cache)
                    MTPSection(draft: $draft)
                        .id(ServerSettingsSection.speculative)
                    LiveActivitySection()
                        .id(ServerSettingsSection.liveActivity)
                    MultimodalSection(draft: $draft)
                        .id(ServerSettingsSection.multimodal)
                    ToolsTemplatesSection(draft: $draft)
                        .id(ServerSettingsSection.tools)
                    ModelResidencySection(draft: $draftLegacy)
                        .id(ServerSettingsSection.modelMemory)
                    PowerSection(draft: $draft)
                        .id(ServerSettingsSection.power)
                    AdvancedHTTPSection(draft: $draftLegacy)
                        .id(ServerSettingsSection.requestLimits)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            // Gives `scrollTo(_:anchor: .top)` a breathing-room buffer so
            // anchored sections don't kiss the top edge of the scroll.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 12)
            }
            .onChange(of: activeSection) { new in
                withAnimation(.smooth(duration: 0.45)) {
                    proxy.scrollTo(new, anchor: .top)
                }
            }
        }
    }

    // MARK: - Actions

    private func resetToDefaults() {
        // Migrate from the current legacy ServerConfiguration so the
        // user gets predictable defaults that line up with what's
        // actually persisted today.
        draft = ServerRuntimeSettingsStore.migratedFromLegacy(
            serverConfiguration: ServerConfiguration.default,
            userDefaults: .standard
        )
        let defaults = ServerConfiguration.default
        var reset = draftLegacy
        reset.modelEvictionPolicy = defaults.modelEvictionPolicy
        reset.modelIdleResidencyPolicy = defaults.modelIdleResidencyPolicy
        reset.globalProxyURL = defaults.globalProxyURL
        reset.maxRequestBodyBytes = defaults.maxRequestBodyBytes
        reset.maxPairingBodyBytes = defaults.maxPairingBodyBytes
        draftLegacy = reset
    }

    private func save() async {
        saving = true
        defer { saving = false }

        // Persist legacy fields first so projection inside
        // `saveRuntimeSettings` reads the latest base.
        var updatedConfig = server.configuration
        updatedConfig.modelEvictionPolicy = draftLegacy.modelEvictionPolicy
        updatedConfig.modelIdleResidencyPolicy = draftLegacy.modelIdleResidencyPolicy
        updatedConfig.globalProxyURL = draftLegacy.globalProxyURL
        updatedConfig.maxRequestBodyBytes = draftLegacy.maxRequestBodyBytes
        updatedConfig.maxPairingBodyBytes = draftLegacy.maxPairingBodyBytes
        if updatedConfig != server.configuration {
            server.configuration = updatedConfig
            server.saveConfiguration()
        }

        await server.saveRuntimeSettings(draft)
        mirrorMaxBatchSizeToUserDefaults(draft.concurrency.maxConcurrentSequences)
        showSuccess(L("Settings saved successfully"))
    }

    /// Mirror BatchEngine concurrency into the legacy UserDefaults key
    /// so existing readers stay in sync when nothing else consults the
    /// runtime snapshot.
    private func mirrorMaxBatchSizeToUserDefaults(_ value: Int?) {
        let defaults = UserDefaults.standard
        let key = "ai.osaurus.scheduler.mlxBatchEngineMaxBatchSize"
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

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
}

#else

// Intel Server → Settings tab. Upstream wraps its whole real
// implementation in `#if !OSAURUS_INTEL` and this branch used to just
// render `AppleSiliconOnlyTab` — so a user on Intel couldn't even
// change the port the local HTTP server listens on. Port, CORS,
// outbound proxy, and request-body caps have nothing to do with the
// chip; only the local-inference sections (sampling, concurrency/
// batching, cache, speculative decoding, live activity, multimodal,
// tools/templates, model memory, power) are Apple-Silicon-only, and
// those stay excluded here. Mirrors the non-Intel structure above:
// same scroll + anchor + sidebar-minimap pattern, narrowed section
// list, edits a local `draftLegacy: ServerConfiguration` and saves
// through `ServerController.restartServer()`.
struct ServerSettingsTabContent: View {
    @EnvironmentObject var server: ServerController
    @ObservedObject private var themeManager = ThemeManager.shared

    @State private var draftLegacy: ServerConfiguration = .default
    @State private var hasLoaded: Bool = false
    @State private var saving: Bool = false
    @State private var successMessage: String?
    @State private var activeSection: ServerSettingsSection = .connection
    @ObservedObject private var managementState = ManagementStateManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    /// Fields that require restarting the live `OsaurusServer` to take
    /// effect (port + CORS are read once at bind time; body-size caps
    /// are read live, but grouping them here keeps the chip conservative).
    private var pendingRestart: Bool {
        draftLegacy.port != server.configuration.port
            || draftLegacy.allowedOrigins != server.configuration.allowedOrigins
            || draftLegacy.maxRequestBodyBytes != server.configuration.maxRequestBodyBytes
            || draftLegacy.maxPairingBodyBytes != server.configuration.maxPairingBodyBytes
    }

    private var hasUnsavedChanges: Bool {
        draftLegacy != server.configuration
    }

    private var requiresRestart: Bool { pendingRestart && server.isRunning }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ServerSettingsSidebarNav(selection: $activeSection)
                        .frame(width: 220)

                    contentPane
                }
                .settingsPageColumn()
                .frame(maxHeight: .infinity)

                ServerSettingsActionBar(
                    hasUnsavedChanges: hasUnsavedChanges,
                    requiresRestart: requiresRestart,
                    saving: saving,
                    onSave: { Task { await save() } },
                    onReset: resetToDefaults
                )
            }

            if let message = successMessage {
                ThemedToastView(message, type: .success)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 70)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .onAppear {
            // Defer a beat so the section scroll runs after first layout.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                applySectionRequest()
            }
            guard !hasLoaded else { return }
            hasLoaded = true
            draftLegacy = server.configuration
        }
        .onChange(of: server.configuration) { newValue in
            if !hasUnsavedChanges { draftLegacy = newValue }
        }
        .onChange(of: managementState.serverSectionRequest) { _ in applySectionRequest() }
    }

    /// Honour a settings-search result that targets a Server section
    /// (upstream): scroll to it and clear the one-shot request.
    private func applySectionRequest() {
        guard let raw = managementState.serverSectionRequest,
            let section = ServerSettingsSection(rawValue: raw)
        else { return }
        managementState.serverSectionRequest = nil
        activeSection = section
    }

    // MARK: - Content pane

    private var contentPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ConnectionSection(draft: $draftLegacy)
                        .id(ServerSettingsSection.connection)
                    GlobalProxySection(draft: $draftLegacy)
                        .id(ServerSettingsSection.globalProxy)
                    AuthenticationSection()
                        .id(ServerSettingsSection.authentication)
                    AdvancedHTTPSection(draft: $draftLegacy)
                        .id(ServerSettingsSection.requestLimits)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .settingsPageColumn()
            }
            // Gives `scrollTo(_:anchor: .top)` a breathing-room buffer so
            // anchored sections don't kiss the top edge of the scroll.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 12)
            }
            .onChange(of: activeSection) { new in
                withAnimation(.smooth(duration: 0.45)) {
                    proxy.scrollTo(new, anchor: .top)
                }
            }
        }
    }

    // MARK: - Actions

    private func resetToDefaults() {
        draftLegacy = .default
    }

    private func save() async {
        saving = true
        defer { saving = false }

        server.configuration = draftLegacy
        await server.restartServer()
        showSuccess(L("Settings saved successfully"))
    }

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
}
#endif
