#if !OSAURUS_INTEL
//
//  PluginManager.swift
//  osaurus
//
//  Manages loading and lifecycle of external plugins.
//

import Foundation
import Darwin
import Combine
import CryptoKit
import Security
import OsaurusRepository

@MainActor
final class PluginManager {
    static let shared = PluginManager()

    struct LoadedPlugin: @unchecked Sendable {
        let plugin: ExternalPlugin
        let handle: UnsafeMutableRawPointer
        let tools: [ExternalTool]
        let skills: [Skill]
        let routes: [PluginManifest.RouteSpec]
        let webConfig: PluginManifest.WebSpec?
        let readmePath: URL?
        let changelogPath: URL?
    }

    /// Represents a plugin that failed to load
    struct FailedPlugin: Sendable {
        let pluginId: String
        let error: String
        /// Last manifest the host successfully decoded for this plugin
        /// before the failure. Populated for failures that happen AFTER
        /// `get_manifest` (compatibility check, web/route conflict,
        /// first-delivery handshake), nil for failures that happen
        /// before (dlopen / init / parse manifest / quarantine). Lets
        /// the agent detail view filter failed plugins the same way it
        /// filters loaded ones (routes / secrets / instructions /
        /// config / web), and surface a meaningful name.
        let lastKnownManifest: PluginManifest?

        init(pluginId: String, error: String, lastKnownManifest: PluginManifest? = nil) {
            self.pluginId = pluginId
            self.error = error
            self.lastKnownManifest = lastKnownManifest
        }
    }

    /// Error type for plugin loading failures
    struct PluginLoadError: Error, CustomStringConvertible, Sendable {
        let message: String
        /// Manifest that was successfully decoded before the failure was
        /// raised, if any. Surfaced through `FailedPlugin.lastKnownManifest`
        /// so the UI can show the plugin's display name and filter it the
        /// same way loaded plugins are filtered.
        let manifest: PluginManifest?
        var description: String { message }

        init(message: String, manifest: PluginManifest? = nil) {
            self.message = message
            self.manifest = manifest
        }

        static let consentRequiredPrefix = "consent_required:"
    }

    private(set) var plugins: [LoadedPlugin] = []
    private var loadedPluginPaths: Set<String> = []

    /// Plugins that failed to load, keyed by plugin ID
    private(set) var failedPlugins: [String: FailedPlugin] = [:]

    private var tunnelObserver: AnyCancellable?

    /// NotificationCenter tokens for `.agentAdded` / `.agentRemoved`. Held for
    /// the lifetime of the singleton so the closures stay live.
    private var agentLifecycleObservers: [NSObjectProtocol] = []

    /// Last `tunnel_url` value we pushed to each `(pluginId, agentId)` pair.
    /// Used to dedup `pushTunnelURL` calls *against the host's own delivery
    /// history* rather than against the keychain entry — which the plugin
    /// can mutate via `config_delete`, defeating the dedup and causing
    /// repeated webhook setups during launch races. The inner Optional
    /// stores `String?` (nil = "tunnel down was the last thing we pushed").
    /// Internal so unit tests can inspect the cache structure.
    var lastPushedTunnelURL: [String: [UUID: String?]] = [:]

    /// Last `AgentRelayStatus` per agent, so `handleTunnelStatusChange`
    /// can detect `non-.connected -> .connected(U)` reconnect
    /// transitions (the agent's URL is usually unchanged across the
    /// gap, so value-equality dedup would otherwise swallow the
    /// redelivery and leave Telegram-style webhooks stale).
    /// Internal for unit tests.
    var lastObservedTunnelStatus: [UUID: AgentRelayStatus] = [:]

    /// True when `status` is `.connected(_)`.
    static func isConnectedStatus(_ status: AgentRelayStatus?) -> Bool {
        guard let status else { return false }
        if case .connected = status { return true }
        return false
    }

    /// Relay-reconnect signal: `non-.connected -> .connected(_)` for
    /// an agent we've already observed. First-ever observations
    /// (`from == nil`) are NOT reconnects — `runFirstDeliverySweep`
    /// already pushed the launch snapshot.
    static func isReconnectTransition(
        from old: AgentRelayStatus?,
        to new: AgentRelayStatus
    ) -> Bool {
        guard old != nil else { return false }
        return !isConnectedStatus(old) && isConnectedStatus(new)
    }

    /// Pure decision function for `handleTunnelStatusChange`: returns
    /// true when the host should push `url` to `(pluginId, agentId)`,
    /// false when the prior push was identical and we should dedup.
    /// Extracted as a static helper so the dedup contract can be unit
    /// tested without a real plugin.
    static func shouldPushTunnelURL(
        url: String?,
        pluginId: String,
        agentId: UUID,
        cache: [String: [UUID: String?]]
    ) -> Bool {
        let lastPushed: String? = cache[pluginId]?[agentId] ?? nil
        return lastPushed != url
    }

    /// Serializes reload operations to prevent concurrent `performPluginScan`
    /// calls from overwriting and deallocating each other's host contexts.
    private var activeReloadTask: Task<Void, Never>?

    private init() {}

    /// Returns the load error for a specific plugin, if any
    func loadError(for pluginId: String) -> String? {
        return failedPlugins[pluginId]?.error
    }

    /// Look up a loaded plugin by its ID (used by HTTP route dispatch)
    func loadedPlugin(for pluginId: String) -> LoadedPlugin? {
        return plugins.first { $0.plugin.id == pluginId }
    }

    #if DEBUG
        /// Test-only: insert a pre-built `LoadedPlugin` so regression tests
        /// can exercise the `BackgroundTaskManager` → `emitPluginEvent` →
        /// `ExternalPlugin.notifyTaskEvent` chain without going through
        /// dlopen + the full scan pipeline. The matched `removeLoadedPluginForTesting`
        /// must be called in `defer` so the singleton is left clean.
        func injectLoadedPluginForTesting(_ loaded: LoadedPlugin) {
            plugins.append(loaded)
        }

        /// Test-only: matched cleanup for `injectLoadedPluginForTesting`.
        /// Removes the plugin without touching `ToolRegistry` / `SkillManager`
        /// (the fake plugin never registered with either).
        ///
        /// IMPORTANT: synchronously drains the plugin's per-task event
        /// queues and config event queue BEFORE removing it from `plugins`.
        /// Tests that pass a `TaskEventRecorder` (or any other captured
        /// state) through the opaque `ctx` pointer release their
        /// `Unmanaged.passRetained(...)` retain in the same `defer` block —
        /// any `notifyTaskEvent` callback still queued on a per-task
        /// dispatch queue would otherwise fire AFTER the recorder is
        /// deallocated and segfault the entire xctest process. This is
        /// the regression that surfaced as the "100+ tests crashed with
        /// signal segv" pattern in CI runs 25738325529 (PR #1066) and
        /// 25742705850 (PR #1068); see `ExternalPlugin
        /// .drainEventQueuesForTesting()` for the full root-cause writeup.
        func removeLoadedPluginForTesting(pluginId: String) {
            if let plugin = plugins.first(where: { $0.plugin.id == pluginId })?.plugin {
                plugin.drainEventQueuesForTesting()
            }
            plugins.removeAll { $0.plugin.id == pluginId }
        }
    #endif

    // MARK: - Loading

    /// Result of heavy plugin scanning performed on a background thread.
    private struct PluginScanResult: @unchecked Sendable {
        let allURLs: [URL]
        let verificationFailures: [String: String]
        let loadResults: [(url: URL, result: Result<LoadedPlugin, PluginLoadError>)]
    }

    /// Scans the tools directory and loads all plugins found.
    /// Heavy work (filesystem scanning, SHA256 verification, dlopen) runs on a background thread.
    /// When `forceReload` is true, all existing plugins are unloaded first so every
    /// dylib is re-opened from disk (used by the `toolsReload` notification for hot-reload).
    func loadAll(forceReload: Bool = false) async {
        if let task = activeReloadTask {
            await task.value
            if !forceReload { return }
            // If another task was queued by a concurrent caller while we waited,
            // just wait for that one to finish instead of starting a third.
            if let newTask = activeReloadTask {
                await newTask.value
                return
            }
        }

        let task = Task {
            await _loadAll(forceReload: forceReload)
        }
        activeReloadTask = task
        await task.value

        if activeReloadTask == task {
            activeReloadTask = nil
        }
    }

    private func _loadAll(forceReload: Bool = false) async {
        Self.ensureToolsDirectoryExists()

        // Clear previous failures before scanning
        failedPlugins.removeAll()

        if forceReload {
            for loaded in plugins {
                ToolRegistry.shared.unregisterExtensionTools(names: loaded.tools.map { $0.name })
                if !loaded.skills.isEmpty {
                    await SkillManager.shared.unregisterPluginSkills(pluginId: loaded.plugin.id)
                }
                await loaded.plugin.shutdown()
                PluginHostContext.getContext(for: loaded.plugin.id)?.teardown()
                lastPushedTunnelURL.removeValue(forKey: loaded.plugin.id)
                // Do not dlclose here. The plugin is already unloaded from the
                // registry, but dlclose on macOS ARM64 causes stale PAC
                // signatures if the same path is ever reloaded.
            }
            plugins.removeAll()
            loadedPluginPaths.removeAll()
        }

        // Capture current state needed for background work
        let alreadyLoadedPaths = self.loadedPluginPaths

        // Heavy work on background thread: filesystem scan, SHA256 verify, dlopen, plugin init
        let scanResult = await Task.detached(priority: .userInitiated) {
            Self.performPluginScan(alreadyLoadedPaths: alreadyLoadedPaths)
        }.value

        // --- Everything below runs on main thread (registry & state mutations) ---

        for (pluginId, error) in scanResult.verificationFailures {
            failedPlugins[pluginId] = FailedPlugin(pluginId: pluginId, error: error)
        }

        let currentPaths = Set(scanResult.allURLs.map { $0.path })

        // Unload removed plugins
        var remaining: [LoadedPlugin] = []
        var removedSomething = false

        for loaded in plugins {
            if currentPaths.contains(loaded.plugin.bundlePath) {
                remaining.append(loaded)
            } else {
                ToolRegistry.shared.unregisterExtensionTools(names: loaded.tools.map { $0.name })
                if !loaded.skills.isEmpty {
                    await SkillManager.shared.unregisterPluginSkills(pluginId: loaded.plugin.id)
                }
                await loaded.plugin.shutdown()
                PluginHostContext.getContext(for: loaded.plugin.id)?.teardown()
                lastPushedTunnelURL.removeValue(forKey: loaded.plugin.id)
                // Do not dlclose here. The plugin is already unloaded from the
                // registry, but dlclose on macOS ARM64 causes stale PAC
                // signatures if the same path is ever reloaded.
                loadedPluginPaths.remove(loaded.plugin.bundlePath)
                removedSomething = true
            }
        }
        plugins = remaining

        // Register newly loaded plugins
        var loadedNew = false
        for entry in scanResult.loadResults {
            switch entry.result {
            case .success(let loaded):
                plugins.append(loaded)
                loadedPluginPaths.insert(entry.url.path)
                loadedNew = true
                // Declared secrets route through the unified store (slice 2).
                PluginCredentials.registerDeclaredSecrets(
                    pluginId: loaded.plugin.id, ids: (loaded.plugin.manifest.secrets ?? []).map(\.id))

                // Register tools
                for tool in loaded.tools {
                    ToolRegistry.shared.registerPluginTool(tool)
                }

                // Register plugin skills
                for skill in loaded.skills {
                    await SkillManager.shared.registerPluginSkill(skill)
                }

                // Clear any previous failure for this plugin
                failedPlugins.removeValue(forKey: loaded.plugin.id)

            case .failure(let error):
                let pluginId = Self.extractPluginId(from: entry.url)
                failedPlugins[pluginId] = FailedPlugin(
                    pluginId: pluginId,
                    error: error.message,
                    lastKnownManifest: error.manifest
                )
            }
        }

        if loadedNew || removedSomething || !failedPlugins.isEmpty {
            NotificationCenter.default.post(name: .toolsListChanged, object: nil)
        }
        if loadedNew { CredentialMigration.scheduleRun() }

        migrateGlobalConfigToPerAgent()
        observeTunnelStatus()
        // Per-plugin first-delivery sweep, each step bracketed by the
        // `.currently_loading` marker. A SIGABRT inside the plugin's
        // `on_config_changed` (e.g. misaligned ABI mirror calling
        // `host->free_string` on a non-malloc pointer) leaves the marker
        // on disk; the next launch reads it via `promoteStaleLoadingMarker`
        // and quarantines the plugin instead of crash-looping the host.
        runFirstDeliverySweep(from: scanResult)
    }

    /// Synthetic config key the host pushes once per plugin at load time
    /// to exercise the plugin's view of `host->get_active_agent_id` +
    /// `host->free_string` round-trip BEFORE the first real config push.
    /// Plugins should treat any unknown key as a no-op (per
    /// `osaurus_plugin.h`), but most plugins call `host->get_active_agent_id`
    /// at the top of `on_config_changed` to resolve the active agent —
    /// so a misaligned `osr_host_api` mirror trips the libmalloc abort
    /// here, INSIDE the loading marker, which then quarantines the
    /// plugin on the next launch instead of crash-looping.
    ///
    /// Plugins that explicitly want to opt out of the probe can match
    /// `key == "__osaurus_abi_probe__"` and early-return; the value is
    /// always a fresh UUID with no semantic meaning. Documented under
    /// `docs/plugins/HOST_API.md` so authors know to ignore it.
    ///
    /// `nonisolated` because the constant is a literal string — safe
    /// to read from any actor / queue, including plugin-author tests
    /// that match against it from a non-MainActor context.
    nonisolated static let abiProbeKey = "__osaurus_abi_probe__"

    /// Per-plugin first-delivery sweep. The synthetic ABI probe is
    /// delivered SYNCHRONOUSLY inside a `.currently_loading` marker so
    /// that a misaligned `osr_host_api` mirror — the production
    /// crash-loop signature where `host->free_string` resolves to the
    /// wrong slot and `libc free()` aborts on a non-malloc pointer —
    /// quarantines the plugin on the next launch instead of crash-
    /// looping the host. The real per-agent config snapshot and the
    /// relay tunnel URL push run AFTER the probe via the existing
    /// async path so a plugin's expensive `on_config_changed` work
    /// (Telegram `setupWebhook`, OAuth refresh, etc.) does not block
    /// the launch sequence.
    ///
    /// The probe is fast (a single `(__osaurus_abi_probe__, <UUID>)`
    /// pair through the plugin's serial `configEventQueue`) and runs
    /// the same code path the first real config push would: top of
    /// `on_config_changed` → `host->get_active_agent_id()` →
    /// `host->free_string(ptr)`. Plugins that resolve the agent at
    /// the top of `on_config_changed` (the documented pattern) will
    /// trip the misalignment here. Plugins that short-circuit unknown
    /// keys before the host call avoid the probe but also avoid the
    /// production crash signature, so the trade-off is acceptable.
    ///
    /// Sequenced per plugin (not interleaved) so the marker file —
    /// which holds at most one plugin id at a time — always reflects
    /// the plugin currently inside the danger zone.
    private func runFirstDeliverySweep(from scanResult: PluginScanResult) {
        let agents = AgentManager.shared.agents
        let statuses = RelayTunnelManager.shared.agentStatuses

        for entry in scanResult.loadResults {
            guard case .success(let loaded) = entry.result else { continue }

            let pluginId = loaded.plugin.id
            Self.writeLoadingMarker(pluginId: pluginId)
            // Deliberately no `defer`: the marker must persist on the
            // SIGABRT path. It is cleared only after the probe returns
            // cleanly below.
            runAbiHandshakeProbe(loaded: loaded, agentId: agents.first?.id ?? Agent.defaultId)
            Self.clearLoadingMarker()

            // Real per-agent config + tunnel URL pushes resume the
            // existing async fire-and-forget path. The probe above
            // already exercised the misalignment-prone host call
            // pattern, so this fan-out preserves perf without giving
            // up the crash-loop guard.
            //
            // Resolve and deliver the per-agent config off the main
            // actor: the secret reads behind it round-trip to the
            // authentication daemon over blocking XPC, which can stall
            // the main thread for seconds at launch. The plugin's
            // `on_config_changed` already runs on its own serial queue,
            // so nothing on this path needs the main thread.
            let agentIds = agents.map(\.id)
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                for agentId in agentIds {
                    self.deliverInitialConfig(to: loaded, agentId: agentId)
                }
            }

            if !loaded.routes.isEmpty {
                for agent in agents {
                    guard case .connected(let url) = statuses[agent.id] else { continue }
                    pushTunnelURL(url, to: loaded, agentId: agent.id)
                }
            }
        }
    }

    /// One-shot synthetic `on_config_changed` push that exercises the
    /// plugin's view of the host vtable on the same code path the first
    /// real config push would take. The plugin's body is invoked via
    /// `notifyConfigBatchSync` so the call returns inside the loading
    /// marker window — a SIGABRT here writes the quarantine marker
    /// instead of crash-looping the host on every subsequent launch.
    ///
    /// No-op for v1 plugins (no `on_config_changed` slot to dispatch to).
    private func runAbiHandshakeProbe(loaded: LoadedPlugin, agentId: UUID) {
        guard loaded.plugin.abiVersion >= 2 else { return }
        loaded.plugin.notifyConfigBatchSync(
            [(key: Self.abiProbeKey, value: UUID().uuidString)],
            agentId: agentId
        )
    }

    /// Push the resolved config for `(plugin, agent)` to the plugin via
    /// `notifyConfigBatch`. Reads agent-scoped secrets, falls back to
    /// per-key keychain entries and field defaults, and filters by the
    /// plugin's declared config field keys. No-op when the plugin has no
    /// config spec, no host context, or yields zero changes.
    ///
    /// `sync == true` routes through `notifyConfigBatchSync` so the call
    /// returns inside the load-time `.currently_loading` marker window
    /// — used by `runFirstDeliverySweep` so a plugin abort during initial
    /// delivery quarantines the plugin on the next launch instead of
    /// crash-looping the host. Runtime callers (agent added,
    /// PluginConfigView save) leave `sync == false` to keep the existing
    /// fire-and-forget semantics.
    nonisolated private func deliverInitialConfig(
        to loaded: LoadedPlugin,
        agentId: UUID,
        sync: Bool = false,
        force: Bool = false
    ) {
        let pluginId = loaded.plugin.id
        guard let configSpec = loaded.plugin.manifest.capabilities.config,
            PluginHostContext.getContext(for: pluginId) != nil
        else { return }

        let allFieldKeys = Set(configSpec.sections.flatMap { $0.fields.map { $0.key } })
        var values = ToolSecretsKeychain.getAllSecrets(for: pluginId, agentId: agentId)

        for section in configSpec.sections {
            for field in section.fields {
                if values[field.key] == nil, field.type != .readonly, field.type != .status,
                    let val = ToolSecretsKeychain.getSecret(id: field.key, for: pluginId, agentId: agentId)
                {
                    values[field.key] = val
                }
                if values[field.key] == nil, let def = field.default {
                    values[field.key] = def.stringValue
                }
                if let connKey = field.connected_when, values[connKey] == nil,
                    let val = ToolSecretsKeychain.getSecret(id: connKey, for: pluginId, agentId: agentId)
                {
                    values[connKey] = val
                }
            }
        }

        let changes: [(key: String, value: String)] = values.compactMap { key, value in
            allFieldKeys.contains(key) ? (key: key, value: value) : nil
        }
        guard !changes.isEmpty else { return }
        if sync {
            loaded.plugin.notifyConfigBatchSync(changes, agentId: agentId, force: force)
        } else {
            loaded.plugin.notifyConfigBatch(changes, agentId: agentId, force: force)
        }
    }

    // MARK: - One-Time Migration (global config → per-agent)

    /// UserDefaults key tracking which plugin ids have already been
    /// migrated from legacy global keychain entries to per-agent ones.
    /// Persisted (not a process-lifetime static) so plugins installed
    /// AFTER startup also get migrated on the next `_loadAll` pass —
    /// the old once-per-process gate would skip them entirely.
    /// Internal so unit tests can read/write the persisted set
    /// directly without needing to construct fake plugins. Production
    /// callers go through `migrateGlobalConfigToPerAgent()`.
    static let migratedPluginIdsDefaultsKey = "PluginManager.migratedPluginIds"

    static func loadMigratedPluginIds() -> Set<String> {
        let raw = UserDefaults.standard.array(forKey: migratedPluginIdsDefaultsKey) as? [String] ?? []
        return Set(raw)
    }

    static func saveMigratedPluginIds(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: migratedPluginIdsDefaultsKey)
    }

    /// Copies legacy global keychain entries (`{pluginId}.{key}`) into
    /// agent-scoped entries (`{agentId}.{pluginId}.{key}`) for every agent
    /// that has the plugin enabled, then removes the legacy entries.
    /// Tracks migration state per plugin id in UserDefaults so a plugin
    /// installed mid-session still receives migration on its first scan.
    private func migrateGlobalConfigToPerAgent() {
        var migrated = Self.loadMigratedPluginIds()
        let agents = AgentManager.shared.agents
        let pluginIds = plugins.map { $0.plugin.id }

        var didChange = false
        for pluginId in pluginIds where !migrated.contains(pluginId) {
            let legacySecrets = ToolSecretsKeychain.legacySecrets(for: pluginId)
            // Mark migrated even if there are no legacy secrets — we've
            // checked once and there's nothing to do on subsequent runs.
            migrated.insert(pluginId)
            didChange = true
            guard !legacySecrets.isEmpty else { continue }

            let destinations = agents.map { $0.id }

            for agentId in destinations {
                for (key, value) in legacySecrets {
                    // Only copy if the agent doesn't already have a value for this key.
                    if ToolSecretsKeychain.getSecret(id: key, for: pluginId, agentId: agentId) == nil {
                        ToolSecretsKeychain.saveSecret(value, id: key, for: pluginId, agentId: agentId)
                    }
                }
            }

            ToolSecretsKeychain.deleteLegacySecrets(for: pluginId)
        }

        if didChange {
            Self.saveMigratedPluginIds(migrated)
        }
    }

    // MARK: - Tunnel URL Propagation

    /// Observes relay tunnel status changes and propagates the tunnel URL
    /// to plugins that declare routes, so they can register webhooks with
    /// external services (e.g. Telegram). Also subscribes to agent
    /// lifecycle notifications so newly added / removed agents trigger a
    /// per-agent config push (or webhook deregister) on every loaded plugin.
    private func observeTunnelStatus() {
        guard tunnelObserver == nil else { return }

        // Seed before wiring the sink so the first delivery on launch
        // hits the no-op first-observation branch in
        // `isReconnectTransition` instead of force-redelivering work
        // `runFirstDeliverySweep` just performed synchronously.
        lastObservedTunnelStatus = RelayTunnelManager.shared.agentStatuses

        tunnelObserver = RelayTunnelManager.shared.$agentStatuses
            .receive(on: DispatchQueue.main)
            .sink { [weak self] statuses in
                self?.handleTunnelStatusChange(statuses)
            }

        // Idempotent — the only writer is `_loadAll`, which only ever
        // calls this once because of the `tunnelObserver == nil` guard
        // above. The same guard protects the agent observers.
        if agentLifecycleObservers.isEmpty {
            agentLifecycleObservers.append(
                subscribeAgentLifecycle(.agentAdded) { $0.handleAgentAdded($1) }
            )
            agentLifecycleObservers.append(
                subscribeAgentLifecycle(.agentRemoved) { $0.handleAgentRemoved($1) }
            )
        }
    }

    /// Wires a `NotificationCenter` observer for `name` that decodes
    /// `userInfo["agentId"]` and hops to the main actor before invoking
    /// `handler` against the live `PluginManager` instance. Collapses
    /// the two near-identical observer blocks for `.agentAdded` /
    /// `.agentRemoved` and keeps both behind a single weak self capture.
    private func subscribeAgentLifecycle(
        _ name: Notification.Name,
        _ handler: @escaping @MainActor (PluginManager, UUID) -> Void
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let agentId = note.userInfo?["agentId"] as? UUID else { return }
            Task { @MainActor in handler(self, agentId) }
        }
    }

    /// Deliver the full per-agent config + current tunnel URL to every
    /// loaded plugin for a freshly added agent. Mirrors what `_loadAll`
    /// does at startup, scoped to a single agent.
    private func handleAgentAdded(_ agentId: UUID) {
        deliverFullAgentSnapshot(
            agentId: agentId,
            status: RelayTunnelManager.shared.agentStatuses[agentId],
            force: false
        )
    }

    /// Tear down per-agent state on every loaded plugin when an agent is
    /// deleted: push `tunnel_url=""` so plugins can deregister their
    /// webhooks. Per-agent keychain secrets are swept by
    /// `AgentManager.delete(id:)` itself before this handler runs.
    private func handleAgentRemoved(_ agentId: UUID) {
        for loaded in plugins where !loaded.routes.isEmpty {
            pushTunnelURL(nil, to: loaded, agentId: agentId)
        }
        // Drop the dedup entry for this agent across every plugin slot
        // so a future agent re-using this UUID (extremely unlikely, but
        // possible if a user restores from backup) gets a fresh push.
        for pluginId in lastPushedTunnelURL.keys {
            lastPushedTunnelURL[pluginId]?.removeValue(forKey: agentId)
        }
    }

    private func handleTunnelStatusChange(_ statuses: [UUID: AgentRelayStatus]) {
        for (agentId, status) in statuses {
            let oldStatus = lastObservedTunnelStatus[agentId]
            lastObservedTunnelStatus[agentId] = status

            // Reconnect: force-redeliver the full per-agent snapshot
            // so plugins re-assert upstream registrations (Telegram
            // `setWebhook`, OAuth refresh) even when the URL is
            // unchanged across the disconnect window.
            if Self.isReconnectTransition(from: oldStatus, to: status) {
                deliverFullAgentSnapshot(agentId: agentId, status: status, force: true)
                continue
            }

            for loaded in plugins where !loaded.routes.isEmpty {
                let tunnelURL: String? = if case .connected(let url) = status { url } else { nil }

                // Dedup against the value we last pushed for this
                // `(plugin, agent)` pair, NOT the keychain entry — the
                // plugin can mutate the keychain via `config_delete` and
                // we still need to deliver the next status change.
                guard
                    Self.shouldPushTunnelURL(
                        url: tunnelURL,
                        pluginId: loaded.plugin.id,
                        agentId: agentId,
                        cache: lastPushedTunnelURL
                    )
                else { continue }

                pushTunnelURL(tunnelURL, to: loaded, agentId: agentId)
            }
        }
    }

    /// Push the full per-agent config snapshot to every loaded plugin
    /// and (if `status` is connected) the tunnel URL to plugins that
    /// declare routes. Shared body for `handleAgentAdded` (force=false)
    /// and the relay-reconnect branch in `handleTunnelStatusChange`
    /// (force=true). With `force: true` both dedup layers are bypassed
    /// so plugins re-fire `on_config_changed` on identical values —
    /// documented under `docs/plugins/HOST_API.md`; plugin authors
    /// must keep `on_config_changed` idempotent for repeat values.
    private func deliverFullAgentSnapshot(
        agentId: UUID,
        status: AgentRelayStatus?,
        force: Bool
    ) {
        // Resolve and deliver each plugin's config off the main actor;
        // the secret reads behind it block on authentication-daemon XPC
        // and must not stall the main thread when an agent is added or a
        // relay reconnects.
        let loadedPlugins = plugins
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            for loaded in loadedPlugins {
                self.deliverInitialConfig(to: loaded, agentId: agentId, force: force)
            }
        }
        guard case .connected(let url) = status else { return }
        for loaded in plugins where !loaded.routes.isEmpty {
            pushTunnelURL(url, to: loaded, agentId: agentId, force: force)
        }
    }

    /// `sync == true` routes through `notifyConfigBatchSync` so the call
    /// returns inside the load-time loading marker window, matching the
    /// crash-loop-guard contract `runFirstDeliverySweep` relies on.
    /// Runtime callers (`handleAgentAdded`, `handleTunnelStatusChange`)
    /// leave `sync == false` to preserve the existing fire-and-forget
    /// semantics.
    private func pushTunnelURL(
        _ url: String?,
        to loaded: LoadedPlugin,
        agentId: UUID,
        sync: Bool = false,
        force: Bool = false
    ) {
        let pluginId = loaded.plugin.id

        if let url {
            ToolSecretsKeychain.saveSecret(url, id: "tunnel_url", for: pluginId, agentId: agentId)
        } else {
            ToolSecretsKeychain.deleteSecret(id: "tunnel_url", for: pluginId, agentId: agentId)
        }

        // Record the value we pushed so `handleTunnelStatusChange` can
        // dedup. Setting `[agentId] = nil` removes the entry; that's
        // intentional — an absent entry is treated as "last pushed = nil"
        // by the dedup, which preserves correctness.
        lastPushedTunnelURL[pluginId, default: [:]][agentId] = url

        NotificationCenter.default.post(
            name: .pluginConfigDidChange,
            object: nil,
            userInfo: ["pluginId": pluginId, "key": "tunnel_url", "value": url ?? ""]
        )

        if sync {
            loaded.plugin.notifyConfigBatchSync(
                [(key: "tunnel_url", value: url ?? "")],
                agentId: agentId,
                force: force
            )
        } else {
            loaded.plugin.notifyConfigChanged(
                key: "tunnel_url",
                value: url ?? "",
                agentId: agentId,
                force: force
            )
        }
    }

    // MARK: - Artifact Handler Notifications

    /// Notifies all plugins that declared `artifact_handler: true` about a shared artifact.
    /// Invocations run concurrently but are awaited so they complete before the caller
    /// returns -- this keeps the originating request context (e.g. active chat) alive.
    func notifyArtifactHandlers(artifact: SharedArtifact) async {
        let payload = PluginHostContext.serializeArtifactEvent(artifact: artifact)
        let handlers = plugins.filter {
            $0.plugin.manifest.capabilities.artifact_handler == true && $0.plugin.abiVersion >= 2
        }
        guard !handlers.isEmpty else {
            NSLog(
                "[PluginManager] No artifact handler plugins for '%@' (%d loaded)",
                artifact.filename,
                plugins.count
            )
            return
        }

        await withTaskGroup(of: Void.self) { group in
            for loaded in handlers {
                let pluginId = loaded.plugin.id
                group.addTask {
                    do {
                        _ = try await loaded.plugin.invoke(
                            type: "artifact",
                            id: "share",
                            payload: payload
                        )
                        NSLog(
                            "[PluginManager] Artifact '%@' delivered to '%@'",
                            artifact.filename,
                            pluginId
                        )
                    } catch {
                        NSLog(
                            "[PluginManager] Artifact '%@' delivery to '%@' failed: %@",
                            artifact.filename,
                            pluginId,
                            error.localizedDescription
                        )
                    }
                }
            }
        }
    }

    // MARK: - Background Scanning & Loading (nonisolated)

    /// Performs the heavy plugin scanning work on a background thread.
    /// Scans filesystem for dylibs, verifies checksums, loads plugins via dlopen.
    nonisolated private static func performPluginScan(
        alreadyLoadedPaths: Set<String>
    ) -> PluginScanResult {
        let (urls, verificationFailures) = toolsDirectoryURLsWithFailures()

        var loadResults: [(url: URL, result: Result<LoadedPlugin, PluginLoadError>)] = []
        for url in urls {
            if alreadyLoadedPaths.contains(url.path) { continue }
            let pluginId = extractPluginId(from: url)
            writeLoadingMarker(pluginId: pluginId)
            let result = loadPluginWithError(at: url)
            clearLoadingMarker()
            loadResults.append((url: url, result: result))
        }

        return PluginScanResult(
            allURLs: urls,
            verificationFailures: verificationFailures,
            loadResults: loadResults
        )
    }

    /// Extracts the plugin ID from a dylib URL path
    /// Expected path: .../Tools/{pluginId}/{version}/plugin.dylib
    nonisolated private static func extractPluginId(from url: URL) -> String {
        // Go up from dylib -> version dir -> plugin dir
        let versionDir = url.deletingLastPathComponent()
        let pluginDir = versionDir.deletingLastPathComponent()
        return pluginDir.lastPathComponent
    }

    // MARK: - Manifest Compatibility Enforcement

    /// Reads the host's `CFBundleShortVersionString` for `min_osaurus`
    /// comparison. Falls back to a sentinel that compares as 0.0.0 so
    /// Returns the empty string when bundle metadata is absent —
    /// `compatibilityFailure` interprets that as "host version
    /// unknown" and fails *open* with a one-shot warning rather than
    /// rejecting every plugin that declares `min_osaurus`. Erroring
    /// closed (the previous behavior) bricked dev builds where
    /// `Bundle.main` is the swiftpm helper or an Xcode build that
    /// only sets `MARKETING_VERSION = 1.0`.
    nonisolated static func currentHostVersionString() -> String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// Lenient semver parser for the *host* version. The strict
    /// `SemanticVersion.parse` requires `M.m.p`, but Xcode's default
    /// `MARKETING_VERSION` is often `1.0` (or even `1`). Treat missing
    /// components as zero so `"1.0"` → `1.0.0`, matching how Apple
    /// itself expresses bundle versions. Returns nil only when the
    /// leading component isn't an integer.
    nonisolated static func parseHostVersion(_ s: String) -> SemanticVersion? {
        if let strict = SemanticVersion.parse(s) { return strict }
        let core = s.split(separator: "-", maxSplits: 1).first.map(String.init) ?? s
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let major = parts.first.flatMap(Int.init) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let patch = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        return SemanticVersion(major: major, minor: minor, patch: patch)
    }

    /// Returns a `PluginLoadError` when the manifest declares a
    /// `min_osaurus` or `min_macos` constraint that the running host
    /// does not satisfy. Returns nil when both constraints are met
    /// (or absent). Unparseable declarations on *either* side are not
    /// treated as a hard failure — we log a one-off warning so the
    /// developer sees it but the plugin still loads. This matters for
    /// dev builds where the host's bundle metadata may be missing or
    /// shaped like `1.0` instead of `1.0.0`. Pure function: takes
    /// injected host / OS versions so unit tests can drive every
    /// branch without touching real bundle metadata.
    nonisolated static func compatibilityFailure(
        manifest: PluginManifest,
        hostVersion: String,
        osVersion: OperatingSystemVersion
    ) -> PluginLoadError? {
        if let minHost = manifest.min_osaurus, !minHost.isEmpty {
            if let required = SemanticVersion.parse(minHost) {
                if let current = parseHostVersion(hostVersion) {
                    if current < required {
                        return PluginLoadError(
                            message:
                                "Plugin \(manifest.plugin_id) requires Osaurus \(required) or later; "
                                + "this host is \(current). Update Osaurus to load this plugin."
                        )
                    }
                } else {
                    // Unknown host version (no bundle metadata, or a
                    // shape we can't make sense of). Fail open so dev
                    // builds aren't blocked, but make it visible.
                    NSLog(
                        "[Osaurus] Cannot enforce min_osaurus='%@' for %@ — host version "
                            + "'%@' is empty or unparseable. Allowing load (dev build?).",
                        minHost,
                        manifest.plugin_id,
                        hostVersion
                    )
                }
            } else {
                NSLog(
                    "[Osaurus] Plugin %@ has unparseable min_osaurus '%@' — ignoring constraint.",
                    manifest.plugin_id,
                    minHost
                )
            }
        }

        if let minOS = manifest.min_macos, !minOS.isEmpty {
            if let required = parseOSVersion(minOS) {
                if !osVersionAtLeast(current: osVersion, required: required) {
                    let req = "\(required.majorVersion).\(required.minorVersion).\(required.patchVersion)"
                    let cur =
                        "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
                    return PluginLoadError(
                        message:
                            "Plugin \(manifest.plugin_id) requires macOS \(req) or later; "
                            + "this Mac is on \(cur). Update macOS to load this plugin."
                    )
                }
            } else {
                NSLog(
                    "[Osaurus] Plugin %@ has unparseable min_macos '%@' — ignoring constraint.",
                    manifest.plugin_id,
                    minOS
                )
            }
        }

        return nil
    }

    /// Parses a "MAJOR[.MINOR[.PATCH]]" macOS version string into an
    /// `OperatingSystemVersion`. Trailing components default to zero,
    /// matching how Apple expresses min-required SDK versions
    /// (`"14"` / `"14.5"` / `"14.5.1"` are all valid). Returns nil
    /// when no leading integer can be parsed.
    nonisolated static func parseOSVersion(_ s: String) -> OperatingSystemVersion? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let major = parts.first.flatMap(Int.init) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let patch = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        return OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    /// `OperatingSystemVersion` doesn't conform to `Comparable`, so we
    /// roll a small lexicographic comparison rather than pulling in
    /// `Foundation`'s `isOperatingSystemAtLeast(_:)` which always reads
    /// the live system version (untestable).
    nonisolated static func osVersionAtLeast(
        current: OperatingSystemVersion,
        required: OperatingSystemVersion
    ) -> Bool {
        if current.majorVersion != required.majorVersion {
            return current.majorVersion > required.majorVersion
        }
        if current.minorVersion != required.minorVersion {
            return current.minorVersion > required.minorVersion
        }
        return current.patchVersion >= required.patchVersion
    }

    /// Loads a single plugin from a dylib URL via dlopen + C ABI handshake.
    /// Tries v2 entry point first (with host API injection), then falls back to v1.
    nonisolated private static func loadPluginWithError(at url: URL) -> Result<LoadedPlugin, PluginLoadError> {
        let flags = RTLD_NOW | RTLD_LOCAL
        guard let handle = dlopen(url.path, Int32(flags)) else {
            let errorMsg: String
            if let err = dlerror() {
                errorMsg = "Failed to load library: \(String(cString: err))"
            } else {
                errorMsg = "Failed to load library (unknown error)"
            }
            print("[Osaurus] dlopen failed for \(url.path): \(errorMsg)")
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Try v2 entry point first, then fall back to v1
        let api: osr_plugin_api
        let abiVersion: UInt32
        var hostContext: PluginHostContext?

        if let v2sym = dlsym(handle, "osaurus_plugin_entry_v2") {
            // v2 path: create host context and pass to plugin
            // We need the plugin ID to scope the host context. We'll use the
            // directory name as a preliminary ID, then confirm from the manifest.
            let preliminaryId = extractPluginId(from: url)

            let ctx: PluginHostContext
            do {
                ctx = try PluginHostContext(pluginId: preliminaryId)
            } catch {
                let errorMsg = "Failed to create host context: \(error.localizedDescription)"
                print("[Osaurus] \(errorMsg) for \(url.lastPathComponent)")
                dlclose(handle)
                return .failure(PluginLoadError(message: errorMsg))
            }

            PluginHostContext.currentContext = ctx
            PluginHostContext.setActivePlugin(preliminaryId)
            let hostAPIPtr = ctx.buildHostAPI()
            let entryFn = unsafeBitCast(v2sym, to: osr_plugin_entry_v2_t.self)
            let apiRawPtr = entryFn(UnsafeRawPointer(hostAPIPtr))
            PluginHostContext.clearActivePlugin()
            PluginHostContext.currentContext = nil

            guard let apiRawPtr else {
                let errorMsg = "Plugin v2 entry returned null API"
                print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
                ctx.teardown()
                dlclose(handle)
                return .failure(PluginLoadError(message: errorMsg))
            }

            let apiPtr = apiRawPtr.assumingMemoryBound(to: osr_plugin_api.self)
            api = apiPtr.pointee
            abiVersion = max(api.version, 2)
            hostContext = ctx

            PluginHostContext.setContext(ctx, for: preliminaryId)
            print("[Osaurus] Loaded plugin from \(url.lastPathComponent) (entry=v2, abi=v\(abiVersion))")
        } else if let v1sym = dlsym(handle, "osaurus_plugin_entry") {
            let entryFn = unsafeBitCast(v1sym, to: osr_plugin_entry_t.self)
            guard let apiRawPtr = entryFn() else {
                let errorMsg = "Plugin entry returned null API"
                print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
                dlclose(handle)
                return .failure(PluginLoadError(message: errorMsg))
            }

            let apiPtr = apiRawPtr.assumingMemoryBound(to: osr_plugin_api.self)
            api = apiPtr.pointee
            abiVersion = 1
            print(
                "[Osaurus] Loaded plugin from \(url.lastPathComponent) (entry=v1 legacy). "
                    + "v1 plugins cannot call host APIs. Consider rebuilding against the v3 surface "
                    + "(export osaurus_plugin_entry_v2 with api.version >= 2) for richer functionality."
            )
        } else {
            let errorMsg = "Missing plugin entry point (osaurus_plugin_entry_v2 or osaurus_plugin_entry)"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Initialize Plugin
        guard let initFn = api.`init` else {
            let errorMsg = "Plugin missing init function"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        if let hostContext {
            PluginHostContext.currentContext = hostContext
            PluginHostContext.setActivePlugin(hostContext.pluginId)
        }
        defer {
            PluginHostContext.clearActivePlugin()
            PluginHostContext.currentContext = nil
        }
        let ctx = initFn()

        guard let ctx else {
            let errorMsg = "Plugin initialization failed"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Get Manifest
        guard let getManifest = api.get_manifest, let jsonPtr = getManifest(ctx) else {
            let errorMsg = "Plugin failed to return manifest"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }
        let jsonString = String(cString: jsonPtr)
        api.free_string?(jsonPtr)

        // Parse Manifest
        guard let data = jsonString.data(using: String.Encoding.utf8),
            let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data)
        else {
            let errorMsg = "Failed to parse plugin manifest"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // If the manifest plugin_id differs from the directory-derived ID,
        // re-register the host context under the canonical ID.
        if let hc = hostContext, manifest.plugin_id != hc.pluginId {
            PluginHostContext.rekeyContext(from: hc.pluginId, to: manifest.plugin_id)
        }

        // Enforce manifest-declared compatibility constraints. Authors
        // declare `min_osaurus` and `min_macos` so they can opt into ABI
        // surfaces that older hosts don't have (e.g. the v4
        // `get_active_agent_id` callback). Without enforcement the
        // declarations were purely advisory and the plugin would crash
        // at the first call to a missing slot. Fail the load with a
        // structured message instead — surfaced in `failedPlugins` and
        // visible in the UI.
        if let compatError = compatibilityFailure(
            manifest: manifest,
            hostVersion: currentHostVersionString(),
            osVersion: ProcessInfo.processInfo.operatingSystemVersion
        ) {
            print("[Osaurus] \(compatError.message)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(
                PluginLoadError(message: compatError.message, manifest: manifest)
            )
        }

        // Validate that web mount paths don't silently shadow dynamic routes.
        // The runtime checks the static branch first, so any overlap means
        // the plugin's `handle_route` for that path can never fire.
        if let mount = manifest.capabilities.web?.mount,
            let routes = manifest.capabilities.routes
        {
            let normalizedMount = mount.hasPrefix("/") ? mount : "/\(mount)"
            for route in routes {
                let routePath = route.path.hasPrefix("/") ? route.path : "/\(route.path)"
                let isShadowed =
                    routePath == normalizedMount
                    || routePath.hasPrefix(normalizedMount + "/")
                if isShadowed {
                    let errorMsg =
                        "Plugin \(manifest.plugin_id) declares route '\(route.path)' under web mount '\(mount)'; the static web branch would shadow this route. Move the route outside the web mount or remove the web mount overlap."
                    print("[Osaurus] \(errorMsg)")
                    api.destroy?(ctx)
                    hostContext?.teardown()
                    dlclose(handle)
                    return .failure(PluginLoadError(message: errorMsg, manifest: manifest))
                }
            }
        }

        let plugin = ExternalPlugin(
            handle: handle,
            api: api,
            ctx: ctx,
            manifest: manifest,
            path: url.path,
            abiVersion: abiVersion
        )
        let tools = (manifest.capabilities.tools ?? []).map { ExternalTool(plugin: plugin, spec: $0) }
        let skills = loadPluginSkills(from: url, pluginId: manifest.plugin_id)
        let routes = manifest.capabilities.routes ?? []
        let webConfig = manifest.capabilities.web

        let versionDir = url.deletingLastPathComponent()
        let readmePath = resolveDocFile(named: "README.md", in: versionDir)
        let changelogPath = resolveDocFile(named: "CHANGELOG.md", in: versionDir)

        return .success(
            LoadedPlugin(
                plugin: plugin,
                handle: handle,
                tools: tools,
                skills: skills,
                routes: routes,
                webConfig: webConfig,
                readmePath: readmePath,
                changelogPath: changelogPath
            )
        )
    }

    /// Finds a documentation file (case-insensitive) in the plugin's version directory.
    nonisolated private static func resolveDocFile(named filename: String, in directory: URL) -> URL? {
        let path = directory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: path.path) {
            return path
        }
        let lower = directory.appendingPathComponent(filename.lowercased())
        if FileManager.default.fileExists(atPath: lower.path) {
            return lower
        }
        return nil
    }

    /// Scans the plugin install directory for SKILL.md files and parses them into Skills
    nonisolated private static func loadPluginSkills(from dylibURL: URL, pluginId: String) -> [Skill] {
        let versionDir = dylibURL.deletingLastPathComponent()
        let skillsDir = versionDir.appendingPathComponent("skills", isDirectory: true)

        var results: [Skill] = []

        // Check for skills/ directory
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: skillsDir.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return results
        }

        guard
            let files = try? fm.contentsOfDirectory(
                at: skillsDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return results
        }

        for file in files {
            guard file.lastPathComponent.uppercased().hasSuffix("SKILL.MD") else { continue }
            do {
                let content = try String(contentsOf: file, encoding: .utf8)
                var skill = try Skill.parseAnyFormat(from: content)
                // Set the pluginId to link the skill to its plugin
                skill = Skill(
                    id: skill.id,
                    name: skill.name,
                    description: skill.description,
                    version: skill.version,
                    author: skill.author,
                    category: skill.category,
                    enabled: skill.enabled,
                    instructions: skill.instructions,
                    isBuiltIn: false,
                    createdAt: skill.createdAt,
                    updatedAt: skill.updatedAt,
                    references: skill.references,
                    assets: skill.assets,
                    directoryName: skill.directoryName,
                    pluginId: pluginId
                )
                results.append(skill)
                NSLog("[Osaurus] Loaded skill '\(skill.name)' from plugin \(pluginId)")
            } catch {
                NSLog("[Osaurus] Failed to parse SKILL.md from plugin \(pluginId): \(error)")
            }
        }

        return results
    }

    // MARK: - Consent management

    /// Plugin IDs that failed to load because the user has not yet consented.
    var pluginsAwaitingConsent: [String] {
        failedPlugins.values
            .filter { $0.error.hasPrefix(PluginLoadError.consentRequiredPrefix) }
            .map { $0.pluginId }
    }

    /// Grants user consent for a plugin, allowing it to load on the next scan.
    /// Writes a `.user_consent` marker to the plugin's current version directory.
    func grantConsent(pluginId: String) throws {
        guard let versionDir = Self.resolveCurrentVersionDir(pluginId: pluginId) else {
            throw PluginLoadError(message: "No version directory found for \(pluginId)")
        }
        let consentURL = versionDir.appendingPathComponent(".user_consent", isDirectory: false)
        try Data().write(to: consentURL)
    }

    // MARK: - Tools directory helpers

    /// Resolves the current version directory for a plugin via the "current" symlink
    /// or by picking the highest installed semver.
    nonisolated private static func resolveCurrentVersionDir(pluginId: String) -> URL? {
        let fm = FileManager.default
        let pluginDir = toolsRootDirectory().appendingPathComponent(pluginId, isDirectory: true)
        let currentLink = pluginDir.appendingPathComponent("current", isDirectory: false)

        if let dest = try? fm.destinationOfSymbolicLink(atPath: currentLink.path) {
            return pluginDir.appendingPathComponent(dest, isDirectory: true)
        }
        guard
            let entries = try? fm.contentsOfDirectory(
                at: pluginDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else {
            return nil
        }
        return
            entries
            .compactMap { url -> (SemanticVersion, URL)? in
                guard url.hasDirectoryPath, let v = SemanticVersion.parse(url.lastPathComponent) else { return nil }
                return (v, url)
            }
            .sorted { $0.0 > $1.0 }
            .first?.1
    }

    nonisolated static func toolsRootDirectory() -> URL {
        return ToolsPaths.toolsRootDirectory()
    }

    nonisolated static func ensureToolsDirectoryExists() {
        let root = toolsRootDirectory()
        let fm = FileManager.default
        if !fm.fileExists(atPath: root.path) {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        }
    }

    nonisolated static func toolsDirectoryURLs() -> [URL] {
        return toolsDirectoryURLsWithFailures().urls
    }

    // MARK: - Plugin Quarantine

    private nonisolated static func currentlyLoadingURL() -> URL {
        toolsRootDirectory().appendingPathComponent(".currently_loading", isDirectory: false)
    }

    private nonisolated static func quarantineURL() -> URL {
        toolsRootDirectory().appendingPathComponent(".quarantine", isDirectory: false)
    }

    nonisolated static func quarantinedPluginIds() -> Set<String> {
        guard let data = try? Data(contentsOf: quarantineURL()),
            let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(ids)
    }

    private nonisolated static func addToQuarantine(_ pluginId: String) {
        var ids = quarantinedPluginIds()
        ids.insert(pluginId)
        if let data = try? JSONEncoder().encode(Array(ids)) {
            try? data.write(to: quarantineURL())
        }
        NSLog("[Osaurus] Quarantined plugin '%@' after crash during load", pluginId)
    }

    nonisolated static func clearQuarantine() {
        try? FileManager.default.removeItem(at: quarantineURL())
        try? FileManager.default.removeItem(at: currentlyLoadingURL())
    }

    /// Removes a single plugin from the quarantine list. Used by the
    /// per-plugin "Retry" button surfaced in `AgentDetailView` for
    /// failed plugins. Whole-list `clearQuarantine()` would unhide
    /// every other quarantined plugin too, which surprises users who
    /// only intended to retry one.
    nonisolated static func removeFromQuarantine(_ pluginId: String) {
        var ids = quarantinedPluginIds()
        guard ids.remove(pluginId) != nil else { return }
        let url = quarantineURL()
        if ids.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONEncoder().encode(Array(ids)) {
            try? data.write(to: url)
        }
        // Wipe the loading marker too — it's the matched cause for
        // most quarantine entries (a SIGABRT inside init or
        // `on_config_changed`), and leaving it would re-quarantine
        // this plugin on the next launch even though we just cleared.
        try? FileManager.default.removeItem(at: currentlyLoadingURL())
    }

    /// If a `.currently_loading` marker was left behind by a crash during
    /// dlopen/init, quarantine that plugin so it is skipped on future launches.
    private nonisolated static func promoteStaleLoadingMarker() {
        let markerURL = currentlyLoadingURL()
        guard let data = try? Data(contentsOf: markerURL),
            let pluginId = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !pluginId.isEmpty
        else { return }
        addToQuarantine(pluginId)
        try? FileManager.default.removeItem(at: markerURL)
    }

    /// Writes the `.currently_loading` marker so that if the plugin
    /// crashes the host inside `runFirstDeliverySweep`, the next launch
    /// can quarantine it. Durability matters here: a SIGABRT may fire
    /// milliseconds after the write, well before the page cache is
    /// naturally flushed. We tmp-write → fsync the bytes → atomic
    /// rename → fsync the parent directory so the marker survives a
    /// hard process abort. Falls back to a plain `Data.write` if the
    /// durable path fails for any reason — partial protection beats
    /// none.
    private nonisolated static func writeLoadingMarker(pluginId: String) {
        let url = currentlyLoadingURL()
        let data = Data(pluginId.utf8)
        let fm = FileManager.default
        let tmpURL = url.appendingPathExtension("tmp-\(UUID().uuidString)")
        do {
            try data.write(to: tmpURL, options: [.atomic])
            if let handle = try? FileHandle(forUpdating: tmpURL) {
                try? handle.synchronize()
                try? handle.close()
            }
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: url)
            }
            fsyncDirectory(url.deletingLastPathComponent())
        } catch {
            try? data.write(to: url)
        }
    }

    private nonisolated static func clearLoadingMarker() {
        try? FileManager.default.removeItem(at: currentlyLoadingURL())
    }

    /// `fsync()`s the directory containing `url` so a preceding atomic
    /// rename is durable across a hard abort. macOS does not flush
    /// directory metadata implicitly when the contained file is
    /// fsynced, so this needs to be done as a separate step.
    private nonisolated static func fsyncDirectory(_ url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }

    /// Returns dylib URLs to load and a dictionary of verification failures (pluginId -> error message)
    nonisolated static func toolsDirectoryURLsWithFailures() -> (urls: [URL], failures: [String: String]) {
        promoteStaleLoadingMarker()

        let fm = FileManager.default
        let root = toolsRootDirectory()
        var dylibURLs: [URL] = []
        var failures: [String: String] = [:]
        let quarantined = quarantinedPluginIds()

        guard
            let pluginDirs = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else {
            return (dylibURLs, failures)
        }

        for pluginDir in pluginDirs where pluginDir.hasDirectoryPath {
            let pluginId = pluginDir.lastPathComponent

            if quarantined.contains(pluginId) {
                // Surfaced verbatim in PluginsView and the AgentsView
                // "Failed" tab — point users at the in-app Retry /
                // Uninstall buttons rather than the legacy
                // `osaurus tools reset` CLI (which unquarantines all
                // failed plugins at once).
                failures[pluginId] =
                    "Plugin quarantined after a crash during load — use the Retry or Uninstall button below to recover."
                continue
            }

            let currentLink = pluginDir.appendingPathComponent("current", isDirectory: false)
            var versionDir: URL?
            if let dest = try? fm.destinationOfSymbolicLink(atPath: currentLink.path) {
                versionDir = pluginDir.appendingPathComponent(dest, isDirectory: true)
            } else {
                // Fallback: pick highest SemVer
                if let entries = try? fm.contentsOfDirectory(
                    at: pluginDir,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) {
                    let versions: [(SemanticVersion, URL)] = entries.compactMap { url in
                        guard url.hasDirectoryPath else { return nil }
                        guard let v = SemanticVersion.parse(url.lastPathComponent) else { return nil }
                        return (v, url)
                    }
                    versionDir = versions.sorted(by: { $0.0 > $1.0 }).first?.1
                }
            }

            guard let vdir = versionDir else {
                // No valid version directory found
                failures[pluginId] = "No valid version directory found"
                continue
            }

            var foundDylib = false
            if let enumerator = fm.enumerator(
                at: vdir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let fileURL as URL in enumerator {
                    if fileURL.pathExtension == "dylib" {
                        foundDylib = true
                        let verifyResult = verifyDylibBeforeLoadWithError(fileURL)
                        switch verifyResult {
                        case .success:
                            dylibURLs.append(fileURL)
                        case .failure(let error):
                            failures[pluginId] = error.message
                        }
                    }
                }
            }

            if !foundDylib {
                failures[pluginId] = "No dylib file found in plugin directory"
            }
        }
        return (dylibURLs, failures)
    }

    /// Verifies a dylib's integrity, code signature (release only), and user consent
    /// before allowing it to load. DEBUG builds skip all verification for dev convenience.
    nonisolated private static func verifyDylibBeforeLoadWithError(_ dylibURL: URL) -> Result<Void, PluginLoadError> {
        #if DEBUG
            return .success(())
        #else
            let fm = FileManager.default
            let versionDir = dylibURL.deletingLastPathComponent()
            let receiptURL = versionDir.appendingPathComponent("receipt.json", isDirectory: false)

            guard fm.fileExists(atPath: receiptURL.path) else {
                return .failure(PluginLoadError(message: "Missing receipt.json - plugin cannot be verified"))
            }

            guard let data = try? Data(contentsOf: receiptURL) else {
                return .failure(PluginLoadError(message: "Failed to read receipt.json"))
            }

            guard let receipt = try? JSONDecoder().decode(PluginReceipt.self, from: data) else {
                return .failure(PluginLoadError(message: "Failed to parse receipt.json"))
            }

            guard let dylibData = try? Data(contentsOf: dylibURL) else {
                return .failure(PluginLoadError(message: "Failed to read plugin library file"))
            }

            let digest = CryptoKit.SHA256.hash(data: dylibData)
            let sha = Data(digest).map { String(format: "%02x", $0) }.joined()

            if sha.lowercased() != receipt.dylib_sha256.lowercased() {
                return .failure(
                    PluginLoadError(
                        message: "Checksum verification failed - plugin file may be corrupted or tampered with"
                    )
                )
            }

            if let codesignError = verifyCodeSignature(of: dylibURL) {
                return .failure(codesignError)
            }

            let consentURL = versionDir.appendingPathComponent(".user_consent", isDirectory: false)
            guard fm.fileExists(atPath: consentURL.path) else {
                return .failure(
                    PluginLoadError(
                        message: "\(PluginLoadError.consentRequiredPrefix) Plugin has not been approved for loading"
                    )
                )
            }

            return .success(())
        #endif
    }

    /// Checks the Apple code signature of a dylib using the Security framework.
    /// Returns nil on success or a PluginLoadError describing the failure.
    nonisolated private static func verifyCodeSignature(of url: URL) -> PluginLoadError? {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return PluginLoadError(
                message: "Failed to create code reference for signature verification (OSStatus \(createStatus))"
            )
        }

        let checkStatus = SecStaticCodeCheckValidity(code, SecCSFlags(), nil)
        guard checkStatus == errSecSuccess else {
            return PluginLoadError(
                message:
                    "Plugin code signature is invalid or missing - plugins must be signed with a Developer ID (OSStatus \(checkStatus))"
            )
        }

        return nil
    }
}
#else

// MARK: - Intel fork: upstream's plugin types on Intel's plugin folders
//
// `W-plugin-reliability` stage 2e (docs/UPSTREAM_SYNC.md, "Plugin
// loading"). A loaded plugin is upstream's `ExternalPlugin` with upstream's
// `ExternalTool`s, held in upstream's `LoadedPlugin` / `FailedPlugin` /
// `PluginLoadError`, and `loadPluginWithError(at:directoryId:)` is upstream's
// `loadPluginWithError` (ABI table, manifest identity and capability
// checks, `min_osaurus` / `min_macos`, web-mount shadowing). Intel keeps:
//  - its folder layout, `Tools/<id>/` with `manifest.json` and the dylib
//    (upstream's is `Tools/<id>/<version>/`, with a receipt and consent
//    marker; the installer is stage 2g);
//  - the Apple Silicon capability check on `manifest.json` before any
//    dlopen (`PluginCompatibilityChecker`), and its capability buckets for
//    the Plugins tab;
//  - its superseded-plugin list.
// Upstream's crash-loop guard, quarantine and first config delivery come
// next (stage 2e, step 2).

import Foundation
import Darwin
import Combine
import CryptoKit
import Security
import OsaurusRepository

@MainActor
public final class PluginManager: ObservableObject {
    public static let shared = PluginManager()
    /// Plugins whose functionality has been absorbed into Osaurus itself
    /// (upstream's list, plus Intel's retired `search-intel` and
    /// `time-intel` dylibs). Their
    /// dylibs are skipped entirely at the scan stage (see
    /// `excludeSupersededPlugins`): the native implementation owns the tool
    /// names, and never dlopen-ing them removes the ABI probe / config-push
    /// crash surface for code that will never serve a tool again.
    nonisolated static let supersededPluginIds: Set<String> = [
        "osaurus.search", "osaurus.browser",
        // Apple app plugins → built-in `AppleApps/` tool families, toggled per
        // custom agent under Abilities → Tools (one picker group per app).
        "osaurus.calendar", "osaurus.reminders", "osaurus.contacts", "osaurus.notes",
        "osaurus.mail", "osaurus.messages", "osaurus.maps", "osaurus.music",
        // Intel: the retired x86_64 search plugin (search provider cascade).
        "search-intel",
        // Intel: retired 2026-12-25; `get_current_time` is a built-in.
        "time-intel",
    ]

    /// Apple app plugin ids specifically (subset of `supersededPluginIds`),
    /// derived from `AppleApp.supersededPluginId` so the two lists cannot drift.
    nonisolated static var supersededAppleAppPluginIds: Set<String> {
        Set(AppleApp.allCases.compactMap(\.supersededPluginId))
    }

    /// Superseded Apple app plugins whose folder is still installed.
    nonisolated static func installedSupersededAppleAppPluginIds(toolsRoot root: URL? = nil) -> Set<String> {
        installedAppleAppPluginIds(toolsRoot: root).intersection(supersededAppleAppPluginIds)
    }

    /// Every osaurus-tools Apple app plugin (shipped natively on Intel or
    /// not) whose folder is still installed under `Tools/` (a version
    /// directory or `current` link inside). The plugin → native migration
    /// keys off this: legacy names like `create_note` are only rewritten
    /// when the plugin that shipped them was installed, and never while a
    /// still-loading plugin (an app not shipped yet) also provides the name.
    /// Synchronous file I/O; `root` is a test seam.
    nonisolated static func installedAppleAppPluginIds(toolsRoot root: URL? = nil) -> Set<String> {
        let root = root ?? OsaurusPaths.root().appendingPathComponent("Tools", isDirectory: true)
        let fm = FileManager.default
        var installed: Set<String> = []
        for pluginId in AppleApp.allCases.compactMap(\.supersededPluginId) {
            let dir = root.appendingPathComponent(pluginId, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let entries = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            if entries.contains(where: { $0 == "current" || SemanticVersion.parse($0) != nil }) {
                installed.insert(pluginId)
            }
        }
        return installed
    }

    // MARK: - Upstream types

    struct LoadedPlugin: @unchecked Sendable {
        let plugin: ExternalPlugin
        let handle: UnsafeMutableRawPointer
        let tools: [ExternalTool]
        let skills: [Skill]
        let routes: [PluginManifest.RouteSpec]
        let webConfig: PluginManifest.WebSpec?
        let readmePath: URL?
        let changelogPath: URL?
    }

    /// Represents a plugin that failed to load
    struct FailedPlugin: Sendable {
        let pluginId: String
        let error: String
        /// Last manifest the host successfully decoded for this plugin
        /// before the failure. Populated for failures that happen AFTER
        /// `get_manifest` (compatibility check, web/route conflict,
        /// first-delivery handshake), nil for failures that happen
        /// before (dlopen / init / parse manifest / quarantine). Lets
        /// the agent detail view filter failed plugins the same way it
        /// filters loaded ones (routes / secrets / instructions /
        /// config / web), and surface a meaningful name.
        let lastKnownManifest: PluginManifest?

        init(pluginId: String, error: String, lastKnownManifest: PluginManifest? = nil) {
            self.pluginId = pluginId
            self.error = error
            self.lastKnownManifest = lastKnownManifest
        }
    }

    /// Error type for plugin loading failures
    struct PluginLoadError: Error, CustomStringConvertible, Sendable {
        let message: String
        /// Manifest that was successfully decoded before the failure was
        /// raised, if any. Surfaced through `FailedPlugin.lastKnownManifest`
        /// so the UI can show the plugin's display name and filter it the
        /// same way loaded plugins are filtered.
        let manifest: PluginManifest?
        var description: String { message }

        init(message: String, manifest: PluginManifest? = nil) {
            self.message = message
            self.manifest = manifest
        }

        static let consentRequiredPrefix = "consent_required:"
    }

    /// Loaded plugins (upstream's list: tools, routes, manifest).
    @Published private(set) var plugins: [LoadedPlugin] = []
    private var loadedPluginPaths: Set<String> = []

    /// Plugins that failed to load, keyed by plugin ID
    @Published private(set) var failedPlugins: [String: FailedPlugin] = [:]

    /// NotificationCenter tokens for `.agentAdded` / `.agentRemoved`. Held for
    /// the lifetime of the singleton so the closures stay live.
    private var agentLifecycleObservers: [NSObjectProtocol] = []

    /// Last `tunnel_url` value we pushed to each `(pluginId, agentId)` pair.
    /// Used to dedup `pushTunnelURL` calls *against the host's own delivery
    /// history* rather than against the keychain entry — which the plugin
    /// can mutate via `config_delete`, defeating the dedup and causing
    /// repeated webhook setups during launch races. The inner Optional
    /// stores `String?` (nil = "tunnel down was the last thing we pushed").
    /// Internal so unit tests can inspect the cache structure.
    var lastPushedTunnelURL: [String: [UUID: String?]] = [:]

    private var tunnelObserver: AnyCancellable?

    /// Last `AgentRelayStatus` per agent, so `handleTunnelStatusChange`
    /// can detect `non-.connected -> .connected(U)` reconnect
    /// transitions (the agent's URL is usually unchanged across the
    /// gap, so value-equality dedup would otherwise swallow the
    /// redelivery and leave Telegram-style webhooks stale).
    /// Internal for unit tests.
    var lastObservedTunnelStatus: [UUID: AgentRelayStatus] = [:]

    /// True when `status` is `.connected(_)`.
    static func isConnectedStatus(_ status: AgentRelayStatus?) -> Bool {
        guard let status else { return false }
        if case .connected = status { return true }
        return false
    }

    /// Relay-reconnect signal: `non-.connected -> .connected(_)` for
    /// an agent we've already observed. First-ever observations
    /// (`from == nil`) are NOT reconnects — `runFirstDeliverySweep`
    /// already pushed the launch snapshot.
    static func isReconnectTransition(
        from old: AgentRelayStatus?,
        to new: AgentRelayStatus
    ) -> Bool {
        guard old != nil else { return false }
        return !isConnectedStatus(old) && isConnectedStatus(new)
    }

    /// Pure decision function for `handleTunnelStatusChange`: returns
    /// true when the host should push `url` to `(pluginId, agentId)`,
    /// false when the prior push was identical and we should dedup.
    /// Extracted as a static helper so the dedup contract can be unit
    /// tested without a real plugin.
    static func shouldPushTunnelURL(
        url: String?,
        pluginId: String,
        agentId: UUID,
        cache: [String: [UUID: String?]]
    ) -> Bool {
        let lastPushed: String? = cache[pluginId]?[agentId] ?? nil
        return lastPushed != url
    }

    /// Serializes reload operations to prevent concurrent `performPluginScan`
    /// calls from overwriting and deallocating each other's host contexts.
    private var activeReloadTask: Task<Void, Never>?

    /// True while PluginManager, ToolRegistry, and SkillManager expose one
    /// complete catalog snapshot. A reload clears it until registry mutation
    /// finishes. Prompt composition uses this readiness boundary so a
    /// persisted KV prefix can never depend on launch/reload task timing.
    private var isPromptCatalogReady = false

    // MARK: - Intel capability buckets (Plugins tab)

    /// Plugins whose `manifest.json` passed the capability check
    /// (compatible or degraded), loaded or not.
    @Published public private(set) var loadedPlugins: [LoadedPluginInfo] = []

    /// Plugins skipped because they require Apple Silicon capabilities.
    @Published public private(set) var incompatiblePlugins: [IncompatiblePluginInfo] = []

    /// Plugins loaded but missing optional capabilities.
    @Published public private(set) var degradedPluginIds: Set<String> = []

    public struct LoadedPluginInfo: Identifiable, Sendable {
        public let id: String
        public let pluginId: String
        public let name: String
        public let version: String
        public let toolNames: [String]
    }

    public struct IncompatiblePluginInfo: Identifiable, Sendable {
        public let pluginId: String
        public let name: String
        public let version: String
        public let missingRequired: [String]
        public var id: String { pluginId }
    }

    private init() {}

    /// Returns the load error for a specific plugin, if any
    func loadError(for pluginId: String) -> String? {
        return failedPlugins[pluginId]?.error
    }

    /// Look up a loaded plugin by its ID (used by HTTP route dispatch)
    func loadedPlugin(for pluginId: String) -> LoadedPlugin? {
        return plugins.first { $0.plugin.id == pluginId }
    }

    #if DEBUG
        /// Test-only: insert a pre-built `LoadedPlugin` so regression tests
        /// can exercise the `BackgroundTaskManager` → `emitPluginEvent` →
        /// `ExternalPlugin.notifyTaskEvent` chain without going through
        /// dlopen + the full scan pipeline. The matched `removeLoadedPluginForTesting`
        /// must be called in `defer` so the singleton is left clean.
        func injectLoadedPluginForTesting(_ loaded: LoadedPlugin) {
            plugins.append(loaded)
        }

        /// Test-only: matched cleanup for `injectLoadedPluginForTesting`.
        /// Removes the plugin without touching `ToolRegistry` / `SkillManager`
        /// (the fake plugin never registered with either). Synchronously
        /// drains the plugin's event queues first (upstream's note in
        /// `ExternalPlugin.drainEventQueuesForTesting()`).
        func removeLoadedPluginForTesting(pluginId: String) {
            if let plugin = plugins.first(where: { $0.plugin.id == pluginId })?.plugin {
                plugin.drainEventQueuesForTesting()
            }
            plugins.removeAll { $0.plugin.id == pluginId }
        }
    #endif

    // MARK: - Loading

    /// Wait for the process's initial plugin catalog snapshot without turning
    /// every prompt into a rescan. Concurrent launch/warmup/send callers join
    /// the same `activeReloadTask`; later install/uninstall paths still call
    /// `loadAll()` directly to refresh the catalog.
    func ensurePromptCatalogReady() async {
        if isPromptCatalogReady { return }
        if let task = activeReloadTask {
            await task.value
            return
        }
        await loadAll()
    }

    /// Result of heavy plugin scanning performed on a background thread.
    private struct PluginScanResult: @unchecked Sendable {
        let allURLs: [URL]
        let verificationFailures: [String: String]
        let compatible: [LoadedPluginInfo]
        let incompatible: [IncompatiblePluginInfo]
        let degraded: Set<String>
        let loadResults: [(url: URL, pluginId: String, result: Result<LoadedPlugin, PluginLoadError>)]
    }

    /// Scans the tools directory and loads all plugins found (upstream's
    /// `loadAll`). Heavy work (filesystem scanning, dlopen) runs on a
    /// background thread. When `forceReload` is true, all existing plugins
    /// are unloaded first so every dylib is re-opened from disk.
    public func loadAll(forceReload: Bool = false) async {
        if let task = activeReloadTask {
            await task.value
            if !forceReload { return }
            // If another task was queued by a concurrent caller while we waited,
            // just wait for that one to finish instead of starting a third.
            if let newTask = activeReloadTask {
                await newTask.value
                return
            }
        }

        isPromptCatalogReady = false
        let task = Task {
            await _loadAll(forceReload: forceReload)
        }
        activeReloadTask = task
        await task.value

        if activeReloadTask == task {
            activeReloadTask = nil
        }
    }

    private func _loadAll(forceReload: Bool = false) async {
        Self.ensureToolsDirectoryExists()
        // Plugin config moved from a plaintext file to the Keychain
        // (2026-10-10); move any values left in the old file first.
        IntelPluginConfigMigration.runIfNeeded()

        // Clear previous failures before scanning
        failedPlugins.removeAll()

        if forceReload {
            for loaded in plugins {
                await unload(loaded)
            }
            plugins.removeAll()
            loadedPluginPaths.removeAll()
        }

        // Capture current state needed for background work
        let alreadyLoadedPaths = self.loadedPluginPaths

        // Heavy work on background thread: filesystem scan, dlopen, plugin init
        let scanResult = await Task.detached(priority: .userInitiated) {
            Self.performPluginScan(alreadyLoadedPaths: alreadyLoadedPaths)
        }.value

        // --- Everything below runs on main thread (registry & state mutations) ---

        loadedPlugins = scanResult.compatible
        incompatiblePlugins = scanResult.incompatible
        degradedPluginIds = scanResult.degraded
        for (pluginId, error) in scanResult.verificationFailures {
            failedPlugins[pluginId] = FailedPlugin(pluginId: pluginId, error: error)
        }

        let currentPaths = Set(scanResult.allURLs.map { $0.path })

        // Unload removed plugins
        var remaining: [LoadedPlugin] = []
        var removedSomething = false

        for loaded in plugins {
            if currentPaths.contains(loaded.plugin.bundlePath) {
                remaining.append(loaded)
            } else {
                await unload(loaded)
                loadedPluginPaths.remove(loaded.plugin.bundlePath)
                removedSomething = true
            }
        }
        plugins = remaining

        // Register newly loaded plugins
        var loadedNew = false
        for entry in scanResult.loadResults {
            switch entry.result {
            case .success(let loaded):
                // Loaded plugin IDs must be unique: tools, routes, host
                // contexts, and secrets are all keyed by plugin ID, so a
                // second instance would silently shadow (or corrupt) the
                // first. Keep the already-loaded instance and reject the
                // newcomer.
                if let existing = plugins.first(where: { $0.plugin.id == loaded.plugin.id }) {
                    let pluginId = loaded.plugin.id
                    let errorMsg =
                        "Duplicate plugin id '\(pluginId)': already loaded from \(existing.plugin.bundlePath); ignoring \(entry.url.path)"
                    NSLog("[Osaurus] %@", errorMsg)
                    failedPlugins[pluginId] = FailedPlugin(
                        pluginId: pluginId,
                        error: errorMsg,
                        lastKnownManifest: loaded.plugin.manifest
                    )
                    await loaded.plugin.shutdown()
                    continue
                }
                plugins.append(loaded)
                loadedPluginPaths.insert(entry.url.path)
                loadedNew = true

                // Intel's registry groups plugin tools under the plugin's
                // display name (Tools tab, capability picker).
                let group = loaded.plugin.manifest.name ?? loaded.plugin.id
                for tool in loaded.tools {
                    ToolRegistry.shared.registerPluginTool(tool, group: group)
                }
                for skill in loaded.skills {
                    await SkillManager.shared.registerPluginSkill(skill)
                }

                // Clear any previous failure for this plugin
                failedPlugins.removeValue(forKey: loaded.plugin.id)
                NSLog("[Osaurus Intel] loaded native plugin '\(loaded.plugin.id)' — tools: \(loaded.tools.map(\.name))")

            case .failure(let error):
                failedPlugins[entry.pluginId] = FailedPlugin(
                    pluginId: entry.pluginId,
                    error: error.message,
                    lastKnownManifest: error.manifest
                )
                NSLog("[Osaurus Intel] plugin '\(entry.pluginId)' failed to load: \(error.message)")
            }
        }

        // Intel's Installed cards: name, version and tools from the loaded
        // plugin (upstream installs ship no `manifest.json` to scan).
        loadedPlugins = loadedPlugins.map { info in
            guard let loaded = loadedPlugin(for: info.pluginId) else { return info }
            let manifest = loaded.plugin.manifest
            return LoadedPluginInfo(
                id: info.id,
                pluginId: info.pluginId,
                name: manifest.name ?? info.name,
                version: manifest.version ?? info.version,
                toolNames: loaded.tools.map(\.name)
            )
        }

        if loadedNew || removedSomething || !failedPlugins.isEmpty {
            NotificationCenter.default.post(name: .toolsListChanged, object: nil)
        }

        observeTunnelStatus()
        // Every model-facing tool/skill registry mutation is complete here.
        // Publish readiness before first-delivery callbacks: a plugin is
        // allowed to invoke host inference from a callback, and making that
        // nested request await its own active reload task would deadlock.
        isPromptCatalogReady = true
        // Per-plugin first-delivery sweep, each step bracketed by the
        // `.currently_loading` marker. A SIGABRT inside the plugin's
        // `on_config_changed` (e.g. misaligned ABI mirror calling
        // `host->free_string` on a non-malloc pointer) leaves the marker
        // on disk; the next launch reads it via `promoteStaleLoadingMarker`
        // and quarantines the plugin instead of crash-looping the host.
        runFirstDeliverySweep(from: scanResult)

        // Opt-in diagnostics (the terminal Renée launches from).
        if ProcessInfo.processInfo.environment["OSAURUS_INTEL_PLUGIN_SELFTEST"] != nil {
            await runNativeSelfTest()
        }
        // Set a plugin config value through the real path (setConfig →
        // on_config_changed). Format: "pluginId|key|value". Runs before the
        // test call so config-dependent tools see it.
        if let setconfig = ProcessInfo.processInfo.environment["OSAURUS_INTEL_PLUGIN_SETCONFIG"] {
            let parts = setconfig.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            if parts.count == 3 {
                setConfig(pluginId: String(parts[0]), key: String(parts[1]), value: String(parts[2]))
                NSLog("[Osaurus Intel] setconfig \(parts[0]).\(parts[1]) = \(parts[2])")
            }
        }
        // Targeted tool test through the REAL agent path (ToolRegistry.execute →
        // ExternalTool → plugin.invoke). Format: OSAURUS_INTEL_PLUGIN_TESTCALL
        // = "toolName|{json payload}".
        if let testcall = ProcessInfo.processInfo.environment["OSAURUS_INTEL_PLUGIN_TESTCALL"] {
            await runToolTestCall(testcall)
        }
    }

    /// Per-plugin first-delivery sweep. The synthetic ABI probe is
    /// delivered SYNCHRONOUSLY inside a `.currently_loading` marker so
    /// that a misaligned `osr_host_api` mirror — the production
    /// crash-loop signature where `host->free_string` resolves to the
    /// wrong slot and `libc free()` aborts on a non-malloc pointer —
    /// quarantines the plugin on the next launch instead of crash-
    /// looping the host. The real per-agent config snapshot and the
    /// relay tunnel URL push run AFTER the probe via the existing
    /// async path so a plugin's expensive `on_config_changed` work
    /// (Telegram `setupWebhook`, OAuth refresh, etc.) does not block
    /// the launch sequence.
    ///
    /// The probe is fast (a single `(__osaurus_abi_probe__, <UUID>)`
    /// pair through the plugin's serial `configEventQueue`) and runs
    /// the same code path the first real config push would: top of
    /// `on_config_changed` → `host->get_active_agent_id()` →
    /// `host->free_string(ptr)`. Plugins that resolve the agent at
    /// the top of `on_config_changed` (the documented pattern) will
    /// trip the misalignment here. Plugins that short-circuit unknown
    /// keys before the host call avoid the probe but also avoid the
    /// production crash signature, so the trade-off is acceptable.
    ///
    /// Sequenced per plugin (not interleaved) so the marker file —
    /// which holds at most one plugin id at a time — always reflects
    /// the plugin currently inside the danger zone.
    private func runFirstDeliverySweep(from scanResult: PluginScanResult) {
        let agents = AgentManager.shared.agents
        let statuses = RelayTunnelManager.shared.agentStatuses
        let agentIds = agents.map(\.id)
        let probeAgentId = agents.first?.id ?? Agent.defaultId

        let loadedPlugins: [LoadedPlugin] = scanResult.loadResults.compactMap { entry in
            guard case .success(let loaded) = entry.result else { return nil }
            return loaded
        }
        guard !loadedPlugins.isEmpty else { return }

        // Tunnel URLs for routed plugins, resolved on the main actor now so
        // the off-main sweep below doesn't need `RelayTunnelManager` state.
        let tunnelPushes: [(pluginId: String, agentId: UUID, url: String)] = loadedPlugins
            .filter { !$0.routes.isEmpty }
            .flatMap { loaded in
                agents.compactMap { agent -> (String, UUID, String)? in
                    guard case .connected(let url) = statuses[agent.id] else { return nil }
                    return (loaded.plugin.id, agent.id, url)
                }
            }

        // The whole sweep runs off the main actor: the ABI handshake probe
        // (`notifyConfigBatchSync`) blocks until the plugin's C
        // `on_config_changed` returns, and a plugin doing heavy work there
        // (HTTP, OAuth refresh) used to stall the main thread for seconds at
        // launch — one plugin at a time. The secret reads behind the config
        // delivery also round-trip to the authentication daemon over
        // blocking XPC. Nothing on this path needs the main thread; the
        // per-plugin ordering (marker → probe → clear → config → tunnel)
        // is preserved because the sweep stays sequential inside one task,
        // keeping the crash-loop quarantine contract: a SIGABRT inside the
        // probe leaves the marker on disk for the next launch to read.
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            for loaded in loadedPlugins {
                let pluginId = loaded.plugin.id
                Self.writeLoadingMarker(pluginId: pluginId)
                // Deliberately no `defer`: the marker must persist on the
                // SIGABRT path. It is cleared only after the probe returns
                // cleanly below.
                Self.runAbiHandshakeProbe(loaded: loaded, agentId: probeAgentId)
                Self.clearLoadingMarker()

                // Real per-agent config delivery. The probe above already
                // exercised the misalignment-prone host call pattern, so
                // this fan-out runs outside the marker window.
                for agentId in agentIds {
                    self.deliverInitialConfig(to: loaded, agentId: agentId)
                }

                // Tunnel pushes after the probe, so an ABI-misaligned
                // plugin aborts inside the marker window (quarantine on
                // next launch) rather than on this uncovered path. The
                // dedup cache lives on the main actor.
                let pushes = tunnelPushes.filter { $0.pluginId == pluginId }
                if !pushes.isEmpty {
                    await MainActor.run {
                        for push in pushes {
                            self.pushTunnelURL(push.url, to: loaded, agentId: push.agentId)
                        }
                    }
                }
            }
        }
    }

    /// One-shot synthetic `on_config_changed` push that exercises the
    /// plugin's view of the host vtable on the same code path the first
    /// real config push would take. The plugin's body is invoked via
    /// `notifyConfigBatchSync` so the call returns inside the loading
    /// marker window — a SIGABRT here writes the quarantine marker
    /// instead of crash-looping the host on every subsequent launch.
    ///
    /// No-op for v1 plugins (no `on_config_changed` slot to dispatch to).
    /// `nonisolated static`: runs from the off-main first-delivery sweep
    /// (blocking until plugin C code returns must never happen on main).
    private nonisolated static func runAbiHandshakeProbe(loaded: LoadedPlugin, agentId: UUID) {
        guard loaded.plugin.abiVersion >= 2 else { return }
        loaded.plugin.notifyConfigBatchSync(
            [(key: abiProbeKey, value: UUID().uuidString)],
            agentId: agentId
        )
    }

    /// Push the resolved config for `(plugin, agent)` to the plugin via
    /// `notifyConfigBatch`. Reads agent-scoped secrets, falls back to
    /// per-key keychain entries and field defaults, and filters by the
    /// plugin's declared config field keys. No-op when the plugin has no
    /// config spec, no host context, or yields zero changes.
    ///
    /// `sync == true` routes through `notifyConfigBatchSync` so the call
    /// returns inside the load-time `.currently_loading` marker window
    /// — used by `runFirstDeliverySweep` so a plugin abort during initial
    /// delivery quarantines the plugin on the next launch instead of
    /// crash-looping the host. Runtime callers (agent added,
    /// PluginConfigView save) leave `sync == false` to keep the existing
    /// fire-and-forget semantics.
    nonisolated private func deliverInitialConfig(
        to loaded: LoadedPlugin,
        agentId: UUID,
        sync: Bool = false,
        force: Bool = false
    ) {
        let pluginId = loaded.plugin.id
        guard let configSpec = loaded.plugin.manifest.capabilities.config,
            PluginHostContext.getContext(for: pluginId) != nil
        else { return }

        let allFieldKeys = Set(configSpec.sections.flatMap { $0.fields.map { $0.key } })
        // Shared resolution policy (exact agent overlaid on default-agent
        // globals) so initial delivery matches tool payload injection —
        // a key saved once on the Plugins tab reaches every agent's
        // `on_config_changed`, not just the Default agent's.
        var values = ToolSecretsKeychain.resolvedSecretsWithDefaults(
            pluginId: pluginId, agentId: agentId)

        for section in configSpec.sections {
            for field in section.fields {
                if values[field.key] == nil, field.type != .readonly, field.type != .status,
                    let val = ToolSecretsKeychain.resolvedSecret(
                        id: field.key, for: pluginId, agentId: agentId)
                {
                    values[field.key] = val
                }
                if values[field.key] == nil, let def = field.default {
                    values[field.key] = def.stringValue
                }
                if let connKey = field.connected_when, values[connKey] == nil,
                    let val = ToolSecretsKeychain.resolvedSecret(
                        id: connKey, for: pluginId, agentId: agentId)
                {
                    values[connKey] = val
                }
            }
        }

        let changes: [(key: String, value: String)] = values.compactMap { key, value in
            allFieldKeys.contains(key) ? (key: key, value: value) : nil
        }
        guard !changes.isEmpty else { return }
        if sync {
            loaded.plugin.notifyConfigBatchSync(changes, agentId: agentId, force: force)
        } else {
            loaded.plugin.notifyConfigBatch(changes, agentId: agentId, force: force)
        }
    }

    // MARK: - Tunnel URL Propagation

    /// Observes relay tunnel status changes and propagates the tunnel URL
    /// to plugins that declare routes, so they can register webhooks with
    /// external services (e.g. Telegram). Also subscribes to agent
    /// lifecycle notifications so newly added / removed agents trigger a
    /// per-agent config push (or webhook deregister) on every loaded plugin.
    private func observeTunnelStatus() {
        guard tunnelObserver == nil else { return }

        // Seed before wiring the sink so the first delivery on launch
        // hits the no-op first-observation branch in
        // `isReconnectTransition` instead of force-redelivering work
        // `runFirstDeliverySweep` just performed synchronously.
        lastObservedTunnelStatus = RelayTunnelManager.shared.agentStatuses

        tunnelObserver = RelayTunnelManager.shared.$agentStatuses
            .receive(on: DispatchQueue.main)
            .sink { [weak self] statuses in
                self?.handleTunnelStatusChange(statuses)
            }

        // Idempotent — the only writer is `_loadAll`, which only ever
        // calls this once because of the `tunnelObserver == nil` guard
        // above. The same guard protects the agent observers.
        if agentLifecycleObservers.isEmpty {
            agentLifecycleObservers.append(
                subscribeAgentLifecycle(.agentAdded) { $0.handleAgentAdded($1) }
            )
            agentLifecycleObservers.append(
                subscribeAgentLifecycle(.agentRemoved) { $0.handleAgentRemoved($1) }
            )
        }
    }

    /// Wires a `NotificationCenter` observer for `name` that decodes
    /// `userInfo["agentId"]` and hops to the main actor before invoking
    /// `handler` against the live `PluginManager` instance. Collapses
    /// the two near-identical observer blocks for `.agentAdded` /
    /// `.agentRemoved` and keeps both behind a single weak self capture.
    private func subscribeAgentLifecycle(
        _ name: Notification.Name,
        _ handler: @escaping @MainActor (PluginManager, UUID) -> Void
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let agentId = note.userInfo?["agentId"] as? UUID else { return }
            Task { @MainActor in handler(self, agentId) }
        }
    }

    /// Deliver the full per-agent config + current tunnel URL to every
    /// loaded plugin for a freshly added agent. Mirrors what `_loadAll`
    /// does at startup, scoped to a single agent.
    private func handleAgentAdded(_ agentId: UUID) {
        deliverFullAgentSnapshot(
            agentId: agentId,
            status: RelayTunnelManager.shared.agentStatuses[agentId],
            force: false
        )
    }

    /// Tear down per-agent state on every loaded plugin when an agent is
    /// deleted: push `tunnel_url=""` so plugins can deregister their
    /// webhooks. `AgentManager.delete(id:)` already ran the awaitable
    /// `tearDownPluginsForRemovedAgent` before sweeping keychain secrets;
    /// this notification-driven pass is a belt-and-braces repeat for any
    /// other `.agentRemoved` poster — the plugin-side delivery dedup
    /// filters the duplicate `tunnel_url=""` so `on_config_changed`
    /// doesn't re-fire.
    private func handleAgentRemoved(_ agentId: UUID) {
        for loaded in plugins where !loaded.routes.isEmpty {
            pushTunnelURL(nil, to: loaded, agentId: agentId)
        }
        // Drop the dedup entry for this agent across every plugin slot
        // so a future agent re-using this UUID (extremely unlikely, but
        // possible if a user restores from backup) gets a fresh push.
        for pluginId in lastPushedTunnelURL.keys {
            lastPushedTunnelURL[pluginId]?.removeValue(forKey: agentId)
        }
    }

    /// Awaitable per-agent plugin teardown for agent deletion. Pushes
    /// `tunnel_url=""` to every routed plugin through the SYNCHRONOUS
    /// config-delivery path and returns only after each plugin's
    /// `on_config_changed` has run.
    ///
    /// Ordering contract: `AgentManager.delete(id:)` must call this
    /// BEFORE `ToolSecretsKeychain.deleteAllSecrets(forAgent:)`. Plugins
    /// deregister webhooks inside this callback and read their config
    /// (e.g. Telegram's `bot_token`) while doing so — sweeping the
    /// keychain first made those reads return nothing, leaving the
    /// webhook registered upstream forever.
    func tearDownPluginsForRemovedAgent(agentId: UUID) async {
        // Drop the host-side tunnel-push dedup entries regardless of
        // whether any plugin needs a delivery.
        for pluginId in lastPushedTunnelURL.keys {
            lastPushedTunnelURL[pluginId]?.removeValue(forKey: agentId)
        }

        let routed = plugins.filter { !$0.routes.isEmpty }
        guard !routed.isEmpty else { return }

        // Off the main actor: the keychain write blocks on security-daemon
        // XPC and `notifyConfigBatchSync` blocks until the plugin's C
        // callback returns.
        await Task.detached(priority: .userInitiated) {
            for loaded in routed {
                Self.persistTunnelURLSecret(nil, pluginId: loaded.plugin.id, agentId: agentId)
                loaded.plugin.notifyConfigBatchSync(
                    [(key: "tunnel_url", value: "")],
                    agentId: agentId
                )
            }
        }.value
    }

    private func handleTunnelStatusChange(_ statuses: [UUID: AgentRelayStatus]) {
        for (agentId, status) in statuses {
            let oldStatus = lastObservedTunnelStatus[agentId]
            lastObservedTunnelStatus[agentId] = status

            // Reconnect: force-redeliver the full per-agent snapshot
            // so plugins re-assert upstream registrations (Telegram
            // `setWebhook`, OAuth refresh) even when the URL is
            // unchanged across the disconnect window.
            if Self.isReconnectTransition(from: oldStatus, to: status) {
                deliverFullAgentSnapshot(agentId: agentId, status: status, force: true)
                continue
            }

            for loaded in plugins where !loaded.routes.isEmpty {
                let tunnelURL: String? = if case .connected(let url) = status { url } else { nil }

                // Dedup against the value we last pushed for this
                // `(plugin, agent)` pair, NOT the keychain entry — the
                // plugin can mutate the keychain via `config_delete` and
                // we still need to deliver the next status change.
                guard
                    Self.shouldPushTunnelURL(
                        url: tunnelURL,
                        pluginId: loaded.plugin.id,
                        agentId: agentId,
                        cache: lastPushedTunnelURL
                    )
                else { continue }

                pushTunnelURL(tunnelURL, to: loaded, agentId: agentId)
            }
        }
    }

    /// Push the full per-agent config snapshot to every loaded plugin
    /// and (if `status` is connected) the tunnel URL to plugins that
    /// declare routes. Shared body for `handleAgentAdded` (force=false)
    /// and the relay-reconnect branch in `handleTunnelStatusChange`
    /// (force=true). With `force: true` both dedup layers are bypassed
    /// so plugins re-fire `on_config_changed` on identical values —
    /// documented under `docs/plugins/HOST_API.md`; plugin authors
    /// must keep `on_config_changed` idempotent for repeat values.
    private func deliverFullAgentSnapshot(
        agentId: UUID,
        status: AgentRelayStatus?,
        force: Bool
    ) {
        // Resolve and deliver each plugin's config off the main actor;
        // the secret reads behind it block on authentication-daemon XPC
        // and must not stall the main thread when an agent is added or a
        // relay reconnects.
        let loadedPlugins = plugins
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            for loaded in loadedPlugins {
                self.deliverInitialConfig(to: loaded, agentId: agentId, force: force)
            }
        }
        guard case .connected(let url) = status else { return }
        for loaded in plugins where !loaded.routes.isEmpty {
            pushTunnelURL(url, to: loaded, agentId: agentId, force: force)
        }
    }

    /// `sync == true` routes through `notifyConfigBatchSync` so the call
    /// returns inside the load-time loading marker window, matching the
    /// crash-loop-guard contract `runFirstDeliverySweep` relies on.
    /// Runtime callers (`handleAgentAdded`, `handleTunnelStatusChange`)
    /// leave `sync == false` to preserve the existing fire-and-forget
    /// semantics.
    private func pushTunnelURL(
        _ url: String?,
        to loaded: LoadedPlugin,
        agentId: UUID,
        sync: Bool = false,
        force: Bool = false
    ) {
        let pluginId = loaded.plugin.id

        // Record the value we pushed so `handleTunnelStatusChange` can
        // dedup. Setting `[agentId] = nil` removes the entry; that's
        // intentional — an absent entry is treated as "last pushed = nil"
        // by the dedup, which preserves correctness.
        lastPushedTunnelURL[pluginId, default: [:]][agentId] = url

        NotificationCenter.default.post(
            name: .pluginConfigDidChange,
            object: nil,
            userInfo: ["pluginId": pluginId, "key": "tunnel_url", "value": url ?? ""]
        )

        if sync {
            Self.persistTunnelURLSecret(url, pluginId: pluginId, agentId: agentId)
            loaded.plugin.notifyConfigBatchSync(
                [(key: "tunnel_url", value: url ?? "")],
                agentId: agentId,
                force: force
            )
        } else {
            // The keychain write blocks on security-daemon XPC and has
            // hung the main thread for seconds on relay reconnects, so the
            // fire-and-forget path persists and notifies off the main
            // actor. The write lands before the notify so plugins that
            // read the secret back see the new value.
            Task.detached(priority: .userInitiated) {
                Self.persistTunnelURLSecret(url, pluginId: pluginId, agentId: agentId)
                loaded.plugin.notifyConfigChanged(
                    key: "tunnel_url",
                    value: url ?? "",
                    agentId: agentId,
                    force: force
                )
            }
        }
    }

    private nonisolated static func persistTunnelURLSecret(
        _ url: String?,
        pluginId: String,
        agentId: UUID
    ) {
        if let url {
            ToolSecretsKeychain.saveSecret(url, id: "tunnel_url", for: pluginId, agentId: agentId)
        } else {
            ToolSecretsKeychain.deleteSecret(id: "tunnel_url", for: pluginId, agentId: agentId)
        }
    }

    /// Unregisters a loaded plugin's tools and skills and shuts it down
    /// (upstream's unload steps).
    private func unload(_ loaded: LoadedPlugin) async {
        ToolRegistry.shared.unregisterExtensionTools(names: loaded.tools.map { $0.name })
        if !loaded.skills.isEmpty {
            await SkillManager.shared.unregisterPluginSkills(pluginId: loaded.plugin.id)
        }
        await loaded.plugin.shutdown()
        PluginHostContext.getContext(for: loaded.plugin.id)?.teardown()
        // Upstream never dlcloses: on Apple Silicon, dlclose causes stale
        // PAC signatures if the same path is ever reloaded. Upstream installs
        // every version in its own folder, but reinstalling the same version
        // reuses the path, and dyld hands back an image that is still open
        // instead of reading the new file. x86_64 has no pointer
        // authentication: close the image there.
        // `shutdown()` has drained every call and run `destroy`; a late
        // call through a stale tool fails on the shutdown latch first.
        #if arch(x86_64)
            dlclose(loaded.handle)
        #endif
    }

    /// Invoke a registered tool by name through ToolRegistry (the same path the
    /// chat agent uses) and log the result. Gated by OSAURUS_INTEL_PLUGIN_TESTCALL.
    private func runToolTestCall(_ spec: String) async {
        guard let sep = spec.firstIndex(of: "|") else {
            NSLog("[Osaurus Intel] testcall: bad format (want 'toolName|{json}')")
            return
        }
        let name = String(spec[..<sep])
        let payload = String(spec[spec.index(after: sep)...])
        do {
            let result = try await ToolRegistry.shared.execute(name: name, argumentsJSON: payload)
            NSLog("[Osaurus Intel] testcall ✅ \(name)(\(payload)) → \(result)")
        } catch {
            NSLog("[Osaurus Intel] testcall ❌ \(name): \(error.localizedDescription)")
        }
    }

    /// Invoke the first tool of every loaded plugin and log the result.
    /// Gated behind OSAURUS_INTEL_PLUGIN_SELFTEST (see `_loadAll`).
    private func runNativeSelfTest() async {
        guard !plugins.isEmpty else {
            NSLog("[Osaurus Intel] self-test: no native plugins loaded")
            return
        }
        for loaded in plugins {
            let pid = loaded.plugin.id
            guard let tool = loaded.tools.first else {
                NSLog("[Osaurus Intel] self-test: '\(pid)' exposes no tools")
                continue
            }
            do {
                let result = try await loaded.plugin.invoke(type: "tool", id: tool.name, payload: "{}")
                NSLog("[Osaurus Intel] self-test ✅ \(pid)/\(tool.name) → \(result)")
            } catch {
                NSLog("[Osaurus Intel] self-test ❌ \(pid)/\(tool.name): \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Scanning (nonisolated)

    nonisolated static func toolsRootDirectory() -> URL {
        // Intel: `OsaurusPaths`, which honours `OSAURUS_TEST_ROOT`.
        // Upstream reads `ToolsPaths.toolsRootDirectory()`, which resolves to
        // the live `~/.osaurus` in tests unless `ToolsPaths.overrideRoot` is
        // set (docs/TEST_STORAGE_SAFETY.md).
        OsaurusPaths.root().appendingPathComponent("Tools", isDirectory: true)
    }

    nonisolated static func ensureToolsDirectoryExists() {
        let root = toolsRootDirectory()
        let fm = FileManager.default
        if !fm.fileExists(atPath: root.path) {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        }
    }

    nonisolated static func toolsDirectoryURLs() -> [URL] {
        return toolsDirectoryURLsWithFailures().urls
    }

    /// What one pass over the tools folder found (Intel: the capability
    /// buckets ride along with upstream's dylib list and failures).
    struct ToolsDirectoryScan: Sendable {
        var candidates: [(url: URL, pluginId: String)] = []
        var failures: [String: String] = [:]
        var compatible: [LoadedPluginInfo] = []
        var incompatible: [IncompatiblePluginInfo] = []
        var degraded: Set<String> = []
    }

    /// Returns dylib URLs to load and a dictionary of verification failures (pluginId -> error message)
    nonisolated static func toolsDirectoryURLsWithFailures() -> (urls: [URL], failures: [String: String]) {
        let scan = scanToolsDirectory()
        return (scan.candidates.map(\.url), scan.failures)
    }

    /// Upstream's `toolsDirectoryURLsWithFailures` over Intel's layout:
    /// promote a stale loading marker, then for every `Tools/<id>/` with a
    /// `manifest.json`: the capability check (Intel), the quarantine check
    /// (upstream, releasing a row when the plugin or the host changed), and
    /// the dylib.
    nonisolated static func scanToolsDirectory() -> ToolsDirectoryScan {
        promoteStaleLoadingMarker()

        let fm = FileManager.default
        let root = toolsRootDirectory()
        var scan = ToolsDirectoryScan()
        let quarantined = quarantinedPluginIds()

        let pluginDirs =
            (try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for pluginDir in pluginDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where pluginDir.hasDirectoryPath {
            let pluginId = pluginDir.lastPathComponent
            // Resolved before the quarantine check so the row's recorded
            // version can be compared against what is installed right now.
            let versionDir = resolveVersionDirectory(pluginDir)

            // Intel: the Apple Silicon capability check reads the version's
            // `manifest.json` when there is one (Intel's flat installs moved
            // theirs in; upstream's installer ships none, its registry
            // already resolved this Mac's architecture).
            if let versionDir {
                let json =
                    (try? Data(contentsOf: versionDir.appendingPathComponent("manifest.json")))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                let name = json["name"] as? String ?? pluginId
                let version = json["version"] as? String ?? versionDir.lastPathComponent
                let tools = (json["capabilities"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
                let compatibility = PluginCompatibilityChecker.check(
                    required: json["host_capabilities_required"] as? [String],
                    optional: json["host_capabilities_optional"] as? [String]
                )
                if case .incompatible(let missing) = compatibility {
                    scan.incompatible.append(
                        IncompatiblePluginInfo(
                            pluginId: pluginId, name: name, version: version, missingRequired: missing))
                    continue
                }
                if case .degraded = compatibility { scan.degraded.insert(pluginId) }
                scan.compatible.append(
                    LoadedPluginInfo(
                        id: pluginId, pluginId: pluginId, name: name, version: version,
                        toolNames: tools.compactMap { $0["id"] as? String }))
            }

            if quarantined.contains(pluginId),
                !releaseQuarantineIfUpgraded(
                    pluginId: pluginId,
                    installedVersion: versionDir?.lastPathComponent
                )
            {
                // Surfaced verbatim in PluginsView and the AgentsView
                // "Failed" tab — point users at the in-app Retry /
                // Uninstall buttons.
                scan.failures[pluginId] =
                    "Plugin quarantined after a crash during load — use the Retry or Uninstall button below to recover."
                continue
            }

            guard let vdir = versionDir else {
                // No valid version directory found
                scan.failures[pluginId] = "No valid version directory found"
                continue
            }

            var foundDylib = false
            if let enumerator = fm.enumerator(
                at: vdir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let fileURL as URL in enumerator where fileURL.pathExtension == "dylib" {
                    foundDylib = true
                    switch verifyDylibBeforeLoadWithError(fileURL) {
                    case .success:
                        scan.candidates.append((url: fileURL, pluginId: pluginId))
                    case .failure(let error):
                        scan.failures[pluginId] = error.message
                    }
                }
            }

            if !foundDylib {
                scan.failures[pluginId] = "No dylib file found in plugin directory"
            }
        }
        return scan
    }

    /// Verifies a dylib's integrity, code signature (release only), and user consent
    /// before allowing it to load. DEBUG builds skip all verification for dev convenience.
    /// (Upstream's checks; Intel keeps them in their own function so the
    /// tests, which are always DEBUG, cover what Release builds run.)
    nonisolated private static func verifyDylibBeforeLoadWithError(_ dylibURL: URL) -> Result<Void, PluginLoadError> {
        #if DEBUG
            return .success(())
        #else
            return verifyInstalledDylib(dylibURL)
        #endif
    }

    nonisolated static func verifyInstalledDylib(_ dylibURL: URL) -> Result<Void, PluginLoadError> {
        let fm = FileManager.default
        let versionDir = dylibURL.deletingLastPathComponent()
        let receiptURL = versionDir.appendingPathComponent("receipt.json", isDirectory: false)

        guard fm.fileExists(atPath: receiptURL.path) else {
            return .failure(PluginLoadError(message: "Missing receipt.json - plugin cannot be verified"))
        }

        guard let data = try? Data(contentsOf: receiptURL) else {
            return .failure(PluginLoadError(message: "Failed to read receipt.json"))
        }

        guard let receipt = try? JSONDecoder().decode(PluginReceipt.self, from: data) else {
            return .failure(PluginLoadError(message: "Failed to parse receipt.json"))
        }

        guard let dylibData = try? Data(contentsOf: dylibURL) else {
            return .failure(PluginLoadError(message: "Failed to read plugin library file"))
        }

        let digest = CryptoKit.SHA256.hash(data: dylibData)
        let sha = Data(digest).map { String(format: "%02x", $0) }.joined()

        if sha.lowercased() != receipt.dylib_sha256.lowercased() {
            return .failure(
                PluginLoadError(
                    message: "Checksum verification failed - plugin file may be corrupted or tampered with"
                )
            )
        }

        if let codesignError = verifyCodeSignature(of: dylibURL) {
            return .failure(codesignError)
        }

        let consentURL = versionDir.appendingPathComponent(".user_consent", isDirectory: false)
        guard fm.fileExists(atPath: consentURL.path) else {
            return .failure(
                PluginLoadError(
                    message: "\(PluginLoadError.consentRequiredPrefix) Plugin has not been approved for loading"
                )
            )
        }

        return .success(())
    }

    /// Checks the Apple code signature of a dylib using the Security framework.
    /// Returns nil on success or a PluginLoadError describing the failure.
    nonisolated private static func verifyCodeSignature(of url: URL) -> PluginLoadError? {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return PluginLoadError(
                message: "Failed to create code reference for signature verification (OSStatus \(createStatus))"
            )
        }

        let checkStatus = SecStaticCodeCheckValidity(code, SecCSFlags(), nil)
        guard checkStatus == errSecSuccess else {
            return PluginLoadError(
                message:
                    "Plugin code signature is invalid or missing - plugins must be signed with a Developer ID (OSStatus \(checkStatus))"
            )
        }

        return nil
    }

    /// Intel's installer before stage 2g-3 put a plugin at
    /// `Tools/<id>/plugin.dylib` + `manifest.json`; upstream's layout (which
    /// the scan, the installer and `InstalledPluginsStore` read) is
    /// `Tools/<id>/<version>/` with a `receipt.json`, a `.user_consent`
    /// marker and a `current` link. Moves each flat install there once:
    /// the dylib and `manifest.json` go into the version folder named by the
    /// manifest's `version`; the plugin's data (`data/`, the old `plugin.db`)
    /// stays where it is. The receipt records the dylib's SHA-256 and no
    /// signing key, so the first signed install from the registry pins its
    /// key. Idempotent; returns the ids moved. `root` is a test seam.
    @discardableResult
    nonisolated static func migrateFlatInstalls(toolsRoot root: URL? = nil) -> [String] {
        let fm = FileManager.default
        let root = root ?? toolsRootDirectory()
        var moved: [String] = []
        let pluginDirs =
            (try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for pluginDir in pluginDirs where pluginDir.hasDirectoryPath {
            guard resolveVersionDirectory(pluginDir) == nil else { continue }
            let entries = (try? fm.contentsOfDirectory(at: pluginDir, includingPropertiesForKeys: nil)) ?? []
            let dylibs = entries.filter { $0.pathExtension == "dylib" }
            guard !dylibs.isEmpty else { continue }
            let pluginId = pluginDir.lastPathComponent
            let manifestURL = pluginDir.appendingPathComponent("manifest.json")
            let manifestVersion =
                (try? Data(contentsOf: manifestURL))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { $0["version"] as? String }
            let version =
                manifestVersion.flatMap(SemanticVersion.parse) ?? SemanticVersion(major: 0, minor: 0, patch: 0)
            let versionDir = pluginDir.appendingPathComponent(version.description, isDirectory: true)
            do {
                try fm.createDirectory(at: versionDir, withIntermediateDirectories: true)
                for file in dylibs + [manifestURL] where fm.fileExists(atPath: file.path) {
                    try fm.moveItem(at: file, to: versionDir.appendingPathComponent(file.lastPathComponent))
                }
                let dylib = versionDir.appendingPathComponent(
                    (dylibs.first { $0.lastPathComponent == "plugin.dylib" } ?? dylibs[0]).lastPathComponent)
                let bytes = try Data(contentsOf: dylib)
                let receipt = PluginReceipt(
                    plugin_id: pluginId,
                    version: version,
                    installed_at: Date(),
                    dylib_filename: dylib.lastPathComponent,
                    dylib_sha256: Data(CryptoKit.SHA256.hash(data: bytes)).map { String(format: "%02x", $0) }
                        .joined(),
                    platform: Platform.macos.rawValue,
                    arch: CPUArch.host.rawValue,
                    public_keys: nil,
                    artifact: .init(url: "", sha256: "")
                )
                try JSONEncoder().encode(receipt).write(
                    to: versionDir.appendingPathComponent("receipt.json"), options: .atomic)
                try Data().write(to: versionDir.appendingPathComponent(".user_consent"))
                let current = pluginDir.appendingPathComponent("current", isDirectory: false)
                try? fm.removeItem(at: current)
                try fm.createSymbolicLink(atPath: current.path, withDestinationPath: version.description)
                moved.append(pluginId)
                NSLog("[Osaurus Intel] moved plugin '%@' to %@/", pluginId, version.description)
            } catch {
                NSLog("[Osaurus Intel] could not move plugin '%@' to the versioned layout: %@",
                      pluginId, error.localizedDescription)
            }
        }
        return moved
    }

    /// Performs the heavy plugin scanning work on a background thread
    /// (upstream's `performPluginScan`): each new dylib is opened inside the
    /// `.currently_loading` marker, so a crash in `dlopen` / entry / `init`
    /// quarantines that plugin on the next launch.
    nonisolated private static func performPluginScan(
        alreadyLoadedPaths: Set<String>
    ) -> PluginScanResult {
        // Intel's pre-2g-3 flat installs move to upstream's layout first.
        migrateFlatInstalls()
        let scan = scanToolsDirectory()
        let (urls, verificationFailures) = excludeSupersededPlugins(
            urls: scan.candidates.map(\.url),
            failures: scan.failures
        )

        var loadResults: [(url: URL, pluginId: String, result: Result<LoadedPlugin, PluginLoadError>)] = []
        for url in urls {
            if alreadyLoadedPaths.contains(url.path) { continue }
            let pluginId = extractPluginId(from: url)
            writeLoadingMarker(pluginId: pluginId)
            let result = loadPluginWithError(at: url, directoryId: pluginId)
            clearLoadingMarker()
            loadResults.append((url: url, pluginId: pluginId, result: result))
        }

        return PluginScanResult(
            allURLs: urls,
            verificationFailures: verificationFailures,
            compatible: scan.compatible,
            incompatible: scan.incompatible,
            degraded: scan.degraded,
            loadResults: loadResults
        )
    }

    /// The plugin id a dylib URL belongs to. Upstream's layout is
    /// `.../Tools/{pluginId}/{version}/plugin.dylib`; Intel's is
    /// `.../Tools/{pluginId}/plugin.dylib`.
    nonisolated static func extractPluginId(from url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        if parent.deletingLastPathComponent().lastPathComponent == "Tools" {
            return parent.lastPathComponent
        }
        // Go up from dylib -> version dir -> plugin dir
        return parent.deletingLastPathComponent().lastPathComponent
    }

    /// The installed version a quarantine row is stamped with and compared
    /// against: upstream's version directory, or (Intel's flat layout) the
    /// `version` in `manifest.json`.
    nonisolated static func installedVersion(forPluginId pluginId: String) -> String? {
        let pluginDir = toolsRootDirectory().appendingPathComponent(pluginId, isDirectory: true)
        if let versionDir = resolveVersionDirectory(pluginDir) {
            return versionDir.lastPathComponent
        }
        let manifestURL = pluginDir.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["version"] as? String
    }

    /// Drops superseded plugins from a scan result BEFORE any dlopen. Also
    /// removes their verification failures (e.g. a missing consent marker)
    /// so the Plugins UI keeps showing the "Built into Osaurus" banner
    /// instead of a load error for a plugin that will never load again.
    /// Removing them from `urls` also means `_loadAll`'s removed-plugin
    /// sweep unloads any instance a previous scan loaded (hot-reload
    /// transition). Pure function so the skip contract is unit-testable
    /// without real dylibs.
    nonisolated static func excludeSupersededPlugins(
        urls: [URL],
        failures: [String: String]
    ) -> (urls: [URL], failures: [String: String]) {
        var filteredFailures = failures
        for pluginId in supersededPluginIds {
            filteredFailures.removeValue(forKey: pluginId)
        }
        return (
            urls: urls.filter { !supersededPluginIds.contains(extractPluginId(from: $0)) },
            failures: filteredFailures
        )
    }

    /// The settings tab that owns a superseded plugin's native replacement,
    /// for Plugins-UI deep links ("Built into Osaurus" banner / dead Browse
    /// cards).
    nonisolated static func nativeSettingsTab(forSupersededPlugin pluginId: String)
        -> ManagementTab?
    {
        switch pluginId {
        case "osaurus.search", "search-intel": return .search
        case "osaurus.browser": return .browser
        default:
            // Apple app plugins live on as per-agent groups in the Tools picker.
            return supersededAppleAppPluginIds.contains(pluginId) ? .agents : nil
        }
    }

    // MARK: - Plugin Quarantine

    private nonisolated static func currentlyLoadingURL() -> URL {
        toolsRootDirectory().appendingPathComponent(".currently_loading", isDirectory: false)
    }

    private nonisolated static func quarantineURL() -> URL {
        toolsRootDirectory().appendingPathComponent(".quarantine", isDirectory: false)
    }

    /// One `.quarantine` row.
    ///
    /// The file started life as a bare `[String]` of plugin ids, which made a
    /// quarantine permanent: a plugin that aborted once stayed skipped after the
    /// user upgraded the plugin *or* the app, with nothing to signal that the
    /// cause was gone. Observed on a real install — `osaurus.calendar` sat
    /// quarantined across app rebuilds and loaded cleanly the moment the row was
    /// dropped. Rows now record which plugin version crashed and under which
    /// host build, so upgrading either releases the row for one fresh attempt.
    /// Legacy bare-string rows decode with nil stamps and stay permanent,
    /// matching how they were written.
    struct QuarantineEntry: Codable, Sendable, Equatable {
        let id: String
        var version: String?
        var build: String?
    }

    /// The running host build, compared against `QuarantineEntry.build`.
    nonisolated static func hostBuildIdentifier() -> String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    nonisolated static func quarantineEntries() -> [QuarantineEntry] {
        guard let data = try? Data(contentsOf: quarantineURL()) else { return [] }
        if let entries = try? JSONDecoder().decode([QuarantineEntry].self, from: data) {
            return entries
        }
        // Pre-stamp file: a JSON array of bare ids.
        if let ids = try? JSONDecoder().decode([String].self, from: data) {
            return ids.map { QuarantineEntry(id: $0, version: nil, build: nil) }
        }
        return []
    }

    nonisolated static func quarantinedPluginIds() -> Set<String> {
        Set(quarantineEntries().map(\.id))
    }

    /// Writes `entries`, deleting the file outright when empty —
    /// ``quarantineEntries()`` treats a missing file and `[]` alike, but the
    /// Retry path's contract is that emptying removes the file.
    private nonisolated static func writeQuarantineEntries(_ entries: [QuarantineEntry]) {
        let url = quarantineURL()
        guard !entries.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: url)
        }
    }

    private nonisolated static func addToQuarantine(_ pluginId: String) {
        var entries = quarantineEntries().filter { $0.id != pluginId }
        entries.append(
            QuarantineEntry(
                id: pluginId,
                version: installedVersion(forPluginId: pluginId),
                build: hostBuildIdentifier()
            )
        )
        writeQuarantineEntries(entries)
        NSLog("[Osaurus] Quarantined plugin '%@' after crash during load", pluginId)
    }

    /// Consumes the quarantine row for `pluginId` when what crashed is no longer
    /// what is installed, returning `true` when the caller should attempt the
    /// load.
    ///
    /// The row is **removed** rather than merely ignored: if this attempt
    /// crashes too, `.currently_loading` re-quarantines with the new stamp, so
    /// the crash-loop guard still holds and the same (plugin version, host
    /// build) pair is never retried twice.
    nonisolated static func releaseQuarantineIfUpgraded(
        pluginId: String,
        installedVersion: String?,
        hostBuild: String? = hostBuildIdentifier()
    ) -> Bool {
        let entries = quarantineEntries()
        guard let entry = entries.first(where: { $0.id == pluginId }) else { return true }
        // A legacy row records nothing about what crashed, so there is nothing
        // to compare against — leave it for the explicit Retry button.
        guard entry.version != nil || entry.build != nil else { return false }
        let versionChanged = entry.version != nil && entry.version != installedVersion
        let buildChanged = entry.build != nil && entry.build != hostBuild
        guard versionChanged || buildChanged else { return false }
        writeQuarantineEntries(entries.filter { $0.id != pluginId })
        NSLog(
            "[Osaurus] Releasing quarantined plugin '%@' for one retry (crashed at version %@ under build %@)",
            pluginId, entry.version ?? "unknown", entry.build ?? "unknown"
        )
        return true
    }

    nonisolated static func clearQuarantine() {
        try? FileManager.default.removeItem(at: quarantineURL())
        try? FileManager.default.removeItem(at: currentlyLoadingURL())
    }

    /// Removes a single plugin from the quarantine list. Used by the
    /// per-plugin "Retry" button surfaced in `AgentDetailView` for
    /// failed plugins. Whole-list `clearQuarantine()` would unhide
    /// every other quarantined plugin too, which surprises users who
    /// only intended to retry one.
    nonisolated static func removeFromQuarantine(_ pluginId: String) {
        let entries = quarantineEntries()
        guard entries.contains(where: { $0.id == pluginId }) else { return }
        writeQuarantineEntries(entries.filter { $0.id != pluginId })
        // Wipe the loading marker too — it's the matched cause for
        // most quarantine entries (a SIGABRT inside init or
        // `on_config_changed`), and leaving it would re-quarantine
        // this plugin on the next launch even though we just cleared.
        try? FileManager.default.removeItem(at: currentlyLoadingURL())
    }

    /// If a `.currently_loading` marker was left behind by a crash during
    /// dlopen/init, quarantine that plugin so it is skipped on future launches.
    private nonisolated static func promoteStaleLoadingMarker() {
        let markerURL = currentlyLoadingURL()
        guard let data = try? Data(contentsOf: markerURL),
            let pluginId = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !pluginId.isEmpty
        else { return }
        addToQuarantine(pluginId)
        try? FileManager.default.removeItem(at: markerURL)
    }

    /// Writes the `.currently_loading` marker so that if the plugin
    /// crashes the host inside `runFirstDeliverySweep`, the next launch
    /// can quarantine it. Durability matters here: a SIGABRT may fire
    /// milliseconds after the write, well before the page cache is
    /// naturally flushed. We tmp-write → fsync the bytes → atomic
    /// rename → fsync the parent directory so the marker survives a
    /// hard process abort. Falls back to a plain `Data.write` if the
    /// durable path fails for any reason — partial protection beats
    /// none.
    private nonisolated static func writeLoadingMarker(pluginId: String) {
        // `sync` (not direct execution) so a still-running async clear from
        // the previous plugin can't be reordered after this write and delete
        // the fresh marker. The write itself must complete before the caller
        // enters the dlopen/init danger zone, so it cannot be async.
        markerQueue.sync {
            let url = currentlyLoadingURL()
            let data = Data(pluginId.utf8)
            let fm = FileManager.default
            let tmpURL = url.appendingPathExtension("tmp-\(UUID().uuidString)")
            do {
                try data.write(to: tmpURL, options: [.atomic])
                if let handle = try? FileHandle(forUpdating: tmpURL) {
                    try? handle.synchronize()
                    try? handle.close()
                }
                if fm.fileExists(atPath: url.path) {
                    _ = try fm.replaceItemAt(url, withItemAt: tmpURL)
                } else {
                    try fm.moveItem(at: tmpURL, to: url)
                }
                fsyncDirectory(url.deletingLastPathComponent())
            } catch {
                try? data.write(to: url)
            }
        }
    }

    /// Serializes loading-marker file operations. Clearing is fire-and-forget
    /// off the caller's thread — the `unlink` stalled for 3+ seconds on slow
    /// disks and hung the UI when the sweep ran on the main actor — while
    /// writes stay synchronous for crash durability.
    private nonisolated static let markerQueue = DispatchQueue(
        label: "ai.osaurus.plugin-loading-marker", qos: .utility)

    private nonisolated static func clearLoadingMarker() {
        markerQueue.async {
            try? FileManager.default.removeItem(at: currentlyLoadingURL())
        }
    }

    /// `fsync()`s the directory containing `url` so a preceding atomic
    /// rename is durable across a hard abort. macOS does not flush
    /// directory metadata implicitly when the contained file is
    /// fsynced, so this needs to be done as a separate step.
    private nonisolated static func fsyncDirectory(_ url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }

    /// The version directory a plugin id currently resolves to: the `current`
    /// symlink when present, else the highest SemVer directory. Shared by the
    /// load scan and the quarantine stamp so both agree on "what is installed".
    nonisolated static func resolveVersionDirectory(_ pluginDir: URL) -> URL? {
        let fm = FileManager.default
        let currentLink = pluginDir.appendingPathComponent("current", isDirectory: false)
        if let dest = try? fm.destinationOfSymbolicLink(atPath: currentLink.path) {
            return pluginDir.appendingPathComponent(dest, isDirectory: true)
        }
        guard
            let entries = try? fm.contentsOfDirectory(
                at: pluginDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else { return nil }
        let versions: [(SemanticVersion, URL)] = entries.compactMap { url in
            guard url.hasDirectoryPath else { return nil }
            guard let v = SemanticVersion.parse(url.lastPathComponent) else { return nil }
            return (v, url)
        }
        return versions.sorted(by: { $0.0 > $1.0 }).first?.1
    }

    /// Synthetic config key the host pushes once per plugin at load time
    /// to exercise the plugin's view of `host->get_active_agent_id` +
    /// `host->free_string` round-trip BEFORE the first real config push.
    /// Plugins should treat any unknown key as a no-op (per
    /// `osaurus_plugin.h`), but most plugins call `host->get_active_agent_id`
    /// at the top of `on_config_changed` to resolve the active agent —
    /// so a misaligned `osr_host_api` mirror trips the libmalloc abort
    /// here, INSIDE the loading marker, which then quarantines the
    /// plugin on the next launch instead of crash-looping.
    ///
    /// Plugins that explicitly want to opt out of the probe can match
    /// `key == "__osaurus_abi_probe__"` and early-return; the value is
    /// always a fresh UUID with no semantic meaning. Documented under
    /// `docs/plugins/HOST_API.md` so authors know to ignore it.
    ///
    /// `nonisolated` because the constant is a literal string — safe
    /// to read from any actor / queue, including plugin-author tests
    /// that match against it from a non-MainActor context.
    nonisolated static let abiProbeKey = "__osaurus_abi_probe__"

    // MARK: - Manifest Compatibility Enforcement

    /// Reads the host's `CFBundleShortVersionString` for `min_osaurus`
    /// comparison. Falls back to a sentinel that compares as 0.0.0 so
    /// Returns the empty string when bundle metadata is absent —
    /// `compatibilityFailure` interprets that as "host version
    /// unknown" and fails *open* with a one-shot warning rather than
    /// rejecting every plugin that declares `min_osaurus`. Erroring
    /// closed (the previous behavior) bricked dev builds where
    /// `Bundle.main` is the swiftpm helper or an Xcode build that
    /// only sets `MARKETING_VERSION = 1.0`.
    nonisolated static func currentHostVersionString() -> String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// Lenient semver parser for the *host* version. The strict
    /// `SemanticVersion.parse` requires `M.m.p`, but Xcode's default
    /// `MARKETING_VERSION` is often `1.0` (or even `1`). Treat missing
    /// components as zero so `"1.0"` → `1.0.0`, matching how Apple
    /// itself expresses bundle versions. Returns nil only when the
    /// leading component isn't an integer.
    nonisolated static func parseHostVersion(_ s: String) -> SemanticVersion? {
        if let strict = SemanticVersion.parse(s) { return strict }
        let core = s.split(separator: "-", maxSplits: 1).first.map(String.init) ?? s
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let major = parts.first.flatMap(Int.init) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let patch = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        return SemanticVersion(major: major, minor: minor, patch: patch)
    }

    /// Returns a `PluginLoadError` when the manifest declares a
    /// `min_osaurus` or `min_macos` constraint that the running host
    /// does not satisfy. Returns nil when both constraints are met
    /// (or absent). Unparseable declarations on *either* side are not
    /// treated as a hard failure — we log a one-off warning so the
    /// developer sees it but the plugin still loads. This matters for
    /// dev builds where the host's bundle metadata may be missing or
    /// shaped like `1.0` instead of `1.0.0`. Pure function: takes
    /// injected host / OS versions so unit tests can drive every
    /// branch without touching real bundle metadata.
    nonisolated static func compatibilityFailure(
        manifest: PluginManifest,
        hostVersion: String,
        osVersion: OperatingSystemVersion
    ) -> PluginLoadError? {
        if let minHost = manifest.min_osaurus, !minHost.isEmpty {
            if let required = SemanticVersion.parse(minHost) {
                if let current = parseHostVersion(hostVersion) {
                    if current < required {
                        return PluginLoadError(
                            message:
                                "Plugin \(manifest.plugin_id) requires Osaurus \(required) or later; "
                                + "this host is \(current). Update Osaurus to load this plugin."
                        )
                    }
                } else {
                    // Unknown host version (no bundle metadata, or a
                    // shape we can't make sense of). Fail open so dev
                    // builds aren't blocked, but make it visible.
                    NSLog(
                        "[Osaurus] Cannot enforce min_osaurus='%@' for %@ — host version "
                            + "'%@' is empty or unparseable. Allowing load (dev build?).",
                        minHost,
                        manifest.plugin_id,
                        hostVersion
                    )
                }
            } else {
                NSLog(
                    "[Osaurus] Plugin %@ has unparseable min_osaurus '%@' — ignoring constraint.",
                    manifest.plugin_id,
                    minHost
                )
            }
        }

        if let minOS = manifest.min_macos, !minOS.isEmpty {
            if let required = parseOSVersion(minOS) {
                if !osVersionAtLeast(current: osVersion, required: required) {
                    let req = "\(required.majorVersion).\(required.minorVersion).\(required.patchVersion)"
                    let cur =
                        "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
                    return PluginLoadError(
                        message:
                            "Plugin \(manifest.plugin_id) requires macOS \(req) or later; "
                            + "this Mac is on \(cur). Update macOS to load this plugin."
                    )
                }
            } else {
                NSLog(
                    "[Osaurus] Plugin %@ has unparseable min_macos '%@' — ignoring constraint.",
                    manifest.plugin_id,
                    minOS
                )
            }
        }

        return nil
    }

    /// Parses a "MAJOR[.MINOR[.PATCH]]" macOS version string into an
    /// `OperatingSystemVersion`. Trailing components default to zero,
    /// matching how Apple expresses min-required SDK versions
    /// (`"14"` / `"14.5"` / `"14.5.1"` are all valid). Returns nil
    /// when no leading integer can be parsed.
    nonisolated static func parseOSVersion(_ s: String) -> OperatingSystemVersion? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let major = parts.first.flatMap(Int.init) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let patch = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        return OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    /// `OperatingSystemVersion` doesn't conform to `Comparable`, so we
    /// roll a small lexicographic comparison rather than pulling in
    /// `Foundation`'s `isOperatingSystemAtLeast(_:)` which always reads
    /// the live system version (untestable).
    nonisolated static func osVersionAtLeast(
        current: OperatingSystemVersion,
        required: OperatingSystemVersion
    ) -> Bool {
        if current.majorVersion != required.majorVersion {
            return current.majorVersion > required.majorVersion
        }
        if current.minorVersion != required.minorVersion {
            return current.minorVersion > required.minorVersion
        }
        return current.patchVersion >= required.patchVersion
    }

    // MARK: - Load-time validation (pure helpers)

    /// Returns a message when the plugin's ABI table is missing any of the
    /// five required function pointers, or when any populated slot does not
    /// point at code in a loaded image. Every plugin — v1 or v2+ — must
    /// provide the full required prefix; optional v2 callbacks stay optional.
    ///
    /// The second check is what stops a struct-layout mismatch from
    /// crashing the host. Sentry APPLE-MACOS-337: a plugin's table passed
    /// the nil checks, `init` and `get_manifest` ran, and the host then
    /// called `free_string` on the 997-byte manifest it had just copied —
    /// with `free_string == 0x1` (next launch `0x2`). The register dump has
    /// `pc == x28 == 0x1`, i.e. a `blr` through a slot that held a small
    /// integer, not a function. A field that is really an int or a bool in
    /// the plugin's own struct lands in a function-pointer slot of ours when
    /// the two layouts disagree; it is non-nil, so the nil checks cannot see
    /// it. `dladdr` can: a C function pointer handed to us by a dylib we
    /// just `dlopen`ed must live inside *some* loaded image (the plugin, a
    /// system library such as `free`, or a dependency it links). Anything
    /// else is not callable and is rejected here, before the first call.
    nonisolated static func abiTableValidationFailure(_ api: osr_plugin_api) -> String? {
        var missing: [String] = []
        if api.free_string == nil { missing.append("free_string") }
        if api.`init` == nil { missing.append("init") }
        if api.destroy == nil { missing.append("destroy") }
        if api.get_manifest == nil { missing.append("get_manifest") }
        if api.invoke == nil { missing.append("invoke") }
        if !missing.isEmpty {
            return "Plugin ABI table is missing required function(s): \(missing.joined(separator: ", "))"
        }

        var invalid: [String] = []
        func check<F>(_ fn: F?, _ name: String) {
            guard let fn else { return }
            let raw = unsafeBitCast(fn, to: UnsafeRawPointer.self)
            if !isCodePointerInLoadedImage(raw) {
                invalid.append("\(name)=0x\(String(UInt(bitPattern: raw), radix: 16))")
            }
        }
        check(api.free_string, "free_string")
        check(api.`init`, "init")
        check(api.destroy, "destroy")
        check(api.get_manifest, "get_manifest")
        check(api.invoke, "invoke")
        check(api.handle_route, "handle_route")
        check(api.on_config_changed, "on_config_changed")
        check(api.on_task_event, "on_task_event")
        guard !invalid.isEmpty else { return nil }
        return
            "Plugin ABI table slot(s) do not point at code in any loaded image: "
            + invalid.joined(separator: ", ")
            + ". The plugin's osr_plugin_api layout does not match osaurus_plugin.h; rebuild it against the current header."
    }

    /// True when `pointer` falls inside a Mach-O image currently mapped in
    /// this process. `dladdr` returns non-zero exactly in that case; it does
    /// not require a symbol to cover the address, so stripped plugin code
    /// still passes while `0x1`, stack garbage, or a freed heap address do
    /// not.
    nonisolated static func isCodePointerInLoadedImage(_ pointer: UnsafeRawPointer) -> Bool {
        var info = Dl_info()
        return dladdr(pointer, &info) != 0
    }

    /// Returns a message when the manifest's `plugin_id` does not match the
    /// install-directory-derived ID the receipt/consent/quarantine machinery
    /// is keyed by.
    nonisolated static func manifestIdentityValidationFailure(
        manifest: PluginManifest,
        directoryId: String
    ) -> String? {
        guard manifest.plugin_id != directoryId else { return nil }
        return
            "Plugin manifest declares plugin_id '\(manifest.plugin_id)' but is installed as '\(directoryId)'. Reinstall the plugin under its canonical ID."
    }

    /// Returns a message when the manifest declares an empty or duplicate
    /// tool ID, or an empty or duplicate route ID.
    nonisolated static func manifestCapabilityValidationFailure(_ manifest: PluginManifest) -> String? {
        var seenToolIds = Set<String>()
        for tool in manifest.capabilities.tools ?? [] {
            let id = tool.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.isEmpty {
                return "Plugin \(manifest.plugin_id) declares a tool with an empty id"
            }
            if !seenToolIds.insert(id).inserted {
                return "Plugin \(manifest.plugin_id) declares duplicate tool id '\(id)'"
            }
        }
        var seenRouteIds = Set<String>()
        for route in manifest.capabilities.routes ?? [] {
            let id = route.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.isEmpty {
                return "Plugin \(manifest.plugin_id) declares a route with an empty id"
            }
            if !seenRouteIds.insert(id).inserted {
                return "Plugin \(manifest.plugin_id) declares duplicate route id '\(id)'"
            }
        }
        return nil
    }

    /// Loads a single plugin from a dylib URL via dlopen + C ABI handshake.
    /// Tries v2 entry point first (with host API injection), then falls back to v1.
    /// Intel: the directory id comes from the scan (Intel's layout is
    /// `Tools/<id>/plugin.dylib`, upstream's `Tools/<id>/<version>/…`).
    nonisolated static func loadPluginWithError(at url: URL, directoryId: String) -> Result<LoadedPlugin, PluginLoadError> {
        let flags = RTLD_NOW | RTLD_LOCAL
        guard let handle = dlopen(url.path, Int32(flags)) else {
            let errorMsg: String
            if let err = dlerror() {
                errorMsg = "Failed to load library: \(String(cString: err))"
            } else {
                errorMsg = "Failed to load library (unknown error)"
            }
            print("[Osaurus] dlopen failed for \(url.path): \(errorMsg)")
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Try v2 entry point first, then fall back to v1
        let api: osr_plugin_api
        let abiVersion: UInt32
        var hostContext: PluginHostContext?

        if let v2sym = dlsym(handle, "osaurus_plugin_entry_v2") {
            // v2 path: create host context and pass to plugin
            // We need the plugin ID to scope the host context. We'll use the
            // directory name as a preliminary ID, then confirm from the manifest.
            let preliminaryId = directoryId

            let ctx: PluginHostContext
            do {
                ctx = try PluginHostContext(pluginId: preliminaryId)
            } catch {
                let errorMsg = "Failed to create host context: \(error.localizedDescription)"
                print("[Osaurus] \(errorMsg) for \(url.lastPathComponent)")
                dlclose(handle)
                return .failure(PluginLoadError(message: errorMsg))
            }

            PluginHostContext.currentContext = ctx
            PluginHostContext.setActivePlugin(preliminaryId)
            let hostAPIPtr = ctx.buildHostAPI()
            let entryFn = unsafeBitCast(v2sym, to: osr_plugin_entry_v2_t.self)
            let apiRawPtr = entryFn(UnsafeRawPointer(hostAPIPtr))
            PluginHostContext.clearActivePlugin()
            PluginHostContext.currentContext = nil

            guard let apiRawPtr else {
                let errorMsg = "Plugin v2 entry returned null API"
                print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
                ctx.teardown()
                dlclose(handle)
                return .failure(PluginLoadError(message: errorMsg))
            }

            let apiPtr = apiRawPtr.assumingMemoryBound(to: osr_plugin_api.self)
            api = apiPtr.pointee
            abiVersion = max(api.version, 2)
            hostContext = ctx

            PluginHostContext.setContext(ctx, for: preliminaryId)
            print("[Osaurus] Loaded plugin from \(url.lastPathComponent) (entry=v2, abi=v\(abiVersion))")
        } else if let v1sym = dlsym(handle, "osaurus_plugin_entry") {
            let entryFn = unsafeBitCast(v1sym, to: osr_plugin_entry_t.self)
            guard let apiRawPtr = entryFn() else {
                let errorMsg = "Plugin entry returned null API"
                print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
                dlclose(handle)
                return .failure(PluginLoadError(message: errorMsg))
            }

            // Historical v1 structs contain ONLY the required prefix — reading
            // the full `osr_plugin_api` here would read past the end of the
            // plugin's static struct. Decode via the explicit prefix layout.
            let prefixPtr = apiRawPtr.assumingMemoryBound(to: osr_plugin_api_v1.self)
            api = osr_plugin_api(v1: prefixPtr.pointee)
            abiVersion = 1
            print(
                "[Osaurus] Loaded plugin from \(url.lastPathComponent) (entry=v1 legacy). "
                    + "v1 plugins cannot call host APIs. Consider rebuilding against the v3 surface "
                    + "(export osaurus_plugin_entry_v2 with api.version >= 2) for richer functionality."
            )
        } else {
            let errorMsg = "Missing plugin entry point (osaurus_plugin_entry_v2 or osaurus_plugin_entry)"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Reject incomplete ABI tables BEFORE calling init. Accepting a nil
        // `free_string` leaks every returned string, a nil `destroy` makes
        // teardown impossible, and a nil `invoke` produces tools that can
        // never run — none of which the plugin can fix after init has
        // already handed out a live context.
        if let abiError = abiTableValidationFailure(api) {
            let errorMsg = "\(abiError) in \(url.lastPathComponent)"
            print("[Osaurus] \(errorMsg)")
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Initialize Plugin
        guard let initFn = api.`init` else {
            let errorMsg = "Plugin missing init function"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        if let hostContext {
            PluginHostContext.currentContext = hostContext
            PluginHostContext.setActivePlugin(hostContext.pluginId)
        }
        defer {
            PluginHostContext.clearActivePlugin()
            PluginHostContext.currentContext = nil
        }
        let ctx = initFn()

        guard let ctx else {
            let errorMsg = "Plugin initialization failed"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // Get Manifest
        guard let getManifest = api.get_manifest, let jsonPtr = getManifest(ctx) else {
            let errorMsg = "Plugin failed to return manifest"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }
        let jsonString = String(cString: jsonPtr)
        api.free_string?(jsonPtr)

        // Parse Manifest
        guard let data = jsonString.data(using: String.Encoding.utf8),
            let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data)
        else {
            let errorMsg = "Failed to parse plugin manifest"
            print("[Osaurus] \(errorMsg) in \(url.lastPathComponent)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: errorMsg))
        }

        // The install layout (`Tools/<plugin_id>/<version>/`) and the receipt
        // are keyed by the directory-derived ID; verification, consent,
        // quarantine, and secrets all use it. A manifest that declares a
        // different ID would let a plugin masquerade under another plugin's
        // identity (and previously just re-keyed the host context to the
        // manifest's claim). Fail the load instead.
        if let identityError = manifestIdentityValidationFailure(
            manifest: manifest,
            directoryId: directoryId
        ) {
            print("[Osaurus] \(identityError)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: identityError, manifest: manifest))
        }

        // Reject empty or duplicate tool/route IDs up front — duplicate tool
        // IDs would silently overwrite each other in the tool registry, and
        // empty/duplicate route IDs break route dispatch and diagnostics.
        if let capabilityError = manifestCapabilityValidationFailure(manifest) {
            print("[Osaurus] \(capabilityError)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(PluginLoadError(message: capabilityError, manifest: manifest))
        }

        // Enforce manifest-declared compatibility constraints. Authors
        // declare `min_osaurus` and `min_macos` so they can opt into ABI
        // surfaces that older hosts don't have (e.g. the v4
        // `get_active_agent_id` callback). Without enforcement the
        // declarations were purely advisory and the plugin would crash
        // at the first call to a missing slot. Fail the load with a
        // structured message instead — surfaced in `failedPlugins` and
        // visible in the UI.
        if let compatError = compatibilityFailure(
            manifest: manifest,
            hostVersion: currentHostVersionString(),
            osVersion: ProcessInfo.processInfo.operatingSystemVersion
        ) {
            print("[Osaurus] \(compatError.message)")
            api.destroy?(ctx)
            hostContext?.teardown()
            dlclose(handle)
            return .failure(
                PluginLoadError(message: compatError.message, manifest: manifest)
            )
        }

        // Validate that web mount paths don't silently shadow dynamic routes.
        // The runtime checks the static branch first, so any overlap means
        // the plugin's `handle_route` for that path can never fire.
        if let mount = manifest.capabilities.web?.mount,
            let routes = manifest.capabilities.routes
        {
            for route in routes {
                let routePath = route.path.hasPrefix("/") ? route.path : "/\(route.path)"
                // Same segment-boundary helper HTTPHandler uses for static
                // dispatch, so validation and runtime can never disagree
                // about which paths the mount captures.
                let isShadowed = PluginManifest.WebSpec.mountCaptures(
                    subpath: routePath, mount: mount)
                if isShadowed {
                    let errorMsg =
                        "Plugin \(manifest.plugin_id) declares route '\(route.path)' under web mount '\(mount)'; the static web branch would shadow this route. Move the route outside the web mount or remove the web mount overlap."
                    print("[Osaurus] \(errorMsg)")
                    api.destroy?(ctx)
                    hostContext?.teardown()
                    dlclose(handle)
                    return .failure(PluginLoadError(message: errorMsg, manifest: manifest))
                }
            }
        }

        let plugin = ExternalPlugin(
            handle: handle,
            api: api,
            ctx: ctx,
            manifest: manifest,
            path: url.path,
            abiVersion: abiVersion
        )
        let tools = (manifest.capabilities.tools ?? []).map { ExternalTool(plugin: plugin, spec: $0) }
        let skills = loadPluginSkills(from: url, pluginId: manifest.plugin_id)
        let routes = manifest.capabilities.routes ?? []
        let webConfig = manifest.capabilities.web

        let versionDir = url.deletingLastPathComponent()
        let readmePath = resolveDocFile(named: "README.md", in: versionDir)
        let changelogPath = resolveDocFile(named: "CHANGELOG.md", in: versionDir)

        return .success(
            LoadedPlugin(
                plugin: plugin,
                handle: handle,
                tools: tools,
                skills: skills,
                routes: routes,
                webConfig: webConfig,
                readmePath: readmePath,
                changelogPath: changelogPath
            )
        )
    }

    /// Finds a documentation file (case-insensitive) in the plugin's version directory.
    nonisolated private static func resolveDocFile(named filename: String, in directory: URL) -> URL? {
        let path = directory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: path.path) {
            return path
        }
        let lower = directory.appendingPathComponent(filename.lowercased())
        if FileManager.default.fileExists(atPath: lower.path) {
            return lower
        }
        return nil
    }

    /// Scans the plugin install directory for SKILL.md files and parses them into Skills
    nonisolated private static func loadPluginSkills(from dylibURL: URL, pluginId: String) -> [Skill] {
        let versionDir = dylibURL.deletingLastPathComponent()
        let skillsDir = versionDir.appendingPathComponent("skills", isDirectory: true)

        var results: [Skill] = []

        // Check for skills/ directory
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: skillsDir.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return results
        }

        guard
            let files = try? fm.contentsOfDirectory(
                at: skillsDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return results
        }

        for file in files {
            guard file.lastPathComponent.uppercased().hasSuffix("SKILL.MD") else { continue }
            do {
                let content = try String(contentsOf: file, encoding: .utf8)
                var skill = try Skill.parseAnyFormat(from: content)
                // Set the pluginId to link the skill to its plugin
                skill = Skill(
                    id: skill.id,
                    name: skill.name,
                    description: skill.description,
                    version: skill.version,
                    author: skill.author,
                    category: skill.category,
                    keywords: skill.keywords,
                    instructions: skill.instructions,
                    isBuiltIn: false,
                    createdAt: skill.createdAt,
                    updatedAt: skill.updatedAt,
                    references: skill.references,
                    assets: skill.assets,
                    directoryName: skill.directoryName,
                    pluginId: pluginId
                )
                results.append(skill)
                NSLog("[Osaurus] Loaded skill '\(skill.name)' from plugin \(pluginId)")
            } catch {
                NSLog("[Osaurus] Failed to parse SKILL.md from plugin \(pluginId): \(error)")
            }
        }

        return results
    }

    // MARK: - Intel Plugins tab surface

    /// Plugins that actually loaded — the subset of `loadedPlugins` backed by
    /// a live dylib, for the Installed tab. Excludes manifest-only folders.
    public func nativelyLoadedPlugins() -> [LoadedPluginInfo] {
        loadedPlugins.filter { info in plugins.contains { $0.plugin.id == info.pluginId } }
    }

    /// Instructions for every loaded plugin that has at least one tool in
    /// `activeToolNames`: the agent's override (Agents → agent → plugin tab)
    /// or the manifest's, through upstream's `PluginInstructionsResolver`.
    /// Intel's chat context composer appends these to the system prompt so a
    /// plugin can shape how the model uses its tools (upstream adds them
    /// only to plugin-started runs).
    func instructions(forActiveToolNames activeToolNames: Set<String>, agentId: UUID?) -> [String] {
        var result: [String] = []
        for loaded in plugins where loaded.tools.contains(where: { activeToolNames.contains($0.name) }) {
            guard
                let instr = PluginInstructionsResolver.instructions(pluginId: loaded.plugin.id, agentId: agentId),
                !instr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            result.append(instr)
        }
        return result
    }

    /// Persist a plugin config value and notify the plugin (on_config_changed).
    /// Used by the `OSAURUS_INTEL_PLUGIN_SETCONFIG` launch diagnostic.
    public func setConfig(pluginId: String, key: String, value: String) {
        intelPluginConfigSet(pluginId: pluginId, key: key, value: value)
        loadedPlugin(for: pluginId)?.plugin.notifyConfigChanged(key: key, value: value)
    }

    /// True when a plugin is loaded and ready to invoke (not just bucketed).
    public func isNativelyLoaded(pluginId: String) -> Bool {
        loadedPlugin(for: pluginId) != nil
    }

    public func plugin(withId id: String) -> LoadedPluginInfo? {
        loadedPlugins.first { $0.pluginId == id }
    }

    public func isDegraded(pluginId: String) -> Bool {
        degradedPluginIds.contains(pluginId)
    }

    // MARK: - Artifact Handler Notifications

    /// Notifies all plugins that declared `artifact_handler: true` about a shared artifact.
    /// Invocations run concurrently but are awaited so they complete before the caller
    /// returns -- this keeps the originating request context (e.g. active chat) alive.
    func notifyArtifactHandlers(artifact: SharedArtifact) async {
        let payload = PluginHostContext.serializeArtifactEvent(artifact: artifact)
        let handlers = plugins.filter {
            $0.plugin.manifest.capabilities.artifact_handler == true && $0.plugin.abiVersion >= 2
        }
        guard !handlers.isEmpty else {
            NSLog(
                "[PluginManager] No artifact handler plugins for '%@' (%d loaded)",
                artifact.filename,
                plugins.count
            )
            return
        }

        await withTaskGroup(of: Void.self) { group in
            for loaded in handlers {
                let pluginId = loaded.plugin.id
                group.addTask {
                    do {
                        _ = try await loaded.plugin.invoke(
                            type: "artifact",
                            id: "share",
                            payload: payload
                        )
                        NSLog(
                            "[PluginManager] Artifact '%@' delivered to '%@'",
                            artifact.filename,
                            pluginId
                        )
                    } catch {
                        NSLog(
                            "[PluginManager] Artifact '%@' delivery to '%@' failed: %@",
                            artifact.filename,
                            pluginId,
                            error.localizedDescription
                        )
                    }
                }
            }
        }
    }

    // MARK: - Consent (stage 2g)

    nonisolated static func isAwaitingApproval(_ loadError: String?) -> Bool {
        loadError?.hasPrefix(PluginLoadError.consentRequiredPrefix) == true
    }

    /// Approves the plugin's current version, so the next scan may load it
    /// (upstream). Only Release builds ask; see `verifyInstalledDylib`.
    func grantConsent(pluginId: String) throws {
        let pluginDir = Self.toolsRootDirectory().appendingPathComponent(pluginId, isDirectory: true)
        guard let versionDir = Self.resolveVersionDirectory(pluginDir) else {
            throw PluginLoadError(message: "No version directory found for \(pluginId)")
        }
        try Data().write(to: versionDir.appendingPathComponent(".user_consent", isDirectory: false))
    }
}

#endif
