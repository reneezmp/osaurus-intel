//
//  ModelDefaultsTests.swift
//  OsaurusCoreTests
//
//  Settings › Model Defaults (`W-model-defaults-page`): every row reads and
//  writes the setting its existing screen uses, and a stored model that no
//  provider offers is shown, never overwritten.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Model Defaults page", .serialized)
@MainActor
struct ModelDefaultsTests {
    private static let providerId = UUID()

    private static func chatModel(_ id: String) -> ModelPickerItem {
        ModelPickerItem(
            id: id, displayName: "Display \(id)",
            source: .remote(providerName: "Alpha", providerId: providerId))
    }

    private static func mediaModel(_ modelID: String, kind: MediaGenerationKind) -> ModelPickerItem {
        .fromMediaModel(
            MediaModelInfo(
                target: MediaModelTarget(backend: .remoteProvider(providerId), modelID: modelID),
                displayName: "Media \(modelID)", providerName: "Venice", kind: kind,
                constraints: MediaModelConstraints(), pricing: nil, privacy: nil, offline: false,
                deprecatedAt: nil),
            providerId: providerId)
    }

    private static let items: [ModelPickerItem] = [
        chatModel("alpha/fast"),
        chatModel("alpha/org/deep"),
        chatModel("claude-code/sonnet"),
        mediaModel("painter", kind: .image),
        mediaModel("filmer", kind: .textToVideo),
    ]

    /// Runs `body` with every store the page writes pointed at temporary
    /// files, and puts the shared chat configuration back afterwards.
    private func withIsolatedSettings(_ body: @MainActor @Sendable () throws -> Void) async throws {
        try await ChatHistoryTestStorage.run {
            let lease = await acquireSubagentStoreSandbox("model-defaults")
            defer { lease.release() }
            DefaultAgentConfigurationStore.resetCacheForTests()
            defer { DefaultAgentConfigurationStore.resetCacheForTests() }
            let chat = ChatConfigurationStore.load()
            let saved = (
                chat.coreModelProvider, chat.coreModelName, chat.compactionModelProvider,
                chat.compactionModelName, chat.defaultModel
            )
            defer {
                (
                    chat.coreModelProvider, chat.coreModelName, chat.compactionModelProvider,
                    chat.compactionModelName, chat.defaultModel
                ) = saved
            }
            chat.coreModelProvider = nil
            chat.coreModelName = nil
            chat.compactionModelProvider = nil
            chat.compactionModelName = nil
            try body()
        }
    }

    private func chatFileValue(_ key: String) throws -> String? {
        let data = try Data(contentsOf: OsaurusPaths.chatConfigFile())
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return object[key] as? String
    }

    // MARK: - Writes

    @Test("Core Model writes General's provider and name, and nothing else")
    func coreModelWritesItsPair() async throws {
        try await withIsolatedSettings {
            let chat = ChatConfigurationStore.load()
            chat.compactionModelName = "keep"
            chat.defaultModel = "alpha/fast"

            #expect(ModelDefaultsRole.core.select("alpha/org/deep", from: Self.items))
            #expect(chat.coreModelProvider == "alpha")
            #expect(chat.coreModelName == "org/deep")
            #expect(chat.coreModelIdentifier == "alpha/org/deep")
            let writtenCore = try chatFileValue("coreModelName")
            #expect(writtenCore == "org/deep")
            #expect(ModelDefaultsRole.core.stored?.id == "alpha/org/deep")
            #expect(chat.compactionModelName == "keep")
            #expect(chat.defaultModel == "alpha/fast")

            #expect(ModelDefaultsRole.core.select(nil, from: Self.items))
            #expect(chat.coreModelProvider == nil)
            #expect(chat.coreModelName == nil)
            let clearedCore = try chatFileValue("coreModelName")
            #expect(clearedCore == nil)
            #expect(ModelDefaultsRole.core.stored == nil)
        }
    }

    @Test("Compaction Model writes Conversation's pair, which compaction reads")
    func compactionModelWritesItsPair() async throws {
        try await withIsolatedSettings {
            let chat = ChatConfigurationStore.load()
            chat.coreModelProvider = "keep"
            chat.coreModelName = "core"

            #expect(ModelDefaultsRole.compaction.select("alpha/fast", from: Self.items))
            #expect(chat.compactionModelProvider == "alpha")
            #expect(chat.compactionModelName == "fast")
            #expect(chat.compactionModelIdentifier == "alpha/fast")
            let writtenCompaction = try chatFileValue("compactionModelName")
            #expect(writtenCompaction == "fast")
            #expect(chat.coreModelIdentifier == "keep/core")

            #expect(ModelDefaultsRole.compaction.select(nil, from: Self.items))
            #expect(chat.compactionModelIdentifier == nil)
            #expect(chat.coreModelIdentifier == "keep/core")
        }
    }

    @Test("Orchestrator Model writes the Orchestrator's own setting")
    func orchestratorModelWritesDefaultAgentConfiguration() async throws {
        try await withIsolatedSettings {
            let chat = ChatConfigurationStore.load()
            chat.defaultModel = "alpha/global"
            AgentManager.shared.updateDefaultAgentConfiguration(
                DefaultAgentConfiguration(displayName: "Sunny", temperature: 0.4))

            #expect(ModelDefaultsRole.orchestrator.select("alpha/fast", from: Self.items))
            let saved = try DefaultAgentConfigurationStore.loadFreshFromDisk()
            #expect(saved.defaultModel == "alpha/fast")
            #expect(saved.displayName == "Sunny")
            #expect(saved.temperature == 0.4)
            #expect(AgentManager.shared.effectiveModel(for: Agent.defaultId) == "alpha/fast")
            #expect(AgentManager.shared.orchestratorModelForNewAgents() == "alpha/fast")
            #expect(chat.defaultModel == "alpha/global")

            // Unset falls back exactly as before: the global chat default.
            #expect(ModelDefaultsRole.orchestrator.select(nil, from: Self.items))
            let cleared = try DefaultAgentConfigurationStore.loadFreshFromDisk()
            #expect(cleared.defaultModel == nil)
            #expect(AgentManager.shared.effectiveModel(for: Agent.defaultId) == "alpha/global")
            #expect(ModelDefaultsRole.orchestrator.stored == nil)
        }
    }

    @Test("Subagent Model writes the spawn override the delegation reads")
    func subagentModelWritesSpawnOverride() async throws {
        try await withIsolatedSettings {
            let spawn = SubagentCapabilityRegistry.spawn.id
            SubagentConfigurationStore.mutate { $0.subagentModelOverrides["computer_use"] = "alpha/keep" }

            #expect(ModelDefaultsRole.subagent.select("alpha/fast", from: Self.items))
            let saved = SubagentConfigurationStore.snapshot()
            #expect(saved.subagentModelOverrides[spawn] == "alpha/fast")
            #expect(saved.subagentModelOverrides["computer_use"] == "alpha/keep")
            #expect(
                SubagentToolVisibility.effectiveSubagentModel(
                    capabilityId: spawn, isDefault: true, config: saved, settings: nil) == "alpha/fast")

            #expect(ModelDefaultsRole.subagent.select(nil, from: Self.items))
            #expect(SubagentConfigurationStore.snapshot().subagentModelOverrides[spawn] == nil)
            #expect(
                SubagentConfigurationStore.snapshot().subagentModelOverrides["computer_use"] == "alpha/keep")
        }
    }

    @Test("Image Generation Model writes the target the server API reads")
    func imageModelWritesDefaultTarget() async throws {
        try await withIsolatedSettings {
            let painter = try #require(Self.items.first { $0.mediaModel?.kind == .image })

            #expect(ModelDefaultsRole.imageGeneration.select(painter.id, from: Self.items))
            let saved = SubagentConfigurationStore.snapshot()
            #expect(saved.defaultImageGenerationTarget == painter.mediaModel?.target)
            #expect(saved.defaultTextToVideoTarget == nil)
            #expect(ModelDefaultsRole.imageGeneration.stored?.id == painter.id)

            #expect(ModelDefaultsRole.imageGeneration.select(nil, from: Self.items))
            #expect(SubagentConfigurationStore.snapshot().defaultImageGenerationTarget == nil)
        }
    }

    // MARK: - Missing models

    @Test("A stored model no provider offers is shown and left alone")
    func missingModelIsShownAndKept() async throws {
        try await withIsolatedSettings {
            let chat = ChatConfigurationStore.load()
            chat.coreModelProvider = "gone"
            chat.coreModelName = "core"
            // A bare name from an older file: no provider to split off.
            chat.compactionModelName = "bare-model"
            AgentManager.shared.updateDefaultAgentConfiguration(
                DefaultAgentConfiguration(defaultModel: "gone/chat"))
            let localTarget = MediaModelTarget(backend: .local, modelID: "on-device-painter")
            SubagentConfigurationStore.mutate {
                $0.subagentModelOverrides[SubagentCapabilityRegistry.spawn.id] = "gone/helper"
                $0.defaultImageGenerationTarget = localTarget
            }

            let expected: [ModelDefaultsRole: (id: String, name: String)] = [
                .orchestrator: ("gone/chat", "gone/chat"),
                .core: ("gone/core", "gone/core"),
                .compaction: ("bare-model", "bare-model"),
                .subagent: ("gone/helper", "gone/helper"),
                .imageGeneration: ("local:on-device-painter", "on-device-painter"),
            ]
            for role in ModelDefaultsRole.allCases {
                let stored = try #require(role.stored)
                #expect(stored.id == expected[role]?.id)
                #expect(stored.name == expected[role]?.name)
                let field = ModelSearchablePicker.fieldState(
                    selection: stored.id, storedName: stored.name, items: role.candidates(in: Self.items),
                    noneTitle: "None", catalogLoaded: true)
                #expect(field.isUnavailable)
                #expect(field.text.contains(stored.name))
                // Re-selecting it, or an id nobody offers, writes nothing.
                #expect(role.select(stored.id, from: Self.items))
                #expect(!role.select("nobody/offers-this", from: Self.items))
                #expect(role.select(stored.id, from: []))
                #expect(role.stored == stored)
            }
            #expect(chat.compactionModelProvider == nil)
            #expect(chat.compactionModelName == "bare-model")
            #expect(SubagentConfigurationStore.snapshot().defaultImageGenerationTarget == localTarget)
        }
    }

    @Test("The field names unset, listed and not yet loaded models")
    func fieldStates() {
        let unset = ModelSearchablePicker.fieldState(
            selection: nil, storedName: nil, items: Self.items, noneTitle: "Unset", catalogLoaded: true)
        #expect(unset == .init(text: "Unset", isUnavailable: false))
        let listed = ModelSearchablePicker.fieldState(
            selection: "alpha/fast", storedName: "alpha/fast", items: Self.items, noneTitle: "Unset",
            catalogLoaded: true)
        #expect(listed == .init(text: "Display alpha/fast", isUnavailable: false))
        // Before the list loads nothing is called unavailable.
        let loading = ModelSearchablePicker.fieldState(
            selection: "alpha/fast", storedName: "alpha/fast", items: [], noneTitle: "Unset",
            catalogLoaded: false)
        #expect(loading == .init(text: "alpha/fast", isUnavailable: false))
    }

    // MARK: - Choices and stored forms

    @Test("Each row offers only models its setting can run")
    func candidatesPerRole() {
        func names(_ role: ModelDefaultsRole) -> Set<String> {
            Set(role.candidates(in: Self.items).map(\.displayName))
        }
        let chats: Set<String> = [
            "Display alpha/fast", "Display alpha/org/deep", "Display claude-code/sonnet",
        ]
        #expect(names(.orchestrator) == chats.union(["Media painter", "Media filmer"]))
        #expect(names(.core) == chats)
        #expect(names(.compaction) == chats)
        #expect(names(.subagent) == ["Display alpha/fast", "Display alpha/org/deep"])
        #expect(names(.imageGeneration) == ["Media painter"])
    }

    @Test("Provider and name round-trip as General splits them")
    func identifierRoundTrip() {
        #expect(ModelDefaultsRole.identifier(provider: nil, name: nil) == "")
        #expect(ModelDefaultsRole.identifier(provider: "p", name: "") == "")
        #expect(ModelDefaultsRole.identifier(provider: "", name: "m") == "m")
        #expect(ModelDefaultsRole.identifier(provider: "p", name: "o/m") == "p/o/m")
        #expect(ModelDefaultsRole.split("p/o/m") == ("p", "o/m"))
        #expect(ModelDefaultsRole.split("m") == (nil, "m"))
        #expect(ModelDefaultsRole.split("") == (nil, nil))
    }

    @Test("A media target has the picker's id on every backend")
    func mediaPickerIDs() {
        #expect(
            ModelDefaultsRole.pickerID(for: .init(backend: .osaurusCloud, modelID: "m")) == "cloud:m")
        #expect(ModelDefaultsRole.pickerID(for: .init(backend: .local, modelID: "m")) == "local:m")
        let item = Self.items.first { $0.mediaModel?.kind == .image }
        #expect(item?.mediaModel.map { ModelDefaultsRole.pickerID(for: $0.target) } == item?.id)
    }

    @Test("Linked rows say what their own page has set")
    func linkSummaries() {
        var speech = TTSConfiguration.default
        speech.provider = .openAICompatible
        speech.remoteModel = "kokoro"
        #expect(ModelDefaultsView.speechSummary(speech).contains("kokoro"))
        var memory = MemoryConfiguration()
        memory.embeddingProvider = "cloud"
        memory.cloudEmbeddingModel = "text-embedding-3-small"
        #expect(ModelDefaultsView.memorySummary(memory).contains("text-embedding-3-small"))
        memory.embeddingProvider = "staticLocal"
        #expect(ModelDefaultsView.memorySummary(memory).contains("potion"))
    }

    // MARK: - Navigation

    @Test("The page sits under Models, after Cloud Models, and is findable")
    func navigationAndSearch() {
        #expect(ManagementSection.models.tabs == [.providers, .modelDefaults])
        #expect(ManagementTab.resolved(from: "model-defaults") == .modelDefaults)
        #expect(ManagementTab.resolved(from: "defaults") == .modelDefaults)
        #expect(ManagementTab.resolved(from: "modelDefaults") == .modelDefaults)
        #expect(SettingsSearchIndex.search("model defaults").first?.id == "modelDefaults.overview")
        #expect(SettingsSearchIndex.search("subagent model").first?.id == "modelDefaults.subagent")
        #expect(
            SettingsSearchIndex.search("image generation model").first?.id == "modelDefaults.imageGeneration")
        // The existing controls stay findable, ahead of the new page.
        #expect(SettingsSearchIndex.search("core model").first?.id == "settings.general.coreModel")
        #expect(SettingsSearchIndex.search("core model").contains { $0.id == "modelDefaults.coreModel" })
        #expect(SettingsSearchIndex.search("compaction model").first?.id == "settings.chat.compactionModel")
        #expect(SettingsSearchIndex.search("compaction model").contains { $0.id == "modelDefaults.compactionModel" })
    }
}
