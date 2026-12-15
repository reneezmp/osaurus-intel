//
//  OrchestratorSettingsView.swift
//  osaurus
//
//  Intel-safe configuration for the built-in Orchestrator.
//

import SwiftUI

struct OrchestratorSettingsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var harnessRuntimeStore = HarnessRuntimeStore.shared
    /// Where the Orchestrator runs (Intel addition, like the agent editor's
    /// Runtime section): saved at once through `updateRuntime`.
    @State private var orchestratorRuntime: AgentRuntime = .builtIn
    /// The Default agent's Claude Code options (#3478), saved on each change
    /// by `ClaudeCodeOptionsSection`, outside the debounced identity save.
    @State private var claudeCodeConfig = ClaudeCodeAgentConfig.default
    @State private var displayName = ""
    @State private var systemPrompt = ""
    @State private var temperature = ""
    @State private var maxTokens = ""
    @State private var selectedModel: String?
    @State private var pickerItems: [ModelPickerItem] = []
    @State private var delegation = OrchestratorDelegationConfiguration.default
    @State private var showModelPicker = false
    @State private var showDelegationSheet = false
    @State private var showDeclarativeConfigurationSheet = false
    @State private var loaded = false
    @State private var saveError: String?
    @State private var saveTask: Task<Void, Never>?
    /// Main-chat Spawn policy (permission, limits, model override), backed by
    /// `SubagentConfigurationStore` and saved immediately on change, not
    /// through the debounced identity path (W-subagents stage 5).
    @State private var subagentConfiguration = SubagentConfigurationStore.snapshot()
    @State private var subagentConfigurationBaseline = SubagentConfigurationStore.snapshot()

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: L("Orchestrator"),
                subtitle: L("Configure the built-in agent that sets up Osaurus and delegates work")
            ) {
                HeaderSecondaryButton("Restore Defaults", icon: "arrow.counterclockwise") {
                    restoreDefaults()
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    capabilityStrip
                    identitySection
                    runtimeSection
                    generationSection
                    if runsOnClaudeCode {
                        ClaudeCodeOptionsSection(
                            agentId: Agent.defaultId,
                            config: $claudeCodeConfig,
                            anchorPrefix: "orchestrator.claudeCode"
                        )
                    }
                    delegationSection
                    SubagentSettingsSection(configuration: $subagentConfiguration)
                    OrchestratorDelegationsSection()
                    declarativeConfigurationSection
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, theme)
        .sheet(isPresented: $showDelegationSheet) {
            OrchestratorDelegationSheet()
                .intelSheetChrome()
        }
        .sheet(isPresented: $showDeclarativeConfigurationSheet) {
            IntelOrchestratorConfigSheet()
                .intelSheetChrome()
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .agentUpdated)) { _ in
            claudeCodeConfig = agentManager.effectiveClaudeCodeConfig(for: Agent.defaultId)
            orchestratorRuntime = agentManager.effectiveRuntime(for: Agent.defaultId)
        }
        .onReceive(ModelPickerItemCache.shared.$items) { pickerItems = $0 }
        .onChange(of: formSnapshot) { _ in scheduleSave() }
        // Spawn knobs persist immediately; the three-way merge keeps an
        // "Always Allow" decision made in a live permission card (upstream).
        .onChange(of: subagentConfiguration) { newValue in
            let saved = SubagentConfigurationStore.saveEditorSnapshot(
                newValue, loadedBaseline: subagentConfigurationBaseline)
            subagentConfigurationBaseline = saved
            if saved != newValue { subagentConfiguration = saved }
        }
        .onReceive(NotificationCenter.default.publisher(for: .subagentConfigurationChanged)) { _ in
            let latest = SubagentConfigurationStore.snapshot()
            let reconciled = SubagentConfiguration.mergingEditorSnapshot(
                subagentConfiguration, loadedBaseline: subagentConfigurationBaseline, live: latest)
            subagentConfigurationBaseline = latest
            if reconciled != subagentConfiguration { subagentConfiguration = reconciled }
        }
        .onDisappear(perform: flushSave)
    }

    private var capabilityStrip: some View {
        HStack(alignment: .top, spacing: 12) {
            capabilityTile("slider.horizontal.3", "Configures Osaurus", "Its saved identity and generation settings drive new chats.")
            capabilityTile("point.3.connected.trianglepath.dotted", "Delegates one turn", "Only custom agents and remote cloud models you explicitly admit can run.")
            capabilityTile("person.text.rectangle", "Yours to shape", "Rename it and give it a persona below.")
        }
    }

    private func capabilityTile(_ icon: String, _ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundColor(theme.accentColor)
                Text(LocalizedStringKey(title), bundle: .module)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)
            }
            Text(LocalizedStringKey(caption), bundle: .module)
                .font(.system(size: 11))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.cardBackground).overlay(
            RoundedRectangle(cornerRadius: 12).stroke(theme.cardBorder, lineWidth: 1)
        ))
    }

    private var identitySection: some View {
        SettingsSection(title: "Identity", icon: "person.text.rectangle") {
            VStack(alignment: .leading, spacing: 18) {
                StyledSettingsTextField(
                    label: "Name", text: $displayName, placeholder: "Osaurus",
                    help: "Leave blank to use Osaurus. The name appears in the agent picker and chat header."
                )
                promptEditor
            }
        }
    }

    private var promptEditor: some View {
        SettingsField(label: "System Prompt", hint: "Optional persona appended to the Orchestrator's built-in instructions.") {
            ZStack(alignment: .topLeading) {
                if systemPrompt.isEmpty {
                    Text("Enter the Orchestrator's instructions...", bundle: .module)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(theme.placeholderText)
                        .padding(14)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $systemPrompt)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 150)
                    .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.inputBackground).overlay(
                RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1)
            ))
        }
    }

    /// The Default agent runs on a Claude Code harness (#3478).
    private var runsOnClaudeCode: Bool {
        if case .resolved(let runtime) = agentManager.effectiveHarness(for: Agent.defaultId) {
            return runtime.kind == .claudeCode
        }
        return false
    }

    /// Intel: upstream sets the Orchestrator's runtime only from the chat
    /// model picker; this mirrors the agent editor's Runtime section so it
    /// can be chosen here too (Renée, 2026-12-04).
    private var runtimeSection: some View {
        SettingsSection(title: "Runtime", icon: "terminal") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Runs on", bundle: .module)
                        .font(.system(size: 13))
                        .foregroundColor(theme.primaryText)
                    ThemedMenuPicker(
                        selection: Binding(
                            get: { orchestratorRuntime },
                            set: { runtime in
                                orchestratorRuntime = runtime
                                agentManager.updateRuntime(runtime, for: Agent.defaultId)
                                claudeCodeConfig = agentManager.effectiveClaudeCodeConfig(for: Agent.defaultId)
                            }
                        ),
                        options: runtimeOptions
                    )
                    .accessibilityLabel(Text("Runs on", bundle: .module))
                }
                .settingsLandingAnchor("orchestrator.runtime")

                Text(runtimeExplanation)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)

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
        .onAppear {
            harnessRuntimeStore.loadIfNeeded()
            orchestratorRuntime = agentManager.effectiveRuntime(for: Agent.defaultId)
        }
    }

    private var runtimeOptions: [(value: AgentRuntime, title: String)] {
        var options: [(value: AgentRuntime, title: String)] = [
            (value: .builtIn, title: L("Osaurus (built-in)"))
        ]
        options += harnessRuntimeStore.runtimes.map { (value: .harness($0.id), title: $0.displayName) }
        if let id = orchestratorRuntime.harnessId,
            !harnessRuntimeStore.runtimes.contains(where: { $0.id == id })
        {
            options.append((value: .harness(id), title: L("Missing runtime")))
        }
        return options
    }

    private var runtimeExplanation: String {
        guard let id = orchestratorRuntime.harnessId else {
            return L("Osaurus runs the Orchestrator itself, on its model, with its tools and memory.")
        }
        guard harnessRuntimeStore.runtimes.contains(where: { $0.id == id }) else {
            return L("The runtime the Orchestrator used was deleted, so its chats can't start. Pick another runtime or switch back to built-in.")
        }
        return L("The Orchestrator's chats run on this runtime, which picks its own model. Its options are below.")
    }

    private var generationSection: some View {
        SettingsSection(title: "Generation", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 18) {
                if runsOnClaudeCode {
                    // Model readiness reports the runtime, not "No model
                    // selected" (#3478).
                    Text(
                        verbatim: String(
                            format: L("The Orchestrator runs on Claude Code (%@). Claude Code sets the model and context; pick another model in the chat model picker to move it back."),
                            ClaudeCodeModel(rawValue: claudeCodeConfig.resolvedModel)?.rawValue.capitalized
                                ?? claudeCodeConfig.resolvedModel)
                    )
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("orchestrator.readiness.runtime")
                }
                modelField
                SettingsSliderField(label: "Temperature", help: "Randomness from 0 to 2. Leave Restore Defaults to inherit global chat settings.", text: $temperature, range: 0 ... 2, step: 0.1, defaultValue: 0.7, formatString: "%.1f")
                SettingsStepperField(label: "Max Output Tokens", help: "Optional per-response cap. Blank inherits the active model default.", text: $maxTokens, range: 1 ... 262_144, step: 1024, defaultValue: 16384)
            }
        }
    }

    private var modelField: some View {
        SettingsField(label: "Model", hint: "Leave inherited to use the current global chat model.") {
            Button { showModelPicker.toggle() } label: {
                HStack {
                    Image(systemName: "cloud.fill")
                    Text(selectedModel.map(formattedModelName) ?? L("Inherited from General"))
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                }
                .foregroundColor(theme.primaryText)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.inputBackground).overlay(
                    RoundedRectangle(cornerRadius: 10).stroke(theme.inputBorder, lineWidth: 1)
                ))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
                ModelPickerView(
                    options: pickerItems,
                    selectedModel: $selectedModel,
                    agentId: Agent.defaultId,
                    onDismiss: { showModelPicker = false }
                )
            }
        }
    }

    private var delegationSection: some View {
        SettingsSection(title: "Delegation", icon: "point.3.connected.trianglepath.dotted") {
            VStack(alignment: .leading, spacing: 8) {
                OrchestratorDelegationSettings(
                    configuration: $delegation,
                    pickerItems: pickerItems,
                    onPersist: saveDelegation,
                    onRun: { showDelegationSheet = true }
                )
                if let saveError {
                    Text(saveError)
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                        .accessibilityIdentifier("orchestrator-save-error")
                }
            }
        }
    }

    private var declarativeConfigurationSection: some View {
        SettingsSection(title: "Declarative Configuration", icon: "list.bullet.rectangle.portrait") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Describe changes as JSON, inspect the exact before-and-after plan, and approve it explicitly before the Intel Orchestrator applies anything.", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Label(localized: "Gate 5 · bounded Intel scope", systemImage: "lock.shield")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.tertiaryText)
                    Spacer()
                    Button(localized: "Open Configuration…") {
                        showDeclarativeConfigurationSheet = true
                    }
                    .buttonStyle(SettingsButtonStyle())
                }
            }
        }
    }

    private struct FormSnapshot: Equatable {
        let name: String; let prompt: String; let model: String?; let temperature: String; let maxTokens: String
        let delegation: OrchestratorDelegationConfiguration
    }

    private var formSnapshot: FormSnapshot {
        FormSnapshot(
            name: displayName,
            prompt: systemPrompt,
            model: selectedModel,
            temperature: temperature,
            maxTokens: maxTokens,
            delegation: delegation
        )
    }

    private func load() {
        let config = DefaultAgentConfigurationStore.load()
        displayName = config.displayName ?? ""
        systemPrompt = config.systemPrompt ?? ""
        selectedModel = config.defaultModel
        temperature = config.temperature.map { String($0) } ?? ""
        maxTokens = config.maxTokens.map { String($0) } ?? ""
        delegation = config.delegation
        claudeCodeConfig = agentManager.effectiveClaudeCodeConfig(for: Agent.defaultId)
        saveError = nil
        let latestSubagents = SubagentConfigurationStore.snapshot()
        subagentConfigurationBaseline = latestSubagents
        subagentConfiguration = latestSubagents
        loaded = true
        Task { await ModelPickerItemCache.shared.prewarmModelCache() }
    }

    private func scheduleSave() {
        guard loaded else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func flushSave() { saveTask?.cancel(); if loaded { save() } }

    private func save() {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let temp = Float(temperature.trimmingCharacters(in: .whitespacesAndNewlines)).map { min(2, max(0, $0)) }
        let tokens = Int(maxTokens.trimmingCharacters(in: .whitespacesAndNewlines)).map { max(1, $0) }
        var config = DefaultAgentConfigurationStore.load()
        config.displayName = name.isEmpty ? nil : name
        config.systemPrompt = systemPrompt
        config.defaultModel = selectedModel
        config.temperature = temp
        config.maxTokens = tokens
        config.delegation = delegation
        saveError = AgentManager.shared.updateDefaultAgentConfiguration(config)
            ? nil : "Orchestrator settings could not be saved. The previous configuration remains active."
    }

    private func saveDelegation(_ delegation: OrchestratorDelegationConfiguration) {
        self.delegation = delegation
        var config = DefaultAgentConfigurationStore.load()
        config.delegation = delegation
        if AgentManager.shared.updateDefaultAgentConfiguration(config) {
            saveError = nil
        } else {
            self.delegation = DefaultAgentConfigurationStore.load().delegation
            saveError = "Delegation admission could not be saved. The switches were restored to the previous configuration."
        }
    }

    private func restoreDefaults() {
        loaded = false
        displayName = ""; systemPrompt = ""; selectedModel = nil; temperature = ""; maxTokens = ""
        delegation = .default
        if AgentManager.shared.updateDefaultAgentConfiguration(.default) {
            saveError = nil
        } else {
            load()
            saveError = "Orchestrator defaults could not be saved. The previous configuration remains active."
        }
        loaded = true
    }

    private func formattedModelName(_ identifier: String) -> String {
        identifier.split(separator: "/").last.map(String.init) ?? identifier
    }
}
