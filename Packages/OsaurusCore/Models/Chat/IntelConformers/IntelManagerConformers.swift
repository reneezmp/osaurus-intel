//
//  IntelManagerConformers.swift
//  OsaurusCore
//
//  M10.5 Phase A: Intel-lite manager conformers — concretized.
//  All types use concrete types, no protocol existentials.
//  Protocol conformances dropped — ChatView accesses these directly by type name.
//

#if OSAURUS_INTEL

import Combine
import Foundation
import LocalAuthentication

// MARK: - AgentManager

/// Public like upstream's `AgentManager` so the App target's menus can list
/// agents (`W-app-menus`).
public final class AgentManager: ObservableObject, @unchecked Sendable {
    public static let shared = AgentManager()

    private var defaultModel = "deepseek-v4-pro"
    private let capabilityRevisionLock = NSLock()
    private var capabilityRevision: UInt64 = 0

    /// Monotonic runtime-generation token used by the Intel session capability
    /// cache. A changed agent/configuration record must invalidate the tool
    /// snapshot captured by an already-open chat.
    func currentCapabilityRevision() -> UInt64 {
        capabilityRevisionLock.lock()
        defer { capabilityRevisionLock.unlock() }
        return capabilityRevision
    }

    func bumpCapabilityRevision() {
        capabilityRevisionLock.lock()
        capabilityRevision &+= 1
        capabilityRevisionLock.unlock()
    }

    /// Intel keeps Knowledge grants in a small sidecar until the Intel Agent
    /// model grows the upstream AgentSettings fields. The sidecar is scoped by
    /// agent UUID, survives relaunch, and contains only opt-in/grant metadata.
    private struct IntelKnowledgeGrantRecord: Codable, Sendable {
        var enabled: Bool = false
        var collectionIds: [UUID] = []
    }

    /// The grant ledger drives both runtime admission and the Knowledge
    /// management UI. Keep it published: collection cards and the detail
    /// sheet derive their switch state from this manager rather than keeping
    /// a duplicate local grant cache.
    @Published private var knowledgeGrants: [UUID: IntelKnowledgeGrantRecord] = [:]

    struct AgentInfo: Identifiable, Sendable {
        let id: UUID
        let name: String
        let isBuiltIn: Bool = true
        let autoSpeak: Bool? = false
        var ttsVoice: String? { nil }
    }

    @Published var activeAgentId: UUID = Agent.defaultId
    // Real agent list: the built-in Default first, then any custom
    // agents persisted as JSON under `OsaurusPaths.agents()`. M11 Phase
    // 11.A.4 click-through (Renée 2026-06-02) found that creating an
    // agent didn't surface a card because `add` was a no-op and this
    // array was a single throwaway. Now backed by real on-disk
    // persistence (same pattern as SlashCommandStore / SkillStore).
    @Published public internal(set) var agents: [Agent] = [Agent.default] {
        didSet {
            // Avatars are added and removed alongside agent edits, so this is
            // the moment the cached existence probes can become wrong.
            AvatarExistenceCache.shared.invalidateAll()
            Self.refreshAgentNameCache(agents)
            syncIdentityRegistry()
        }
    }

    /// Mirror the current agents' crypto addresses / key indices into the
    /// thread-safe `AgentIdentityRegistry` so the off-main `APIKeyValidator`
    /// builder can accept agent-scoped tokens (upstream; `W-server-api`).
    private func syncIdentityRegistry() {
        var addresses: Set<String> = []
        var indices: Set<UInt32> = []
        var addressByAgentId: [UUID: String] = [:]
        for agent in agents {
            if let addr = agent.agentAddress {
                addresses.insert(addr)
                addressByAgentId[agent.id] = addr
            }
            if let idx = agent.agentIndex { indices.insert(idx) }
        }
        AgentIdentityRegistry.shared.update(
            addresses: addresses,
            indices: indices,
            addressByAgentId: addressByAgentId
        )
        // The set of accepted agent audiences changed; let the live server
        // rebuild its validator so keys for new agents validate immediately.
        APIKeyValidatorEpoch.shared.bump()
    }

    // MARK: - Nonisolated name lookup (activity log attribution)

    /// `id -> name` mirror readable off the main actor. The Insights
    /// emitters run on detached producer tasks and need a display name for
    /// the agent that drove a request without hopping to main.
    /// (Upstream #2964, verbatim.)
    private nonisolated(unsafe) static var agentNameCache: [UUID: String] = [:]
    private nonisolated static let agentNameLock = NSLock()

    private nonisolated static func refreshAgentNameCache(_ agents: [Agent]) {
        let snapshot = Dictionary(agents.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        agentNameLock.lock()
        agentNameCache = snapshot
        agentNameLock.unlock()
    }

    /// Display name for an agent id, or nil when unknown. Safe from any thread.
    nonisolated static func agentDisplayName(for id: UUID) -> String? {
        agentNameLock.lock()
        defer { agentNameLock.unlock() }
        return agentNameCache[id]
    }

    private static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private static let isoDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Agents whose private database crossed its storage soft-warning
    /// threshold (driven by `.agentStorageWarn` from `AgentDatabase`). Read by
    /// the Database tab for an "approaching quota" badge. Sticky until the
    /// agent's data is deleted.
    @Published private(set) var storageWarningAgentIds: Set<UUID> = []
    /// Last toast per agent; one per 24 h so repeated writes don't spam.
    private var lastStorageWarningAt: [UUID: Date] = [:]
    private static let storageWarningCooldown: TimeInterval = 24 * 60 * 60

    /// `UserDefaults` key for the persisted snapshot of every dynamic tool name
    /// the registry has ever reported via `.toolsListChanged` (upstream's key).
    /// Tells brand-new tools apart from ones the user explicitly disabled.
    static let knownToolNamesKey = "AgentManager.knownToolNames.v1"

    /// True when no tool snapshot was stored at launch, so this session creates
    /// it. Intel divergence from upstream (W-tool-list-growth): during that
    /// session the snapshot only collects names and no agent grows, because
    /// plugins register in waves and a partial first snapshot would make the
    /// later waves look new and re-enable tools the user switched off. Growth
    /// starts from the next launch.
    private let snapshotCreatedThisSession: Bool =
        UserDefaults.standard.array(forKey: AgentManager.knownToolNamesKey) == nil

    private init() {
        reload()
        loadKnowledgeGrants()
        // Not inline (upstream #3175): the migration's saves notify observers
        // that read `AgentManager.shared`, which is still initializing here.
        Task { @MainActor [weak self] in
            self?.migrateClaudeCodeModelsToHarness()
            self?.reassignDuplicateAddressesInBackground()
        }
        // Auto-grow seeded tool lists when new tools register (upstream
        // #966 / #2647; W-tool-list-growth). Only names new relative to the
        // persisted registry snapshot are grown, so a tool the user switched
        // off never comes back; the first observation just seeds the snapshot.
        NotificationCenter.default.addObserver(
            forName: .toolsListChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.growNewlyDiscoveredCapabilities(
                    live: Set(ToolRegistry.shared.listDynamicTools().map(\.name)),
                    key: Self.knownToolNamesKey,
                    defaults: .standard,
                    snapshotCreatedThisSession: self.snapshotCreatedThisSession,
                    grow: self.growEnabledToolNames
                )
            }
        }
        // The database layer edge-triggers from its own queue; copy the
        // payload into primitives before hopping to the main actor.
        NotificationCenter.default.addObserver(
            forName: .agentStorageWarn,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo, let agentId = info["agentId"] as? UUID else { return }
            let percent = (info["percent"] as? Int) ?? 0
            let usedBytes = (info["usedBytes"] as? Int) ?? 0
            let limitBytes = (info["limitBytes"] as? Int) ?? 0
            Task { @MainActor in
                self?.handleStorageWarning(
                    agentId: agentId, percent: percent, usedBytes: usedBytes, limitBytes: limitBytes)
            }
        }
    }

    @MainActor
    private func handleStorageWarning(agentId: UUID, percent: Int, usedBytes: Int, limitBytes: Int) {
        storageWarningAgentIds.insert(agentId)
        let now = Date()
        if let last = lastStorageWarningAt[agentId], now.timeIntervalSince(last) < Self.storageWarningCooldown {
            return
        }
        lastStorageWarningAt[agentId] = now
        let name = agent(for: agentId)?.name ?? L("Agent")
        let message = String(
            format: L("%@ has used %lld%% of its database storage (%.1f / %.1f MB)."),
            name, percent, Double(usedBytes) / 1_048_576.0, Double(limitBytes) / 1_048_576.0)
        _ = ToastManager.shared.warning(
            String(format: L("Database %lld%% full"), percent), message: message)
    }

    /// Delete Data wipes the database, so the quota badge no longer applies.
    @MainActor
    func clearStorageWarning(for agentId: UUID) {
        storageWarningAgentIds.remove(agentId)
        lastStorageWarningAt.removeValue(forKey: agentId)
    }

    /// Re-read custom agents from disk and rebuild `agents` (Default
    /// always pinned first). Triggers the `@Published` so the grid +
    /// pickers refresh.
    func reload() {
        // Keep `Agent.default`'s in-memory display name synchronized before
        // rebuilding the published built-in record.
        _ = DefaultAgentConfigurationStore.load()
        let dir = OsaurusPaths.agents()
        OsaurusPaths.ensureExistsSilent(dir)
        var custom: [Agent] = []
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) {
            for url in files where url.pathExtension == "json" {
                if let data = try? Data(contentsOf: url),
                    let agent = try? Self.isoDecoder.decode(Agent.self, from: data)
                {
                    custom.append(agent)
                }
            }
        }
        custom = Self.sortedForDisplay(custom)
        resetLegacyDatabaseFlagsIfNeeded(&custom)
        agents = [Agent.default] + custom
    }

    /// Upstream `AgentStore.sortedForDisplay` for custom agents: agents the
    /// user ordered (drag in the chat navigator) first, by `order`; the rest
    /// alphabetically. Intel used creation date before the navigator landed
    /// (2026-10-01); upstream's rule replaces it.
    nonisolated static func sortedForDisplay(_ custom: [Agent]) -> [Agent] {
        custom.sorted { a, b in
            switch (a.order, b.order) {
            case let (lhs?, rhs?) where lhs != rhs:
                return lhs < rhs
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }

    /// Assign sequential `order` values (0...N-1) to custom agents in the
    /// given sequence and refresh once. Built-ins and duplicate IDs are
    /// ignored; omitted custom agents keep their relative position after the
    /// requested IDs. Upstream `AgentManager.reorder(orderedIds:)`.
    func reorder(orderedIds: [UUID]) {
        let customAgents = agents.filter { !$0.isBuiltIn && $0.id != Agent.defaultId }
        var customById: [UUID: Agent] = [:]
        for agent in customAgents where customById[agent.id] == nil {
            customById[agent.id] = agent
        }
        var seen = Set<UUID>()
        var normalized: [Agent] = []
        for id in orderedIds {
            guard let agent = customById[id], seen.insert(id).inserted else { continue }
            normalized.append(agent)
        }
        for agent in customAgents where seen.insert(agent.id).inserted {
            normalized.append(agent)
        }
        for (index, var agent) in normalized.enumerated() where agent.order != index {
            agent.order = index
            persist(agent)
        }
        reload()
    }

    /// Marker (in the agents folder, so it is scoped to the storage root and
    /// moves with the data) recording that the one-time database-flag reset
    /// has run.
    static func databaseFlagResetMarker() -> URL {
        OsaurusPaths.agents().appendingPathComponent(".intel-agent-database-flag-reset-v1")
    }

    /// Before the Intel agent database existed, `dbEnabled` could be saved as
    /// true (upstream imports, earlier UI) while the tools were stubbed. That
    /// silently made `BackgroundTaskManager` record hidden run history. Clear
    /// every such flag once so database tools stay off until the user turns
    /// the ability on. Runs before the first publish of `agents`.
    private func resetLegacyDatabaseFlagsIfNeeded(_ custom: inout [Agent]) {
        let marker = Self.databaseFlagResetMarker()
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        var changed = false
        for index in custom.indices where custom[index].settings.dbEnabled {
            custom[index].settings.dbEnabled = false
            persist(custom[index])
            changed = true
        }
        try? Data("reset legacy dbEnabled flags\n".utf8).write(to: marker, options: [.atomic])
        if changed { bumpCapabilityRevision() }
    }

    private func persist(_ agent: Agent) {
        guard agent.id != Agent.defaultId else { return }  // Default is built-in, never written
        let dir = OsaurusPaths.agents()
        OsaurusPaths.ensureExistsSilent(dir)
        let url = dir.appendingPathComponent("\(agent.id.uuidString).json")
        guard var data = try? Self.iso.encode(agent) else { return }
        if let existing = try? Data(contentsOf: url) {
            data = Self.preservingUnknownFields(encoded: data, existing: existing)
        }
        try? data.write(to: url, options: [.atomic])
    }

    /// Keep the fields of an agent file that Intel's `Agent` model does not
    /// know (an agent created or edited by upstream Osaurus: avatar, greeting,
    /// theme, subagent settings, …). Intel's encoder would otherwise drop them
    /// on every save; on 2026-10-07 that stripped about 30 fields from real
    /// agents (docs/TEST_STORAGE_SAFETY.md).
    ///
    /// "Unknown" means present in the file but absent after Intel decodes and
    /// re-encodes it, so a field Intel knows and deliberately clears stays
    /// cleared. If the file can't be decoded, `encoded` is returned as is.
    static func preservingUnknownFields(encoded: Data, existing: Data) -> Data {
        guard
            let existingObject = (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any],
            let decoded = try? isoDecoder.decode(Agent.self, from: existing),
            let roundTripData = try? iso.encode(decoded),
            let roundTrip = (try? JSONSerialization.jsonObject(with: roundTripData)) as? [String: Any],
            var updated = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any]
        else { return encoded }
        var unknown = unknownFields(in: existingObject, comparedTo: roundTrip)
        // Upstream's positive switches are migration-only aliases that win over
        // the negative keys on decode: keeping one from the old file would undo
        // the switch the user just flipped.
        unknown.removeValue(forKey: "toolsEnabled")
        unknown.removeValue(forKey: "memoryEnabled")
        guard !unknown.isEmpty else { return encoded }
        merge(unknown, into: &updated)
        return (try? JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted, .sortedKeys]))
            ?? encoded
    }

    private static func unknownFields(in file: [String: Any], comparedTo known: [String: Any]) -> [String: Any] {
        var unknown: [String: Any] = [:]
        for (key, value) in file {
            guard let knownValue = known[key] else {
                unknown[key] = value
                continue
            }
            if let nested = value as? [String: Any], let knownNested = knownValue as? [String: Any] {
                let nestedUnknown = unknownFields(in: nested, comparedTo: knownNested)
                if !nestedUnknown.isEmpty { unknown[key] = nestedUnknown }
            }
        }
        return unknown
    }

    private static func merge(_ unknown: [String: Any], into object: inout [String: Any]) {
        for (key, value) in unknown {
            if var nested = object[key] as? [String: Any], let unknownNested = value as? [String: Any] {
                merge(unknownNested, into: &nested)
                object[key] = nested
            } else if object[key] == nil {
                object[key] = value
            }
        }
    }

    func agent(for id: UUID) -> Agent? {
        agents.first { $0.id == id }
    }

    func agent(byAddress address: String) -> Agent? {
        let lower = address.lowercased()
        return agents.first { $0.agentAddress?.lowercased() == lower }
    }

    /// Upstream: a UUID must name an existing agent; anything else is
    /// looked up as an agent address. (Intel used to accept any UUID and
    /// look names up, which let `/agents/{id}/dispatch` start a run for an
    /// agent that doesn't exist.)
    func resolveAgentId(_ identifier: String) -> UUID? {
        if let uuid = UUID(uuidString: identifier) {
            return agents.contains(where: { $0.id == uuid }) ? uuid : nil
        }
        return agent(byAddress: identifier)?.id
    }

    func agentsList() -> [Agent] { agents }

    func refresh() { reload() }

    // MARK: - Knowledge grants

    /// Effective Knowledge scope for tool execution. The Default agent keeps
    /// Intel's current restricted behavior and cannot receive Knowledge
    /// grants. Custom agents must opt in and are filtered to enabled
    /// collections by the Knowledge manager at execution time.
    @MainActor
    func effectiveKnowledgeCollections(for agentId: UUID) -> [KnowledgeCollection] {
        guard agentId != Agent.defaultId,
            let grant = knowledgeGrants[agentId], grant.enabled,
            !grant.collectionIds.isEmpty
        else { return [] }
        return KnowledgeManager.shared.enabledCollections(withIds: grant.collectionIds)
    }

    @MainActor
    func knowledgeEnabled(for agentId: UUID) -> Bool {
        agentId != Agent.defaultId && knowledgeGrants[agentId]?.enabled == true
    }

    @MainActor
    func knowledgeCollectionIds(for agentId: UUID) -> [UUID] {
        guard agentId != Agent.defaultId else { return [] }
        return knowledgeGrants[agentId]?.collectionIds ?? []
    }

    /// Persist the complete grant boundary as one atomic update. Empty grants
    /// automatically disable the feature so the model cannot see Knowledge
    /// tools without at least one reachable collection.
    @MainActor
    func updateKnowledgeSettings(
        enabled: Bool,
        collectionIds: [UUID],
        for agentId: UUID
    ) {
        guard agentId != Agent.defaultId else { return }
        var seen = Set<UUID>()
        let ids = collectionIds.filter { seen.insert($0).inserted }
        knowledgeGrants[agentId] = IntelKnowledgeGrantRecord(
            enabled: enabled && !ids.isEmpty,
            collectionIds: ids
        )
        persistKnowledgeGrants()
        bumpCapabilityRevision()
        NotificationCenter.default.post(name: .agentUpdated, object: agentId)
    }

    private func loadKnowledgeGrants() {
        guard let data = try? Data(contentsOf: OsaurusPaths.knowledgeAgentGrantsFile()),
            let decoded = try? JSONDecoder().decode(
                [UUID: IntelKnowledgeGrantRecord].self,
                from: data
            )
        else { return }
        knowledgeGrants = decoded
    }

    private func persistKnowledgeGrants() {
        let url = OsaurusPaths.knowledgeAgentGrantsFile()
        OsaurusPaths.ensureExistsSilent(url.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(knowledgeGrants) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    func setActiveAgent(_ id: UUID) { activeAgentId = id }

    /// The agent brand-new chats open with (upstream #2936). The Orchestrator
    /// unless `new_chat_agent` was applied through `osaurus_config`; an
    /// agent that no longer exists falls back to the Orchestrator. Separate
    /// from `activeAgentId` (the agent the foreground window is browsing), so
    /// opening a custom agent's chat never re-targets the next new chat.
    var newChatAgentId: UUID {
        Self.resolveNewChatAgentId(
            configured: DefaultAgentConfigurationStore.load().newChatAgentId,
            existingAgentIds: agents.map(\.id))
    }

    /// Sets which agent new chats open with (upstream `setNewChatAgent`, used by
    /// the declarative config applier). Intel stores `nil` for the
    /// Orchestrator so the setting survives its id being re-derived.
    func setNewChatAgent(_ id: UUID) {
        var config = DefaultAgentConfigurationStore.load()
        config.newChatAgentId = id == Agent.defaultId ? nil : id
        DefaultAgentConfigurationStore.save(config)
    }

    static func resolveNewChatAgentId(configured: UUID?, existingAgentIds: [UUID]) -> UUID {
        guard let configured, existingAgentIds.contains(configured) else { return Agent.defaultId }
        return configured
    }

    /// A new, unsaved custom agent record (upstream; onboarding's "Create
    /// your Dino" step sets more fields before `add`). Intel has no
    /// sandbox, so upstream's `autonomousExec` default is omitted.
    static func newCustomAgentRecord(
        name: String,
        description: String = "",
        systemPrompt: String = "",
        themeId: UUID? = nil,
        defaultModel: String? = nil,
        temperature: Float? = nil,
        maxTokens: Int? = nil,
        now: Date = Date()
    ) -> Agent {
        Agent(
            id: UUID(),
            name: name,
            description: description,
            systemPrompt: systemPrompt,
            themeId: themeId,
            defaultModel: defaultModel,
            temperature: temperature,
            maxTokens: maxTokens,
            isBuiltIn: false,
            createdAt: now,
            updatedAt: now
        )
    }

    /// Upstream's `create` (declarative config applier): a new custom agent with
    /// the normal seed, saved. Unlike `createFromPhone` it leaves the
    /// capability switches at their defaults; the document sets them next.
    @discardableResult
    func create(
        name: String,
        description: String = "",
        systemPrompt: String = "",
        themeId: UUID? = nil,
        defaultModel: String? = nil,
        temperature: Float? = nil,
        maxTokens: Int? = nil
    ) -> Agent {
        let agent = Self.newCustomAgentRecord(
            name: name,
            description: AgentDescriptionPolicy.normalized(description),
            systemPrompt: systemPrompt,
            themeId: themeId,
            defaultModel: defaultModel,
            temperature: temperature,
            maxTokens: maxTokens
        )
        add(agent)
        return agent
    }

    /// The model a new agent inherits when none is given: the Orchestrator's
    /// current model, falling back to the chat default (upstream).
    func orchestratorModelForNewAgents() -> String? {
        let model = DefaultAgentConfigurationStore.load().defaultModel
            ?? ChatConfigurationStore.load().defaultModel
        let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Creates an agent from the paired phone or the API (`POST /agents`,
    /// upstream): every capability starts off (tools, memory, web search,
    /// the sandbox); each is a deliberate switch afterwards.
    func createFromPhone(
        name: String,
        description: String = "",
        systemPrompt: String = "",
        defaultModel: String? = nil
    ) -> Agent {
        let now = Date()
        var agent = Agent(
            id: UUID(),
            name: name,
            description: AgentDescriptionPolicy.normalized(description),
            systemPrompt: systemPrompt,
            defaultModel: defaultModel,
            isBuiltIn: false,
            createdAt: now,
            updatedAt: now
        )
        agent.toolsEnabled = false
        agent.memoryEnabled = false
        agent.autonomousExec = AutonomousExecConfig(enabled: false)
        agent.settings.webSearchEnabled = false
        // (Upstream also turns off screen context, which Intel doesn't have.)
        add(agent)
        return agent
    }

    func add(_ agent: Agent) {
        persist(agent)
        reload()
        bumpCapabilityRevision()
        // Upstream (#3172) flags every new custom agent for first-run setup in
        // its `registerInDefaultSpawnPool`, the one hook all creation paths
        // call. `spawn_agent` refuses a flagged agent whose readiness check
        // finds a blocker (`SpawnAgentTool.setupRefusal`). Intel never adds the
        // agent to a spawn pool here: the Orchestrator's pool is Gate 4.
        if !agent.isBuiltIn {
            // Intel's manager is not main-actor isolated; the store is. A spawn
            // in the same turn also hops to the main actor, behind this task.
            let agentID = agent.id
            Task { @MainActor in SetupStateStore.shared.markNeedsSetup(agentID) }
        }
        // Notify subscribers (e.g. PluginManager) so plugins get an
        // initial config / tunnel-URL push for the new agent without
        // needing to wait for the next plugin force-reload.
        NotificationCenter.default.post(
            name: .agentAdded,
            object: nil,
            userInfo: ["agentId": agent.id]
        )
        let id = agent.id
        Task { @MainActor in AgentDescriptionBackfill.shared.scheduleIfNeeded(id) }
    }

    func update(_ agent: Agent) {
        if agent.id == Agent.defaultId {
            var configuration = DefaultAgentConfigurationStore.load()
            configuration.displayName = agent.name
            configuration.systemPrompt = agent.systemPrompt
            configuration.defaultModel = agent.defaultModel
            configuration.temperature = agent.temperature
            configuration.maxTokens = agent.maxTokens
            updateDefaultAgentConfiguration(configuration)
            return
        }
        let wasReadOnly = self.agent(for: agent.id)?.settings.workingFolderReadOnly == true
        let previousModel = self.agent(for: agent.id)?.defaultModel
        persist(agent)
        reload()
        if agent.defaultModel != previousModel {
            reconcileReasoningWithModel(for: agent.id)
        }
        if agent.settings.workingFolderReadOnly, !wasReadOnly {
            let id = agent.id
            Task { await HarnessSessionManager.shared.closeSessions(agentId: id) }
        }
        bumpCapabilityRevision()
        NotificationCenter.default.post(name: .agentUpdated, object: agent.id)
        // W-seatbelt-sandbox stage 4: switching the sandbox or Background
        // Processes off stops the agent's running background jobs.
        SandboxToolGate.enforcePolicy(afterUpdating: agent.id)
        // Opt-in description backfill (no-op unless the Settings switch is on).
        let id = agent.id
        Task { @MainActor in AgentDescriptionBackfill.shared.scheduleIfNeeded(id) }
    }

    /// Set or clear a custom agent's default working folder (upstream #25).
    func setWorkingFolder(path: String?, for agentId: UUID) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        agent.workingFolderPath = (trimmed?.isEmpty ?? true) ? nil : trimmed
        agent.workingFolderBookmark = nil
        update(agent)
    }

    /// Replace a custom agent's saved Thinking / effort (upstream #3707: the
    /// chat picker's "Make default for <agent>"). The two fields replace each
    /// other; the built-in agent has no saved reasoning.
    func updateReasoning(enableThinking: Bool?, effort: String?, for agentId: UUID) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        var settings = agent.generationSettings ?? AgentGenerationSettings()
        settings.enableThinking = enableThinking
        settings.reasoningEffort = effort
        agent.generationSettings = settings.isEmpty ? nil : settings
        update(agent)
    }

    /// Carry this agent's saved Thinking/effort over to the model it now uses
    /// (upstream #3707). Off is translated into the new model's vocabulary;
    /// anything else the model does not offer goes back to Inherit, with a
    /// toast naming it. Exact matches are kept.
    func reconcileReasoningWithModel(for agentId: UUID) {
        guard let agent = agent(for: agentId), !agent.isBuiltIn,
            let settings = agent.generationSettings, settings.hasReasoningOverride,
            let model = effectiveModel(for: agent)
        else { return }
        let translation = AgentGenerationReasoningChoices.resolve(modelID: model).translate(settings)
        guard translation.isChanged else { return }
        var updated = agent
        var next = settings
        next.enableThinking = translation.settings.enableThinking
        next.reasoningEffort = translation.settings.reasoningEffort
        updated.generationSettings = next.isEmpty ? nil : next
        persist(updated)
        reload()
        NotificationCenter.default.post(name: .agentUpdated, object: agentId)
        if let notice = translation.clearedNotice(agentName: agent.name, modelName: model) {
            Task { @MainActor in
                _ = ToastManager.shared.warning(notice.title, message: notice.message)
            }
        }
    }

    /// Selected-agent Claude Code settings, with a safe fallback for agents
    /// saved before this configuration existed.
    func effectiveClaudeCodeConfig(for agentId: UUID) -> ClaudeCodeAgentConfig {
        if agentId == Agent.defaultId {
            return DefaultAgentConfigurationStore.load().claudeCode ?? .default
        }
        return agent(for: agentId)?.claudeCode ?? .default
    }

    /// Mutate and persist the complete agent record so unrelated per-agent
    /// settings survive an Agent Settings save.
    func updateClaudeCodeConfig(_ config: ClaudeCodeAgentConfig, for agentId: UUID) {
        if agentId == Agent.defaultId {
            var configuration = DefaultAgentConfigurationStore.load()
            guard configuration.claudeCode != config else { return }
            configuration.claudeCode = config
            _ = updateDefaultAgentConfiguration(configuration)
            return
        }
        guard var agent = agent(for: agentId) else { return }
        agent.claudeCode = config
        update(agent)
    }

    /// The copy "Duplicate" saves (upstream #2647 `duplicateRecord`; on Intel the
    /// UI called an inline `Agent(...)` that dropped capability configuration, so
    /// a MANUAL agent's copy came back AUTO with every tool and default grants).
    /// Capability configuration is part of what duplicate means. Intel's names for
    /// the tool/memory switches are `disableTools` / `disableMemory`. Not copied:
    /// identity (id, address, index), order, working folder bookmark, custom
    /// avatar file, Bonjour flag.
    // MARK: Tool approvals (upstream #3434)

    /// Sets a custom agent's Tool Approvals. The Default agent and the
    /// built-ins have no per-agent setting, so this refuses them.
    @discardableResult
    func updateToolApprovalMode(for agentId: UUID, mode: AgentToolApprovalMode) -> Bool {
        guard var agent = agent(for: agentId), !agent.isBuiltIn, agentId != Agent.defaultId else { return false }
        guard agent.settings.toolApprovalMode != mode else { return true }
        agent.settings.toolApprovalMode = mode
        update(agent)
        return true
    }

    /// Sets (or, with nil, clears) this agent's policy for one tool.
    @discardableResult
    func updateToolPolicy(for agentId: UUID, tool: String, policy: ToolPermissionPolicy?) -> Bool {
        guard var agent = agent(for: agentId), !agent.isBuiltIn, agentId != Agent.defaultId, !tool.isEmpty else {
            return false
        }
        guard agent.settings.toolPolicies[tool] != policy else { return true }
        agent.settings.toolPolicies[tool] = policy
        update(agent)
        return true
    }

    @discardableResult
    func resetToolPolicies(for agentId: UUID) -> Bool {
        guard var agent = agent(for: agentId), !agent.isBuiltIn, agentId != Agent.defaultId else { return false }
        guard !agent.settings.toolPolicies.isEmpty else { return true }
        agent.settings.toolPolicies = [:]
        update(agent)
        return true
    }

    static func duplicateRecord(from agent: Agent, name: String, now: Date = Date()) -> Agent {
        Agent(
            id: UUID(),
            name: name,
            description: agent.description,
            systemPrompt: agent.systemPrompt,
            themeId: agent.themeId,
            defaultModel: agent.defaultModel,
            modelLocked: agent.modelLocked,
            temperature: agent.temperature,
            maxTokens: agent.maxTokens,
            generationSettings: agent.generationSettings,
            chatQuickActions: agent.chatQuickActions,
            chatQuickActionsHidden: agent.chatQuickActionsHidden,
            chatGreeting: agent.chatGreeting,
            chatSubtitle: agent.chatSubtitle,
            isBuiltIn: false,
            createdAt: now,
            updatedAt: now,
            autonomousExec: agent.autonomousExec,
            claudeCode: agent.claudeCode,
            runtime: agent.runtime,
            pluginInstructions: agent.pluginInstructions,
            toolSelectionMode: agent.toolSelectionMode,
            manualToolNames: agent.manualToolNames,
            disableTools: agent.disableTools,
            disableMemory: agent.disableMemory,
            memoryScope: agent.memoryScope,
            avatar: agent.avatar,
            autoSpeak: agent.autoSpeak,
            ttsVoice: agent.ttsVoice,
            settings: {
                // A copy starts at the default approvals: Never Ask and Auto
                // grants were given to the original, not to whoever Duplicate
                // creates (Intel safety rule, #3434).
                var settings = agent.settings
                settings.toolApprovalMode = .useGlobal
                settings.toolPolicies = [:]
                return settings
            }(),
            sourceTemplateName: agent.sourceTemplateName,
            sourceTemplateID: agent.sourceTemplateID,
            generatedDescription: agent.generatedDescription,
            generatedDescriptionPromptHash: agent.generatedDescriptionPromptHash
        )
    }

    func delete(id: UUID) async -> AgentDeleteResult {
        // The Default agent is mandatory and cannot be deleted (matches
        // upstream). Return `deleted: false` so the UI keeps the card.
        guard id != Agent.defaultId else {
            return AgentDeleteResult(deleted: false)
        }
        // Mirror upstream AgentStore.delete: every per-agent artefact goes.
        // Each cleanup is best-effort so one missing store (never opened)
        // can't block deletion.
        if let avatar = agent(for: id)?.customAvatarURL {
            try? FileManager.default.removeItem(at: avatar)
        }
        // Queued ledger writes land first, then the delete removes them.
        await MainActor.run { TaskStore.shared.flush() }
        try? SchedulerDatabase.shared.deleteAllForAgent(id)
        await MainActor.run { TaskStore.shared.forgetAgent(id) }
        try? AgentDatabaseStore.shared.deleteOnDisk(for: id)
        // Drop the bridge's cached handle/queue so a later agent with the
        // same id can't re-attach to a stale connection.
        LocalAgentBridge.shared.forget(agentId: id)
        // Tear down plugin state FIRST and wait for it to finish (upstream).
        // Plugins deregister webhooks inside `on_config_changed(tunnel_url="")`
        // and read their per-agent config (e.g. Telegram's `bot_token`)
        // while doing so — the secrets must still exist at that point.
        await PluginManager.shared.tearDownPluginsForRemovedAgent(agentId: id)
        // Sweep every plugin's per-agent secrets for this agent (`config_set`
        // values, per-agent keys) so they don't sit in Keychain Access
        // forever. Done only AFTER plugin teardown completed (see above).
        ToolSecretsKeychain.deleteAllSecrets(forAgent: id)
        // W-seatbelt-sandbox: this agent's sandbox plugin record and running
        // background jobs go with it (upstream `SandboxAgentProvisioner.unprovision`
        // calls `removeAgentState`). Strictly this agent's.
        await SandboxBackgroundJobs.shared.stopAll(
            agentName: SandboxToolRegistrar.hostAgentName(for: id.uuidString))
        _ = await SandboxPluginManager.shared.removeAgentState(for: id.uuidString)
        // Upstream #2355: delete the agent's chat sessions and accumulated
        // memory. Agent UUIDs are never reused, so without this its sessions,
        // pinned facts, episodes and raw transcripts (embeddings are columns
        // of those rows on Intel) would sit on disk with no UI that can reach
        // them. Strictly this agent's rows; shared/other agents' data and
        // `project-<uuid>` namespaces are untouched. The user confirmed the
        // delete in the "Delete Agent" alert, which names this.
        await ChatSessionsManager.shared.deleteAll(for: id)
        let agentScope = id.uuidString
        await Task.detached(priority: .userInitiated) {
            let db = MemoryDatabase.shared
            if !db.isOpen { try? db.open() }
            try? db.deletePinnedFacts(forAgent: agentScope)
            try? db.deleteEpisodes(forAgent: agentScope)
            try? db.deleteConversationMemory(forAgent: agentScope)
        }.value
        // Upstream wipes the agent's own browser profile. On Ventura the
        // profile is shared by every agent, so only its record goes.
        if BrowserProfileStore.isolatesAgents {
            await BrowserSessionManager.shared.resetSession(for: id)
        } else {
            await BrowserSessionManager.shared.forgetSession(for: id)
        }
        let url = OsaurusPaths.agents().appendingPathComponent("\(id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
        knowledgeGrants.removeValue(forKey: id)
        persistKnowledgeGrants()
        await SetupStateStore.shared.clear(id)
        if activeAgentId == id { activeAgentId = Agent.defaultId }
        reload()
        bumpCapabilityRevision()
        // Notify remaining subscribers. Plugin webhook deregistration
        // already happened synchronously above; PluginManager's own
        // `.agentRemoved` handler only performs an idempotent repeat
        // (deduped plugin-side).
        NotificationCenter.default.post(
            name: .agentRemoved,
            object: nil,
            userInfo: ["agentId": id]
        )
        return AgentDeleteResult(deleted: true)
    }

    @discardableResult
    func setCustomAvatar(_ data: Data, ext: String, for agentId: UUID) -> Bool {
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        let dir = OsaurusPaths.agents().appendingPathComponent("avatars", isDirectory: true)
        OsaurusPaths.ensureExistsSilent(dir)
        let safeExt = ext.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        // Every replacement gets a new URL. Reusing `<agent-id>.png` leaves
        // SwiftUI's image pipeline free to serve the bytes cached for that
        // URL until relaunch, even though the file itself changed on disk.
        let filename = "\(agentId.uuidString)-\(UUID().uuidString).\(safeExt.isEmpty ? "png" : safeExt)"
        let destination = dir.appendingPathComponent(filename)
        do {
            try data.write(to: destination, options: [.atomic])
            agent.customAvatarFilename = filename
            agent.avatar = nil
            update(agent)

            if let files = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil
            ) {
                for file in files
                where isAvatarFile(file, for: agentId) && file.lastPathComponent != filename
                {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            return true
        } catch {
            print("[Osaurus Intel] Failed to save avatar for \(agentId): \(error)")
            return false
        }
    }

    func clearCustomAvatar(for agentId: UUID) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        let dir = OsaurusPaths.agents().appendingPathComponent("avatars", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) {
            for file in files
            where isAvatarFile(file, for: agentId)
            {
                try? FileManager.default.removeItem(at: file)
            }
        }
        agent.customAvatarFilename = nil
        update(agent)
    }

    private func isAvatarFile(_ file: URL, for agentId: UUID) -> Bool {
        let stem = file.deletingPathExtension().lastPathComponent
        let id = agentId.uuidString
        return stem == id || stem.hasPrefix("\(id)-")
    }

    // MARK: - Cryptographic agent addresses (M11 Phase 11.A.5 — Identity)
    //
    // These are REAL implementations mirrored byte-for-byte from the
    // upstream `AgentManager` (Managers/AgentManager.swift, excluded on
    // Intel only because it pulled MLX deps elsewhere in the class).
    // Every crypto dependency — `MasterKey`, `AgentKey.deriveAddress`,
    // `OsaurusIdentityContext`, `APIKeyManager` — is available on Intel
    // (only `OsaurusIdentity.swift` itself was excluded, now un-excluded
    // in 11.A.5). So per-agent address derivation genuinely works on
    // Intel: this is the M4 ↔ Rosy identity-sync backbone, functional,
    // not stubbed.

    /// Derive + persist a fresh cryptographic address for an agent from
    /// the master key. No-op for built-in agents, agents that already
    /// have an address, or when no master key exists.
    func assignAddress(to agent: Agent) throws {
        guard !agent.isBuiltIn, agent.agentAddress == nil else { return }
        guard MasterKey.exists() else { return }

        let context = OsaurusIdentityContext.biometric()
        var masterKeyData = try MasterKey.getPrivateKey(context: context)
        defer { masterKeyData.zeroOut() }

        let (path, address) = try Self.deriveUnclaimedIdentity(
            masterKey: masterKeyData, claims: identityClaims(), deviceScope: Self.currentDeviceScope())

        var updated = agent
        updated.agentIndex = path.index
        updated.agentDeviceScope = path.deviceScope
        updated.agentAddress = address
        update(updated)
    }

    /// Outcome of `rotateAddress(of:)` (upstream): what the agent was
    /// reachable as before, and what it is reachable as now. Callers move
    /// every surface that pinned the old address (the relay tunnel).
    struct AddressRotation: Equatable, Sendable {
        let agentId: UUID
        let previousAddress: String?
        let newAddress: String
        let newKeyPath: AgentKeyPath
    }

    /// Rotate an agent's address: fresh unused key path, re-derive, persist,
    /// and revoke every active access key bound to the previous address.
    @discardableResult
    func rotateAddress(of agent: Agent) throws -> AddressRotation? {
        guard !agent.isBuiltIn else { return nil }
        guard MasterKey.exists() else { throw OsaurusIdentityError.keychainReadFailed }

        let context = OsaurusIdentityContext.biometric()
        var masterKeyData = try MasterKey.getPrivateKey(context: context)
        defer { masterKeyData.zeroOut() }

        let (path, newAddress) = try Self.deriveUnclaimedIdentity(
            masterKey: masterKeyData, claims: identityClaims(), deviceScope: Self.currentDeviceScope())
        let previousAddress = agent.agentAddress

        var updated = agent
        updated.agentIndex = path.index
        updated.agentDeviceScope = path.deviceScope
        updated.agentAddress = newAddress
        update(updated)

        if let previousAddress {
            revokeActiveKeys(forAudience: previousAddress)
        }
        return AddressRotation(
            agentId: agent.id, previousAddress: previousAddress, newAddress: newAddress, newKeyPath: path)
    }

    /// Clear an agent's cryptographic identity + revoke keys bound to it.
    /// The agent (prompt/settings) survives; it just loses signing
    /// authority until `assignAddress(to:)` runs again.
    func revokeAddress(of agent: Agent) {
        guard !agent.isBuiltIn else { return }
        guard agent.agentAddress != nil || agent.agentIndex != nil else { return }

        let previousAddress = agent.agentAddress

        var updated = agent
        updated.agentIndex = nil
        updated.agentDeviceScope = nil
        updated.agentAddress = nil
        update(updated)

        if let previousAddress {
            revokeActiveKeys(forAudience: previousAddress)
        }
    }

    /// Write back a device scope that an older build dropped on re-save
    /// (upstream). Lossless: the stored address and index are untouched and
    /// every key minted for the agent stays valid; only the derivation path
    /// is restored. Callers pass the scope `IdentityHealthCheck` proved
    /// reproduces the stored address. Returns the number repaired.
    @discardableResult
    func repairDeviceScope(for repairable: [Agent], scope: String) -> Int {
        guard !scope.isEmpty else { return 0 }
        var repaired = 0
        for agent in repairable {
            guard !agent.isBuiltIn, agent.agentAddress != nil, agent.agentIndex != nil,
                agent.agentDeviceScope == nil,
                let current = self.agent(for: agent.id)
            else { continue }
            var updated = current
            updated.agentDeviceScope = scope
            update(updated)
            repaired += 1
        }
        return repaired
    }

    /// Give every agent that shares its address with an older agent
    /// (`IdentityHealthCheck.duplicateAddressAgents`) a fresh one. Records
    /// minted while a build couldn't read every agent file reused the same
    /// slot, so two agents answered to one address (upstream #3392).
    ///
    /// The record changes only once a new address is derived (non-interactive
    /// master-key read; a no-op without one). Keys for the old address are
    /// NOT revoked: that audience still belongs to the agent that keeps it.
    /// The re-addressed agent keeps its Remote Access setting, now served
    /// under its new address. Never turns a tunnel on.
    func reassignDuplicateAddressesInBackground() {
        let duplicateIds = IdentityHealthCheck.duplicateAddressAgents(agents).map(\.id)
        guard !duplicateIds.isEmpty else { return }
        let claims = identityClaims()
        let deviceScope = Self.currentDeviceScope()
        Task.detached(priority: .utility) {
            guard MasterKey.exists() else { return }
            let context = OsaurusIdentityContext.biometric()
            context.interactionNotAllowed = true
            guard var masterKeyData = try? MasterKey.getPrivateKey(context: context) else { return }
            defer { masterKeyData.zeroOut() }
            var claimed = claims
            var minted: [(id: UUID, path: AgentKeyPath, address: OsaurusID)] = []
            for id in duplicateIds {
                guard
                    let identity = try? Self.deriveUnclaimedIdentity(
                        masterKey: masterKeyData, claims: claimed, deviceScope: deviceScope)
                else { return }
                claimed.indexes.insert(identity.path.index)
                claimed.addresses.insert(identity.address.lowercased())
                minted.append((id, identity.path, identity.address))
            }
            await MainActor.run { [minted] in
                AgentManager.shared.applyReassignedAddresses(minted)
            }
        }
    }

    @MainActor
    func applyReassignedAddresses(_ minted: [(id: UUID, path: AgentKeyPath, address: OsaurusID)]) {
        for entry in minted {
            let stillDuplicate = IdentityHealthCheck.duplicateAddressAgents(agents).contains { $0.id == entry.id }
            guard stillDuplicate, var current = agent(for: entry.id), agent(byAddress: entry.address) == nil,
                !agents.contains(where: { $0.agentIndex == entry.path.index })
            else { continue }
            let previous = current.agentAddress ?? ""
            current.agentIndex = entry.path.index
            current.agentDeviceScope = entry.path.deviceScope
            current.agentAddress = entry.address
            update(current)
            // After the address change, so the old address resolves to the
            // agent that kept it.
            RelayTunnelManager.shared.handleAddressReassigned(agentId: entry.id, sharedAddress: previous)
            MobileConnectLog.write(
                "identity: \(entry.id.uuidString) shared \(previous.lowercased()) with an older agent; "
                    + "gave it \(entry.address.lowercased())"
            )
        }
    }

    /// Indices and addresses a freshly minted identity must not reuse: every
    /// loaded agent's, plus those of agent files this build can't decode
    /// (`AgentStore.reservedIdentities`). (Upstream #3392.)
    struct IdentityClaims: Sendable {
        var indexes: Set<UInt32>
        var addresses: Set<String>
    }

    func identityClaims() -> IdentityClaims {
        let reserved = AgentStore.reservedIdentities()
        return IdentityClaims(
            indexes: Set(agents.compactMap(\.agentIndex)).union(reserved.compactMap(\.index)),
            addresses: Set(agents.compactMap { $0.agentAddress?.lowercased() })
                .union(reserved.compactMap { $0.address?.lowercased() })
        )
    }

    private static func currentDeviceScope() -> String? {
        guard let scope = try? DeviceKey.currentDeviceId(), !scope.isEmpty else { return nil }
        return scope
    }

    /// The key path a freshly minted (or rotated) agent identity uses
    /// (upstream, `W-identity-mobile` stage 7): the device-scoped v2 layout
    /// under this device's ID, at the first index not already claimed.
    /// Indices are never reused, because earlier addresses may still be
    /// referenced by clients holding osk-v1 tokens. Device scoping keeps two
    /// devices that share one master (the M4 and Rosy) from minting the same
    /// address for their agent #N. Falls back to the legacy layout only when
    /// this device has no device ID yet.
    nonisolated static func firstUnclaimedPath(indexes: Set<UInt32>, deviceScope: String?) -> AgentKeyPath {
        var index: UInt32 = 0
        while indexes.contains(index) { index += 1 }
        if let deviceScope { return .deviceScoped(index: index, deviceScope: deviceScope) }
        return .legacy(index: index)
    }

    /// The first key path whose index and derived address no agent claims.
    /// An index can be free while its address is not: a record minted by a
    /// build that couldn't see every agent file may already hold it.
    nonisolated static func deriveUnclaimedIdentity(
        masterKey: Data,
        claims: IdentityClaims,
        deviceScope: String?
    ) throws -> (path: AgentKeyPath, address: OsaurusID) {
        var indexes = claims.indexes
        while true {
            let path = firstUnclaimedPath(indexes: indexes, deviceScope: deviceScope)
            let address = try AgentKey.deriveAddress(masterKey: masterKey, path: path)
            if !claims.addresses.contains(address.lowercased()) { return (path, address) }
            indexes.insert(path.index)
        }
    }

    private func revokeActiveKeys(forAudience audience: OsaurusID) {
        for key in APIKeyManager.shared.listKeys(forAudience: audience) where !key.revoked {
            APIKeyManager.shared.revoke(id: key.id)
        }
    }

    func updateDefaultModel(for agentId: UUID, model: String?) {
        let normalizedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedModel = normalizedModel?.isEmpty == true ? nil : normalizedModel
        if agentId == Agent.defaultId {
            var configuration = DefaultAgentConfigurationStore.load()
            configuration.defaultModel = storedModel
            updateDefaultAgentConfiguration(configuration)
            defaultModel = storedModel ?? "deepseek-v4-pro"
            return
        }
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        agent.defaultModel = storedModel
        agent.updatedAt = Date()
        update(agent)
    }

    /// Clear an agent override so new chats inherit the current global model.
    /// Keeping this operation in the store prevents stale overrides when a
    /// reset originates outside the settings view.
    func resetDefaultModel(for agentId: UUID) {
        updateDefaultModel(for: agentId, model: nil)
    }

    // M12 Gap 1 follow-up (Renée 2026-06-03 click-through): the agent pill
    // switched `agentId` correctly, but selecting an agent didn't change the
    // conversation because every `effective*` method below was a hollow stub
    // (system prompt `""`, temperature `nil`, model ignored the agent). They
    // now mirror the real `AgentManager` (Managers/AgentManager.swift,
    // excluded on Intel): custom agents use their own fields; the Default
    // agent — and any unknown id — defers to the global `ChatConfiguration`
    // the Settings → Configuration tab persists via `ChatConfigurationStore`.
    private func resolvedAgent(_ agentId: UUID) -> Agent? {
        guard let agent = agents.first(where: { $0.id == agentId }),
            agent.id != Agent.defaultId
        else { return nil }
        return agent
    }

    /// The model every chat with this agent must run on, or nil when the
    /// agent is not locked (upstream #3423). Only a custom agent on the
    /// built-in loop with its own `defaultModel` can be locked; a lock with
    /// nothing to lock to is no lock.
    func lockedModel(for agentId: UUID?) -> String? {
        guard let agentId, let agent = agent(for: agentId) else { return nil }
        return Self.lockedModel(of: agent)
    }

    static func lockedModel(of agent: Agent) -> String? {
        guard agent.modelLocked == true, !agent.isBuiltIn, (agent.runtime ?? .builtIn) == .builtIn,
            let model = agent.defaultModel?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty
        else { return nil }
        return model
    }

    /// Turn Lock Model on or off for a custom agent.
    func updateModelLocked(for agentId: UUID, locked: Bool) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn, (agent.modelLocked == true) != locked else { return }
        agent.modelLocked = locked ? true : nil
        update(agent)
    }

    /// The model a chat with this agent starts on. Order: the agent's own
    /// model, then the global default (the Default agent's model, which is
    /// what Settings > Model Defaults and the Default agent's picker write),
    /// then the legacy `chat.json` default, then the built-in last resort.
    ///
    /// Intel fix (Rosy build 93): a custom agent set to "Default (from global
    /// settings)" skipped the Default agent's model and read only the legacy
    /// chat.json value (or the built-in "deepseek-v4-pro"). Neither is in the
    /// picker for someone whose default is on their own provider, so the
    /// picker fell back to its first Osaurus Cloud model. Upstream's order
    /// puts the legacy value first; Intel puts the Default agent's model
    /// first because nothing on Intel writes the legacy value any more.
    func effectiveModel(for agentId: UUID) -> String? {
        Self.resolveEffectiveModel(
            agentModel: resolvedAgent(agentId)?.defaultModel,
            globalDefault: DefaultAgentConfigurationStore.load().defaultModel,
            legacyDefault: ChatConfigurationStore.load().defaultModel,
            builtIn: defaultModel
        )
    }

    /// Agent-instance overload (upstream #3121): pass a pre-fetched `Agent`
    /// from a snapshot of `agents` to skip the `resolvedAgent` lookup and the
    /// `@Published` array read it costs per call. Same result as
    /// `effectiveModel(for: agent.id)` for a record that is in `agents`.
    func effectiveModel(for agent: Agent) -> String? {
        Self.resolveEffectiveModel(
            agentModel: agent.id == Agent.defaultId ? nil : agent.defaultModel,
            globalDefault: DefaultAgentConfigurationStore.load().defaultModel,
            legacyDefault: ChatConfigurationStore.load().defaultModel,
            builtIn: defaultModel
        )
    }

    /// Pure resolution order for `effectiveModel`; blank values count as unset.
    /// Reads and writes nothing, so a missing model never rewrites a setting.
    static func resolveEffectiveModel(
        agentModel: String?,
        globalDefault: String?,
        legacyDefault: String?,
        builtIn: String
    ) -> String {
        for candidate in [agentModel, globalDefault, legacyDefault] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return builtIn
    }

    func effectiveTemperature(for agentId: UUID) -> Double? {
        if agentId == Agent.defaultId,
            let temperature = DefaultAgentConfigurationStore.load().temperature
        {
            return Double(temperature)
        }
        if let agent = resolvedAgent(agentId) {
            return agent.temperature.map { Double($0) }
        }
        return ChatConfigurationStore.load().temperature.map { Double($0) }
    }

    /// Custom-agent overrides only; the built-in agent keeps its existing
    /// configuration contract (upstream #3233).
    func effectiveGenerationSettings(for agentId: UUID) -> AgentGenerationSettings? {
        guard let agent = resolvedAgent(agentId) else { return nil }
        return agent.generationSettings
    }

    func effectiveMaxTokens(for agentId: UUID) -> Int? {
        if agentId == Agent.defaultId,
            let maxTokens = DefaultAgentConfigurationStore.load().maxTokens
        {
            return maxTokens
        }
        if let agent = resolvedAgent(agentId) {
            return agent.maxTokens
        }
        return ChatConfigurationStore.load().maxTokens
    }

    func effectiveSystemPrompt(for agentId: UUID) -> String {
        if agentId == Agent.defaultId,
            let systemPrompt = DefaultAgentConfigurationStore.load().systemPrompt
        {
            return systemPrompt
        }
        if let agent = resolvedAgent(agentId) {
            return agent.systemPrompt
        }
        return ChatConfigurationStore.load().systemPrompt
    }

    /// Save built-in Orchestrator settings and make an already-open Intel chat
    /// re-evaluate its cached capabilities and presentation immediately.
    @discardableResult
    func updateDefaultAgentConfiguration(_ configuration: DefaultAgentConfiguration) -> Bool {
        do {
            try DefaultAgentConfigurationStore.saveChecked(configuration)
            reload()
            bumpCapabilityRevision()
            NotificationCenter.default.post(name: .agentUpdated, object: Agent.defaultId)
            return true
        } catch {
            print("[Osaurus] Failed to save default-agent.json: \(error)")
            return false
        }
    }
    func effectiveToolsDisabled(for agentId: UUID) -> Bool {
        // Upstream #2505: the chat-wide persisted `disableTools` switch is
        // gone; tool availability is the agent's own setting.
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.disableTools ?? false
    }

    func effectiveDBEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.dbEnabled
    }

    /// Built-in Apple apps the agent may use right now: its toggles,
    /// limited to the apps shipped on Intel. The Default agent never has any.
    func effectiveAppleApps(for agentId: UUID) -> Set<AppleApp> {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return [] }
        return agent.settings.enabledAppleApps.intersection(AppleApp.availableOnIntel)
    }

    /// Replace the Apple apps a custom agent may use (the Abilities toggles).
    /// Any Apple tool name that leaked into the manual allowlist is dropped
    /// at the same time so the toggle stays the single switch.
    func updateEnabledAppleApps(_ apps: Set<AppleApp>, for agentId: UUID) {
        guard agentId != Agent.defaultId, var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        let cleaned = agent.manualToolNames.map { $0.filter { !AppleApp.allToolNames.contains($0) } }
        guard agent.settings.enabledAppleApps != apps || cleaned != agent.manualToolNames else { return }
        agent.settings.enabledAppleApps = apps
        agent.manualToolNames = cleaned
        update(agent)
    }

    /// The agent record as it is on disk right now (not the in-memory copy).
    /// `persist` swallows write errors, so migrations read back to verify.
    static func loadPersisted(id: UUID) throws -> Agent {
        let url = OsaurusPaths.agents().appendingPathComponent("\(id.uuidString).json")
        return try isoDecoder.decode(Agent.self, from: Data(contentsOf: url))
    }

    /// The Memory switch (Agent page and Diagnostics' Enable): the one writer of
    /// `disableMemory`, which recording and Diagnostics both read. ON stores
    /// nil, like a new agent.
    func setMemoryEnabled(_ enabled: Bool, for agentId: UUID) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn,
            agent.memoryEnabled != enabled || agent.disableMemory == false
        else { return }
        agent.memoryEnabled = enabled
        update(agent)
    }

    /// The Memory scope picker: nil (shared) is stored as no key at all.
    func setMemoryScope(_ scope: AgentMemoryScope, for agentId: UUID) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        let stored: AgentMemoryScope? = scope == .shared ? nil : scope
        guard agent.memoryScope != stored else { return }
        agent.memoryScope = stored
        update(agent)
    }

    func setToolsEnabled(_ enabled: Bool, for agentId: UUID) {
        guard var agent = agent(for: agentId), !agent.isBuiltIn, agent.toolsEnabled != enabled else { return }
        agent.toolsEnabled = enabled
        update(agent)
    }

    func effectiveMemoryDisabled(for agentId: UUID) -> Bool {
        let globalDisabled = !MemoryConfigurationStore.load().enabled
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return globalDisabled }
        return (agent.disableMemory ?? false) || globalDisabled
    }

    /// Self-scheduling is an explicit per-agent opt-in. The upstream scheduler
    /// tool file is excluded from the Intel target, so runtime policy must be
    /// available here for both prompt composition and dispatch enforcement.
    /// Self-scheduling (upstream): the agent's master switch, custom agents
    /// only, and only while its tools are on. The schedule preset's bounds are
    /// enforced by `LocalAgentBridge.scheduleNextRun`.
    func effectiveSelfSchedulingEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.selfSchedulingEnabled && !effectiveToolsDisabled(for: agentId)
    }

    /// Speak Tool (upstream `speakEnabled`): custom agents only (upstream's
    /// Default agent has it off), and only while the agent's tools are on.
    func effectiveSpeakEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.speakEnabled && !effectiveToolsDisabled(for: agentId)
    }

    /// `image` / `video` tools (upstream `SubagentToolVisibility`): only a
    /// custom agent's own switch enables them; the Orchestrator never has
    /// them. Also off while the agent's tools are off.
    func effectiveImageEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.imageEnabled && !effectiveToolsDisabled(for: agentId)
    }

    func effectiveVideoEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.videoEnabled && !effectiveToolsDisabled(for: agentId)
    }

    /// `browser_use` (upstream `browserUseAvailable`): only a custom agent's
    /// own switch, and only while its tools are on.
    func effectiveBrowserUseEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.browserUseEnabled && !effectiveToolsDisabled(for: agentId)
    }

    /// `computer_use` (upstream `computerUseAvailable`): only a custom agent's
    /// own switch (default off), and only while its tools are on. The tool is
    /// additionally refused at run time unless the chat is attended
    /// (`ComputerUseKind.unattendedRefusal`).
    func effectiveComputerUseEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.computerUseEnabled && !effectiveToolsDisabled(for: agentId)
    }

    /// Screen context (W-computer-use stage 6), a child of Computer Use as in
    /// upstream's `effectiveCapabilities`: the agent's Computer Use is on AND
    /// its own screen-context switch is on. The built-in agent and an agent
    /// with Tools off never share the screen. Off by default on Intel.
    func effectiveScreenContextEnabled(for agentId: UUID) -> Bool {
        guard effectiveComputerUseEnabled(for: agentId), let agent = agent(for: agentId) else { return false }
        return agent.settings.screenContextEnabled
    }

    /// `spawn_agent` (upstream `spawnAgentAvailable`, W-subagents stage 3): the
    /// launcher has at least one agent in its spawn pool (the Orchestrator's
    /// pool is its Gate 4 allowlist; a custom agent needs its own Spawn switch)
    /// and its tools are on. Availability of a target's model is judged
    /// separately (`IntelSpawnAdmission`), at planning and again at execution.
    func effectiveSpawnAgentAvailable(for agentId: UUID) -> Bool {
        if effectiveToolsDisabled(for: agentId) { return false }
        let config = SubagentConfigurationStore.snapshot()
        if agentId == Agent.defaultId {
            return !SubagentToolVisibility.effectiveSpawnableAgents(
                isDefault: true, config: config, perAgentEnabled: false, perAgentTargets: []
            ).isEmpty
        }
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return !SubagentToolVisibility.effectiveSpawnableAgents(
            isDefault: false, config: config,
            perAgentEnabled: agent.settings.spawnDelegationEnabled,
            perAgentTargets: agent.settings.spawnableAgentIDs
        ).isEmpty
    }

    /// `applescript` / `mac_query` (upstream `appleScriptAvailable`): only a
    /// custom agent's own switch, and only while its tools are on.
    func effectiveAppleScriptEnabled(for agentId: UUID) -> Bool {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return false }
        return agent.settings.appleScriptEnabled && !effectiveToolsDisabled(for: agentId)
    }

    /// Phase 3 (2026-09-05 owner decision, docs/MEMORY_PLAN.md §2/§2b — a
    /// deliberate divergence from upstream, not to be "corrected" toward it):
    /// cloud **distillation** — the `MemoryService.performDistillSession`
    /// call that sends buffered turns to a remote provider for summarising —
    /// is opt-in per agent, default OFF.
    ///
    /// Deliberately a SEPARATE accessor from `effectiveMemoryDisabled` above,
    /// which keeps its current meaning and default and continues to gate
    /// only the local, on-device recall/write path in `ChatView`
    /// (transcript insert + indexing) — that path must not be disabled by
    /// this change. This method governs distillation only.
    ///
    /// The whole-memory kill switch still wins: if memory itself is off for
    /// this agent (or globally, via `effectiveMemoryDisabled`), distillation
    /// can't run either, since it reads/writes through the same store. On
    /// top of that, distillation additionally requires an explicit per-agent
    /// opt-in recorded in `MemoryConfiguration.distillationEnabledAgents`
    /// (Models/Memory/MemoryConfiguration.swift) — absence of an entry means
    /// "not opted in", which is the default for every agent, including the
    /// Default agent and every agent that existed before this setting did.
    ///
    /// This is the single source of truth `MemoryService` consults —
    /// `bufferTurn` and `performDistillSession` both call this rather than
    /// re-deriving the same logic, so there is exactly one place that can
    /// get this wrong.
    func effectiveDistillationDisabled(for agentId: UUID) -> Bool {
        if effectiveMemoryDisabled(for: agentId) { return true }
        return !MemoryConfigurationStore.load().isDistillationEnabled(for: agentId)
    }

    // M12 follow-up (Renée 2026-06-03): real per-agent capability management,
    // backing the un-body-swapped AgentCapabilityManagerView. Mirrors the real
    // AgentManager (Managers/AgentManager.swift): custom agents persist to their
    // own `manualToolNames`/`toolSelectionMode`; the Default
    // (built-in) agent routes through the global ChatConfiguration. The chat
    // send path (composeChatContext) honors these so Manual mode actually
    // restricts the agent to its enabled tools.
    func effectiveToolSelectionMode(for agentId: UUID) -> ToolSelectionMode {
        guard let agent = agent(for: agentId) else { return .auto }
        if agent.id == Agent.defaultId {
            return (ChatConfigurationStore.load().defaultToolSelectionMode as? ToolSelectionMode) ?? .auto
        }
        return agent.toolSelectionMode ?? .auto
    }

    func effectiveEnabledToolNames(for agentId: UUID) -> [String]? {
        guard let agent = agent(for: agentId) else { return nil }
        if agent.id == Agent.defaultId {
            return ChatConfigurationStore.load().defaultManualToolNames
        }
        return agent.manualToolNames
    }

    /// Seed an agent's enabled tool set from the live registry the first time
    /// the capability picker opens (idempotent — only writes when nil).
    /// Upstream #2050: skills are no longer seeded or allow-listed per agent;
    /// every installed skill is universally available to custom agents.
    func seedEnabledCapabilitiesIfNeeded(
        for agentId: UUID,
        defaultToolNames: [String]
    ) {
        guard let agent = agent(for: agentId) else { return }
        if agent.id == Agent.defaultId {
            let config = ChatConfigurationStore.load()
            if config.defaultManualToolNames == nil {
                config.defaultManualToolNames = defaultToolNames
                ChatConfigurationStore.save(config)
                NotificationCenter.default.post(name: .agentUpdated, object: Agent.defaultId)
            }
            return
        }
        if agent.manualToolNames == nil {
            var updated = agent
            updated.manualToolNames = defaultToolNames
            update(updated)
        }
    }

    func updateEnabledToolNames(_ names: [String], for agentId: UUID) {
        if agentId == Agent.defaultId {
            let config = ChatConfigurationStore.load()
            config.defaultManualToolNames = names
            ChatConfigurationStore.save(config)
            NotificationCenter.default.post(name: .agentUpdated, object: agentId)
            return
        }
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        agent.manualToolNames = names
        update(agent)
    }

    func updateToolSelectionMode(_ mode: ToolSelectionMode, for agentId: UUID) {
        if agentId == Agent.defaultId {
            let config = ChatConfigurationStore.load()
            config.defaultToolSelectionMode = mode
            ChatConfigurationStore.save(config)
            NotificationCenter.default.post(name: .agentUpdated, object: agentId)
            return
        }
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        agent.toolSelectionMode = mode
        update(agent)
    }

    /// The seeded tool list after auto-growing with newly registered tools, or
    /// nil when nothing should change (upstream #2647). MANUAL mode is the user
    /// saying "only what I ticked": a plugin install or MCP connect must never
    /// append its tools to that list. Auto agents keep growing so a fresh
    /// plugin's tools are not silently disabled by the seeded picker.
    static func grownManualToolNames(
        current: [String]?,
        mode: ToolSelectionMode?,
        live liveNames: Set<String>
    ) -> [String]? {
        guard var current, mode != .manual else { return nil }
        let before = current.count
        for name in liveNames.sorted() where !current.contains(name) { current.append(name) }
        return current.count != before ? current : nil
    }

    /// Additively insert newly-discovered tool names into every agent that has
    /// already been seeded (`manualToolNames != nil`) and is not in Manual mode.
    /// Un-seeded agents are skipped (they already see the whole registry).
    /// Intel keeps the Default agent's list in `ChatConfiguration` (the same
    /// place `effectiveEnabledToolNames` reads), so that is where it grows.
    /// Tool permission policies are never touched.
    func growEnabledToolNames(_ liveNames: Set<String>) {
        let config = ChatConfigurationStore.load()
        if let grown = Self.grownManualToolNames(
            current: config.defaultManualToolNames,
            mode: config.defaultToolSelectionMode as? ToolSelectionMode,
            live: liveNames)
        {
            config.defaultManualToolNames = grown
            ChatConfigurationStore.save(config)
            bumpCapabilityRevision()
            NotificationCenter.default.post(name: .agentUpdated, object: Agent.defaultId)
        }

        var changedIds: [UUID] = []
        for agent in agents where !agent.isBuiltIn {
            guard
                let grown = Self.grownManualToolNames(
                    current: agent.manualToolNames, mode: agent.toolSelectionMode, live: liveNames)
            else { continue }
            var updated = agent
            updated.manualToolNames = grown
            updated.updatedAt = Date()
            persist(updated)
            changedIds.append(updated.id)
        }
        if !changedIds.isEmpty {
            reload()
            bumpCapabilityRevision()
            for id in changedIds { NotificationCenter.default.post(name: .agentUpdated, object: id) }
        }
    }

    // MARK: Known tool registry snapshot

    /// Diff `live` against the persisted snapshot at `key`; newly discovered
    /// names go to `grow`, then the snapshot advances per `diffKnownCapabilities`.
    /// Intel: in the session that creates the snapshot, names are only unioned
    /// in and `grow` is never called (see `snapshotCreatedThisSession`).
    func growNewlyDiscoveredCapabilities(
        live: Set<String>,
        key: String,
        defaults: UserDefaults,
        snapshotCreatedThisSession: Bool,
        grow: (Set<String>) -> Void
    ) {
        let known = Self.loadKnownNames(forKey: key, defaults: defaults)
        let result = Self.diffKnownCapabilities(known: known, live: live)
        if !result.toGrow.isEmpty, !snapshotCreatedThisSession { grow(result.toGrow) }
        Self.saveKnownNames(result.merged, forKey: key, defaults: defaults)
    }

    /// Pure transform behind `growNewlyDiscoveredCapabilities` (upstream). A
    /// missing snapshot seeds without growing (protects already-disabled tools
    /// on the upgrade path). The merged snapshot is a union, never a
    /// replacement: at startup plugins register incrementally and each event
    /// carries only a partial `live` set, so replacing would make the
    /// not-yet-loaded tools look new and re-enable them on agents where the
    /// user had turned them off.
    static func diffKnownCapabilities(
        known: Set<String>?,
        live: Set<String>
    ) -> (toGrow: Set<String>, merged: Set<String>) {
        guard let known else { return (toGrow: [], merged: live) }
        return (toGrow: live.subtracting(known), merged: known.union(live))
    }

    private static func loadKnownNames(forKey key: String, defaults: UserDefaults) -> Set<String>? {
        guard let arr = defaults.array(forKey: key) as? [String] else { return nil }
        return Set(arr)
    }

    private static func saveKnownNames(_ names: Set<String>, forKey key: String, defaults: UserDefaults) {
        defaults.set(names.sorted(), forKey: key)
    }

    /// Writer for the Phase 3 distillation opt-in (see
    /// `effectiveDistillationDisabled` above). No call site yet — this is
    /// the API a future Memory-tab toggle binds to (the per-agent card in
    /// `Views/Memory/MemoryView.swift` / `MemoryDiagnosticsViews.swift`,
    /// currently owned by a parallel lane) so it can say "distillation is
    /// off for this agent" and let the user turn it on. Uniform for the
    /// Default agent and every custom agent, since the opt-in lives in
    /// `MemoryConfiguration.distillationEnabledAgents` (keyed by agent UUID)
    /// rather than on the `Agent` record itself — unlike
    /// `updateToolSelectionMode` above, there's no Default-vs-custom branch
    /// needed here.
    func updateDistillationEnabled(_ enabled: Bool, for agentId: UUID) {
        var config = MemoryConfigurationStore.load()
        config.setDistillationEnabled(enabled, for: agentId)
        MemoryConfigurationStore.save(config)
        bumpCapabilityRevision()
        NotificationCenter.default.post(name: .agentUpdated, object: agentId)
    }

    // AgentDetailView's sandbox section reads/writes `AutonomousExecConfig`
    // (the real type from Models/Agent/Agent.swift, NOT the lightweight
    // protocol `AgentAutoExecInfo`).
    //
    // W-seatbelt-sandbox stage 3: the config is real again. Upstream resolves
    // an unconfigured custom agent to ON; Intel does not. The sandbox runs
    // commands on this Mac, so an agent only gets sandbox tools after an
    // explicit `enabled: true` the user set, and the built-in Default agent
    // never does. Everything else resolves to `.default` (disabled), which
    // keeps every existing agent's tool surface exactly as it was.
    func effectiveAutonomousExec(for agentId: UUID) -> AutonomousExecConfig? {
        guard let agent = agent(for: agentId), !agent.isBuiltIn else { return .default }
        return agent.autonomousExec ?? .default
    }

    func updateAutonomousExec(_ config: AutonomousExecConfig, for agentId: UUID) async throws {
        guard var agent = agent(for: agentId), !agent.isBuiltIn else { return }
        agent.autonomousExec = config
        update(agent)
    }

    func ttsVoice(for agentId: UUID) -> Any? { agent(for: agentId)?.ttsVoice }
    func themeId(for agentId: UUID) -> UUID? { agent(for: agentId)?.themeId }
}

// MARK: - ModelPickerItemCache

// `ConfigurationView`'s CoreModel picker (un-body-swapped in M11
// Phase 11.A.3.1, gated visually to AppleSiliconOnlyOverlay)
// observes `$items`, which requires `ObservableObject` + `@Published`
// surface. Mirrored here. The cache stays Intel-functional for
// `FloatingInputCard`'s model selector — that's where the provider
// models surface, and the Configuration picker is gated.
final class ModelPickerItemCache: ObservableObject, @unchecked Sendable {
    static let shared = ModelPickerItemCache()

    var isLoaded: Bool = false
    @Published private(set) var items: [ModelPickerItem] = []

    func buildModelPickerItems() async -> [ModelPickerItem] {
        // Purely provider-driven: every model comes from a user-configured,
        // enabled provider — its live `discoveredModels` (cached `/models`
        // probe) unioned with any `manualModelIds` the user typed. There are
        // NO hardcoded models. DeepSeek is just another provider now (it ships
        // as a preset), which is what makes this build distributable to other
        // Intel users who may run only a local llama.cpp server (Bonsai),
        // Ollama, or some other OpenAI-compatible endpoint. `CloudChatEngine`
        // routes each request to whichever provider owns the selected model.
        // Osaurus Cloud media (upstream `W-media-generation`), grouped under
        // the Osaurus provider. Empty until the signed catalog loads (fails
        // closed without an identity). Read before the main-actor block so
        // the list is built and published in one step.
        let cloudModels = await MediaGenerationCoordinator.shared.cachedCloudModels()
        let built: [ModelPickerItem] = await MainActor.run {
            var out: [ModelPickerItem] = []
            var seen = Set<String>()
            // Live reasoning capabilities by full picker id (upstream #1991):
            // the Codex catalog's per-model levels, the official OpenAI
            // contract for GPT-5.6 / GPT-6, and Gemini's documented levels on
            // routes that forward the effort.
            var reasoningCapabilities: [String: ModelReasoningCapabilities] = [:]
            let codexMetadata = OpenAICodexOAuthService.lastModelMetadata
            // Claude Code is no longer a model here: it is a harness runtime
            // chosen per agent (upstream #3175), so no `claude-code/…` rows.
            let manager = RemoteProviderManager.shared
            let providers = manager.configuration.providers.filter { $0.enabled }
            for provider in providers {
                let prefix = provider.name
                    .lowercased()
                    .replacingOccurrences(of: " ", with: "-")
                    .replacingOccurrences(of: "/", with: "-")
                // Only the managed Osaurus Router provider gets the venice-priced
                // catalog metadata. A *direct* provider (e.g. DeepSeek) can share
                // model ids with the router's proxied catalog, so keying the
                // lookup on id alone would wrongly stamp the direct provider's
                // rows with the router's pricing/vision. Gate on the provider type.
                let isRouter = provider.providerType == .osaurusRouter
                let discovered = manager.providerStates[provider.id]?.discoveredModels ?? []
                var ids: [String] = []
                for id in discovered + provider.manualModelIds where !ids.contains(id) { ids.append(id) }
                for modelId in ids {
                    let pickerId = "\(prefix)/\(modelId)"
                    guard !seen.contains(pickerId) else { continue }
                    seen.insert(pickerId)
                    // Osaurus Router models carry rich catalog metadata (provider,
                    // pricing, context, vision) — render the enriched row. Other
                    // providers fall back to the bare id + provider name.
                    if isRouter, let metadata = manager.routerModelMetadata[modelId] {
                        out.append(
                            ModelPickerItem.fromOsaurusRouterModel(
                                id: pickerId,
                                providerName: provider.name,
                                providerId: provider.id,
                                metadata: metadata
                            )
                        )
                    } else {
                        let capabilities: ModelReasoningCapabilities?
                        let anthropicInfo =
                            provider.providerType == .anthropic
                            ? AnthropicModelCatalog.info(providerId: provider.id, modelId: modelId) : nil
                        if provider.providerType == .anthropic {
                            capabilities = AnthropicReasoningContract.capabilities(from: anthropicInfo?.capabilities)
                        } else if provider.providerType == .openAICodex {
                            capabilities = codexMetadata[modelId].flatMap(ModelReasoningCapabilities.init(codex:))
                        } else if provider.providerType == .openResponses,
                            provider.host.lowercased() == "api.openai.com"
                        {
                            capabilities = ModelPickerItem.officialOpenAIReasoningCapabilities(forModelId: modelId)
                        } else if GeminiReasoningContract.routeHonorsContract(
                            providerType: provider.providerType, host: provider.host)
                        {
                            capabilities = GeminiReasoningContract.capabilities(forModelId: modelId)
                        } else {
                            capabilities = nil
                        }
                        if let capabilities { reasoningCapabilities[pickerId] = capabilities }
                        out.append(
                            ModelPickerItem(
                                id: pickerId,
                                displayName: modelId,
                                source: .remote(providerName: provider.name, providerId: provider.id),
                                isVLM: false,
                                description: anthropicInfo?.isDeprecated == true ? "Deprecated" : provider.name,
                                contextLength: manager.customProviderContextLength(
                                    providerId: provider.id, modelId: modelId
                                ) ?? ModelPickerItem.knownProviderContextWindow(
                                    providerType: provider.providerType,
                                    authType: provider.authType,
                                    host: provider.host,
                                    modelId: modelId
                                )
                            )
                        )
                    }
                }
            }
            // Upstream (`W-media-generation`): connected Venice image/video
            // models, never part of a provider's chat list.
            for provider in manager.cachedMediaModels() {
                out.append(
                    contentsOf: provider.models.map {
                        .fromMediaModel($0, providerId: provider.providerId)
                    }
                )
            }
            out.append(
                contentsOf: cloudModels.map {
                    .fromMediaModel($0, providerId: RemoteProviderManager.osaurusRouterProviderId)
                }
            )
            // Replaced whole on every rebuild, which also drops entries for
            // removed or disconnected providers (upstream).
            RemoteReasoningCapabilityCatalog.replaceAll(reasoningCapabilities)
            // Published on the main actor: concurrent rebuilds (notification
            // observers, prewarm, chat refresh) must not race on `items`.
            self.publish(out)
            return out
        }
        return built
    }

    /// Every subscriber re-renders on a publication, and opening the chat
    /// model picker rebuilds; an unchanged list must not tick them (upstream
    /// #3748). The first load (or the first after `invalidateCache`) still
    /// publishes so readers waiting on it see `isLoaded`.
    func publish(_ out: [ModelPickerItem]) {
        let wasLoaded = isLoaded
        isLoaded = true
        guard !wasLoaded || out != items else { return }
        items = out
    }

    func prewarm() { Task { await buildModelPickerItems() } }
    func prewarmModelCache() async { _ = await buildModelPickerItems() }
    func invalidateCache() { isLoaded = false }
}

// MARK: - ChatSessionData

// M13 Schedules restore: made `public` so the un-excluded ExecutionContext's
// `public init(reattaching: ChatSessionData)` compiles — the real upstream
// model is public too. Members stay internal (same-module access only).
public struct ChatSessionData: Identifiable, Codable, @unchecked Sendable {
    public let id: UUID
    var title: String
    let createdAt: Date
    var updatedAt: Date
    let agentId: UUID
    var source: SessionSource
    var sourcePluginId: String?
    var externalSessionKey: String?
    var dispatchTaskId: UUID?
    var archived: Bool
    /// User-set pin flag. Pinned sessions float to the top of the sidebar
    /// list (within their current filter) so frequently-used chats stay
    /// reachable without searching.
    var pinned: Bool = false
    var selectedModel: String?
    var turns: [ChatTurnData]
    var capabilities: Set<SessionCapability> = []
    /// Working folder carried by this chat. Intel uses the plain path because
    /// the app is not sandboxed; the bookmark remains compatible with backups
    /// produced by upstream builds.
    var folderBookmark: Data? = nil
    var folderPath: String? = nil
    /// Project this chat belongs to, if any. Grouping only — orthogonal to
    /// `agentId`. Optional so old on-disk sessions (no key present) decode
    /// to `nil` via synthesized Codable's `decodeIfPresent`.
    var projectId: UUID? = nil
    /// Compacted summary of the oldest turns (upstream #136). Replaces those
    /// turns in outbound requests only; nil when never compacted.
    var conversationSummary: ConversationSummary? = nil
    /// Read Only switches that came with a folder handed to a delegated
    /// worker (`ReadOnlyWorkingFolder`); nil for every other chat.
    var inheritedFolderRestriction: InheritedFolderRestriction? = nil
    /// Model-picker choices (Thinking, reasoning effort) owned by this
    /// conversation, keyed by lowercased model id (upstream #3355). nil on
    /// every chat saved before this field existed.
    var modelControls: [String: ChatModelControls]? = nil

    /// A row an earlier version wrote for a raw inference call (HTTP
    /// `/chat/completions`, plugin `complete` / `complete_stream`; upstream
    /// #3480). Those calls belong in Insights, so the rows stay out of every
    /// chat list (still on disk, never deleted). Dispatched API and plugin
    /// runs carry a `dispatchTaskId` and remain ordinary chats.
    ///
    /// Intel differs from upstream: a plugin `complete` call that passed a
    /// `session_id` (so `externalSessionKey` is set) is a kept, growing chat.
    public var isRawInferenceRecord: Bool {
        (source == .http || source == .plugin) && dispatchTaskId == nil
            && !(source == .plugin && externalSessionKey != nil)
    }

    init(
        id: UUID = UUID(),
        title: String = "New Chat",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        selectedModel: String? = nil,
        turns: [ChatTurnData] = [],
        agentId: UUID? = nil,
        source: SessionSource = .chat,
        sourcePluginId: String? = nil,
        externalSessionKey: String? = nil,
        dispatchTaskId: UUID? = nil,
        archived: Bool = false,
        pinned: Bool = false,
        capabilities: Set<SessionCapability> = [],
        folderBookmark: Data? = nil,
        folderPath: String? = nil,
        projectId: UUID? = nil,
        conversationSummary: ConversationSummary? = nil,
        inheritedFolderRestriction: InheritedFolderRestriction? = nil,
        modelControls: [String: ChatModelControls]? = nil
    ) {
        self.inheritedFolderRestriction = inheritedFolderRestriction
        self.modelControls = modelControls
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.agentId = agentId ?? UUID()
        self.archived = archived
        self.selectedModel = selectedModel
        self.turns = turns
        self.source = source
        self.sourcePluginId = sourcePluginId
        self.externalSessionKey = externalSessionKey
        self.dispatchTaskId = dispatchTaskId
        self.pinned = pinned
        self.capabilities = capabilities
        self.folderBookmark = folderBookmark
        self.folderPath = folderPath
        self.projectId = projectId
        self.conversationSummary = conversationSummary
    }

    // MARK: - Tolerant decoding
    //
    // ⚠️ Synthesized `Decodable` does NOT fall back to a property's default
    // value: a missing key throws `keyNotFound`, and `loadFromDisk()` skips any
    // session it cannot decode. So adding a NON-OPTIONAL field here — even one
    // with `= false` — makes every previously-written session silently vanish
    // from the sidebar. That is exactly what shipping `pinned` did.
    //
    // This hand-written initializer makes every additive field tolerant, so old
    // files keep loading. When adding a field, give it a case here too; do not
    // rely on the property default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "New Chat"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        agentId = try c.decodeIfPresent(UUID.self, forKey: .agentId) ?? UUID()
        // A source a newer version added must not hide the chat.
        source = (try? c.decodeIfPresent(SessionSource.self, forKey: .source)) ?? .chat
        sourcePluginId = try c.decodeIfPresent(String.self, forKey: .sourcePluginId)
        externalSessionKey = try c.decodeIfPresent(String.self, forKey: .externalSessionKey)
        dispatchTaskId = try c.decodeIfPresent(UUID.self, forKey: .dispatchTaskId)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        selectedModel = try c.decodeIfPresent(String.self, forKey: .selectedModel)
        turns = try c.decodeIfPresent([ChatTurnData].self, forKey: .turns) ?? []
        capabilities =
            try c.decodeIfPresent(Set<SessionCapability>.self, forKey: .capabilities) ?? []
        folderBookmark = try c.decodeIfPresent(Data.self, forKey: .folderBookmark)
        folderPath = try c.decodeIfPresent(String.self, forKey: .folderPath)
        conversationSummary = try? c.decodeIfPresent(ConversationSummary.self, forKey: .conversationSummary)
        projectId = try c.decodeIfPresent(UUID.self, forKey: .projectId)
        inheritedFolderRestriction = try c.decodeIfPresent(
            InheritedFolderRestriction.self, forKey: .inheritedFolderRestriction)
        // A malformed block must not make the whole chat unloadable.
        modelControls = (try? c.decodeIfPresent([String: ChatModelControls].self, forKey: .modelControls)) ?? nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, createdAt, updatedAt, agentId, source, sourcePluginId
        case externalSessionKey, dispatchTaskId, archived, pinned, selectedModel
        case turns, capabilities, folderBookmark, folderPath, projectId
        case conversationSummary, inheritedFolderRestriction
        case modelControls
    }

    /// Derive a chat title from the first user message — mirrors the upstream
    /// `ChatSessionData.generateTitle` (excluded on Intel). The old stub always
    /// returned "Chat", which is why every Intel conversation was named "Chat".
    static func generateTitle(from turnData: [ChatTurnData]) -> String {
        guard let firstUserTurn = turnData.first(where: { $0.role == .user }) else {
            return "New Chat"
        }
        let content = firstUserTurn.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.isEmpty { return "New Chat" }
        let firstLine = content.components(separatedBy: .newlines).first ?? content
        if firstLine.count <= 50 { return firstLine }
        return String(firstLine.prefix(47)) + "..."
    }
}

// MARK: - ChatSessionsManager

final class ChatSessionsManager: ObservableObject, @unchecked Sendable {
    static let shared = ChatSessionsManager()
    /// `@Published` so `ChatWindowState.observeSessionsManager()` can subscribe
    /// via `$sessions` and refresh the sidebar when a turn lands during an
    /// active stream — without this, the sidebar only updates on explicit
    /// user actions (e.g., clicking "New Chat"). Renamed-from-private to
    /// `internal` so observers can read it.
    @Published var sessions: [UUID: ChatSessionData] = [:]

    // An open ChatSession can still emit a final save after its sidebar row
    // has been deleted. Keep process-local tombstones so that stale owners
    // cannot recreate the JSON file (or reinsert the row) after deletion.
    private let deletionLock = NSLock()
    private var deletedSessionIDs: Set<UUID> = []

    // Every mutation snapshots the WHOLE session, and metadata mutations
    // (rename, archive, pin, project) write it off-thread. A queued metadata
    // write could land after a newer synchronous turn save and overwrite the
    // file with the older snapshot, dropping the latest turn — Intel's JSON
    // analogue of upstream's "later turns do not persist" (#2736). Each
    // snapshot takes a per-session generation at call time; a write reaches
    // disk only if no newer snapshot has been taken since.
    private let writeLock = NSLock()
    private var writeGenerations: [UUID: UInt64] = [:]

    // M13 follow-up (Renée 2026-06-04): persist chat sessions across launches.
    // Upstream persists via the excluded ChatHistoryDatabase/ChatSessionStore
    // (SQLite); Intel had only this in-memory dict, so every relaunch lost all
    // conversations. We now mirror the legacy per-session JSON layout under
    // `OsaurusPaths.sessions()` (~/.osaurus-intel/sessions/<uuid>.json) —
    // small payloads, one file per chat, loaded on init and rewritten on each
    // mutation. (`ChatSessionData`/`ChatTurnData` are Codable on Intel now.)
    private init() {
        loadFromDisk()
    }

    func save(_ data: ChatSessionData) {
        guard !isDeleted(data.id) else { return }
        sessions[data.id] = data
        persist(data, generation: nextWriteGeneration(for: data.id))
    }

    /// Upstream #1948 `saveAsync`: the in-memory list updates now, the encode
    /// and write of the whole conversation run on the persist queue. The chat
    /// saves at run teardown on the main actor, where a long conversation's
    /// synchronous write could pass the app-hang watchdog. Write generations
    /// keep a newer snapshot from being overtaken by an older queued one.
    func saveAsync(_ data: ChatSessionData) {
        guard !isDeleted(data.id) else { return }
        sessions[data.id] = data
        persistAsync(data)
    }

    /// Land queued session writes (app termination).
    static func flushPendingWrites() {
        persistQueue.sync {}
    }
    func delete(id: UUID) {
        deletionLock.lock()
        deletedSessionIDs.insert(id)
        deletionLock.unlock()
        sessions.removeValue(forKey: id)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { _ = ChatPersistenceStatus.shared.unsaved.remove(id) }
        }
        let fileURL = OsaurusPaths.sessionFile(for: id)
        // Serialize removal behind any metadata writes already submitted for
        // this session. Those writes also consult the tombstone before disk.
        // Its artifacts (e.g. `/screenshot` captures) go with it, as
        // upstream's `ChatSessionStore.delete` does.
        let artifactsURL = OsaurusPaths.contextArtifactsDir(contextId: id.uuidString)
        Self.persistQueue.async { [self] in
            removeFromDisk(at: fileURL)
            removeFromDisk(at: artifactsURL)
        }
        // `search_memory` quotes the transcript word for word, so a deleted
        // chat leaves it too (upstream #3967).
        Task.detached(priority: .utility) {
            await MemoryService.shared.removeTranscripts(ofDeletedChats: [id.uuidString])
        }
        // Drop the session's file history and collect its now-unreferenced
        // snapshot blobs (upstream #2907 part A).
        Task { await FileChangeJournal.shared.purgeSession(id.uuidString) }
        // A deleted chat's harness process (and its grant) go with it
        // (upstream #3175).
        Task { await HarnessSessionManager.shared.close(chatId: id) }
    }
    /// Delete every session owned by an agent (upstream #2355). Strict
    /// ownership match, unlike `sessions(for:)`: the Default agent's "show
    /// everything" view must not turn a per-agent wipe into an all-agents
    /// wipe, so only sessions whose `agentId` matches (or is nil, for the
    /// Default agent's own chats) are removed. Each session goes through
    /// `delete(id:)` (tombstone, JSON file, artifacts, file history); the call
    /// returns once the queued file removals have finished. Main-thread state.
    @MainActor func deleteAll(for agentId: UUID) async {
        let ids = sessions.values
            .filter { $0.agentId == agentId || (agentId == Agent.defaultId && $0.agentId == nil) }
            .map(\.id)
        guard !ids.isEmpty else { return }
        // Move every open window off these chats first (Rosy build 92: Delete
        // All Data left the deleted chats open as tabs, and a later save from
        // one would have resurrected the row). `delete(id:)` alone doesn't
        // reach the windows; the sidebar's Delete goes through this same hook.
        ChatWindowManager.shared.prepareWindowsForSessionDeletion(ids: ids)
        for id in ids { delete(id: id) }
        ChatWindowManager.shared.refreshAllSessionLists()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Self.persistQueue.async { continuation.resume() }
        }
    }

    func rename(id: UUID, title: String) {
        rename(id: id, title: title, retainedTaskManager: nil)
    }
    /// Dependency seam for an isolated retained-task registry in tests (upstream
    /// #3351). The ordinary UI entry point uses the shared registry when one exists.
    func rename(id: UUID, title: String, retainedTaskManager: BackgroundTaskManager?) {
        if var s = sessions[id] {
            s.title = title
            sessions[id] = s
            Self.synchronizeRetainedTitle(id: id, title: title, manager: retainedTaskManager)
            // Metadata-only mutation: the in-memory upsert above already
            // keeps the sidebar correct, so the disk write (encode + write
            // of the WHOLE session, turns included) can move off the
            // calling thread — a full synchronous persist on every rename
            // was a measured main-thread stall on large conversations.
            persistAsync(s)
        }
    }
    /// Keep a retained Activity task's title in step with a canonical chat
    /// rename (upstream #3351). `BackgroundTaskManager` is main-actor bound, so
    /// off-main callers hop; the shared registry is only touched when it exists.
    private static func synchronizeRetainedTitle(id: UUID, title: String, manager: BackgroundTaskManager?) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                (manager ?? BackgroundTaskManager.sharedIfInitialized)?.synchronizeCanonicalTitle(id, title: title)
            }
        } else {
            Task { @MainActor in
                (manager ?? BackgroundTaskManager.sharedIfInitialized)?.synchronizeCanonicalTitle(id, title: title)
            }
        }
    }
    func setArchived(id: UUID, archived: Bool) {
        if var s = sessions[id] {
            s.archived = archived
            sessions[id] = s
            // See `rename` — metadata-only, safe to persist off-thread.
            persistAsync(s)
        }
    }
    /// Toggle a session's pin flag. Like `setArchived`, this does not touch
    /// `updatedAt`: pinning is a display-ordering concern handled by the
    /// sidebar and must not bubble the row up the recency list.
    func setPinned(id: UUID, pinned: Bool) {
        guard var s = sessions[id], s.pinned != pinned else { return }
        s.pinned = pinned
        sessions[id] = s
        persistAsync(s)
    }
    /// Move a session into a project (or out, with nil). Metadata-only,
    /// same off-thread persist as `rename`/`setArchived`.
    func setProject(id: UUID, projectId: UUID?) {
        guard var s = sessions[id], s.projectId != projectId else { return }
        s.projectId = projectId
        sessions[id] = s
        persistAsync(s)
        NotificationCenter.default.post(
            name: .chatSessionProjectDidChange,
            object: nil,
            userInfo: ["sessionId": id, "projectId": projectId as Any]
        )
    }
    /// Detach every session from a deleted project, then drop the project
    /// record itself. Call this instead of `ProjectManager.delete` directly.
    func deleteProject(id: UUID) {
        for (sid, var s) in sessions where s.projectId == id {
            s.projectId = nil
            sessions[sid] = s
            persistAsync(s)
        }
        // `ProjectManager` is `@MainActor`; this manager isn't statically
        // isolated, so hop explicitly rather than assume the caller's thread.
        Task { @MainActor in
            ProjectManager.shared.delete(id: id)
        }
        NotificationCenter.default.post(
            name: .chatSessionProjectDidChange,
            object: nil,
            userInfo: ["clearedProjectId": id]
        )
    }
    /// Sessions belonging to a given project, newest first.
    func sessions(forProject projectId: UUID) -> [ChatSessionData] {
        Array(sessions.values)
            .filter { $0.projectId == projectId }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    func refresh() { loadFromDisk() }

    // MARK: - Disk persistence

    private func loadFromDisk() {
        // Land queued writes first (`saveAsync`, the metadata setters), so a
        // reload never reads an older copy than the one in memory.
        Self.persistQueue.sync {}
        let dir = OsaurusPaths.sessions()
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil)
        else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: [UUID: ChatSessionData] = [:]
        for file in files where file.pathExtension == "json" {
            guard
                let data = try? Data(contentsOf: file),
                let session = try? decoder.decode(ChatSessionData.self, from: data),
                !isDeleted(session.id),
                !session.isRawInferenceRecord
            else { continue }
            loaded[session.id] = session
        }
        sessions = loaded
        print("[Osaurus Intel] Loaded \(loaded.count) chat session(s) from disk")
    }

    private func persist(_ data: ChatSessionData, generation: UInt64, to destination: URL? = nil) {
        guard !isDeleted(data.id) else { return }
        let fileURL = destination ?? OsaurusPaths.sessionFile(for: data.id)
        let dir = fileURL.deletingLastPathComponent()
        OsaurusPaths.ensureExistsSilent(dir)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let outcome: SaveOutcome
        do {
            let encoded = try encoder.encode(data)
            // Check and write under one lock so a newer snapshot cannot be
            // overtaken between the staleness check and the disk write.
            writeLock.lock()
            defer { writeLock.unlock() }
            guard writeGenerations[data.id] == generation else { return }
            try encoded.write(to: fileURL, options: .atomic)
            outcome = .written
        } catch {
            print("[ChatSessionsManager] Failed to save session \(data.id): \(error)")
            outcome = .failed
        }
        reportSave(outcome, id: data.id)
    }

    // MARK: - Unsaved chats (upstream `ChatSessionStore` save retry, #1737 / #2736)
    //
    // A write that fails (disk full, permissions, a vanished volume) used to
    // be dropped silently: the chat looked fine until relaunch. As upstream,
    // the chat is marked unsaved (`ChatPersistenceNotice` shows it with
    // Retry) and the latest in-memory snapshot is written again after 2 s.

    private enum SaveOutcome { case written, failed }
    private var retryScheduled = false

    private func reportSave(_ outcome: SaveOutcome, id: UUID) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                switch outcome {
                case .written:
                    ChatPersistenceStatus.shared.unsaved.remove(id)
                case .failed:
                    ChatPersistenceStatus.shared.unsaved.insert(id)
                    scheduleSaveRetry()
                }
            }
        }
    }

    @MainActor private func scheduleSaveRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            MainActor.assumeIsolated {
                retryScheduled = false
                retryUnsaved()
            }
        }
    }

    /// Write every unsaved chat's latest snapshot again (the notice's Retry).
    @MainActor func retryUnsaved() {
        for id in ChatPersistenceStatus.shared.unsaved {
            guard let data = sessions[id], !isDeleted(id) else {
                ChatPersistenceStatus.shared.unsaved.remove(id)
                continue
            }
            persistAsync(data)
        }
    }

    private func nextWriteGeneration(for id: UUID) -> UInt64 {
        writeLock.lock()
        defer { writeLock.unlock() }
        let next = (writeGenerations[id] ?? 0) &+ 1
        writeGenerations[id] = next
        return next
    }

    /// Same encode-and-write as `persist`, off the calling thread. For
    /// metadata-only mutations (`rename`, `setArchived`) where the in-memory
    /// `sessions` dict is already updated synchronously, so nothing depends
    /// on the disk write completing before the caller returns.
    private static let persistQueue = DispatchQueue(
        label: "ai.osaurus.chatSessionsManager.persist", qos: .utility)
    private func persistAsync(_ data: ChatSessionData) {
        // Resolve the root now. Tests and migration tools can swap the storage
        // override while queued work is pending; a delayed path lookup must not
        // write the old session into the newly selected root.
        let fileURL = OsaurusPaths.sessionFile(for: data.id)
        let generation = nextWriteGeneration(for: data.id)
        Self.persistQueue.async { [self] in
            persist(data, generation: generation, to: fileURL)
        }
    }

    #if DEBUG
        /// Holds queued metadata writes so a test can interleave a newer save.
        static func _suspendBackgroundWritesForTesting() { persistQueue.suspend() }
        /// Releases and drains queued metadata writes.
        static func _resumeBackgroundWritesForTesting() {
            persistQueue.resume()
            persistQueue.sync {}
        }
    #endif

    private func removeFromDisk(at fileURL: URL) {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func isDeleted(_ id: UUID) -> Bool {
        deletionLock.lock()
        defer { deletionLock.unlock() }
        return deletedSessionIDs.contains(id)
    }

    func createNew(selectedModel: String? = nil, agentId: UUID? = nil) -> UUID {
        let id = UUID()
        let resolvedAgentId = agentId ?? Agent.defaultId
        let resolvedModel = selectedModel ?? AgentManager.shared.effectiveModel(for: resolvedAgentId)
        sessions[id] = ChatSessionData(
            id: id,
            selectedModel: resolvedModel,
            agentId: resolvedAgentId
        )
        return id
    }

    /// Sessions filtered by agent, newest first. Mirrors the real
    /// `ChatSessionsManager` (Managers/ChatSessionsManager.swift, excluded
    /// on Intel): the Default agent (or `nil`) is the see-all lens and
    /// returns every session; a custom agent returns only its own chats.
    /// M12 Gap 1 follow-up (Renée 2026-06-03): the prior stub ignored
    /// `agentId`, so the sidebar showed every agent's history even when a
    /// custom agent like "Uga Buga" was active in the toolbar pill.
    func sessions(for agentId: UUID?) -> [ChatSessionData] {
        let all = Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt }
        if agentId == nil || agentId == Agent.defaultId {
            return all
        }
        return all.filter { $0.agentId == agentId }
    }
    func session(for id: UUID) -> ChatSessionData? { sessions[id] }
}

// MARK: - Hotkey (Intel stub)
//
// Upstream `Hotkey` is defined inside the excluded
// `Models/Chat/ChatConfiguration.swift`. Mirror the public surface
// byte-for-byte so `ConfigurationView`'s chat-hotkey picker row
// (un-body-swapped in M11 Phase 11.A.3.1) type-checks. The Intel
// build doesn't currently register a global hotkey through
// `HotKeyManager` (excluded), but the field is still wired through
// the config so persistence survives the round-trip.
public struct Hotkey: Codable, Equatable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32
    public let displayString: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayString: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayString = displayString
    }
}

// MARK: - PreflightSearchMode (Intel stub)
//
// Upstream `PreflightSearchMode` lives in the excluded
// `Services/Context/PreflightCapabilitySearch.swift`. The view binds
// the `.balanced` case and presents the four-way picker; persistence
// goes through the conformer's `preflightSearchMode` field. Search
// is amputated on Intel so the field's value never drives real
// behavior — it just keeps the picker's binding alive.
public enum PreflightSearchMode: String, Codable, CaseIterable, Sendable {
    case off, narrow, balanced, wide

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .narrow: return "Narrow"
        case .balanced: return "Balanced"
        case .wide: return "Wide"
        }
    }

    /// Help text shown beneath the segmented picker in
    /// `ConfigurationView`. Mirrors upstream verbatim — even though
    /// preflight search is amputated on Intel, the picker still
    /// renders + binds, and the explainer keeps the UI honest about
    /// what each mode would do.
    public var helpText: String {
        switch self {
        case .off: return "Disable pre-flight search. Only explicit tool calls are used."
        case .narrow: return "Minimal tool injection. Up to 2 tools loaded."
        case .balanced: return "Default. Up to 5 relevant tools loaded."
        case .wide: return "Aggressive search. Up to 15 tools loaded, may increase prompt size."
        }
    }
}

// MARK: - ChatConfiguration
//
// Extended in M11 Phase 11.A.3.0 to mirror more of the upstream
// public surface so `ConfigurationView` (un-body-swapped in 11.A.3.1)
// can bind to its rows. Fields whose backing subsystem is amputated
// on Intel (CoreModel picker, workMax* runtime, preflightSearchMode)
// still persist via the shared singleton so the view's two-way
// bindings work — they just don't drive real behavior. Persistence
// is in-memory per process; `ChatConfigurationStore.save` is a no-op
// (config doesn't survive Intel app restarts yet).

final class ChatConfiguration: @unchecked Sendable {
    // Load persisted settings from ~/.osaurus/config/chat.json the first time
    // the singleton is touched, so Settings survive app restart (M11 follow-up
    // that previously left the Intel config in-memory only).
    static let shared: ChatConfiguration = {
        let c = ChatConfiguration()
        c.loadFromDiskIfPresent()
        return c
    }()

    // Tool / generation behaviour
    var maxToolAttempts: Int? = nil
    // Kept as `Double?` to match the consumer at `ChatView.swift:2148`
    // (which forwards it to a `Double?` API). Upstream uses `Float?`
    // here; the Intel divergence is intentional and bridged at the
    // call-site Bool / numeric conversion if needed.
    var topPOverride: Double? = nil

    // Chat-side defaults
    var hotkey: Hotkey? = nil
    var systemPrompt: String = ""
    var temperature: Float? = nil
    var maxTokens: Int? = nil
    var contextLength: Int? = 128000
    /// Global Context Window Cap (upstream #3550): only ever lowers a model's
    /// window; nil follows each model. A custom agent can set a lower cap of
    /// its own (`generation_settings.context_length_cap`).
    var contextLengthCap: Int? = nil
    var defaultModel: String? = nil
    var enableClipboardMonitoring: Bool = true
    // Upstream 5bb946f7: background Core-Model title generation after
    // the first exchange. On Intel this is served by CloudChatEngine
    // (see `ChatView.generateLLMTitle`), which predates this port and
    // already ran unconditionally; this flag makes it an opt-out,
    // default-on to preserve existing behavior on upgrade.
    var autoGenerateChatTitles: Bool = true
    /// Upstream follow-up suggestions after each reply (`W-chat-ux`). On by
    /// default like upstream (decision 3f); runs on the core model, else
    /// the chat's model.
    var generateFollowUpSuggestions: Bool = true
    /// Upstream compaction model (Settings › Conversation › Advanced ›
    /// Compaction Model). Unset means the chat's current model summarizes.
    var compactionModelProvider: String? = nil
    var compactionModelName: String? = nil
    /// Upstream #3258 automatic compaction between tool batches, **opt-in and
    /// off by default on Intel** (Renée, 2026-12-02): each compaction is an
    /// extra request to the compaction model, which is paid when it is a
    /// cloud model. `chat.json` key `autoCompactLongChats`.
    var autoCompactLongChats: Bool = false
    /// `provider/name`, a bare name, or nil when unset (upstream).
    var compactionModelIdentifier: String? {
        guard let name = compactionModelName, !name.isEmpty else { return nil }
        if let provider = compactionModelProvider, !provider.isEmpty {
            return "\(provider)/\(name)"
        }
        return name
    }
    /// Upstream #2892 background description backfill. **Opt-in, off by
    /// default on Intel** (Renée, 2026-09-29): every call is a paid cloud
    /// request with the agent's own model.
    var backfillAgentDescriptions: Bool = false
    /// Upstream #2907 part A: how long per-chat file history is kept
    /// (Privacy → Storage → File History). Default: until the chat is
    /// deleted, as upstream.
    var fileHistoryRetention: FileHistoryRetention = .keepUntilChatDeleted
    var defaultToolSelectionMode: Any? = nil
    var defaultManualToolNames: [String]? = nil

    // Core (local) model picker — amputated on Intel.
    var coreModelProvider: String? = nil
    var coreModelName: String? = nil
    var coreModelIdentifier: String? {
        guard let provider = coreModelProvider, let name = coreModelName else { return nil }
        return "\(provider)/\(name)"
    }
    /// What a Core Model request names: the provider-qualified identifier, so
    /// the engine reaches the provider that was picked, else the bare name an
    /// older setting stored without one.
    var coreModelRequestId: String? {
        if let name = coreModelName, name.isEmpty { return nil }
        if let provider = coreModelProvider, provider.isEmpty { return coreModelName }
        return coreModelIdentifier ?? coreModelName
    }

    // Work-agent runtime — used by upstream's local agent loop.
    var workTemperature: Float? = nil
    var workMaxTokens: Int? = nil
    var workTopPOverride: Float? = nil
    var workMaxIterations: Int? = nil

    // Preflight search mode — picker binds even though search is
    // amputated. Stored for round-trip integrity.
    var preflightSearchMode: PreflightSearchMode? = nil

    init() {}

    /// Designated init mirroring upstream's struct init. Upstream is a
    /// value type; on Intel `ChatConfiguration` is a class with a
    /// shared singleton, so this convenience init creates a NEW
    /// instance carrying the parameters. `ChatConfigurationStore.save(_:)`
    /// copies the fields from the passed instance into the shared
    /// singleton, keeping the call sites that do
    /// `let cfg = ChatConfiguration(...); save(cfg)` working
    /// byte-for-byte without view-side changes.
    convenience init(
        hotkey: Hotkey?,
        systemPrompt: String,
        temperature: Float? = nil,
        maxTokens: Int? = nil,
        contextLength: Int? = nil,
        // Accepts `Float?` to match the view's `parsedTopP: Float?`
        // call site; stored internally as `Double?` (the type
        // `ChatView.swift:2148` consumes). Bridged in the body.
        topPOverride: Float? = nil,
        maxToolAttempts: Int? = nil,
        defaultModel: String? = nil,
        coreModelProvider: String? = nil,
        coreModelName: String? = nil,
        workTemperature: Float? = nil,
        workMaxTokens: Int? = nil,
        workTopPOverride: Float? = nil,
        workMaxIterations: Int? = nil,
        preflightSearchMode: PreflightSearchMode? = nil,
        defaultToolSelectionMode: Any? = nil,
        defaultManualToolNames: [String]? = nil,
        enableClipboardMonitoring: Bool = true,
        autoGenerateChatTitles: Bool = true,
        generateFollowUpSuggestions: Bool = true,
        backfillAgentDescriptions: Bool = false
    ) {
        self.init()
        self.hotkey = hotkey
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.contextLength = contextLength
        self.topPOverride = topPOverride.map(Double.init)
        self.maxToolAttempts = maxToolAttempts
        self.defaultModel = defaultModel
        self.coreModelProvider = coreModelProvider
        self.coreModelName = coreModelName
        self.workTemperature = workTemperature
        self.workMaxTokens = workMaxTokens
        self.workTopPOverride = workTopPOverride
        self.workMaxIterations = workMaxIterations
        self.preflightSearchMode = preflightSearchMode
        self.defaultToolSelectionMode = defaultToolSelectionMode
        self.defaultManualToolNames = defaultManualToolNames
        self.enableClipboardMonitoring = enableClipboardMonitoring
        self.autoGenerateChatTitles = autoGenerateChatTitles
        self.generateFollowUpSuggestions = generateFollowUpSuggestions
        self.backfillAgentDescriptions = backfillAgentDescriptions
    }

    /// Copy every editable field from another instance into self.
    /// Used by `ChatConfigurationStore.save(_:)` to fold a freshly-
    /// constructed `ChatConfiguration` into the shared singleton.
    func adopt(_ other: ChatConfiguration) {
        self.hotkey = other.hotkey
        self.systemPrompt = other.systemPrompt
        self.temperature = other.temperature
        self.maxTokens = other.maxTokens
        self.contextLength = other.contextLength
        self.contextLengthCap = other.contextLengthCap
        self.topPOverride = other.topPOverride
        self.maxToolAttempts = other.maxToolAttempts
        self.defaultModel = other.defaultModel
        self.coreModelProvider = other.coreModelProvider
        self.coreModelName = other.coreModelName
        self.workTemperature = other.workTemperature
        self.workMaxTokens = other.workMaxTokens
        self.workTopPOverride = other.workTopPOverride
        self.workMaxIterations = other.workMaxIterations
        self.preflightSearchMode = other.preflightSearchMode
        self.defaultToolSelectionMode = other.defaultToolSelectionMode
        self.defaultManualToolNames = other.defaultManualToolNames
        self.enableClipboardMonitoring = other.enableClipboardMonitoring
        self.autoGenerateChatTitles = other.autoGenerateChatTitles
        self.generateFollowUpSuggestions = other.generateFollowUpSuggestions
        self.compactionModelProvider = other.compactionModelProvider
        self.compactionModelName = other.compactionModelName
        self.autoCompactLongChats = other.autoCompactLongChats
        self.backfillAgentDescriptions = other.backfillAgentDescriptions
        self.fileHistoryRetention = other.fileHistoryRetention
    }

    static func load() -> ChatConfiguration { shared }

    /// Mirrors `ChatConfiguration.default` from upstream. Upstream
    /// is a value-type static factory; the Intel class equivalent
    /// returns the shared singleton so call-site identity checks
    /// (`config == .default`) hold for the duration of a process.
    static var `default`: ChatConfiguration { shared }

    // MARK: - Disk persistence (Intel restore)
    //
    // Codable snapshot of the JSON-friendly fields. Keys match upstream's
    // `config/chat.json` so a file written by the Apple-Silicon app (or a
    // migrated one) round-trips. `defaultToolSelectionMode` (`Any?`) is the
    // only field intentionally excluded — it is not Codable and is re-derived
    // from `defaultManualToolNames` at the call site.
    private struct DiskSnapshot: Codable {
        // `disableTools` (upstream #2505): deliberately absent. A stale key in
        // an existing chat.json is ignored on decode and not written back.
        var maxToolAttempts: Int? = nil
        var topPOverride: Double? = nil
        var hotkey: Hotkey? = nil
        var systemPrompt: String? = nil
        var temperature: Float? = nil
        var maxTokens: Int? = nil
        var contextLength: Int? = nil
        var contextLengthCap: Int? = nil
        var defaultModel: String? = nil
        var enableClipboardMonitoring: Bool? = nil
        var autoGenerateChatTitles: Bool? = nil
        var generateFollowUpSuggestions: Bool? = nil
        var compactionModelProvider: String? = nil
        var compactionModelName: String? = nil
        var autoCompactLongChats: Bool? = nil
        var backfillAgentDescriptions: Bool? = nil
        var fileHistoryRetention: FileHistoryRetention? = nil
        var defaultManualToolNames: [String]? = nil
        var coreModelProvider: String? = nil
        var coreModelName: String? = nil
        var workTemperature: Float? = nil
        var workMaxTokens: Int? = nil
        var workTopPOverride: Float? = nil
        var workMaxIterations: Int? = nil
        var preflightSearchMode: PreflightSearchMode? = nil
    }

    /// Apply any persisted values from `config/chat.json`. Only non-nil keys
    /// overwrite defaults, so a partial file (or an upstream file with extra
    /// keys we ignore) is safe.
    func loadFromDiskIfPresent() {
        guard let data = try? Data(contentsOf: OsaurusPaths.chatConfigFile()),
            let s = try? JSONDecoder().decode(DiskSnapshot.self, from: data)
        else {
            print("[ChatConfiguration] loadFromDisk: no file at \(OsaurusPaths.chatConfigFile().path)")
            return
        }
        print("[ChatConfiguration] loadFromDisk: coreModel=\(s.coreModelProvider ?? "nil")/\(s.coreModelName ?? "nil") maxToolAttempts=\(String(describing: s.maxToolAttempts))")
        if let v = s.maxToolAttempts { maxToolAttempts = v }
        if let v = s.topPOverride { topPOverride = v }
        if let v = s.hotkey { hotkey = v }
        if let v = s.systemPrompt { systemPrompt = v }
        if let v = s.temperature { temperature = v }
        if let v = s.maxTokens { maxTokens = v }
        if let v = s.contextLength { contextLength = v }
        contextLengthCap = s.contextLengthCap
        if let v = s.defaultModel { defaultModel = v }
        if let v = s.enableClipboardMonitoring { enableClipboardMonitoring = v }
        if let v = s.autoGenerateChatTitles { autoGenerateChatTitles = v }
        if let v = s.generateFollowUpSuggestions { generateFollowUpSuggestions = v }
        compactionModelProvider = s.compactionModelProvider
        compactionModelName = s.compactionModelName
        if let v = s.autoCompactLongChats { autoCompactLongChats = v }
        if let v = s.backfillAgentDescriptions { backfillAgentDescriptions = v }
        if let v = s.fileHistoryRetention { fileHistoryRetention = v }
        if let v = s.defaultManualToolNames { defaultManualToolNames = v }
        if let v = s.coreModelProvider { coreModelProvider = v }
        if let v = s.coreModelName { coreModelName = v }
        if let v = s.workTemperature { workTemperature = v }
        if let v = s.workMaxTokens { workMaxTokens = v }
        if let v = s.workTopPOverride { workTopPOverride = v }
        if let v = s.workMaxIterations { workMaxIterations = v }
        if let v = s.preflightSearchMode { preflightSearchMode = v }
    }

    /// Write the current settings to `config/chat.json` atomically.
    func persistToDisk() {
        var s = DiskSnapshot()
        s.maxToolAttempts = maxToolAttempts
        s.topPOverride = topPOverride
        s.hotkey = hotkey
        s.systemPrompt = systemPrompt
        s.temperature = temperature
        s.maxTokens = maxTokens
        s.contextLength = contextLength
        s.contextLengthCap = contextLengthCap
        s.defaultModel = defaultModel
        s.enableClipboardMonitoring = enableClipboardMonitoring
        s.autoGenerateChatTitles = autoGenerateChatTitles
        s.generateFollowUpSuggestions = generateFollowUpSuggestions
        s.compactionModelProvider = compactionModelProvider
        s.compactionModelName = compactionModelName
        s.autoCompactLongChats = autoCompactLongChats
        s.backfillAgentDescriptions = backfillAgentDescriptions
        s.fileHistoryRetention = fileHistoryRetention
        s.defaultManualToolNames = defaultManualToolNames
        s.coreModelProvider = coreModelProvider
        s.coreModelName = coreModelName
        s.workTemperature = workTemperature
        s.workMaxTokens = workMaxTokens
        s.workTopPOverride = workTopPOverride
        s.workMaxIterations = workMaxIterations
        s.preflightSearchMode = preflightSearchMode

        let url = OsaurusPaths.chatConfigFile()
        OsaurusPaths.ensureExistsSilent(url.deletingLastPathComponent())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(s) {
            try? data.write(to: url, options: [.atomic])
            print("[ChatConfiguration] persistToDisk: wrote coreModel=\(s.coreModelProvider ?? "nil")/\(s.coreModelName ?? "nil") → \(url.path)")
        } else {
            print("[ChatConfiguration] persistToDisk: ENCODE FAILED")
        }
    }
}

// MARK: - ManagementBadgeStore (Intel stub — M11)
//
// Upstream coalesces every sidebar-badge data source (ModelManager,
// RemoteProviderManager, AgentManager, PluginRepositoryService,
// SandboxPluginLibrary, SpeechModelManager) into a single throttled
// snapshot so the Management view's body doesn't re-render on every
// model-download progress chunk. On Intel none of those sources have
// badge content to publish (local-model installs amputated, sandbox
// amputated, speech amputated), so only Approvals and Tasks are published.

struct ManagementBadgeSnapshot: Sendable, Equatable {
    var counts: [ManagementTab: Int] = [:]
    var highlights: Set<ManagementTab> = []
}

@MainActor
final class ManagementBadgeStore: ObservableObject {
    static let shared = ManagementBadgeStore()
    @Published var snapshot = ManagementBadgeSnapshot()

    private var cancellables: Set<AnyCancellable> = []

    /// Intel publishes two tabs; every other source stays empty, as above.
    ///
    /// Approvals: requests that block a run, the same
    /// `AttentionCenter.blockingCount` the menu-bar icon shows (#3583).
    /// Tasks: `TaskStore.activeCount`, highlighted while a task waits on
    /// you, as upstream's `ManagementBadgeStore`. Driven by the two
    /// publishers, so nothing polls.
    init(center: AttentionCenter = .shared, tasks: TaskStore = .shared) {
        publish(center, tasks)
        // `@Published` fires before the value changes, so re-read on the
        // next main-loop turn.
        let changes: [AnyPublisher<Void, Never>] = [
            center.$pending.map { _ in () }.eraseToAnyPublisher(),
            tasks.$tasks.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak center, weak tasks] _ in
                guard let self, let center, let tasks else { return }
                self.publish(center, tasks)
            }
            .store(in: &cancellables)
    }

    private func publish(_ center: AttentionCenter, _ tasks: TaskStore) {
        var next = ManagementBadgeSnapshot()
        let waiting = center.blockingCount
        if waiting > 0 {
            next.counts[.approvals] = waiting
            next.highlights.insert(.approvals)
        }
        if tasks.activeCount > 0 {
            next.counts[.tasks] = tasks.activeCount
        }
        if !tasks.waitingOnYouTasks.isEmpty {
            next.highlights.insert(.tasks)
        }
        if next != snapshot {
            snapshot = next
        }
    }
}

// MARK: - IncomingPairCoordinator (Intel stub — M11)
//
// Upstream surfaces `osaurus://...?pair=...` deeplinks here. The
// pairing services + Bonjour discovery are excluded on Intel, so no
// invite ever lands; ManagementView's `.sheet(...)` binding reads
// `pendingInvite` and stays nil.

@MainActor
final class IncomingPairCoordinator: ObservableObject {
    static let shared = IncomingPairCoordinator()
    @Published var pendingInvite: AgentInvite? = nil
}

// MARK: - AgentInvite (Intel stub — M11)
//
// Upstream `AgentInvite` lives in the excluded
// `Models/Agent/AgentInvite.swift`. We only need an empty Identifiable
// struct here so the `.sheet(item:)` binding type-checks; the sheet
// itself is body-swapped to `AppleSiliconOnlyTab` upstream.

struct AgentInvite: Identifiable, Sendable, Equatable {
    let id = UUID()
}

#endif
