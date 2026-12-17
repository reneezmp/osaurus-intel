//
//  Agent.swift
//  osaurus
//
//  Defines an Agent - a customizable assistant configuration with its own
//  system prompt, tools, theme, and generation settings.
//

import Foundation

/// A quick action prompt template shown in the empty state
public struct AgentQuickAction: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public var icon: String
    public var text: String
    public var prompt: String
    /// Optional identifier of the bundle or template that installed this action
    /// (upstream #3752 part 4). `nil` means the action is user-owned and must be
    /// preserved across template or bundle re-imports. Legacy entries decode
    /// as `nil`; an older Intel build ignores the key.
    public var source: String?

    public init(id: UUID = UUID(), icon: String, text: String, prompt: String, source: String? = nil) {
        self.id = id
        self.icon = icon
        self.text = text
        self.prompt = prompt
        self.source = source
    }

    /// Whether `other` has the same label and prompt, ignoring case and
    /// surrounding whitespace. Icons, ids, and sources don't count.
    func duplicates(_ other: AgentQuickAction) -> Bool {
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return key(text) == key(other.text) && key(prompt) == key(other.prompt)
    }

    /// `existing` unchanged (order and ids kept), followed by each of
    /// `incoming` it doesn't already have. `nil` existing (the built-in
    /// defaults) has no entries of its own (upstream #3695).
    public static func appending(_ incoming: [AgentQuickAction], to existing: [AgentQuickAction]?) -> [AgentQuickAction] {
        var merged = existing ?? []
        for action in incoming where !merged.contains(where: { $0.duplicates(action) }) {
            merged.append(action)
        }
        return merged
    }

    /// Merge starters from a template or bundle import (`source`) into an agent's
    /// existing starters without wiping user-owned entries (upstream #3752).
    ///
    /// - Entries whose `source != source` (including all user-owned entries where
    ///   `source == nil` and legacy entries decoded without a source) stay in
    ///   their original order with their original ids.
    /// - Entries previously installed by the same `source` are replaced by
    ///   `incoming` (stamped with `source`), skipping any incoming entry that
    ///   duplicates a preserved entry.
    public static func mergingImported(
        _ incoming: [AgentQuickAction],
        from source: String,
        into existing: [AgentQuickAction]?
    ) -> [AgentQuickAction] {
        let stamped = incoming.map { action -> AgentQuickAction in
            var copy = action
            copy.source = source
            return copy
        }
        guard let existing else {
            var deduplicated: [AgentQuickAction] = []
            for action in stamped where !deduplicated.contains(where: { $0.duplicates(action) }) {
                deduplicated.append(action)
            }
            return deduplicated
        }
        var preserved = existing.filter { $0.source != source }
        for action in stamped where !preserved.contains(where: { $0.duplicates(action) }) {
            preserved.append(action)
        }
        return preserved
    }

    /// Built-in chat quick actions. Localized at access time (Option A):
    /// defaults only appear in the UI as a read-only fallback when an agent
    /// has `chatQuickActions == nil`; they are never persisted unless the
    /// user explicitly customizes them. A new UUID is generated on each
    /// access, matching the previous `static let` semantics for consumers.
    public static var defaultChatQuickActions: [AgentQuickAction] {
        [
            AgentQuickAction(icon: "lightbulb", text: L("Explain a concept"), prompt: L("Explain ")),
            AgentQuickAction(icon: "doc.text", text: L("Summarize text"), prompt: L("Summarize the following: ")),
            AgentQuickAction(
                icon: "chevron.left.forwardslash.chevron.right",
                text: L("Write code"),
                prompt: L("Write code that ")
            ),
            AgentQuickAction(icon: "pencil.line", text: L("Help me write"), prompt: L("Help me write ")),
        ]
    }

}

/// Controls whether tools are selected automatically via RAG or manually by the user
public enum ToolSelectionMode: String, Codable, Sendable {
    case auto
    case manual
}

/// A customizable assistant agent for ChatView
public struct Agent: Codable, Identifiable, Sendable, Equatable {
    /// Unique identifier for the agent
    public let id: UUID
    /// Display name of the agent
    public var name: String
    /// Brief description of what this agent does
    public var description: String
    /// System prompt prepended to all chat sessions with this agent
    public var systemPrompt: String
    /// Optional custom theme ID to apply when this agent is active
    public var themeId: UUID?
    /// Optional default model for this agent
    public var defaultModel: String?
    /// Chats always run on `defaultModel`: the chat picker is a fixed chip
    /// and a missing model fails the turn instead of falling back (upstream
    /// #3423). Set by templates whose main model slot is `strictness: always`,
    /// or by the Lock Model switch. Read through `AgentManager.lockedModel(for:)`.
    public var modelLocked: Bool?
    /// Optional temperature override
    public var temperature: Float?
    /// Optional max tokens override
    public var maxTokens: Int?
    /// Optional advanced generation defaults for this custom agent (upstream
    /// #3233): top P/K, min P, penalties, seed, stop sequences, Thinking and
    /// reasoning effort. Nil inherits the model and provider defaults.
    public var generationSettings: AgentGenerationSettings?
    /// Per-agent chat quick actions (the Action Bar). nil = use defaults,
    /// non-empty = custom list. Empty is how builds before
    /// `chatQuickActionsHidden` stored a hidden bar. Read through
    /// `actionBarQuickActions(defaults:)` (upstream #3695).
    public var chatQuickActions: [AgentQuickAction]?
    /// The Action Bar is switched off. Hiding keeps `chatQuickActions`, so
    /// switching it back on restores the agent's own list. An older Intel
    /// build ignores this key and keeps the file's other fields.
    public var chatQuickActionsHidden: Bool?
    /// User-authored override for the chat empty-state greeting line.
    /// `nil` (or empty after trim) renders the existing time-of-day
    /// default ("Good morning" / "Hello").
    public var chatGreeting: String?
    /// User-authored override for the chat empty-state subtitle.
    /// `nil` (or empty after trim) renders the localized default
    /// ("How can I help you today?").
    public var chatSubtitle: String?
    /// Whether this is a built-in agent (cannot be deleted)
    public let isBuiltIn: Bool
    /// When the agent was created
    public let createdAt: Date
    /// When the agent was last modified
    public var updatedAt: Date
    /// Derivation index for the agent's cryptographic identity (nil = no address yet)
    public var agentIndex: UInt32?
    /// Derived cryptographic address for this agent (nil = no address yet)
    public var agentAddress: String?
    /// Device scope the address was minted under (the minting device's
    /// `DeviceKey` ID). Selects the device-scoped v2 derivation so agents on
    /// different devices that share one master get disjoint addresses.
    /// `nil` = legacy v1 (master-global) derivation; every agent created
    /// before device scoping decodes as v1 and keeps its address (upstream;
    /// `W-identity-mobile` stage 7).
    public var agentDeviceScope: String?
    /// Controls the agent's ability to run arbitrary commands in the sandbox
    public var autonomousExec: AutonomousExecConfig?
    /// Behavior of the Claude Code harness when this agent runs on it
    /// (`runtime`). `nil` uses the safe read-only defaults.
    public var claudeCode: ClaudeCodeAgentConfig?
    /// Which loop runs this agent's chats. Nil = Osaurus's built-in loop.
    /// Read by `AgentManager.effectiveRuntime(for:)` (#3175).
    public var runtime: AgentRuntime?
    /// Per-agent plugin instruction overrides keyed by plugin ID
    public var pluginInstructions: [String: String]?
    /// Whether this agent is advertised via Bonjour on the local network
    public var bonjourEnabled: Bool
    /// Controls whether tools are selected automatically (RAG preflight) or manually by the user
    public var toolSelectionMode: ToolSelectionMode?
    /// Tool names explicitly selected by the user when toolSelectionMode is .manual
    public var manualToolNames: [String]?
    /// When true, no tools or preflight context are sent for this agent
    public var disableTools: Bool?
    /// When true, memory is neither injected into prompts nor recorded for this agent
    public var disableMemory: Bool?
    /// How far this agent's memory reaches (Intel addition, 2026-12-17). Nil
    /// and `.shared` are today's behavior; `.thisAgentOnly` limits recall and
    /// `search_memory` to rows this agent wrote. Read through
    /// `MemoryScopeResolver`.
    public var memoryScope: AgentMemoryScope?
    /// Optional mascot avatar identifier. nil falls back
    /// to the agent name's first letter monogram in the UI
    public var avatar: String?
    /// Filename of a user-supplied custom avatar image, stored under
    /// `OsaurusPaths.agents()/avatars/`. When set, takes precedence over
    /// `avatar` in the avatar UI. nil = no custom image.
    public var customAvatarFilename: String?
    /// auto-speak assistant turns after streaming. overrides per-chat toggle.
    public var autoSpeak: Bool?
    /// per-agent PocketTTS voice override. nil = use global voice.
    public var ttsVoice: String?
    /// Opt-in feature settings (Agent DB + self-scheduling). Agents created before
    /// the feature shipped decode with `.defaultDisabled`, leaving the surface dormant.
    public var settings: AgentSettings
    /// User-defined position. `nil` falls to the end, sorted alphabetically.
    public var order: Int?
    /// The agent's default working folder (upstream #25, same JSON keys):
    /// new chats with this agent open with it unless their project has a
    /// folder. Intel is not App-Sandboxed, so `workingFolderPath` is the
    /// authority; the bookmark is kept for upstream bundle compatibility.
    public var workingFolderBookmark: Data?
    public var workingFolderPath: String?
    /// Name of the agent template this agent was created from (Use
    /// Template, or an orchestrator apply based on a template). Display
    /// provenance only; the template may have been renamed or deleted since.
    /// Carried over by Duplicate. (upstream #3172)
    public var sourceTemplateName: String?
    /// Id of that template, so Save as Template on this agent saves a new
    /// version of the same template instead of a fork.
    public var sourceTemplateID: UUID?
    /// Purpose line generated in the background from `systemPrompt` when
    /// `description` is blank (upstream #2892; on Intel only while
    /// Settings › Chat › "Fill in missing agent descriptions" is on). Never
    /// shown as the user's own text.
    public var generatedDescription: String?
    /// `AgentDescriptionPolicy.promptHash` of the prompt `generatedDescription`
    /// came from, so an instruction edit invalidates it.
    public var generatedDescriptionPromptHash: String?

    /// What the Orchestrator roster and agent pickers use: the user's text when
    /// present, otherwise the generated purpose, otherwise "".
    public var routingDescription: String {
        let manual = AgentDescriptionPolicy.normalized(description)
        if !manual.isEmpty { return manual }
        return AgentDescriptionPolicy.normalized(generatedDescription ?? "")
    }

    public init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        systemPrompt: String = "",
        themeId: UUID? = nil,
        defaultModel: String? = nil,
        modelLocked: Bool? = nil,
        temperature: Float? = nil,
        maxTokens: Int? = nil,
        generationSettings: AgentGenerationSettings? = nil,
        chatQuickActions: [AgentQuickAction]? = nil,
        chatQuickActionsHidden: Bool? = nil,
        chatGreeting: String? = nil,
        chatSubtitle: String? = nil,
        isBuiltIn: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        agentIndex: UInt32? = nil,
        agentAddress: String? = nil,
        agentDeviceScope: String? = nil,
        autonomousExec: AutonomousExecConfig? = nil,
        claudeCode: ClaudeCodeAgentConfig? = nil,
        runtime: AgentRuntime? = nil,
        pluginInstructions: [String: String]? = nil,
        bonjourEnabled: Bool = false,
        toolSelectionMode: ToolSelectionMode? = nil,
        manualToolNames: [String]? = nil,
        disableTools: Bool? = nil,
        disableMemory: Bool? = nil,
        memoryScope: AgentMemoryScope? = nil,
        avatar: String? = nil,
        customAvatarFilename: String? = nil,
        autoSpeak: Bool? = nil,
        ttsVoice: String? = nil,
        settings: AgentSettings = .defaultDisabled,
        order: Int? = nil,
        workingFolderBookmark: Data? = nil,
        workingFolderPath: String? = nil,
        sourceTemplateName: String? = nil,
        sourceTemplateID: UUID? = nil,
        generatedDescription: String? = nil,
        generatedDescriptionPromptHash: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.systemPrompt = systemPrompt
        self.themeId = themeId
        self.defaultModel = defaultModel
        self.modelLocked = modelLocked
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.generationSettings = generationSettings
        self.chatQuickActions = chatQuickActions
        self.chatQuickActionsHidden = chatQuickActionsHidden
        self.chatGreeting = chatGreeting
        self.chatSubtitle = chatSubtitle
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.agentIndex = agentIndex
        self.agentAddress = agentAddress
        self.agentDeviceScope = agentDeviceScope
        self.autonomousExec = autonomousExec
        self.claudeCode = claudeCode
        self.runtime = runtime
        self.pluginInstructions = pluginInstructions
        self.bonjourEnabled = bonjourEnabled
        self.toolSelectionMode = toolSelectionMode
        self.manualToolNames = manualToolNames
        self.disableTools = disableTools
        self.disableMemory = disableMemory
        self.memoryScope = memoryScope
        self.avatar = avatar
        self.customAvatarFilename = customAvatarFilename
        self.autoSpeak = autoSpeak
        self.ttsVoice = ttsVoice
        self.settings = settings
        self.order = order
        self.workingFolderBookmark = workingFolderBookmark
        self.workingFolderPath = workingFolderPath
        self.sourceTemplateName = sourceTemplateName
        self.sourceTemplateID = sourceTemplateID
        self.generatedDescription = generatedDescription
        self.generatedDescriptionPromptHash = generatedDescriptionPromptHash
    }

    // MARK: - Custom avatar resolution

    /// Absolute URL of the custom avatar image, if one is set and the file
    /// exists on disk. Returns nil when no custom avatar is configured or
    /// the file has been removed out from under us.
    ///
    /// Read from SwiftUI body getters — once per chat tab, sidebar row and
    /// picker entry, on every render — and the existence probe is a `stat`.
    /// On a slow or networked models volume that per-row syscall was enough to
    /// trip the hang watchdog, so the answer is cached. `AvatarExistenceCache`
    /// holds it briefly and is cleared whenever the agent list changes, which
    /// is when an avatar is added or removed, so a newly set avatar still
    /// appears immediately.
    ///
    /// The filename component is appended with `isDirectory: false`. Without
    /// it, Foundation probes the filesystem (`getattrlist`) on every call to
    /// decide whether to add a trailing slash — an uncached, blocking syscall
    /// that bypassed `AvatarExistenceCache` and hung the main thread.
    public var customAvatarURL: URL? {
        guard let name = customAvatarFilename, !name.isEmpty else { return nil }
        let url = OsaurusPaths.agents()
            .appendingPathComponent("avatars", isDirectory: true)
            .appendingPathComponent(name, isDirectory: false)
        return AvatarExistenceCache.shared.exists(atPath: url.path) ? url : nil
    }

    // MARK: - Localized Display Helpers

    /// Display name for UI rendering. Built-in agents (currently only the
    /// Default agent) resolve their English `name` through the localization
    /// catalog so the sidebar, pickers, menus, etc. render in the user's
    /// language. User-created agents always render their stored name verbatim.
    public var displayName: String {
        if isBuiltIn, id == Self.defaultId, Self.defaultAgentNameOverride != nil {
            return name
        }
        return isBuiltIn ? L(String.LocalizationValue(name)) : name
    }

    /// Display purpose (upstream #2898): the user's text (built-ins localized
    /// like `displayName`), else the generated purpose.
    public var displayDescription: String {
        if AgentDescriptionPolicy.normalized(description).isEmpty { return routingDescription }
        return isBuiltIn ? L(String.LocalizationValue(description)) : description
    }

    // MARK: - Built-in Agents

    /// Well-known UUID for the default Osaurus agent
    public static let defaultId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    /// Custom display name for the built-in Orchestrator. The durable value
    /// lives in `DefaultAgentConfiguration`; its store mirrors the resolved
    /// name here when it loads or saves so `Agent.default` can remain a plain
    /// value accessor used from the existing Intel runtime.
    nonisolated(unsafe) public static var defaultAgentNameOverride: String?

    /// Check whether an agent ID string refers to the default (built-in) agent.
    /// The default agent operates in read-only memory mode.
    public static func isDefaultAgentId(_ id: String) -> Bool {
        id == defaultId.uuidString
    }

    /// The default agent — the built-in Orchestrator. Its runtime generation
    /// values live in `DefaultAgentConfiguration`; nil overrides continue to
    /// inherit the global chat configuration.
    public static var `default`: Agent {
        Agent(
            id: defaultId,
            name: defaultAgentNameOverride ?? "Osaurus",
            description: "Configures Osaurus and delegates work to your agents",
            systemPrompt: "",
            themeId: nil,
            defaultModel: nil,
            temperature: nil,
            maxTokens: nil,
            isBuiltIn: true,
            createdAt: Date.distantPast,
            updatedAt: Date.distantPast,
            avatar: "green"
        )
    }

    // MARK: - Action Bar (upstream #3695)

    /// The Action Bar is switched off, by the flag or by a list saved empty
    /// before the flag existed.
    public var isActionBarHidden: Bool {
        chatQuickActionsHidden == true || chatQuickActions?.isEmpty == true
    }

    /// The agent's own Action Bar entries; nil while it shows the defaults.
    public var ownQuickActions: [AgentQuickAction]? {
        guard let chatQuickActions, !chatQuickActions.isEmpty else { return nil }
        return chatQuickActions
    }

    /// What the Action Bar shows: nothing when hidden, else the agent's own
    /// list, else `defaults`. Every reader goes through this.
    public func actionBarQuickActions(defaults: [AgentQuickAction]) -> [AgentQuickAction] {
        isActionBarHidden ? [] : (chatQuickActions ?? defaults)
    }

    /// Adds `incoming` after the agent's own actions, skipping any it
    /// already has. Never removes, reorders, or changes an existing one, and
    /// keeps a hidden bar hidden. Returns how many were added.
    @discardableResult
    public mutating func appendQuickActions(_ incoming: [AgentQuickAction]) -> Int {
        let hidden = isActionBarHidden
        let before = ownQuickActions
        let merged = AgentQuickAction.appending(incoming, to: before)
        let added = merged.count - (before?.count ?? 0)
        guard added > 0 else { return 0 }
        chatQuickActions = merged
        if hidden { chatQuickActionsHidden = true }
        return added
    }

    /// Merges a template or bundle import's starters (upstream #3752): the
    /// agent's own entries stay, only entries earlier installed by `source`
    /// are replaced, and a hidden bar stays hidden (Intel adaptation: upstream
    /// would turn a legacy empty list back into a visible bar).
    public mutating func mergeImportedQuickActions(_ incoming: [AgentQuickAction], from source: String) {
        let hidden = isActionBarHidden
        chatQuickActions = AgentQuickAction.mergingImported(incoming, from: source, into: ownQuickActions)
        if hidden { chatQuickActionsHidden = true }
    }

    /// Where this agent's child key sits under the master, or `nil` when the
    /// agent has no derived identity yet. Every derivation / signing site
    /// must use this (via `AgentKey.derive(masterKey:path:)`) so legacy v1
    /// and device-scoped v2 agents both re-derive the key their persisted
    /// `agentAddress` was minted from (upstream).
    public var agentKeyPath: AgentKeyPath? {
        guard let agentIndex else { return nil }
        return AgentKeyPath(index: agentIndex, deviceScope: agentDeviceScope)
    }

    /// All built-in agents
    public static var builtInAgents: [Agent] {
        [.default]
    }
}

// MARK: - Decodable Migration

extension Agent {
    /// Positive-polarity keys written by upstream builds. The Intel fork keeps
    /// its existing negative-polarity storage/API, so these are migration-only
    /// aliases and win when both forms appear in the same imported JSON.
    private enum UpstreamAbilityCodingKeys: String, CodingKey {
        case toolsEnabled
        case memoryEnabled
    }

    /// Model identifiers were written under `defaultModel` by the current
    /// Agent store, but a few upstream snapshots used the shorter `model`
    /// (and one early migration used `modelId`). Read all three so an Intel
    /// upgrade never silently falls back to the global model.
    private enum ModelMigrationCodingKeys: String, CodingKey {
        case model
        case modelId
        case selectedModel
    }

    /// Upstream's pre-rename keys for the working folder, read only.
    private enum WorkingFolderLegacyCodingKeys: String, CodingKey {
        case hostWorkspaceBookmark
        case hostWorkspacePath
    }

    /// Custom decoder that provides default values for fields added after the initial release,
    /// ensuring older persisted JSON files remain loadable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decode(String.self, forKey: .description)
        systemPrompt = try c.decode(String.self, forKey: .systemPrompt)
        themeId = try c.decodeIfPresent(UUID.self, forKey: .themeId)
        let migration = try decoder.container(keyedBy: ModelMigrationCodingKeys.self)
        let storedModel = try c.decodeIfPresent(String.self, forKey: .defaultModel)
        let migratedModel = try migration.decodeIfPresent(String.self, forKey: .model)
            ?? migration.decodeIfPresent(String.self, forKey: .modelId)
            ?? migration.decodeIfPresent(String.self, forKey: .selectedModel)
        defaultModel = [storedModel, migratedModel]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        modelLocked = try c.decodeIfPresent(Bool.self, forKey: .modelLocked)
        temperature = try c.decodeIfPresent(Float.self, forKey: .temperature)
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens)
        // A malformed block must not make the whole agent unloadable.
        generationSettings = (try? c.decodeIfPresent(AgentGenerationSettings.self, forKey: .generationSettings)) ?? nil
        chatQuickActions = try c.decodeIfPresent([AgentQuickAction].self, forKey: .chatQuickActions)
        chatQuickActionsHidden = try c.decodeIfPresent(Bool.self, forKey: .chatQuickActionsHidden)
        chatGreeting = try c.decodeIfPresent(String.self, forKey: .chatGreeting)
        chatSubtitle = try c.decodeIfPresent(String.self, forKey: .chatSubtitle)
        isBuiltIn = try c.decode(Bool.self, forKey: .isBuiltIn)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        agentIndex = try c.decodeIfPresent(UInt32.self, forKey: .agentIndex)
        agentAddress = try c.decodeIfPresent(String.self, forKey: .agentAddress)
        agentDeviceScope = try c.decodeIfPresent(String.self, forKey: .agentDeviceScope)
        autonomousExec = try c.decodeIfPresent(AutonomousExecConfig.self, forKey: .autonomousExec)
        claudeCode = try c.decodeIfPresent(ClaudeCodeAgentConfig.self, forKey: .claudeCode)
        runtime = try? c.decodeIfPresent(AgentRuntime.self, forKey: .runtime)
        pluginInstructions = try c.decodeIfPresent([String: String].self, forKey: .pluginInstructions)
        bonjourEnabled = try c.decodeIfPresent(Bool.self, forKey: .bonjourEnabled) ?? false
        toolSelectionMode = try c.decodeIfPresent(ToolSelectionMode.self, forKey: .toolSelectionMode)
        manualToolNames = try c.decodeIfPresent([String].self, forKey: .manualToolNames)
        // Upstream #2050: legacy `manualSkillNames` keys are intentionally ignored;
        // skills are universally available to custom agents.
        let upstreamAbilities = try decoder.container(keyedBy: UpstreamAbilityCodingKeys.self)
        if let toolsEnabled = try upstreamAbilities.decodeIfPresent(Bool.self, forKey: .toolsEnabled) {
            disableTools = toolsEnabled ? nil : true
        } else {
            disableTools = try c.decodeIfPresent(Bool.self, forKey: .disableTools)
        }
        if let memoryEnabled = try upstreamAbilities.decodeIfPresent(Bool.self, forKey: .memoryEnabled) {
            disableMemory = memoryEnabled ? nil : true
        } else {
            disableMemory = try c.decodeIfPresent(Bool.self, forKey: .disableMemory)
        }
        // A value from a newer build must not make the agent unloadable: read it as shared.
        memoryScope = (try? c.decodeIfPresent(AgentMemoryScope.self, forKey: .memoryScope)) ?? nil
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar)
        customAvatarFilename = try c.decodeIfPresent(String.self, forKey: .customAvatarFilename)
        autoSpeak = try c.decodeIfPresent(Bool.self, forKey: .autoSpeak)
        ttsVoice = try c.decodeIfPresent(String.self, forKey: .ttsVoice)
        settings = try c.decodeIfPresent(AgentSettings.self, forKey: .settings) ?? .defaultDisabled
        order = try c.decodeIfPresent(Int.self, forKey: .order)
        let folderLegacy = try decoder.container(keyedBy: WorkingFolderLegacyCodingKeys.self)
        workingFolderBookmark =
            try c.decodeIfPresent(Data.self, forKey: .workingFolderBookmark)
            ?? folderLegacy.decodeIfPresent(Data.self, forKey: .hostWorkspaceBookmark)
        workingFolderPath =
            try c.decodeIfPresent(String.self, forKey: .workingFolderPath)
            ?? folderLegacy.decodeIfPresent(String.self, forKey: .hostWorkspacePath)
        sourceTemplateName = try c.decodeIfPresent(String.self, forKey: .sourceTemplateName)
        sourceTemplateID = try c.decodeIfPresent(UUID.self, forKey: .sourceTemplateID)
        generatedDescription = try c.decodeIfPresent(String.self, forKey: .generatedDescription)
        generatedDescriptionPromptHash = try c.decodeIfPresent(String.self, forKey: .generatedDescriptionPromptHash)
    }
}

// MARK: - Claude Code Configuration

/// Per-agent behavior for the Claude Code harness.
///
/// Only consulted while the agent's runtime is a Claude Code harness.
public struct ClaudeCodeAgentConfig: Codable, Sendable, Equatable, Hashable {
    /// Whether Claude Code runs its own tool loop or only generates text.
    public var mode: ClaudeCodeMode
    /// Auto-approve Claude Code's file-writing built-ins.
    public var allowWrites: Bool
    /// Auto-approve Claude Code's `Bash` tool.
    public var allowShell: Bool
    /// Agent mode: attach the Osaurus tools this agent's own settings allow
    /// (`HarnessToolSurface`) over MCP (#3478). Intel default `false`, unlike
    /// upstream's `true`: the bridge now offers the whole tool surface, so it
    /// stays an explicit opt-in. They only work while the Osaurus server is up.
    public var osaurusTools: Bool
    /// Nested under `osaurusTools`: permit configuration-changing tools.
    public var allowOsaurusConfigWrites: Bool
    /// `--model` value for the Claude Code runtime: an alias (`sonnet`, `opus`,
    /// `fable`, `haiku`) or a full model id. Nil = `sonnet` (#3175). The old
    /// `claude-code/<alias>` picker ids migrate into this field.
    public var model: String?
    /// `--effort` value (`ClaudeCodeEffort`). Nil = the CLI's per-model default.
    public var effort: String?

    public init(
        mode: ClaudeCodeMode = .agent,
        allowWrites: Bool = false,
        allowShell: Bool = false,
        osaurusTools: Bool = false,
        allowOsaurusConfigWrites: Bool = false,
        model: String? = nil,
        effort: String? = nil
    ) {
        self.mode = mode
        self.allowWrites = allowWrites
        self.allowShell = allowShell
        self.osaurusTools = osaurusTools
        self.allowOsaurusConfigWrites = allowOsaurusConfigWrites
        self.model = model
        self.effort = effort
    }

    public static let `default` = ClaudeCodeAgentConfig()

    /// The `--model` value to launch with.
    public var resolvedModel: String {
        let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? ClaudeCodeModel.sonnet.rawValue : trimmed
    }

    /// The `--effort` value to launch with, or nil to leave the CLI default.
    public var resolvedEffort: ClaudeCodeEffort? {
        effort.flatMap { ClaudeCodeEffort(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
    }

    private enum CodingKeys: String, CodingKey {
        case mode, allowWrites, allowShell, osaurusTools, allowOsaurusConfigWrites, model, effort
    }

    /// Older JSON and future unknown mode values must not make its entire
    /// enclosing agent disappear from the Intel manager's best-effort load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decode(ClaudeCodeMode.self, forKey: .mode)) ?? .agent
        allowWrites = try c.decodeIfPresent(Bool.self, forKey: .allowWrites) ?? false
        allowShell = try c.decodeIfPresent(Bool.self, forKey: .allowShell) ?? false
        // The older `allowOsaurusTools` key is not read (#3478): it meant
        // "inspect/help only", and reading `true` as the new switch would
        // silently widen that grant to every tool the agent has.
        osaurusTools = try c.decodeIfPresent(Bool.self, forKey: .osaurusTools) ?? false
        allowOsaurusConfigWrites =
            try c.decodeIfPresent(Bool.self, forKey: .allowOsaurusConfigWrites) ?? false
        model = try c.decodeIfPresent(String.self, forKey: .model)
        effort = try? c.decodeIfPresent(String.self, forKey: .effort)
    }
}

// MARK: - Autonomous Exec Configuration

public struct AutonomousExecConfig: Codable, Sendable, Equatable {
    /// Whether the agent's sandbox (autonomous command execution) is on.
    /// Intel: this is an explicit opt-in. A missing config, the built-in
    /// Default agent and every agent that never turned it on keep today's
    /// behaviour (no sandbox tools). Upstream's "custom agents default ON"
    /// is deliberately not copied (docs/W_SEATBELT_SANDBOX_PLAN.md).
    public var enabled: Bool
    public var maxCommandsPerTurn: Int
    public var commandTimeout: Int
    /// Whether the agent may register its own sandbox plugins. Upstream
    /// defaults this to `true`; Intel defaults it to `false` (the sandbox
    /// only ever restricts: plugin creation is an explicit opt-in).
    public var pluginCreate: Bool
    /// Whether sandboxed commands may use the network. Upstream defaults this
    /// to `true`; Intel defaults it to `false` and only the user's explicit
    /// per-agent switch turns it on. Seatbelt cannot filter domains, so the
    /// allowlist setting is not offered. Both this switch and the shared
    /// sandbox configuration must allow the network.
    public var sandboxNetworkEnabled: Bool
    /// Whether the agent may run detached background jobs (stage 4).
    public var backgroundProcessEnabled: Bool

    public static let `default` = AutonomousExecConfig(
        enabled: false,
        maxCommandsPerTurn: 10,
        commandTimeout: 30,
        pluginCreate: false,
        sandboxNetworkEnabled: false,
        backgroundProcessEnabled: false
    )

    public init(
        enabled: Bool = false,
        maxCommandsPerTurn: Int = 10,
        commandTimeout: Int = 30,
        pluginCreate: Bool = false,
        sandboxNetworkEnabled: Bool = false,
        backgroundProcessEnabled: Bool = false
    ) {
        self.enabled = enabled
        self.maxCommandsPerTurn = maxCommandsPerTurn
        self.commandTimeout = commandTimeout
        self.pluginCreate = pluginCreate
        self.sandboxNetworkEnabled = sandboxNetworkEnabled
        self.backgroundProcessEnabled = backgroundProcessEnabled
    }

    /// Decode field-by-field with the `default` values as fallbacks.
    ///
    /// Every field here is non-optional, so the synthesized initializer fails
    /// the whole decode when any one of them is absent — and an agent JSON
    /// written by a build that predates a field (or by a differently-versioned
    /// Osaurus on another Mac) is absent exactly that way. `AgentManager`
    /// loads agents with `try?`, so the failure surfaced as an agent silently
    /// missing from the list rather than as an error: one added key on one
    /// machine made every agent vanish on the other.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AutonomousExecConfig.default
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled
        maxCommandsPerTurn =
            try c.decodeIfPresent(Int.self, forKey: .maxCommandsPerTurn) ?? fallback.maxCommandsPerTurn
        commandTimeout =
            try c.decodeIfPresent(Int.self, forKey: .commandTimeout) ?? fallback.commandTimeout
        pluginCreate = try c.decodeIfPresent(Bool.self, forKey: .pluginCreate) ?? fallback.pluginCreate
        // A missing key stays OFF on Intel; unknown upstream keys
        // (`sandboxAllowedDomains`, ...) are ignored by keyed decoding.
        sandboxNetworkEnabled =
            try c.decodeIfPresent(Bool.self, forKey: .sandboxNetworkEnabled) ?? fallback.sandboxNetworkEnabled
        backgroundProcessEnabled =
            try c.decodeIfPresent(Bool.self, forKey: .backgroundProcessEnabled)
            ?? fallback.backgroundProcessEnabled
    }
}

// Persona-as-JSON export/import was removed: the share-deeplink flow
// (`AgentInvite`) covers cross-device sharing and the in-grid Duplicate
// action covers local copies. The JSON export couldn't carry memories,
// schedules, watchers, paired remote keys, or the sandbox container, so
// keeping it would have advertised a backup story it couldn't deliver.

// MARK: - Agent Settings (Agent DB + Self-Scheduling)

/// Operating mode for the agent's self-scheduling bounds. Picking a mode writes
/// the matching field defaults from `AgentScheduleSettings.defaults(for:)`; the
/// user can still override individual fields afterwards (see spec §13).
public enum AgentScheduleMode: String, Codable, Sendable, CaseIterable {
    case ambient
    case reactive
    case project
    case manual
}

/// Host-enforced bounds on agent self-scheduling. The agent cannot exceed any
/// of these; `LocalAgentBridge.scheduleNextRun` clamps and reports back. Stored
/// as part of `Agent.settings` so the bounds are exportable config (transient
/// pause state lives separately in `scheduler.sqlite.agent_pause`, per spec §4.1).
public struct AgentScheduleSettings: Codable, Sendable, Equatable {
    /// Furthest the agent may schedule into the future, in seconds.
    public var maxHorizonSeconds: Int
    /// Minimum gap between an agent's self-scheduled runs, in seconds.
    public var minIntervalSeconds: Int
    /// Rolling 24h cap on executed self-scheduled runs.
    public var dailyRunCap: Int
    /// Minute-of-day (0..1439) when quiet hours begin. `nil` = no quiet hours.
    public var quietHoursStart: Int?
    /// Minute-of-day (0..1439) when quiet hours end. `nil` = no quiet hours.
    public var quietHoursEnd: Int?
    /// Bitmask of days the agent may self-schedule on. Sun=1, Mon=2 ... Sat=64. 127 = all days.
    public var allowedDaysMask: Int
    /// Mode preset this bounds set was derived from (UI affordance, not enforcement).
    public var mode: AgentScheduleMode

    public init(
        maxHorizonSeconds: Int,
        minIntervalSeconds: Int,
        dailyRunCap: Int,
        quietHoursStart: Int? = nil,
        quietHoursEnd: Int? = nil,
        allowedDaysMask: Int = 127,
        mode: AgentScheduleMode
    ) {
        self.maxHorizonSeconds = maxHorizonSeconds
        self.minIntervalSeconds = minIntervalSeconds
        self.dailyRunCap = dailyRunCap
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.allowedDaysMask = allowedDaysMask
        self.mode = mode
    }

    /// Defaults per spec §13 mode preset table. Picking a mode in UI writes these
    /// into `Agent.settings.schedule`; individual fields can be overridden after.
    public static func defaults(for mode: AgentScheduleMode) -> AgentScheduleSettings {
        switch mode {
        case .ambient:
            return AgentScheduleSettings(
                maxHorizonSeconds: 7 * 24 * 3600,
                minIntervalSeconds: 3600,
                dailyRunCap: 6,
                quietHoursStart: 22 * 60,
                quietHoursEnd: 7 * 60,
                allowedDaysMask: 127,
                mode: .ambient
            )
        case .reactive:
            return AgentScheduleSettings(
                maxHorizonSeconds: 24 * 3600,
                minIntervalSeconds: 5 * 60,
                dailyRunCap: 48,
                quietHoursStart: nil,
                quietHoursEnd: nil,
                allowedDaysMask: 127,
                mode: .reactive
            )
        case .project:
            return AgentScheduleSettings(
                maxHorizonSeconds: 30 * 24 * 3600,
                minIntervalSeconds: 3600,
                dailyRunCap: 4,
                quietHoursStart: 22 * 60,
                quietHoursEnd: 7 * 60,
                allowedDaysMask: 127,
                mode: .project
            )
        case .manual:
            return AgentScheduleSettings(
                maxHorizonSeconds: 7 * 24 * 3600,
                minIntervalSeconds: 15 * 60,
                dailyRunCap: 0,
                quietHoursStart: nil,
                quietHoursEnd: nil,
                allowedDaysMask: 127,
                mode: .manual
            )
        }
    }
}

/// Per-agent quota / safety limits (spec §11.3). Storage limit applies to
/// the per-agent SQLite database file; run token + USD ceilings apply
/// per `agent_runs` row and cause the dispatcher to cancel the run when
/// exceeded mid-stream.
///
/// Every field has a sentinel "off" value (`0` or `nil`) so the host can
/// honor "no limit" without a separate enabled flag, and so back-compat
/// decoding can populate this struct without forcing a value choice on
/// existing agents.
public struct AgentLimitsSettings: Codable, Sendable, Equatable {
    /// Hard cap on `db.sqlite` size in bytes. `0` disables the check.
    /// Default = 100 MB, which is generous enough that a healthy agent
    /// won't hit it but small enough that a runaway agent gets stopped
    /// before chewing the user's disk.
    public var storageBytesLimit: Int
    /// Soft warning threshold as a percentage of `storageBytesLimit`
    /// (0..100). At/above this the UI shows a "running low" warning but
    /// writes still succeed.
    public var storageWarnPercent: Int
    /// Hard token ceiling for a single run (sum of `tokens_in + tokens_out`
    /// in `agent_runs`). `nil` disables.
    public var runTokensLimit: Int?
    /// Hard USD ceiling for a single run (`cost_usd` in `agent_runs`).
    /// `nil` disables.
    public var runCostUSDLimit: Double?

    public init(
        storageBytesLimit: Int = 100 * 1024 * 1024,
        storageWarnPercent: Int = 80,
        runTokensLimit: Int? = nil,
        runCostUSDLimit: Double? = nil
    ) {
        self.storageBytesLimit = storageBytesLimit
        self.storageWarnPercent = storageWarnPercent
        self.runTokensLimit = runTokensLimit
        self.runCostUSDLimit = runCostUSDLimit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        storageBytesLimit = try c.decodeIfPresent(Int.self, forKey: .storageBytesLimit) ?? (100 * 1024 * 1024)
        storageWarnPercent = try c.decodeIfPresent(Int.self, forKey: .storageWarnPercent) ?? 80
        runTokensLimit = try c.decodeIfPresent(Int.self, forKey: .runTokensLimit)
        runCostUSDLimit = try c.decodeIfPresent(Double.self, forKey: .runCostUSDLimit)
    }

    /// Default limits used by `AgentSettings.defaultDisabled` and by any
    /// agent loaded from JSON that predates this field.
    public static var defaults: AgentLimitsSettings { AgentLimitsSettings() }
}

/// Top-level opt-in feature settings for an agent. Currently bundles the DB
/// toggle (spec §5.5), self-scheduling bounds (spec §4.1, §9, §13), and the
/// Phase 4 storage / cost limits (spec §11.3). New agent-wide opt-in
/// features should add fields here so a single migration surface stays
/// consolidated.
public struct AgentSettings: Codable, Sendable, Equatable {
    /// Per-agent SQLite database opt-in (spec §5.5.1). When false, db.* tools
    /// are stripped from the model's tool list, the onboarding prompt + schema
    /// snapshot are not injected, and the DB tabs in the detail view are hidden.
    /// The on-disk `db.sqlite` is preserved on toggle-off; "Delete agent data"
    /// is the only path that removes it.
    public var dbEnabled: Bool
    /// Exposes the native `web_search` and `search_and_extract` tools to this
    /// agent. Outbound search is opt-in on the Intel fork.
    public var webSearchEnabled: Bool
    /// Built-in Apple apps this custom agent may use (Calendar, Reminders,
    /// …). The per-app toggle is the only grant: Apple tool names never
    /// live in `manualToolNames`. Apps not yet shipped on Intel are kept but
    /// ignored (`AgentManager.effectiveAppleApps`).
    public var enabledAppleApps: Set<AppleApp>
    /// Master switch for self-scheduling (upstream): the agent may schedule its
    /// own next run (`schedule_next_run`, `cancel_next_run`) and post
    /// notifications (`notify`), within the `schedule` preset. Default off.
    public var selfSchedulingEnabled: Bool
    /// Speak Tool (upstream): the agent gets the `speak` tool to read a reply
    /// aloud when asked. Default off.
    public var speakEnabled: Bool
    /// Per-agent opt-in for the `render_chart` tool (upstream). Default off:
    /// stripped from the schema unless enabled.
    public var renderChartEnabled: Bool
    /// Per-agent opt-in for the `search_memory` recall tool (upstream).
    /// Independent of the memory switch (injection + recording); only
    /// controls mid-session recall through the tool. Default off.
    public var searchMemoryEnabled: Bool
    /// Per-agent opt-in for the `calculate` tool (upstream #3307). Default off:
    /// agents whose job involves numbers (finance, budgets, data analysis)
    /// enable it.
    public var calculatorEnabled: Bool
    /// `detect_pii` / `redact_file` in host-folder chats: per-agent opt-in
    /// (upstream #3307, "Redaction Tools"). Default off. They run the rule
    /// engine on this Mac only; nothing is sent anywhere.
    public var redactionToolsEnabled: Bool
    /// Per-agent gate for the `todo` checklist and its `complete` closer
    /// (upstream #3307). Default on.
    public var taskChecklistEnabled: Bool
    /// Per-agent gate for `clarify` (upstream #3307). Default on.
    public var clarifyEnabled: Bool
    /// Per-agent gate for `share_artifact` (upstream #3307). Default on.
    public var artifactsEnabled: Bool
    /// The agent reads and searches its working folder but never changes it
    /// (upstream 1.0 `workingFolderReadOnly`, `ReadOnlyWorkingFolder`).
    /// Default off.
    public var workingFolderReadOnly: Bool = false
    /// Approval-card behaviour for this agent's `.ask` tools (upstream #3434).
    /// Default `.useGlobal`: nothing changes until the person flips it.
    public var toolApprovalMode: AgentToolApprovalMode = .useGlobal
    /// Per-tool Auto / Ask / Deny overrides for this agent, by tool name.
    public var toolPolicies: [String: ToolPermissionPolicy] = [:]
    /// Self-scheduling bounds. Always present so the UI never has to disambiguate
    /// "schedule disabled" vs "schedule with default bounds"; `mode = .manual`
    /// (dailyRunCap = 0) is the off state.
    public var schedule: AgentScheduleSettings
    /// Storage quota + per-run cost ceilings (Phase 4).
    public var limits: AgentLimitsSettings
    /// `image` tool (upstream `imageEnabled`, `W-media-generation`): custom
    /// agents only, default off. On Intel it generates through Osaurus Cloud
    /// or Venice (billable; asks before every image).
    public var imageEnabled: Bool
    /// `video` tool (upstream `videoEnabled`): custom agents only, default off.
    public var videoEnabled: Bool
    /// Model the `image` tool uses; nil picks the first available one.
    public var imageGenerationTarget: MediaModelTarget?
    public var textToVideoTarget: MediaModelTarget?
    public var imageToVideoTarget: MediaModelTarget?
    /// Intel's form of upstream's per-agent `subagentPermissions` for the two
    /// media tools (ask by default).
    public var imagePermission: MediaToolPermission
    public var videoPermission: MediaToolPermission

    // MARK: Subagents (upstream fields, docs/SUBAGENTS_INTEL.md)

    /// Computer Use / Browser Use / AppleScript / spawn switches (custom
    /// agents only). Stored now so the subagent base can read them; each
    /// takes effect when its kind is ported.
    public var computerUseEnabled: Bool
    /// Per-agent autonomy ceiling for Computer Use and Browser Use (upstream).
    public var computerUseCeiling: AutonomyCeiling?
    /// Per-agent screen context (upstream #1610/#1763), nested under Computer
    /// Use: a frozen, text-only snapshot of what the user is doing is shared
    /// with the chat's model at the first send. Intel difference: upstream
    /// defaults this to on once Computer Use is on; Intel defaults it to OFF
    /// (owner policy: ambient capture is its own choice). The effective value
    /// is `computerUseEnabled && screenContextEnabled`
    /// (`AgentManager.effectiveScreenContextEnabled`).
    public var screenContextEnabled: Bool
    public var browserUseEnabled: Bool
    public var spawnDelegationEnabled: Bool
    public var appleScriptEnabled: Bool
    /// The model the AppleScript kind runs on (nil: the agent's own model).
    public var appleScriptModelId: String?
    public var appleScriptExecutionMode: AppleScriptExecutionMode
    public var spawnableAgentIDs: [UUID]
    public var spawnableWorkspaceAgents: [WorkspaceAgentRef]
    public var imageEditModelId: String?
    /// Per-agent permission policies keyed by capability id.
    public var subagentPermissions: SubagentPermissionDefaults
    public var subagentBudgets: SubagentBudgets
    /// Per-capability model overrides keyed by capability id.
    public var subagentModelOverrides: [String: String]

    /// Upstream: the image model id view of `imageGenerationTarget`.
    public var imageGenerationModelId: String? {
        get { imageGenerationTarget?.modelID }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            imageGenerationTarget = trimmed.flatMap { $0.isEmpty ? nil : $0 }.map {
                MediaModelTarget(backend: .local, modelID: $0)
            }
        }
    }

    public init(
        dbEnabled: Bool,
        schedule: AgentScheduleSettings,
        limits: AgentLimitsSettings = .defaults,
        webSearchEnabled: Bool = false,
        enabledAppleApps: Set<AppleApp> = [],
        selfSchedulingEnabled: Bool = false,
        speakEnabled: Bool = false,
        renderChartEnabled: Bool = false,
        searchMemoryEnabled: Bool = false,
        calculatorEnabled: Bool = false,
        redactionToolsEnabled: Bool = false,
        taskChecklistEnabled: Bool = true,
        clarifyEnabled: Bool = true,
        artifactsEnabled: Bool = true,
        imageEnabled: Bool = false,
        videoEnabled: Bool = false,
        imageGenerationTarget: MediaModelTarget? = nil,
        textToVideoTarget: MediaModelTarget? = nil,
        imageToVideoTarget: MediaModelTarget? = nil,
        imagePermission: MediaToolPermission = .ask,
        videoPermission: MediaToolPermission = .ask,
        computerUseEnabled: Bool = false,
        screenContextEnabled: Bool = false,
        browserUseEnabled: Bool = false,
        spawnDelegationEnabled: Bool = false,
        appleScriptEnabled: Bool = false,
        appleScriptModelId: String? = nil,
        appleScriptExecutionMode: AppleScriptExecutionMode = .default,
        spawnableAgentIDs: [UUID] = [],
        spawnableWorkspaceAgents: [WorkspaceAgentRef] = [],
        imageEditModelId: String? = nil,
        subagentPermissions: SubagentPermissionDefaults = SubagentPermissionDefaults(),
        subagentBudgets: SubagentBudgets = SubagentBudgets(),
        subagentModelOverrides: [String: String] = [:],
        workingFolderReadOnly: Bool = false,
        toolApprovalMode: AgentToolApprovalMode = .useGlobal,
        toolPolicies: [String: ToolPermissionPolicy] = [:]
    ) {
        self.workingFolderReadOnly = workingFolderReadOnly
        self.toolApprovalMode = toolApprovalMode
        self.toolPolicies = toolPolicies
        self.computerUseEnabled = computerUseEnabled
        self.computerUseCeiling = nil
        self.screenContextEnabled = screenContextEnabled
        self.browserUseEnabled = browserUseEnabled
        self.spawnDelegationEnabled = spawnDelegationEnabled
        self.appleScriptEnabled = appleScriptEnabled
        self.appleScriptModelId = appleScriptModelId
        self.appleScriptExecutionMode = appleScriptExecutionMode
        self.spawnableAgentIDs = spawnableAgentIDs
        self.spawnableWorkspaceAgents = spawnableWorkspaceAgents
        self.imageEditModelId = imageEditModelId
        self.subagentPermissions = subagentPermissions
        self.subagentBudgets = subagentBudgets
        self.subagentModelOverrides = subagentModelOverrides
        self.imageEnabled = imageEnabled
        self.videoEnabled = videoEnabled
        self.imageGenerationTarget = imageGenerationTarget
        self.textToVideoTarget = textToVideoTarget
        self.imageToVideoTarget = imageToVideoTarget
        self.imagePermission = imagePermission
        self.videoPermission = videoPermission
        self.renderChartEnabled = renderChartEnabled
        self.searchMemoryEnabled = searchMemoryEnabled
        self.calculatorEnabled = calculatorEnabled
        self.redactionToolsEnabled = redactionToolsEnabled
        self.taskChecklistEnabled = taskChecklistEnabled
        self.clarifyEnabled = clarifyEnabled
        self.artifactsEnabled = artifactsEnabled
        self.dbEnabled = dbEnabled
        self.webSearchEnabled = webSearchEnabled
        self.enabledAppleApps = enabledAppleApps
        self.selfSchedulingEnabled = selfSchedulingEnabled
        self.speakEnabled = speakEnabled
        self.schedule = schedule
        self.limits = limits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dbEnabled = try c.decodeIfPresent(Bool.self, forKey: .dbEnabled) ?? false
        webSearchEnabled = try c.decodeIfPresent(Bool.self, forKey: .webSearchEnabled) ?? false
        // Tolerant: unknown app names (a newer build) are dropped, not fatal.
        let rawAppleApps = (try? c.decodeIfPresent([String].self, forKey: .enabledAppleApps)) ?? []
        enabledAppleApps = Set(rawAppleApps.compactMap(AppleApp.init(rawValue:)))
        selfSchedulingEnabled = try c.decodeIfPresent(Bool.self, forKey: .selfSchedulingEnabled) ?? false
        speakEnabled = try c.decodeIfPresent(Bool.self, forKey: .speakEnabled) ?? false
        renderChartEnabled = try c.decodeIfPresent(Bool.self, forKey: .renderChartEnabled) ?? false
        searchMemoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .searchMemoryEnabled) ?? false
        // Agents written before the toggles existed: the specialist tool
        // decodes to off, the agent-loop tools keep their always-on past.
        calculatorEnabled = try c.decodeIfPresent(Bool.self, forKey: .calculatorEnabled) ?? false
        redactionToolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .redactionToolsEnabled) ?? false
        taskChecklistEnabled = try c.decodeIfPresent(Bool.self, forKey: .taskChecklistEnabled) ?? true
        clarifyEnabled = try c.decodeIfPresent(Bool.self, forKey: .clarifyEnabled) ?? true
        artifactsEnabled = try c.decodeIfPresent(Bool.self, forKey: .artifactsEnabled) ?? true
        workingFolderReadOnly = try c.decodeIfPresent(Bool.self, forKey: .workingFolderReadOnly) ?? false
        // Lenient: an unknown mode means the default, an unknown policy is dropped.
        let rawMode = try? c.decodeIfPresent(String.self, forKey: .toolApprovalMode)
        toolApprovalMode = rawMode.flatMap(AgentToolApprovalMode.init(rawValue:)) ?? .useGlobal
        let rawPolicies = try? c.decodeIfPresent([String: String].self, forKey: .toolPolicies)
        toolPolicies = rawPolicies?.compactMapValues(ToolPermissionPolicy.init(rawValue:)) ?? [:]
        imageEnabled = try c.decodeIfPresent(Bool.self, forKey: .imageEnabled) ?? false
        videoEnabled = try c.decodeIfPresent(Bool.self, forKey: .videoEnabled) ?? false
        // Tolerant: a malformed target means "choose automatically".
        imageGenerationTarget = try? c.decodeIfPresent(MediaModelTarget.self, forKey: .imageGenerationTarget)
        textToVideoTarget = try? c.decodeIfPresent(MediaModelTarget.self, forKey: .textToVideoTarget)
        imageToVideoTarget = try? c.decodeIfPresent(MediaModelTarget.self, forKey: .imageToVideoTarget)
        imagePermission = (try? c.decodeIfPresent(MediaToolPermission.self, forKey: .imagePermission)) ?? .ask
        videoPermission = (try? c.decodeIfPresent(MediaToolPermission.self, forKey: .videoPermission)) ?? .ask
        computerUseEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .computerUseEnabled)) ?? false
        computerUseCeiling = try? c.decodeIfPresent(AutonomyCeiling.self, forKey: .computerUseCeiling)
        // Absent (older file) decodes to off, unlike upstream's on.
        screenContextEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .screenContextEnabled)) ?? false
        browserUseEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .browserUseEnabled)) ?? false
        spawnDelegationEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .spawnDelegationEnabled)) ?? false
        appleScriptEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .appleScriptEnabled)) ?? false
        appleScriptModelId = try? c.decodeIfPresent(String.self, forKey: .appleScriptModelId)
        appleScriptExecutionMode =
            (try? c.decodeIfPresent(AppleScriptExecutionMode.self, forKey: .appleScriptExecutionMode)) ?? .default
        spawnableAgentIDs = (try? c.decodeIfPresent([UUID].self, forKey: .spawnableAgentIDs)) ?? []
        spawnableWorkspaceAgents =
            (try? c.decodeIfPresent([WorkspaceAgentRef].self, forKey: .spawnableWorkspaceAgents)) ?? []
        imageEditModelId = try? c.decodeIfPresent(String.self, forKey: .imageEditModelId)
        subagentPermissions =
            (try? c.decodeIfPresent(SubagentPermissionDefaults.self, forKey: .subagentPermissions))
            ?? SubagentPermissionDefaults()
        subagentBudgets = (try? c.decodeIfPresent(SubagentBudgets.self, forKey: .subagentBudgets)) ?? SubagentBudgets()
        subagentModelOverrides =
            (try? c.decodeIfPresent([String: String].self, forKey: .subagentModelOverrides)) ?? [:]
        schedule =
            try c.decodeIfPresent(AgentScheduleSettings.self, forKey: .schedule)
            ?? AgentScheduleSettings.defaults(for: .manual)
        limits = try c.decodeIfPresent(AgentLimitsSettings.self, forKey: .limits) ?? .defaults
    }

    private enum CodingKeys: String, CodingKey {
        case dbEnabled
        case webSearchEnabled
        case enabledAppleApps
        case selfSchedulingEnabled
        case speakEnabled
        case renderChartEnabled
        case searchMemoryEnabled
        case calculatorEnabled
        case redactionToolsEnabled
        case taskChecklistEnabled
        case clarifyEnabled
        case artifactsEnabled
        case workingFolderReadOnly
        case toolApprovalMode
        case toolPolicies
        case imageEnabled
        case videoEnabled
        case imageGenerationTarget
        case textToVideoTarget
        case imageToVideoTarget
        case imagePermission
        case videoPermission
        case computerUseEnabled
        case computerUseCeiling
        case screenContextEnabled
        case browserUseEnabled
        case spawnDelegationEnabled
        case appleScriptEnabled
        case appleScriptModelId
        case appleScriptExecutionMode
        case spawnableAgentIDs
        case spawnableWorkspaceAgents
        case imageEditModelId
        case subagentPermissions
        case subagentBudgets
        case subagentModelOverrides
        case schedule
        case limits
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(dbEnabled, forKey: .dbEnabled)
        try c.encode(webSearchEnabled, forKey: .webSearchEnabled)
        try c.encode(AppleApp.sorted(enabledAppleApps).map(\.rawValue), forKey: .enabledAppleApps)
        try c.encode(selfSchedulingEnabled, forKey: .selfSchedulingEnabled)
        try c.encode(speakEnabled, forKey: .speakEnabled)
        try c.encode(renderChartEnabled, forKey: .renderChartEnabled)
        try c.encode(searchMemoryEnabled, forKey: .searchMemoryEnabled)
        try c.encode(calculatorEnabled, forKey: .calculatorEnabled)
        try c.encode(redactionToolsEnabled, forKey: .redactionToolsEnabled)
        try c.encode(taskChecklistEnabled, forKey: .taskChecklistEnabled)
        try c.encode(clarifyEnabled, forKey: .clarifyEnabled)
        try c.encode(artifactsEnabled, forKey: .artifactsEnabled)
        if workingFolderReadOnly { try c.encode(workingFolderReadOnly, forKey: .workingFolderReadOnly) }
        if toolApprovalMode != .useGlobal { try c.encode(toolApprovalMode, forKey: .toolApprovalMode) }
        if !toolPolicies.isEmpty { try c.encode(toolPolicies, forKey: .toolPolicies) }
        try c.encode(imageEnabled, forKey: .imageEnabled)
        try c.encode(videoEnabled, forKey: .videoEnabled)
        try c.encodeIfPresent(imageGenerationTarget, forKey: .imageGenerationTarget)
        try c.encodeIfPresent(textToVideoTarget, forKey: .textToVideoTarget)
        try c.encodeIfPresent(imageToVideoTarget, forKey: .imageToVideoTarget)
        try c.encode(imagePermission, forKey: .imagePermission)
        try c.encode(videoPermission, forKey: .videoPermission)
        try c.encode(computerUseEnabled, forKey: .computerUseEnabled)
        try c.encodeIfPresent(computerUseCeiling, forKey: .computerUseCeiling)
        try c.encode(screenContextEnabled, forKey: .screenContextEnabled)
        try c.encode(browserUseEnabled, forKey: .browserUseEnabled)
        try c.encode(spawnDelegationEnabled, forKey: .spawnDelegationEnabled)
        try c.encode(appleScriptEnabled, forKey: .appleScriptEnabled)
        try c.encodeIfPresent(appleScriptModelId, forKey: .appleScriptModelId)
        try c.encode(appleScriptExecutionMode, forKey: .appleScriptExecutionMode)
        if !spawnableAgentIDs.isEmpty { try c.encode(spawnableAgentIDs, forKey: .spawnableAgentIDs) }
        if !spawnableWorkspaceAgents.isEmpty {
            try c.encode(spawnableWorkspaceAgents, forKey: .spawnableWorkspaceAgents)
        }
        try c.encodeIfPresent(imageEditModelId, forKey: .imageEditModelId)
        try c.encode(subagentPermissions, forKey: .subagentPermissions)
        try c.encode(subagentBudgets, forKey: .subagentBudgets)
        if !subagentModelOverrides.isEmpty {
            try c.encode(subagentModelOverrides, forKey: .subagentModelOverrides)
        }
        try c.encode(schedule, forKey: .schedule)
        try c.encode(limits, forKey: .limits)
    }

    /// Default settings for newly created agents (and for back-compat decoding of
    /// older Agent JSON files that predate this field).
    public static var defaultDisabled: AgentSettings {
        AgentSettings(
            dbEnabled: false,
            schedule: AgentScheduleSettings.defaults(for: .manual),
            limits: .defaults
        )
    }
}

/// Per-agent policy for the `image` / `video` tools: upstream's
/// `SubagentPermissionPolicy` values (Intel has no subagent configuration).
/// A remote image always asks unless the policy is Deny (upstream: billable).
public enum MediaToolPermission: String, Codable, Sendable, CaseIterable {
    case ask
    case deny
    case alwaysAllow = "always_allow"

    public var displayName: String {
        switch self {
        case .ask: return L("Ask")
        case .deny: return L("Deny")
        case .alwaysAllow: return L("Always Allow")
        }
    }
}

/// Short-lived cache for avatar-file existence probes.
///
/// The probe is a `stat` issued from SwiftUI body getters, once per row per
/// render. Entries expire after `ttl` so a file appearing or vanishing behind
/// the app's back is picked up without any explicit signal, and
/// `invalidateAll()` clears them immediately when the agent list changes —
/// the path by which avatars are actually added and removed.
public final class AvatarExistenceCache: @unchecked Sendable {
    public static let shared = AvatarExistenceCache()

    private let lock = NSLock()
    private var entries: [String: (exists: Bool, checkedAt: Date)] = [:]
    private let ttl: TimeInterval = 10

    private init() {}

    func exists(atPath path: String) -> Bool {
        let now = Date()
        lock.lock()
        if let entry = entries[path], now.timeIntervalSince(entry.checkedAt) < ttl {
            lock.unlock()
            return entry.exists
        }
        lock.unlock()

        let result = FileManager.default.fileExists(atPath: path)
        lock.lock()
        entries[path] = (result, now)
        lock.unlock()
        return result
    }

    /// Drop every entry. Called when the agent list changes.
    public func invalidateAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

// MARK: - Upstream's positive switches (Intel: `W-server-api` stage 4a)

extension Agent {
    /// Upstream stores `toolsEnabled` / `memoryEnabled`; Intel keeps the
    /// legacy negative `disableTools` / `disableMemory` keys. These read and
    /// write those keys so upstream code (`PhoneAgentEditing`) works as is.
    public var toolsEnabled: Bool {
        get { disableTools != true }
        set { disableTools = newValue ? nil : true }
    }

    public var memoryEnabled: Bool {
        get { disableMemory != true }
        set { disableMemory = newValue ? nil : true }
    }
}

