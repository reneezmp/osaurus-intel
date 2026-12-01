//
//  ModelDefaultsView.swift
//  osaurus
//
//  Models → Model Defaults (upstream 1.x): every "which model does Osaurus
//  use for X" choice on one page. Each agent can still choose its own chat
//  model, and the pages that had these controls keep them; both edit the same
//  stored setting (`ModelDefaultsRole`).
//
//  Intel: upstream's page on Intel's settings kit and theme. Rows for local
//  models (speech-to-text, privacy detection, downloads) and for settings
//  Intel never reads (Computer Use, video, image edit) are left out. The
//  Orchestrator, subagent and text-to-speech rows are Intel's. Text-to-speech
//  and memory search are typed names on their own pages, so they are links.
//

import SwiftUI

struct ModelDefaultsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var stored: [ModelDefaultsRole: ModelDefaultsRole.StoredModel] = [:]
    @State private var items: [ModelPickerItem] = []
    @State private var catalogLoaded = false
    @State private var speechSummary = ""
    @State private var memorySummary = ""
    @State private var saveFailed = false

    var body: some View {
        SettingsPage {
            ManagerHeader(
                title: L("Model Defaults"),
                subtitle: L("Which model Osaurus uses for each kind of job. Agents can override these.")
            )
        } content: {
            textGroup
            subagentGroup
            imageGroup
            speechGroup
            memoryGroup
        }
        .environment(\.theme, theme)
        .onAppear {
            reload()
            // The page being left flushes its debounced save as it
            // disappears, which can run after this appears.
            DispatchQueue.main.async { reload() }
        }
        .task {
            await ModelPickerItemCache.shared.prewarmModelCache()
            items = ModelPickerItemCache.shared.items
            catalogLoaded = true
        }
        .onReceive(ModelPickerItemCache.shared.$items) { options in
            items = options
            if !options.isEmpty { catalogLoaded = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentUpdated)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .subagentConfigurationChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .ttsConfigurationChanged)) { _ in reload() }
    }

    // MARK: - Groups

    private var textGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSection(title: "Text", icon: "text.bubble") {
                SettingsRow(
                    title: "Orchestrator Model",
                    description:
                        "Used by the built-in agent's chats, and copied to new agents. Unset uses the default chat model.",
                    anchorId: "modelDefaults.orchestrator"
                ) {
                    picker(.orchestrator, name: L("Orchestrator Model"), noneTitle: L("Use the default chat model"))
                }
                SettingsRow(
                    title: "Core Model",
                    description:
                        "Writes chat titles and follow-up questions, and handles memory, agent descriptions and transcription cleanup. Unset uses the chat's model for titles and follow-ups, and an available model for the rest.",
                    anchorId: "modelDefaults.coreModel"
                ) {
                    picker(.core, name: L("Core Model"), noneTitle: L("Use chat model (default)"))
                }
                SettingsRow(
                    title: "Compaction Model",
                    description:
                        "Summarizes older messages when you compact a chat. Unset uses the chat's current model.",
                    anchorId: "modelDefaults.compactionModel"
                ) {
                    picker(.compaction, name: L("Compaction Model"), noneTitle: L("Use chat model (default)"))
                }
            }
            if saveFailed {
                Text("The model could not be saved. The previous choice remains active.", bundle: .module)
                    .font(.system(size: 11))
                    .foregroundColor(theme.errorColor)
                    .padding(.horizontal, 2)
            }
            SettingsGroupFooter("Each agent picks its own chat model in its settings.")
        }
    }

    private var subagentGroup: some View {
        SettingsSection(title: "Subagents", icon: "point.3.connected.trianglepath.dotted") {
            SettingsRow(
                title: "Subagent Model",
                description:
                    "Runs every agent the Orchestrator delegates to on this model. It must also be admitted under Orchestrator → Delegation, or the run is refused.",
                anchorId: "modelDefaults.subagent"
            ) {
                picker(.subagent, name: L("Subagent Model"), noneTitle: L("Use each agent's model"))
            }
        }
    }

    private var imageGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSection(title: "Images & Video", icon: "photo.on.rectangle") {
                SettingsRow(
                    title: "Image Generation Model",
                    description:
                        "Used for image requests to the Osaurus server that name no model. Such a request must still allow spending.",
                    anchorId: "modelDefaults.imageGeneration"
                ) {
                    picker(.imageGeneration, name: L("Image Generation Model"), noneTitle: L("No default"))
                }
            }
            SettingsGroupFooter("Each agent picks its own image and video models in its settings.")
        }
    }

    private var speechGroup: some View {
        SettingsSection(title: "Speech", icon: "speaker.wave.2") {
            linkRow(
                title: "Text-to-Speech Model", summary: speechSummary, anchorId: "modelDefaults.textToSpeech"
            ) {
                ManagementStateManager.shared.voiceSubTabRequest = VoiceTab.textToSpeech.rawValue
                ManagementStateManager.shared.selectedTab = .voice
            }
        }
    }

    private var memoryGroup: some View {
        SettingsSection(title: "Search & Memory", icon: "brain.head.profile") {
            linkRow(title: "Memory Search Model", summary: memorySummary, anchorId: "modelDefaults.embedding") {
                ManagementStateManager.shared.memorySubTabRequest = MemoryTab.settings.rawValue
                ManagementStateManager.shared.selectedTab = .memory
            }
        }
    }

    // MARK: - Rows

    private func picker(_ role: ModelDefaultsRole, name: String, noneTitle: String) -> some View {
        ModelSearchablePicker(
            items: role.candidates(in: items),
            selection: Binding(
                get: { stored[role]?.id },
                set: { id in
                    saveFailed = !role.select(id, from: items)
                    reload()
                }
            ),
            storedName: stored[role]?.name,
            noneTitle: noneTitle,
            catalogLoaded: catalogLoaded,
            accessibilityName: name
        )
    }

    /// A choice made on another page: what is set now, and the way there.
    private func linkRow(
        title: String, summary: String, anchorId: String, open: @escaping () -> Void
    ) -> some View {
        SettingsRow(title: title, anchorId: anchorId) {
            Text(verbatim: summary)
        } trailing: {
            Button(localized: "Open", action: open)
                .buttonStyle(ThemedBorderedButtonStyle())
        }
    }

    // MARK: - State

    private func reload() {
        var next: [ModelDefaultsRole: ModelDefaultsRole.StoredModel] = [:]
        for role in ModelDefaultsRole.allCases { next[role] = role.stored }
        stored = next
        speechSummary = Self.speechSummary(TTSConfigurationStore.load())
        memorySummary = Self.memorySummary(MemoryConfigurationStore.load())
    }

    static func speechSummary(_ configuration: TTSConfiguration) -> String {
        switch configuration.provider {
        case .system:
            return L("System voices on this Mac. There is no model to choose.")
        case .openAICompatible:
            return L("Server model: \(configuration.remoteModel)")
        }
    }

    static func memorySummary(_ configuration: MemoryConfiguration) -> String {
        switch configuration.embeddingProvider {
        case "none":
            return L("Keyword search only. No model is used.")
        case "cloud":
            guard let model = configuration.cloudEmbeddingModel, !model.isEmpty else {
                return L("Cloud embeddings, with no model set.")
            }
            return L("Cloud model: \(model)")
        default:
            let model = StaticEmbeddingModel.modelId.split(separator: "/").last.map(String.init) ?? ""
            return L("On this Mac: \(model)")
        }
    }
}
