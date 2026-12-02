//
//  IntelAgentConformers.swift
//  OsaurusCore
//
//  Intel fork — conformer surfaces for the AgentsView restoration
//  (M11 Phase 11.A.4). AgentDetailView is the front-end for the entire
//  agent-database subsystem (per-agent SQLite, schedules, watchers,
//  pinned facts, episodes, dynamic tools, relay/Bonjour, agent bundles,
//  per-agent voice). Almost all of that is amputated on Intel, so these
//  stubs exist to let the upstream view tree compile + render, with the
//  amputated sub-features falling through to `AppleSiliconOnlyTab`
//  placeholders.
//
//  Created in M11 Phase 11.A.4.0. The companion un-body-swap of
//  AgentsView lands in 11.A.4.1.
//

#if OSAURUS_INTEL

import AppKit
import Foundation
import SwiftUI

// MARK: - Notification surface

extension Notification.Name {
    /// Posted by the deeplink router to focus a specific agent's detail
    /// view. Amputated on Intel (no deeplink routing for agents yet),
    /// but the name must exist for the observer in AgentsView.
    static let agentDetailDeeplink = Notification.Name("agentDetailDeeplink")
    /// Posted by AgentManager when an agent's config changes (capability
    /// picker writes). M12 follow-up — AgentCapabilityManagerView observes it.
    static let agentUpdated = Notification.Name("agentUpdated")
    /// Posted from `AgentManager.add(_:)` after the new agent is persisted
    /// and an address has been assigned (best effort). `userInfo["agentId"]`
    /// is the new agent's UUID. Subscribed by `PluginManager` so plugins
    /// receive an initial config + tunnel-URL push for the new agent
    /// (otherwise plugins only see the agent on the next force-reload).
    static let agentAdded = Notification.Name("agentAdded")
    /// Posted from `AgentManager.delete(id:)` after the agent record is
    /// removed. `userInfo["agentId"]` is the deleted agent's UUID.
    /// Subscribed by `PluginManager` to push `tunnel_url=""` (so plugins
    /// like Telegram can deregister webhooks) and to clean up per-agent
    /// keychain secrets that would otherwise be orphaned.
    static let agentRemoved = Notification.Name("agentRemoved")
    /// Edge-triggered by `AgentDatabase` when an agent's database crosses its
    /// storage soft-warning threshold (userInfo: agentId, percent, usedBytes,
    /// limitBytes). Upstream declares it in the excluded AgentManager.swift.
    static let agentStorageWarn = Notification.Name("agentStorageWarn")
    /// `schedulesChanged` now comes from the real ScheduleManager
    /// (Managers/ScheduleManager.swift), un-excluded in M13 Schedules restore.
    /// `watchersChanged` now comes from the real WatcherManager
    /// (Managers/WatcherManager.swift), un-excluded in the M9 Watchers restore.
    // `mcpProviderStatusChanged` now comes from the real MCPProviderManager
    // (Managers/MCPProviderManager.swift), un-excluded in M12 follow-up.
}

// MARK: - MCP Provider Manager
//
// M12 follow-up (Renée 2026-06-03): the real `MCPProviderManager`
// (Managers/MCPProviderManager.swift) is un-excluded so Tools → Remote manages
// real remote MCP providers (MCP runs on Intel; the bridge serves on :1338).
// The HTTP transport works as-is; the stdio transport — which runs MCP servers
// inside the amputated sandbox — is gated `#if !OSAURUS_INTEL`. This hollow
// stub is therefore removed.

// MARK: - Sandbox Plugin Library (Intel stub)
//
// `ToolsManagerView` lists `pluginLibrary.plugins` + calls `.save(_:)`.
// Sandbox plugins (the model) are available (un-excluded), but the
// library runtime is amputated, so the list stays empty.
@MainActor
final class SandboxPluginLibrary: ObservableObject, @unchecked Sendable {
    static let shared = SandboxPluginLibrary()
    @Published private(set) var plugins: [SandboxPlugin] = []
    private init() {}
    func save(_ plugin: SandboxPlugin) {}
    func update(oldId: String, plugin: SandboxPlugin) {}
    func delete(id: String) {}
    @discardableResult
    func importFromFile(_ url: URL) throws -> SandboxPlugin {
        throw NSError(
            domain: "SandboxPluginLibrary",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Sandbox plugin import is unavailable on Intel."]
        )
    }
    func exportData(for pluginId: String) -> Data? { nil }
}

extension SandboxPlugin {
    /// An empty plugin for the "Create Plugin" editor. Upstream has
    /// this; Intel provides it so `SandboxPluginEditorView(plugin: .blank())`
    /// type-checks (the editor itself is the AppleSiliconOnly placeholder).
    static func blank() -> SandboxPlugin {
        SandboxPlugin(name: "", description: "")
    }
}

// MARK: - Agent delete result

/// Mirrors upstream `AgentDeleteResult` (Managers/AgentManager.swift).
/// The Intel `AgentManager.delete(id:)` returns this so the view's
/// `result.deleted` check type-checks.
public struct AgentDeleteResult: Sendable {
    public let deleted: Bool
    public let sandboxCleanupNotice: SandboxCleanupNotice?

    public init(deleted: Bool, sandboxCleanupNotice: SandboxCleanupNotice? = nil) {
        self.deleted = deleted
        self.sandboxCleanupNotice = sandboxCleanupNotice
    }
}

/// Sandbox cleanup is amputated on Intel; the notice type exists only
/// so the delete-result surface compiles.
public struct SandboxCleanupNotice: Sendable {
    public let title: String
    public let message: String
    public init(title: String = "Sandbox Cleanup", message: String = "") {
        self.title = title
        self.message = message
    }
}

// Relay: the real `RelayTunnelManager` and `AgentRelayStatus`
// (Networking/RelayTunnelManager.swift), un-excluded with `W-identity-mobile`
// stage 4 (docs/IDENTITY_MOBILE_INTEL.md).

// ScheduleManager is now the real one (Managers/ScheduleManager.swift),
// un-excluded in the M13 Schedules restore.

// WatcherManager is now the real one (Managers/WatcherManager.swift),
// un-excluded in the M9 Watchers restore — FSEvents monitoring dispatches
// through the (un-excluded) TaskDispatcher pipeline, same as Schedules.

// MARK: - Remote Agent Manager (Intel stub)

@MainActor
final class RemoteAgentManager: ObservableObject, @unchecked Sendable {
    static let shared = RemoteAgentManager()
    @Published private(set) var remoteAgents: [RemoteAgent] = []
    private init() {}
    func refresh() {}
    func remoteAgent(id: UUID) -> RemoteAgent? { nil }
    /// Upstream overload used by `AgentTargetResolver` (workspace targets).
    func remoteAgent(forAddress address: String, workspaceId: String?) -> RemoteAgent? { nil }
    @discardableResult
    func remove(id: UUID) -> Bool { false }
}

// Agent Bundle Service: the real one (Services/AgentBridge/AgentBundleService.swift),
// un-excluded with Release 3 of docs/AGENT_DATABASE_INTEL_PLAN.md.

// Agent Secrets Keychain: the real one (Services/Keychain/AgentSecretsKeychain.swift),
// un-excluded 2026-10-11 with W-keychain-layer. The old stub dropped every save.

// MARK: - Agent Store (Intel stub)

enum AgentStore {
    static func save(_ agent: Agent) {}
    static func delete(id: UUID) -> Bool { false }
    static func loadAll() -> [Agent] { [] }

    /// The identity fields of an agent record this build could not decode
    /// (upstream #3392).
    struct ReservedIdentity: Equatable, Sendable {
        let index: UInt32?
        let deviceScope: String?
        let address: String?
    }

    private struct IdentityStub: Decodable {
        let agentIndex: UInt32?
        let agentDeviceScope: String?
        let agentAddress: String?
    }

    /// Identity slots held by agent files `AgentManager.reload` skips because
    /// they fail to decode here (written by a newer or older build). Minting
    /// must still treat their index and address as taken: reusing them gives
    /// a second agent the same address once a build that reads both files
    /// runs. Scans the directory on every call, so it is for minting only.
    /// (Intel: the loaded set is whatever decodes as `Agent`, like `reload`.)
    static func reservedIdentities() -> [ReservedIdentity] {
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: OsaurusPaths.agents(), includingPropertiesForKeys: nil)
        else { return [] }
        let agentDecoder = JSONDecoder()
        agentDecoder.dateDecodingStrategy = .iso8601
        let stubDecoder = JSONDecoder()
        return files.compactMap { file -> ReservedIdentity? in
            guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
                (try? agentDecoder.decode(Agent.self, from: data)) == nil,
                let stub = try? stubDecoder.decode(IdentityStub.self, from: data),
                stub.agentIndex != nil || stub.agentAddress != nil
            else { return nil }
            return ReservedIdentity(
                index: stub.agentIndex, deviceScope: stub.agentDeviceScope, address: stub.agentAddress)
        }
    }
}

// MARK: - Chat History Database (Intel: reads ChatSessionsManager)
//
// Upstream's conversation store (the SQLite `ChatHistoryDatabase`, since 1.0
// `SyncConversationStore` on the proprietary arm64-only `OsaurusSync` core)
// can't run on Intel, whose chats are `ChatSessionsManager`'s per-session
// JSON. These are upstream's `ConversationStore` queries over that store.
// Until 2026-11-11 (`W-cov-reaudit` 5a) they were stubs: a plugin or HTTP
// caller's `externalSessionKey` never reattached to its saved chat, the
// AppleScript agent never saw the session's last request, and the agent
// detail history list showed no turn counts.

final class ChatHistoryDatabase: @unchecked Sendable {
    static let shared = ChatHistoryDatabase()
    private init() {}

    /// `ChatSessionsManager.sessions` is main-thread state.
    private func onMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    /// Per-session turn counts; `agentId == nil` counts every session.
    func turnCounts(forAgent agentId: UUID?) -> [UUID: Int] {
        onMain {
            var counts: [UUID: Int] = [:]
            for session in ChatSessionsManager.shared.sessions.values
            where agentId == nil || session.agentId == agentId {
                counts[session.id] = session.turns.count
            }
            return counts
        }
    }

    func open() throws {}

    /// The newest session for `externalKey` from `source` and `agentId`
    /// (upstream: same key, same agent, latest `updatedAt`).
    func findSession(source: SessionSource, externalKey: String, agentId: UUID?) -> ChatSessionData? {
        findSession(externalKey: externalKey, agentId: agentId) { $0.source == source }
    }

    func findSession(pluginId: String, externalKey: String, agentId: UUID?) -> ChatSessionData? {
        findSession(externalKey: externalKey, agentId: agentId) { $0.sourcePluginId == pluginId }
    }

    private func findSession(
        externalKey: String,
        agentId: UUID?,
        where matches: (ChatSessionData) -> Bool
    ) -> ChatSessionData? {
        onMain {
            ChatSessionsManager.shared.sessions.values
                .filter { $0.externalSessionKey == externalKey && $0.agentId == agentId && matches($0) }
                .max { $0.updatedAt < $1.updatedAt }
        }
    }

    func loadSession(id: UUID) -> ChatSessionData? {
        onMain { ChatSessionsManager.shared.session(for: id) }
    }
}

// SchedulerDatabase is now the real one (Storage/SchedulerDatabase.swift),
// un-excluded in the M13 Schedules restore.

// Local Agent Bridge: the real one (Services/AgentBridge/LocalAgentBridge.swift).

// MARK: - JSONValue (mirrored from excluded OpenAIAPI.swift)
//
// `JSONValue` is the recursive JSON value type the upstream tool-spec
// machinery uses. It lives in `Models/API/OpenAIAPI.swift` (excluded
// on Intel). `SandboxPlugin` + `ToolRegistry.ToolEntry` (un-excluded /
// extended in M11 Phase 11.B.2) need it. Mirrored byte-for-byte rather
// than un-excluding the whole OpenAI API model graph.
public enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let dict = try? container.decode([String: JSONValue].self) {
            self = .object(dict)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .number(let n): try container.encode(n)
        case .string(let s): try container.encode(s)
        case .array(let arr): try container.encode(arr)
        case .object(let obj): try container.encode(obj)
        }
    }
}

extension JSONValue {
    /// MCP allows an object schema to omit `properties` (common for no-arg
    /// tools), but OpenAI-style validators reject a tool whose
    /// `parameters.properties` is missing. Fills in `properties: {}` on a
    /// top-level object schema; every other shape is returned unchanged.
    /// Upstream `19c6786e7` / `ffbd07bf6`.
    var withEmptyPropertiesIfMissing: JSONValue {
        guard case .object(var schema) = self,
            case .string("object")? = schema["type"]
        else { return self }
        switch schema["properties"] {
        case nil, .null?:
            schema["properties"] = .object([:])
            return .object(schema)
        default:
            return self
        }
    }

    var sendableValue: any Sendable {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let arr): return arr.map { $0.sendableValue }
        case .object(let obj):
            var dict: [String: any Sendable] = [:]
            for (k, v) in obj {
                if case .null = v { continue }
                dict[k] = v.sendableValue
            }
            return dict
        }
    }

    var anyValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let arr): return arr.map { $0.anyValue }
        case .object(let obj):
            var dict: [String: Any] = [:]
            for (k, v) in obj { dict[k] = v.anyValue }
            return dict
        }
    }
}

// MARK: - Foundation Model Service (Intel stub)
//
// ServerView's API-reference example-model picker asks whether the
// Apple Foundation local model is available. It never is on Intel
// (local inference is amputated), so this returns false and the
// example falls back to a cloud model id.
enum FoundationModelService {
    static func isDefaultModelAvailable() -> Bool { false }
}

// MARK: - Agent sub-view placeholders
//
// Every agent-detail tab/sub-view below backs onto an amputated
// subsystem. They render the standard `AppleSiliconOnlyTab` placeholder
// but carry the exact init signatures the upstream AgentDetailView call
// sites use so the un-body-swapped view type-checks.

struct HomeTabView: View {
    let agentId: UUID
    init(agentId: UUID) { self.agentId = agentId }
    var body: some View { AppleSiliconOnlyTab(tabName: "Home", symbol: "house") }
}

struct DataTabView: View {
    let agentId: UUID
    let initialSelectedTable: String?
    init(agentId: UUID, initialSelectedTable: String? = nil) {
        self.agentId = agentId
        self.initialSelectedTable = initialSelectedTable
    }
    var body: some View { AppleSiliconOnlyTab(tabName: "Data", symbol: "cylinder") }
}

struct ActivityTabView: View {
    let agentId: UUID
    init(agentId: UUID) { self.agentId = agentId }
    var body: some View { AppleSiliconOnlyTab(tabName: "Activity", symbol: "waveform.path.ecg") }
}

struct ViewsTabView: View {
    let agentId: UUID
    let initialFocusedViewName: String?
    init(agentId: UUID, initialFocusedViewName: String? = nil) {
        self.agentId = agentId
        self.initialFocusedViewName = initialFocusedViewName
    }
    var body: some View { AppleSiliconOnlyTab(tabName: "Views", symbol: "tablecells") }
}

struct PinnedFactsPanel: View {
    @Environment(\.theme) private var theme

    let facts: [PinnedFact]
    let onDelete: (String) -> Void
    init(facts: [PinnedFact], onDelete: @escaping (String) -> Void) {
        self.facts = facts
        self.onDelete = onDelete
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(facts) { fact in
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(theme.accentColor)
                            .frame(width: 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(fact.content)
                                .font(.system(size: 12))
                                .foregroundColor(theme.primaryText)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 8) {
                                Text("\(Int(fact.salience * 100))% salience")
                                if !fact.tags.isEmpty {
                                    Text(fact.tags.joined(separator: " · "))
                                }
                                Spacer(minLength: 0)
                                Button {
                                    onDelete(fact.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(theme.tertiaryText)
                            }
                            .font(.system(size: 10))
                            .foregroundColor(theme.tertiaryText)
                        }
                    }
                    .padding(.vertical, 10)

                    if fact.id != facts.last?.id {
                        Divider().opacity(0.5)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(maxHeight: 340)
    }
}

struct EpisodeRow: View {
    @Environment(\.theme) private var theme

    let episode: Episode
    init(episode: Episode) { self.episode = episode }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(episode.summary)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(episode.conversationAt)
                    .font(.system(size: 10))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(1)
            }

            if !episode.topics.isEmpty {
                Text(episode.topics.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundColor(theme.accentColor)
                    .lineLimit(2)
            }

            if !episode.decisions.isEmpty || !episode.actionItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if !episode.decisions.isEmpty {
                        Text(localized: "Decisions: \(episode.decisions)")
                    }
                    if !episode.actionItems.isEmpty {
                        Text(localized: "Actions: \(episode.actionItems)")
                    }
                }
                .font(.system(size: 10))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
    }
}

// NOTE: `WatcherEditorSheet` is defined by `WatchersView.swift` (Group B,
// un-body-swapped in M11 Phase 11.B.1) — its real upstream view, not a
// stub. `ScheduleEditorSheet` is now the real one from `SchedulesView.swift`
// (un-body-swapped in the M13 Schedules restore); the Intel stub that used
// to live here was removed to avoid a redeclaration clash.

struct RemoteAgentDetailView: View {
    let remoteId: UUID
    let onBack: () -> Void
    let onRemoved: () -> Void
    let onChat: (RemoteAgent) -> Void
    init(
        remoteId: UUID,
        onBack: @escaping () -> Void,
        onRemoved: @escaping () -> Void,
        onChat: @escaping (RemoteAgent) -> Void
    ) {
        self.remoteId = remoteId
        self.onBack = onBack
        self.onRemoved = onRemoved
        self.onChat = onChat
    }
    var body: some View { AppleSiliconOnlyTab(tabName: "Remote Agent", symbol: "antenna.radiowaves.left.and.right") }
}

// NOTE: `RemoteAgentCard` (Views/Agent/RemoteAgentViews.swift) and
// `ShareAgentSheet` (Views/Agent/ShareAgentSheet.swift) already have
// their own Intel `#else` stubs — extended in place (in those files)
// with the init signatures AgentsView's call sites use — rather than
// duplicated here.

#endif
