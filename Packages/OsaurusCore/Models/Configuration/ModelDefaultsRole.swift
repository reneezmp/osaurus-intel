//
//  ModelDefaultsRole.swift
//  osaurus
//
//  The model choices of Settings › Model Defaults (upstream 1.x
//  `ModelDefaultsView`, `W-model-defaults-page`), each bound to the setting
//  its existing screen reads and writes. The page stores nothing of its own.
//
//  Upstream's page binds these inside the view; Intel keeps the bindings here
//  so tests can drive them. Upstream rows Intel has no working setting for are
//  left out: the app-wide video, image edit and Computer Use models are read
//  only for the built-in agent, which can't run those tools here, and the
//  speech-to-text and privacy detection models are on-device (Apple Silicon).
//

import Foundation

/// One "which model does Osaurus use for X" choice. Choosing a model only
/// saves the setting; no request is sent.
@MainActor
enum ModelDefaultsRole: CaseIterable {
    /// The built-in agent's model (Orchestrator › Model, and its chat picker).
    case orchestrator
    /// General › Core Model.
    case core
    /// Conversation › Advanced › Compaction Model.
    case compaction
    /// Orchestrator › Subagents › model override for delegated agents.
    case subagent
    /// The image model the server API uses when a request names none.
    case imageGeneration

    /// A stored choice: the id the picker selects by, and the text to show
    /// when no connected provider offers it.
    struct StoredModel: Equatable {
        let id: String
        let name: String
    }

    /// The saved choice, or nil while unset (the setting's own fallback applies).
    var stored: StoredModel? {
        func model(_ id: String?) -> StoredModel? {
            guard let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return StoredModel(id: id, name: id)
        }
        switch self {
        case .orchestrator:
            return model(DefaultAgentConfigurationStore.load().defaultModel)
        case .core:
            let chat = ChatConfigurationStore.load()
            return model(Self.identifier(provider: chat.coreModelProvider, name: chat.coreModelName))
        case .compaction:
            let chat = ChatConfigurationStore.load()
            return model(Self.identifier(provider: chat.compactionModelProvider, name: chat.compactionModelName))
        case .subagent:
            return model(
                SubagentConfigurationStore.snapshot()
                    .subagentModelOverrides[SubagentCapabilityRegistry.spawn.id])
        case .imageGeneration:
            return SubagentConfigurationStore.snapshot().defaultImageGenerationTarget.map {
                StoredModel(id: Self.pickerID(for: $0), name: $0.modelID)
            }
        }
    }

    /// The models this choice offers, out of everything the picker lists.
    func candidates(in items: [ModelPickerItem]) -> [ModelPickerItem] {
        switch self {
        case .orchestrator:
            return items
        case .core, .compaction:
            // Image and video models can't write text.
            return items.filter { !$0.isMediaGeneration }
        case .subagent:
            return items.spawnOverrideCandidates
        case .imageGeneration:
            return items.imageGenerationDelegateCandidates
        }
    }

    /// Saves `id` (nil: unset) to this role's setting and nothing else. An
    /// unchanged value, or an id the choice doesn't offer, writes nothing, so
    /// a stored model that is missing today is never overwritten by accident.
    /// Returns false when the choice could not be saved.
    @discardableResult
    func select(_ id: String?, from items: [ModelPickerItem]) -> Bool {
        let id = id.flatMap { $0.isEmpty ? nil : $0 }
        guard id != stored?.id else { return true }
        let item = candidates(in: items).first { $0.id == id }
        guard id == nil || item != nil else { return false }

        switch self {
        case .orchestrator:
            var configuration = DefaultAgentConfigurationStore.load()
            configuration.defaultModel = id
            return AgentManager.shared.updateDefaultAgentConfiguration(configuration)
        case .core:
            let chat = ChatConfigurationStore.load()
            (chat.coreModelProvider, chat.coreModelName) = Self.split(id ?? "")
            ChatConfigurationStore.save(chat)
        case .compaction:
            let chat = ChatConfigurationStore.load()
            (chat.compactionModelProvider, chat.compactionModelName) = Self.split(id ?? "")
            ChatConfigurationStore.save(chat)
        case .subagent:
            SubagentConfigurationStore.mutate { configuration in
                configuration.subagentModelOverrides[SubagentCapabilityRegistry.spawn.id] = id
            }
        case .imageGeneration:
            let target = item?.mediaModel?.target
            SubagentConfigurationStore.mutate { $0.defaultImageGenerationTarget = target }
        }
        return true
    }

    // MARK: - Stored forms (upstream `ChatModelRolePicker`)

    /// A provider / name pair as the picker's id; "" while unset.
    nonisolated static func identifier(provider: String?, name: String?) -> String {
        guard let name, !name.isEmpty else { return "" }
        guard let provider, !provider.isEmpty else { return name }
        return "\(provider)/\(name)"
    }

    /// `"provider/name"` → (provider, name); a bare name has no provider; ""
    /// clears both. The split General and Conversation use.
    nonisolated static func split(_ identifier: String) -> (provider: String?, name: String?) {
        guard !identifier.isEmpty else { return (nil, nil) }
        let parts = identifier.split(separator: "/", maxSplits: 1)
        if parts.count == 2 { return (String(parts[0]), String(parts[1])) }
        return (nil, identifier)
    }

    /// The picker id of a media target (`MediaModelInfo.id`).
    nonisolated static func pickerID(for target: MediaModelTarget) -> String {
        MediaModelInfo(
            target: target, displayName: "", providerName: "", kind: .image,
            constraints: MediaModelConstraints(), pricing: nil, privacy: nil, offline: false, deprecatedAt: nil
        ).id
    }
}
