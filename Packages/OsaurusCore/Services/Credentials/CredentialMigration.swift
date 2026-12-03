//
//  CredentialMigration.swift
//  osaurus
//
//  One-way, copy-only import of MCP secrets, declared plugin secrets and
//  agent secrets from Intel's legacy Keychain services into the unified store
//  (`W-keys-credentials` slice 2; upstream `CredentialMigration`, without the
//  channel and workflow sources).
//
//  Hard rule: legacy Keychain items and `mcp.json` / provider configs are
//  only ever READ here. Nothing is deleted, overwritten or rewritten, so an
//  older build pointed at the same profile keeps working.
//
//  - Each legacy item is imported at most once (`importedLegacy` in the
//    index), so a pass is safe to re-run on every launch and after plugins
//    load; an interrupted pass resumes next time.
//  - An import never replaces a value already in the new store.
//  - A listing that is not authoritative (locked Keychain) is never read as
//    "nothing to import": the pass is not complete and runs again on unlock.
//  - Sources: the fork-private `ai.osaurus.mcp.intel`, `ai.osaurus.tools` and
//    `ai.osaurus.agent-secrets` services. Never listed or read: the identity
//    key, the archive of master seeds, the storage key, access keys, the
//    Osaurus ID session, Sparkle, remote provider keys, search/TTS/GitHub
//    keys (those stay in their own stores, as upstream keeps them).
//

import AppKit
import Foundation

enum CredentialMigration {
    /// What exists right now, gathered on the main actor.
    struct Inputs: Sendable {
        struct Plugin: Sendable {
            let id: String
            let name: String
            let secretIds: [String]
        }

        var agentIds: Set<UUID> = []
        var plugins: [Plugin] = []
        var mcpProviders: [MCPProvider] = []
    }

    struct Report: Equatable, Sendable {
        var imported = 0
        var skipped = 0
        /// Items that could not be copied; they stay readable from the
        /// legacy items and are retried next pass.
        var failed = 0
        /// A legacy listing wasn't authoritative (Keychain locked); the
        /// pass is retried on unlock.
        var listingIncomplete = false
    }

    // MARK: - Scheduling

    private static let runLock = NSLock()
    nonisolated(unsafe) private static var running = false
    nonisolated(unsafe) private static var rerunRequested = false

    /// Runs a pass off the main actor. Coalesces: a request while a pass is
    /// running queues exactly one more pass. Does nothing while the kill
    /// switch is off or in a test process.
    @MainActor
    static func scheduleRun() {
        guard UnifiedCredentials.isEnabled,
            !KeychainQueryHelpers.disablesKeychainForProcess,
            !CredentialStore.current.usesMemorySecrets
        else { return }
        let shouldStart = runLock.withLock { () -> Bool in
            if running {
                rerunRequested = true
                return false
            }
            running = true
            return true
        }
        guard shouldStart else { return }
        let inputs = liveInputs()
        Task.detached(priority: .utility) {
            let report = run(inputs: inputs)
            if report.imported + report.failed > 0 {
                NSLog(
                    "[Credentials] Import: \(report.imported) copied, \(report.skipped) skipped, "
                        + "\(report.failed) failed")
            }
            let again = runLock.withLock { () -> Bool in
                running = false
                defer { rerunRequested = false }
                return rerunRequested
            }
            if again { await MainActor.run { scheduleRun() } }
        }
    }

    @MainActor
    static func liveInputs() -> Inputs {
        var inputs = Inputs()
        inputs.agentIds = Set(AgentManager.shared.agents.map(\.id))
        inputs.plugins = PluginManager.shared.plugins.map { loaded in
            Inputs.Plugin(
                id: loaded.plugin.id,
                name: loaded.plugin.manifest.name ?? loaded.plugin.id,
                secretIds: (loaded.plugin.manifest.secrets ?? []).map(\.id))
        }
        inputs.mcpProviders = MCPProviderManager.shared.configuration.providers
        CredentialOwners.record(mcp: inputs.mcpProviders)
        return inputs
    }

    // MARK: - Pass

    typealias ToolListing = () -> (names: [String], isDefinitive: Bool)
    typealias AgentListing = () -> (entries: [(agentId: UUID, key: String)], isDefinitive: Bool)

    /// One import pass. Safe to call repeatedly. The pass only counts as
    /// complete when every item was copied and both legacy listings were
    /// authoritative.
    @discardableResult
    static func run(
        inputs: Inputs,
        store: CredentialStore = .current,
        toolListing: ToolListing = ToolSecretsKeychain.legacyAccountListing,
        agentListing: AgentListing = AgentSecretsKeychain.legacyEntries
    ) -> Report {
        var report = Report()
        store.retryRecoveryIfNeeded()
        let tools = toolListing()
        let toolAccounts = Set(tools.names)
        let agents = agentListing()
        report.listingIncomplete = !tools.isDefinitive || !agents.isDefinitive

        importPlugins(toolAccounts: toolAccounts, inputs: inputs, store: store, report: &report)
        importMCP(inputs: inputs, store: store, report: &report)
        importAgentSecrets(agents.entries, inputs: inputs, store: store, report: &report)

        if report.failed == 0, !report.listingIncomplete, store.migrationCompletedAt == nil {
            store.markMigrationCompleted()
        }
        return report
    }

    /// True until a pass completes (or while the index waits on the
    /// Keychain), so an unlock should trigger another pass.
    static var needsAnotherPass: Bool {
        let store = CredentialStore.current
        return store.migrationCompletedAt == nil
            || store.loadIssues().contains { if case .indexRecoveryPending = $0 { true } else { false } }
    }

    private nonisolated(unsafe) static var unlockObservers: [NSObjectProtocol] = []

    /// Runs another pass when the Mac is unlocked or the session becomes
    /// active, while a pass is still owed (the Keychain was locked).
    @MainActor
    static func observeUnlock() {
        guard unlockObservers.isEmpty else { return }
        let handler: @Sendable (Foundation.Notification) -> Void = { _ in
            Task { @MainActor in if needsAnotherPass { scheduleRun() } }
        }
        unlockObservers = [
            DistributedNotificationCenter.default().addObserver(
                forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: handler),
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main, using: handler),
        ]
    }

    // MARK: - Sources

    /// Declared plugin secrets. The Default agent's namespace was "global";
    /// other agents' are per-agent values of the same key.
    private static func importPlugins(
        toolAccounts: Set<String>, inputs: Inputs, store: CredentialStore, report: inout Report
    ) {
        let agentsInTools = Set(
            toolAccounts.compactMap { account -> UUID? in
                guard account.count > 37 else { return nil }
                return UUID(uuidString: String(account.prefix(36)))
            })
        for plugin in inputs.plugins {
            PluginCredentials.registerDeclaredSecrets(pluginId: plugin.id, ids: plugin.secretIds)
            for specId in plugin.secretIds {
                let slot = PluginCredentials.slot(pluginId: plugin.id, pluginName: plugin.name, specId: specId)
                let owner = CredentialKeys.pluginOwner(plugin.id)
                let defaultAccount = "\(Agent.defaultId.uuidString).\(plugin.id).\(specId)"
                if toolAccounts.contains(defaultAccount) || toolAccounts.contains("\(plugin.id).\(specId)") {
                    importSlot(
                        legacyId: PluginCredentials.legacyId(pluginId: plugin.id, specId: specId, agentId: Agent.defaultId),
                        slot: slot, owner: owner, scope: .global, origin: .plugin, store: store, report: &report
                    ) { ToolSecretsKeychain.readOnlySecret(id: specId, for: plugin.id, agentId: Agent.defaultId) }
                }
                for agentId in agentsInTools.sorted(by: { $0.uuidString < $1.uuidString })
                where agentId != Agent.defaultId
                    && toolAccounts.contains("\(agentId.uuidString).\(plugin.id).\(specId)")
                {
                    guard inputs.agentIds.isEmpty || inputs.agentIds.contains(agentId) else { continue }
                    importSlot(
                        legacyId: PluginCredentials.legacyId(pluginId: plugin.id, specId: specId, agentId: agentId),
                        slot: slot, owner: owner, scope: .agent(agentId), origin: .plugin, store: store,
                        report: &report
                    ) { ToolSecretsKeychain.readOnlySecret(id: specId, for: plugin.id, agentId: agentId) }
                }
            }
        }
    }

    private static func importMCP(inputs: Inputs, store: CredentialStore, report: inout Report) {
        for provider in inputs.mcpProviders {
            var fields: [MCPCredentials.Field] = provider.secretEnvKeys.map { .env($0) }
            fields += provider.secretHeaderKeys.map { .header($0) }
            if provider.authType == .bearerToken { fields.append(.token) }
            for field in fields {
                importSlot(
                    legacyId: MCPCredentials.legacyId(providerId: provider.id, field: field),
                    slot: MCPCredentials.slot(provider.id, field, name: provider.name), owner: provider.name,
                    scope: .global, origin: .mcp, store: store, report: &report
                ) { MCPCredentials.legacyRead(provider.id, field) }
            }
        }
    }

    /// Agent secrets become that agent's own keys.
    private static func importAgentSecrets(
        _ entries: [(agentId: UUID, key: String)], inputs: Inputs, store: CredentialStore, report: inout Report
    ) {
        for (agentId, key) in entries {
            guard inputs.agentIds.isEmpty || inputs.agentIds.contains(agentId) else { continue }
            // Names that are not env-var style stay in the legacy item.
            guard AgentCredentials.handles(key) else {
                report.skipped += 1
                continue
            }
            importAgent(
                legacyId: AgentCredentials.legacyId(agentId: agentId, key: key), key: key, agentId: agentId,
                store: store, report: &report
            ) { AgentSecretsKeychain.legacyGetSecret(id: key, agentId: agentId) }
        }
    }

    // MARK: - Import primitives

    private static func importSlot(
        legacyId: String, slot: CredentialSlot, owner: String, scope: CredentialScope, origin: CredentialOrigin,
        store: CredentialStore, report: inout Report, read: () -> String?
    ) {
        guard !store.hasImportedLegacy(legacyId) else { return }
        guard let value = read(), !value.isEmpty else { return }

        let key: String
        if let bound = store.boundKey(for: slot.id) {
            if store.isDeleted(bound, scope: scope) {
                // Deleted on the Keys page before this item was imported.
                store.markLegacyImported([legacyId])
                report.skipped += 1
                return
            }
            store.adoptStoredSecret(bound, scope: scope)
            if store.hasValue(bound, scope: scope) {
                // The user already set this slot up in the new store.
                store.markLegacyImported([legacyId])
                report.skipped += 1
                return
            }
            key = bound
        } else {
            key = store.ownedKey(for: slot, owner: owner)
        }
        let outcome = store.save(key, scope: scope, value: value, kind: .secret, exposeToSandbox: false, origin: origin)
        guard outcome.isSuccess else {
            report.failed += 1
            return
        }
        if store.boundKey(for: slot.id) != key { store.setBinding(slot: slot.id, key: key) }
        report.imported += 1
        store.markLegacyImported([legacyId])
    }

    private static func importAgent(
        legacyId: String, key: String, agentId: UUID, store: CredentialStore, report: inout Report,
        read: () -> String?
    ) {
        guard !store.hasImportedLegacy(legacyId) else { return }
        if store.isDeleted(key, scope: .agent(agentId)) {
            store.markLegacyImported([legacyId])
            report.skipped += 1
            return
        }
        guard let value = read(), !value.isEmpty else { return }
        store.adoptStoredSecret(key, scope: .agent(agentId))
        if store.hasValue(key, scope: .agent(agentId)) {
            store.markLegacyImported([legacyId])
            report.skipped += 1
            return
        }
        let outcome = store.save(
            key, scope: .agent(agentId), value: value, kind: .secret, exposeToSandbox: false, origin: .sandboxPrompt)
        guard outcome.isSuccess else {
            report.failed += 1
            return
        }
        report.imported += 1
        store.markLegacyImported([legacyId])
    }
}
