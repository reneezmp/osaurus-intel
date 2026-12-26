//
//  AppDelegate.swift
//  osaurus
//
//  Created by Terence on 8/17/25.
//  Intel fork — with HTTP server. M3 milestone.
//

import AppKit
import Combine
import OsaurusRepository
import SwiftUI
import os.log

private let log = Logger(subsystem: "ai.osaurus", category: "AppDelegate")

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    public static weak var shared: AppDelegate?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var managementWindow: NSWindow?
    /// `NSToolbar` holds its delegate weakly. Keep the Settings delegate alive
    /// exactly as `ChatWindowManager` retains each chat toolbar delegate.
    private var managementToolbarDelegate: IntelManagementToolbarDelegate?
    /// Own the Settings window's AppKit lifecycle. Ventura can rebuild its
    /// titlebar after the SwiftUI host and toolbar are attached, so installing
    /// replacement controls only during construction is not sufficient.
    private var managementWindowLifecycle: IntelManagementWindowLifecycle?
    private var managementScreenObserver: NSObjectProtocol?
    /// Keeps the Settings hosting controller fed with the clamped floor its
    /// SwiftUI root enforces (upstream #3079, `WindowManager.makeHostingController`).
    private var managementFloorSubscription: AnyCancellable?

    /// Largest content area a titled window can show on `screen` (visible
    /// frame minus titlebar chrome). `.zero` when no screen is known, which
    /// `ManagementStateManager` treats as "keep the design minimum".
    static func managementAvailableContentSize(on screen: NSScreen?) -> CGSize {
        guard let screen else { return .zero }
        return NSWindow.contentRect(
            forFrameRect: screen.visibleFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        ).size
    }
    private var cancellables: Set<AnyCancellable> = []
    let updater = UpdaterViewModel()
    private let server = OsaurusServer()

    /// Surface mirror of upstream `AppDelegate.serverController`,
    /// read by `ConfigurationView`'s "Apply" affordances when the
    /// user mutates server-side runtime settings. Intel's actual
    /// HTTP server is the `server: OsaurusServer` above (env-var
    /// `DEEPSEEK_API_KEY` proxy via `OsaurusServer`), so this
    /// surface is a write-accepting no-op: assigning
    /// `serverController.configuration = ...` succeeds but doesn't
    /// restart anything. Surface added in M11 Phase 11.A.3.0.
    let serverController = IntelServerControllerSurface()

    private static let swiftUISettingsPlaceholderID = "com_apple_SwiftUI_Settings_window"
    private static let swiftUISettingsPlaceholderNotifications: [Notification.Name] = [
        NSWindow.didBecomeKeyNotification,
        NSWindow.didChangeOcclusionStateNotification,
    ]

    // MARK: - Launch

    public func applicationWillFinishLaunching(_ notification: Notification) {
        UncaughtExceptionLogger.install()
        AppDelegate.shared = self

        ProcessInfo.processInfo.disableAutomaticTermination(
            "Osaurus Intel — long-running"
        )

        if #available(macOS 26.0, *) {
            let hideDockIcon = ServerConfigurationStore.load()?.hideDockIcon ?? false
            NSApp.setActivationPolicy(hideDockIcon ? .accessory : .regular)
            suppressSwiftUISettingsPlaceholder()
            disableAppKitStateRestoration()
        }
    }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Lift the default 256-fd soft limit before the NIO server, plugin
        // host, and storage layer start opening descriptors — SwiftNIO dies
        // fatally on `kqueue(): Too many open files` (APPLE-MACOS-19T).
        FileDescriptorLimit.raiseToMaximum()

        // Intel: every sheet can be dragged and never opens cut off.
        IntelSheetPlacement.shared.install()

        // Intel onboarding (2026-10-27): decide "existing install or new"
        // before anything below writes to `~/.osaurus`. Existing installs
        // never ran onboarding, so they are marked complete once.
        OnboardingService.shared.reconcileExistingInstall(
            isPristineInstall: StorageMigrator.shared.isPristineInstall())

        // Upstream #1608: move agent records stranded in a legacy `Personas/`
        // folder into `agents/` before the first agent load (Intel reads
        // `agents/` only). Idempotent and conflict-safe.
        OsaurusPaths.migrateLegacyPersonasIfNeeded()

        // Seed the identity-existence memo off the main thread so the first
        // `existsCached()` caller (Credits, Search, Router chrome) doesn't pay
        // a synchronous keychain probe on the main thread (upstream #1523).
        if !KeychainQueryHelpers.disablesKeychainForProcess {
            MasterKey.warmExistsCacheInBackground()
        }

        // Warm the GitHub API token cache off the main thread so the first
        // skill/plugin import or update doesn't pay a synchronous keychain
        // read (upstream `GitHubAuth.preloadInBackground`).
        if !KeychainQueryHelpers.disablesKeychainForProcess {
            GitHubAuth.preloadInBackground()
        }

        // Unified credentials (`W-keys-credentials` slice 2): copy-only import
        // of MCP, plugin and agent secrets, once per item. No-op while the
        // kill switch is off; plugins add their secrets when they load.
        Task { @MainActor in
            CredentialMigration.scheduleRun()
            CredentialMigration.observeUnlock()
        }

        #if OSAURUS_INTEL
            // Headless replacement for the Apple Silicon "Securing your
            // data" overlay (`StorageMigrationOverlay`, entirely
            // `#if !OSAURUS_INTEL`). Nothing on this fork ever called
            // `StorageMigrator.runIfNeeded()` before this hook existed —
            // see `StorageMigrator.swift`'s `#if OSAURUS_INTEL` extension
            // for the full decision tree and why it unconditionally
            // releases `StorageMigrationCoordinator`'s gate on failure.
            //
            // Must run off the main actor: `StorageKeyManager.currentKey()`
            // (called from `runIfNeeded()`) can raise a Keychain prompt,
            // and blocking the main actor on a Keychain UI round-trip is a
            // deadlock waiting to happen. `.userInitiated` because the two
            // gated call sites (`MemoryDatabase.open()`,
            // `SchedulerDatabase.open()`) are themselves launch-path
            // background tasks that block on this finishing.
            //
            // Placement: immediately after `FileDescriptorLimit.raiseToMaximum()`
            // and before any other `Task.detached` below — verified nothing
            // in this method opens a SQLite database earlier than this line.
            Task.detached(priority: .userInitiated) {
                await StorageMigrator.shared.runHeadlessMigrationIfNeeded()
            }
        #endif

        if #unavailable(macOS 26.0) {
            let hideDockIcon = ServerConfigurationStore.load()?.hideDockIcon ?? false
            NSApp.setActivationPolicy(hideDockIcon ? .accessory : .regular)
        }

        DocumentAdaptersBootstrap.registerBuiltIns()

        #if OSAURUS_INTEL
            // Upstream: remembers the last non-Osaurus frontmost app, so an
            // AppleScript task about "the document" resolves to the app the
            // user was working in, not Osaurus (`W-applescript-agent`).
            FrontmostAppTracker.shared.start()
            // Upstream: carry the superseded `osaurus.browser` plugin's per-agent
            // profile ids into the native Browser Use catalog, once
            // (`W-browser-use`).
            BrowserPluginMigration.migrateIfNeeded()
            // Register and refresh the managed Osaurus Router on every launch.
            // `RemoteProviderManager.refreshAllModels()` can only refresh an
            // already-present provider, so fresh/restored identities otherwise
            // showed every custom provider while silently omitting Osaurus.
            Task { @MainActor in
                // Bounded retry on transient failures (offline launch, 5xx,
                // 429 with Retry-After), as upstream's launch connect.
                await RemoteProviderManager.shared.connectOsaurusRouterWithRetry()
                // Upstream (`W-media-generation`): the Osaurus Cloud media
                // catalog (signed, fails closed without an identity), then
                // any paid video job that was still running at quit.
                await MediaGenerationCoordinator.shared.refreshCloudCatalog()
                await MediaGenerationCoordinator.shared.resumePendingJobs()
            }
        #endif

        Task.detached(priority: .background) {
            await StorageMaintenance.shared.start()
        }

        #if OSAURUS_INTEL
        // Intel memory: open the encrypted memory DB + prewarm the local embedder
        // so chat turns get embedded for recall and the first search isn't delayed
        // by a one-time model download.
        Task.detached(priority: .background) {
            await MemorySearchService.shared.initialize()
            // Phase 2: drain any sessions that were buffered but never distilled
            // before the previous launch ended (closed mid-debounce, quit, crash).
            await MemoryService.shared.recoverOrphanedSignals()
        }

        // Background consolidation: decay, near-duplicate episode merge,
        // pinned promotion, eviction, and transcript pruning. Never ran on
        // this fork (see IntelMemoryConsolidator.swift's header for why);
        // started here, off the main actor, so a slow first pass can never
        // delay launch. The actor itself gates on `consolidationIntervalHours`
        // against a persisted last-run timestamp, so this does not mean a
        // full pass runs on every launch.
        Task.detached(priority: .background) {
            await MemoryConsolidator.shared.start()
        }

        // Knowledge metadata is cheap to load; indexing remains background
        // actor work. This also makes copied collection registries immediately
        // useful on Rosy after migration without requiring the user to open
        // Management first.
        Task { @MainActor in
            await KnowledgeManager.shared.ensureLoaded()
            KnowledgeManager.shared.scheduleIndexAll()
            // Upstream: edits made to a collection folder outside Osaurus
            // re-index within seconds (FSEvents, 5 s debounce).
            KnowledgeFolderWatcher.shared.start()
        }
        #endif

        let launchedByCLI = ProcessInfo.processInfo.arguments.contains("--launched-by-cli")
        if !launchedByCLI {
            LoginItemService.shared.applyStartAtLogin(
                ServerConfigurationStore.load()?.startAtLogin ?? false
            )
        }

        installStatusItem()

        // Register the global chat hotkey (Carbon-based HotKeyManager, works on
        // Intel) from the persisted ChatConfiguration, so the saved chord
        // summons/toggles the chat window from anywhere. No-op if unset.
        applyChatHotkey()

        // M13 follow-up (Renée 2026-06-04): bring up the floating toast overlay
        // panel. The whole toast rendering layer was un-body-swapped on Intel;
        // without this `setup()` the panel that hosts `ToastContainerView` is
        // never created, so `ToastManager.show()` appended toasts that had
        // nowhere to render. ToastManager already loaded the persisted config
        // (enabled by default) in its initializer.
        ToastWindowController.shared.setup()

        #if OSAURUS_INTEL
            // Agent notifications (self-scheduling `notify`): route clicks.
            // Permission is asked later, when an agent first needs it.
            NotificationService.shared.configureOnLaunch()
            // `osaurus tools …` and `osaurus ui` reach the running app.
            IntelControlCommands.shared.install()
            AttentionCenter.shared.installDefaultChannels()
            // Task ledger (`W-task-queue`): opens the store and closes whatever
            // the last launch left open (waiting -> stopped, running ->
            // interrupted). Records only; nothing is ever re-run from it.
            Task { @MainActor in await TaskStore.shared.start() }
        #endif

        #if OSAURUS_INTEL
            // Voice (docs/VOICE_INTEL.md): Apple Speech auto-prepare, VAD
            // Mode, the Transcription Mode hotkey and voice notifications.
            IntelVoiceLaunch.start { [weak self] subTab in
                if let subTab { ManagementStateManager.shared.voiceSubTabRequest = subTab }
                self?.showManagementWindow(initialTab: .voice)
            }
        #endif

        #if OSAURUS_INTEL
            // Superseded osaurus-tools Apple plugins → built-in Apple apps
            // (docs/APPLE_APPS_INTEL_PLAN.md). Per-app markers; after the
            // toast panel exists so the one-time notice can render.
            Task { @MainActor in
                await AppleAppsPluginMigration.migrateIfNeededAtLaunch()
            }
        #endif

        // Pre-warm the open-panel machinery. The first NSOpenPanel init in a
        // process loads the remote file-picker (ViewBridge) service, which can
        // take seconds cold — reported as a hang when it happens on the user's
        // click (folder selection, file attach). Creating one throwaway panel
        // now moves that one-time cost to launch idle time, a few seconds in,
        // when the user isn't mid-interaction. Must run on the main thread —
        // NSOpenPanel is main-thread-only, so the cost can't be moved off it,
        // only moved earlier.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            _ = NSOpenPanel()
        }

        #if DEBUG
            MainThreadWatchdog.shared.start()
        #endif
        // Free reconstructible caches under memory pressure (upstream).
        MemoryPressureResponder.shared.start()
        #if OSAURUS_INTEL
            // Upstream starts its sandbox registrar here: availability, then
            // auto-start of an already set-up sandbox. No tools register.
            SandboxToolRegistrar.shared.start()
        #endif
        // Resolve the user's login-shell PATH off-main now so host MCP servers
        // see version-manager toolchains (mise / nvm / asdf) without waiting on
        // the probe later (upstream #3024).
        LoginShellPath.prewarm()
        startUpstreamAnnouncements()

        let serverStartupTask = Task { @MainActor in
            // A saved "Expose to Network" was never in effect before Intel
            // honoured it: turned off once (W-server-api stage 7).
            IntelNetworkExposure.resetSavedExposureOnce()
            // Saved relay tunnels were never in effect either (stage 4).
            IntelNetworkExposure.resetSavedRelaysOnce()
            // Upstream: the paired phone's keep-awake assertion and key
            // expiry start with the app (`W-identity-mobile`).
            _ = MobilePairingService.shared
            let config = ServerConfigurationStore.load() ?? .default
            ServerController.shared.configuration = config
            let serverConfig = IntelNetworkExposure.serverConfig(for: config)
            // Upstream #3018: a port still held, most often by an Osaurus that
            // is quitting as this one launches, is retried for a few seconds
            // before giving up; otherwise the survivor runs with no server.
            var attempt = 1
            while true {
                do {
                    try await server.start(serverConfig, serverConfiguration: config)
                    NSLog(
                        "[Osaurus Intel] HTTP server started on \(serverConfig.host):\(config.port)")
                    IntelNetworkExposure.syncBonjour(for: config)
                    // Upstream: the relay tunnels of agents with Reach From
                    // Anywhere on come up with the server.
                    RelayTunnelManager.shared.reconnectIfNeeded(port: config.port)
                    break
                } catch where AppDelegate.isAddressInUse(error) && attempt < AppDelegate.serverBindAttempts {
                    NSLog("[Osaurus Intel] Port \(config.port) busy, retrying (\(attempt)/\(AppDelegate.serverBindAttempts))")
                    attempt += 1
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    NSLog("[Osaurus Intel] Server start failed: \(error)")
                    break
                }
            }

            // M12 follow-up (Renée 2026-06-03): auto-reconnect enabled remote
            // MCP providers on launch (the real app does this at startup; the
            // wiring was missing on Intel). Without it, a provider stays
            // disconnected after relaunch — its tools never register, so the
            // chat + the agent capability picker can't see them.
            await MCPProviderManager.shared.connectEnabledProviders()
            NSLog("[Osaurus Intel] MCP providers reconnected")

            // Upstream: an agent with Bonjour discovery on turns "Expose to
            // Network" on (never off), and the server restarts on the LAN.
            AgentManager.shared.$agents
                .receive(on: RunLoop.main)
                .sink { [weak self] agents in
                    Task { @MainActor in
                        let current = ServerController.shared.configuration
                        guard IntelNetworkExposure.exposureRequired(by: agents, current: current) else { return }
                        var exposed = current
                        exposed.exposeToNetwork = true
                        ServerController.shared.configuration = exposed
                        await self?.applyServerConfiguration(exposed)
                    }
                }
                .store(in: &self.cancellables)

            // M13 Schedules restore (Renée 2026-06-03): start the cron loop so
            // scheduled agents fire headless. The first iteration does cold-start
            // catch-up (any row whose scheduled_at already passed runs now), then
            // it polls the scheduler DB. Mirrors the Apple Silicon startup.
            NextRunScheduler.shared.start()
            NSLog("[Osaurus Intel] NextRunScheduler started")

            // M9 Watchers restore (Renée 2026-06-04): instantiate WatcherManager
            // so its FSEvents stream for all enabled watchers starts at launch
            // (its init calls startAllEnabledWatchers). On change it dispatches
            // through the same TaskDispatcher pipeline as Schedules. Without this
            // touch, the manager wouldn't exist until the Watchers tab is opened.
            _ = WatcherManager.shared
            NSLog("[Osaurus Intel] WatcherManager started with \(WatcherManager.shared.watchers.count) watcher(s)")

            // M9 Phase C–E (Renée 2026-06-04/05): scan ~/.osaurus-intel/Tools at
            // launch so native plugins load and their tools register into the
            // agent ToolRegistry immediately — available in chat without opening
            // the Plugins tab. loadAll() also fires the self-test / test-call
            // diagnostics when OSAURUS_INTEL_PLUGIN_SELFTEST / _TESTCALL are set.
            await PluginManager.shared.loadAll()
            NSLog("[Osaurus Intel] plugin scan complete (\(PluginManager.shared.loadedPlugins.count) loaded)")
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)

            if #available(macOS 26.0, *) {
                sweepSwiftUISettingsPlaceholder()
            }

            // Upstream: onboarding is the mandatory first step for a new
            // install; everyone else lands in chat.
            if OnboardingService.shared.shouldShowOnboarding {
                showOnboardingWindow()
            } else {
                showChatWindow()
            }

            if #available(macOS 26.0, *) {
                for name in Self.swiftUISettingsPlaceholderNotifications {
                    NotificationCenter.default.removeObserver(self, name: name, object: nil)
                }
            }
        }

        // Launch update check (upstream 66ea84b91). Intel previously checked
        // only when Settings opened, so Sparkle's 24h cycle never armed on a
        // chat-only session. After a settle delay, wait for a real chat
        // window (or 60 s) so the update alert appears over chat.
        Task { @MainActor [updater] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            var waited: TimeInterval = 0
            while !SparkleChatGate.chatHasBeenShown && waited < 60 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            updater.checkForUpdatesInBackground()
        }
    }

    // MARK: - Settings Placeholder Suppression

    private func disableAppKitStateRestoration() {
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
    }

    private func suppressSwiftUISettingsPlaceholder() {
        sweepSwiftUISettingsPlaceholder()
        for name in Self.swiftUISettingsPlaceholderNotifications {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleSwiftUIPlaceholderEvent(_:)),
                name: name,
                object: nil
            )
        }
    }

    private func sweepSwiftUISettingsPlaceholder() {
        for window in NSApp.windows
        where window.identifier?.rawValue == Self.swiftUISettingsPlaceholderID {
            hidePlaceholder(window)
        }
    }

    @objc private func handleSwiftUIPlaceholderEvent(_ note: Notification) {
        guard
            let window = note.object as? NSWindow,
            window.identifier?.rawValue == Self.swiftUISettingsPlaceholderID
        else { return }
        hidePlaceholder(window)
    }

    private func hidePlaceholder(_ window: NSWindow) {
        window.orderOut(nil)
        window.setIsVisible(false)
    }

    // MARK: - Window

    @MainActor
    private func showChatWindow() {
        NSApp.unhide(nil)
        _ = NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)
        focusExistingChatWindowOrCreate()
    }

    /// Bring an existing chat window forward if one is open, otherwise
    /// create a fresh one. M11 fix: previously `showChatWindow` always
    /// called `createWindow()`, so every dock-icon click (which routes
    /// through `applicationShouldHandleReopen`) spawned a NEW chat
    /// window alongside the open one. Mirror the upstream
    /// `toggleLastFocused`/`showWindow` reuse logic: prefer the last-
    /// focused window, fall back to the first open window, and only
    /// create a new one when none exist.
    @MainActor
    private func focusExistingChatWindowOrCreate() {
        let manager = ChatWindowManager.shared
        if let lastId = manager.lastFocusedWindowId, manager.windows[lastId] != nil {
            manager.showWindow(id: lastId)
        } else if let firstId = manager.windows.keys.first {
            manager.showWindow(id: firstId)
        } else {
            _ = manager.createWindowRestoringLastChat()
        }
    }

    /// Menu-bar popover "Ask AI" action: dismiss the popover, then start a
    /// new chat — a tab in the existing chat window (a blank tab is reused),
    /// or a new window when none is open. Upstream #2781; before tabs this
    /// only focused the window. (M12 follow-up — rich Intel status panel.)
    ///
    /// The window work is deferred to the next runloop tick: opening/creating
    /// a chat window synchronously from inside the popover's own SwiftUI button
    /// (while `performClose` is tearing the hosting view down) crashed the app.
    public func openChatFromStatusPanel() {
        popover?.performClose(nil)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let manager = ChatWindowManager.shared
            if !manager.startNewChatInLastFocusedWindow() {
                // Ask AI means a new chat, not the remembered one.
                _ = manager.createWindow(agentId: nil, focusesRememberedChat: false)
            }
        }
    }

    /// Dismiss the menu-bar popover (used by its quick-action buttons before
    /// opening Settings, etc.).
    public func dismissStatusPopover() {
        popover?.performClose(nil)
    }

    /// Runs `action` once the menu-bar popover has closed, so a window it
    /// brings forward doesn't open underneath the popover. Deferred a runloop
    /// tick for the same reason as `openChatFromStatusPanel`.
    @MainActor func performFromMenuBar(_ action: @escaping @MainActor () -> Void) {
        popover?.performClose(nil)
        DispatchQueue.main.async {
            Task { @MainActor in action() }
        }
    }

    // MARK: - Reopen

    // MARK: - Deep links (upstream `application(_:open:)`)

    /// `osaurus://` links. Intel serves the subset whose screens it has:
    ///
    /// * `osaurus://themes-install?hash=<sha256>`: open Themes and install a
    ///   shared theme (`ThemesDeepLinkRouter`, "Open in Osaurus" on
    ///   themes.osaurus.ai);
    /// * `osaurus://settings?tab=<tab>`: open the management window on a tab.
    ///
    /// Upstream's other hosts land with their features: `plugins-install`
    /// (Tools › Native Plugins), pairing invites (`W-identity-mobile`),
    /// `workspaces/*` (`W-workspaces-sharing`, deferred) and
    /// `open_from_hf` / `huggingface://` (MLX model downloads, Apple Silicon).
    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "osaurus" {
            handleOsaurusDeepLink(url)
        }
    }

    func handleOsaurusDeepLink(_ url: URL) {
        Task { @MainActor in
            switch url.host?.lowercased() {
            case "settings":
                NSApp.activate(ignoringOtherApps: true)
                let raw =
                    URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first(where: { $0.name.lowercased() == "tab" })?.value ?? ""
                showManagementWindow(initialTab: ManagementTab.resolved(from: raw))
            case ThemeShareService.deepLinkHost:
                NSApp.activate(ignoringOtherApps: true)
                showManagementWindow(initialTab: .themes)
                _ = ThemesDeepLinkRouter.handle(url)
            default:
                NSLog("[Osaurus] Unhandled deep link host: \(url.host ?? "(none)")")
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            // `flag` is true when AppKit already sees a visible window;
            // in that case just re-activate without touching the window
            // set. When false (all windows closed/hidden, or only the
            // status-bar item is alive), focus an existing hidden window
            // or create one.
            // Show onboarding if not completed (mandatory step, upstream).
            if OnboardingService.shared.shouldShowOnboarding {
                self.showOnboardingWindow()
            } else if flag {
                NSApp.unhide(nil)
                _ = NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)
            } else {
                showChatWindow()
            }
        }
        return true
    }

    // MARK: - Dock Menu

    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        if SpaceActions.isAvailable {
            menu.addItem(spacesDockMenuItem())
            menu.addItem(NSMenuItem.separator())
        }
        menu.addItem(NSMenuItem(title: "About Osaurus", action: #selector(dockAbout), keyEquivalent: ""))
        return menu
    }

    /// "Space: <name>" submenu: switch, create, rename, reset, delete, reveal
    /// (upstream Spaces; Intel adds only the About item next to it).
    private func spacesDockMenuItem() -> NSMenuItem {
        let document = (try? SpaceRegistry.load()) ?? nil
        let currentId = SpaceActions.currentSpaceId
        let submenu = NSMenu()

        let ids = [SpaceRegistry.defaultSpaceId] + (document?.spaces.map(\.id) ?? [])
        for id in ids {
            let item = NSMenuItem(
                title: SpaceActions.displayName(of: id, in: document),
                action: #selector(dockSwitchSpace(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = id
            item.state = id == currentId ? .on : .off
            submenu.addItem(item)
        }

        submenu.addItem(NSMenuItem.separator())
        submenu.addItem(dockSpaceAction(L("New Space…"), #selector(dockNewSpace)))
        let inDefault = currentId == SpaceRegistry.defaultSpaceId
        if !inDefault {
            submenu.addItem(dockSpaceAction(L("Rename This Space…"), #selector(dockRenameSpace)))
            submenu.addItem(dockSpaceAction(L("Reset This Space…"), #selector(dockResetSpace)))
        }

        let deletable = document?.spaces ?? []
        if !deletable.isEmpty {
            let deleteMenu = NSMenu()
            for space in deletable {
                let item = NSMenuItem(title: space.name, action: #selector(dockDeleteSpace(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = space.id
                deleteMenu.addItem(item)
            }
            let deleteItem = NSMenuItem(title: L("Delete Space"), action: nil, keyEquivalent: "")
            deleteItem.submenu = deleteMenu
            submenu.addItem(deleteItem)
        }

        submenu.addItem(NSMenuItem.separator())
        submenu.addItem(dockSpaceAction(L("Show Space in Finder"), #selector(dockRevealSpace)))

        let currentName = SpaceActions.displayName(of: currentId, in: document)
        let root = NSMenuItem(title: L("Space: \(currentName)"), action: nil, keyEquivalent: "")
        root.submenu = submenu
        return root
    }

    private func dockSpaceAction(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func dockSwitchSpace(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        SpaceActions.confirmSwitch(to: id)
    }

    @objc private func dockNewSpace() {
        SpaceActions.promptCreate()
    }

    @objc private func dockRenameSpace() {
        SpaceActions.promptRenameCurrent()
    }

    @objc private func dockResetSpace() {
        SpaceActions.confirmResetCurrent()
    }

    @objc private func dockDeleteSpace(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        SpaceActions.confirmDelete(id)
    }

    @objc private func dockRevealSpace() {
        SpaceActions.revealCurrentInFinder()
    }

    @objc private func dockAbout() {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let versionLine =
            OsaurusBuildInfo.upstreamShortLabel.map { "\(shortVersion) · \($0)" } ?? shortVersion
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Osaurus",
            .applicationVersion: versionLine,
            .version: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1",
        ])
    }

    // MARK: - Terminate

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            // Upstream's phase 0: stop every chat (the tab layout is saved
            // synchronously first) and cancel background runs (queued ones
            // first), so nothing starts new work during the drain and a
            // schedule's run record ends as cancelled instead of staying
            // "running". Intel never called these at quit before 2026-11-06.
            // W-computer-use stage 5: a Computer Use run stops first, before
            // anything else can wait on it; pending cards are denied.
            ComputerUseTeardown.stopEverything()
            ChatWindowManager.shared.stopAllSessions()
            BackgroundTaskManager.shared.cancelAllTasks()
            // Stop the microphone and playback first (bounded by nothing
            // slow: engine stops are quick; see IntelVoiceLaunch.shutdown).
            await IntelVoiceLaunch.shutdown()
            KnowledgeFolderWatcher.shared.stop()
            await HarnessProcessRegistry.shared.terminateAll()
            // Quit: bounded 1 s drain, as upstream (the default waits 8 s).
            RelayTunnelManager.shared.disconnectAll()
            await server.stop(gracefully: false)
            SharedConfigurationService.shared.remove()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        NSLog("Osaurus (Intel) terminating")
        SharedConfigurationService.shared.remove()
        // Upstream: close every Browser Use session (`W-browser-use`).
        BrowserSessionManager.shared.shutdownAll()
        // Computer Use never outlives the app (also covers a quit that skipped
        // `applicationShouldTerminate`).
        SubagentInterruptCenter.shared.interruptAll()
        // W-seatbelt-sandbox stage 4: sandbox background processes never
        // outlive the app.
        SandboxBackgroundJobs.shared.killAllNow()
        // Upstream: land pending off-main writes before the process exits, so
        // a setting or secret saved right before quit isn't dropped.
        // #3351: drain queued retained Activity tab snapshots (no-op when the
        // registry was never created, so nothing is pending).
        if let retainedTabs = BackgroundTaskManager.sharedIfInitialized,
            !retainedTabs.flushRetainedTabWrites(timeout: 2.5)
        {
            NSLog("Osaurus retained Activity tab flush timed out; writes may still be pending")
        }
        ToolConfigurationStore.flushPendingWrites()
        ComputerUsePolicyStore.flushPendingWrites()
        ChatSessionsManager.flushPendingWrites()
        ScheduleManager.flushPendingWrites()
        TaskStore.shared.flush()
        ConfigDiskWriter.flushPendingWrites(timeout: 2.5)
        Keychain.flushPendingWrites(timeout: 2.5)
    }

    // MARK: - Status Item

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(named: "osaurus") {
                image.size = NSSize(width: 18, height: 18)
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "Osaurus"
            }
            button.toolTip = "Osaurus (Intel)"
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
        // Requests waiting on you (#3583): the count beside the icon, the
        // same number as the Approvals tab's badge.
        updateStatusItemCount()
        AttentionCenter.shared.$pending
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusItemCount() }
            .store(in: &cancellables)
    }

    /// Tabular digits in the menu bar's own size, so the count doesn't
    /// jitter as it changes.
    private static let statusCountFont = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)

    /// Shows `AttentionCenter.blockingCount` beside the glyph (nothing at
    /// zero, "99+" past 99) and says it in the tooltip and to VoiceOver.
    private func updateStatusItemCount() {
        guard let button = statusItem?.button else { return }
        let waiting = MenuBarInboxPresentation.waitingCount(in: .shared)
        let countText = MenuBarInboxPresentation.countText(waiting)
        // Without the glyph the title is the app name; leave it alone.
        if button.image != nil, button.title != (countText ?? "") {
            button.font = Self.statusCountFont
            button.title = countText ?? ""
            button.imagePosition = countText == nil ? .imageOnly : .imageLeading
        }
        button.toolTip =
            waiting > 0
            ? "Osaurus (Intel) — " + String(format: L("%lld waiting on you"), waiting) : "Osaurus (Intel)"
        button.setAccessibilityLabel(
            waiting > 0 ? String(format: L("Osaurus, %lld waiting on you"), waiting) : L("Osaurus"))
    }

    @objc private func togglePopover(_ sender: Any?) {
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }
        showPopover()
    }

    public func showPopover() {
        // Onboarding is a mandatory first step (matches the reopen path,
        // upstream): a fresh install must not reach chat unconfigured.
        if OnboardingService.shared.shouldShowOnboarding {
            showOnboardingWindow()
            return
        }
        guard let statusButton = statusItem?.button else { return }
        if let popover, popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // A popover that never made it on screen gets no didClose; retire it
        // so its panel stops following the inbox (upstream #3583).
        if let stale = self.popover {
            stale.close()
            stale.contentViewController = nil
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        // The popover follows the panel's height as requests come and go.
        let host = NSHostingController(rootView: IntelStatusPanelView())
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        self.popover = popover
        popover.show(relativeTo: statusButton.bounds, of: statusButton, preferredEdge: .minY)
        // ensure popover window can join all spaces and appear over full screen apps
        if let popoverWindow = popover.contentViewController?.view.window {
            popoverWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            // Key the popover's own window instead of activating the app:
            // `NSApp.activate` while another app owns a full-screen space
            // deactivates that app, the auto-revealed menu bar retracts, and
            // the transient popover closes with it.
            popoverWindow.makeKey()
        }
    }

    private static var acknowledgementsWindow: NSWindow?

    /// Help › Acknowledgements… (upstream). Lists the open-source packages
    /// bundled in `Acknowledgements.json`, which Intel regenerates from its
    /// own `Package.resolved` (`scripts/release/generate_acknowledgements.py`).
    /// Help ▸ Lessons…: shows the Lessons window on the page it was left on.
    /// Never opened by launch or onboarding (Intel port of upstream #3650).
    @MainActor public func showLessons() {
        popover?.performClose(nil)
        LessonRunner.shared.openWindow()
    }

    @MainActor public func showAcknowledgements() {
        popover?.performClose(nil)
        // Reuse existing window if already open
        if let existingWindow = Self.acknowledgementsWindow, existingWindow.isVisible {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let themeManager = ThemeManager.shared
        let contentView = AcknowledgementsView()
            .environment(\.theme, themeManager.currentTheme)

        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Acknowledgements"
        window.contentViewController = hostingController
        window.center()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        Self.acknowledgementsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor
    /// The Settings window's hosting controller: AppKit owns the frame (no
    /// `NSHostingSizingOptions`) and the floor `ManagementStateManager`
    /// publishes (re-clamped per screen) is forwarded into it, so the
    /// window's `contentMinSize` follows the same value the SwiftUI root
    /// applies. Upstream's `WindowManager.makeHostingController(for: .management)`.
    static func makeManagementHostingController<Content: View>(
        rootView: Content
    ) -> (AppKitOwnedWindowHostingController<Content>, AnyCancellable) {
        let host = AppKitOwnedWindowHostingController(
            rootView: rootView,
            minimumContentSize: ManagementStateManager.shared.minimumContentSize
        )
        let subscription = ManagementStateManager.shared.$minimumContentSize
            .receive(on: RunLoop.main)
            .sink { [weak host] size in
                host?.minimumContentSize = size
            }
        return (host, subscription)
    }

    /// The Settings window is the key window, so the person is looking at
    /// `ManagementStateManager.selectedTab` (read by Lessons).
    var isManagementWindowKey: Bool { managementWindow?.isKeyWindow == true }

    public func showManagementWindow(
        initialTab: ManagementTab? = nil,
        deeplinkAgentId: UUID? = nil,
        deeplinkCreateAgent: Bool = false
    ) {
        // Create-agent rides the shared management state (upstream), so it
        // works for both a fresh window and a reused one.
        if deeplinkCreateAgent {
            ManagementStateManager.shared.pendingCreateAgent = true
        }
        // Same for a specific agent's page (upstream).
        if let deeplinkAgentId, AgentManager.shared.agent(for: deeplinkAgentId)?.isBuiltIn == false {
            ManagementStateManager.shared.pendingAgentDetailId = deeplinkAgentId
        }
        NSApp.unhide(nil)
        _ = NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)

        // Re-use the existing window if we already opened one this
        // session — Cmd+, on a window that's already open should bring
        // it forward, not spawn a duplicate.
        if let existing = managementWindow {
            if let tab = initialTab {
                ManagementStateManager.shared.selectedTab = tab
            }
            // Upstream #2154: the reused window may still sit on a display
            // that has since been unplugged.
            let available = Self.managementAvailableContentSize(on: NSScreen.main)
            IntelWindowFrameRecovery.recoverIfNeeded(
                existing,
                fallbackSize: NSSize(
                    width: available.width > 0 ? min(1000, available.width) : 1000,
                    height: available.height > 0 ? min(700, available.height) : 700
                ),
                label: "Settings window"
            )
            existing.makeKeyAndOrderFront(nil)
            managementWindowLifecycle?.repairAfterPresentation(reason: "reuse")
            return
        }

        let root = ManagementView(
            initialTab: initialTab
        )
        .environmentObject(updater)
        // ServerView + IdentityView (Group A/B, M11) declare
        // `@EnvironmentObject var server: ServerController`. SwiftUI
        // resolves environment objects lazily, so IdentityView survived
        // without this (it only touches `server` in a key-rotation
        // method), but ServerView reads `server.serverHealth` in its
        // body and crashed the window on open ("No ObservableObject of
        // type ServerController found"). Inject the shared instance so
        // both are satisfied.
        .environmentObject(ServerController.shared)

        // Mirror the upstream `WindowManager.createWindow` construction
        // order: build the window with an explicit `contentRect` first,
        // attach the hosting controller second, then a final
        // `setContentSize` so the SwiftUI tree doesn't render against a
        // 0x0 frame on first show (which produced an empty black window in
        // Phase 11.0's first launch). See `Packages/OsaurusCore/Managers/WindowManager.swift`
        // L257-326 for the upstream reference (excluded on Intel but
        // readable on disk).
        // Fit the window to small screens (upstream 210685eb9, #2761): clamp
        // both the design minimum and the default size to the screen's
        // visible area so the title bar never hides under the menu bar.
        let available = Self.managementAvailableContentSize(on: NSScreen.main)
        ManagementStateManager.shared.updateMinimumContentSize(availableContentSize: available)
        let defaultSize = NSSize(
            width: available.width > 0 ? min(1000, available.width) : 1000,
            height: available.height > 0 ? min(700, available.height) : 700
        )
        // AppKit owns this window's frame (upstream #3079, Sentry 1ZM): a
        // hosting controller with sizing options lets SwiftUI resize the
        // window from `windowDidLayout`, and when the size it wants is one
        // the window can't hold, the constraint passes exhaust AppKit's
        // budget. The floor is mirrored into `contentMinSize` instead.
        let (host, floorSubscription) = Self.makeManagementHostingController(rootView: root)
        managementFloorSubscription = floorSubscription

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Osaurus Settings"
        // `contentMinSize` is mirrored from the hosting controller's floor
        // (`AppKitOwnedWindowHostingController.preferredMinimumSize`), the
        // same value the SwiftUI root applies. Intel used to set it here as
        // `min(900, width)`, below the root's own 940-point floor.
        window.isReleasedWhenClosed = false
        window.isRestorable = false

        // Use the complete chat-window titlebar contract: full-size content
        // plus a real unified NSToolbar. The earlier Settings experiment used
        // full-size content alone, which let SwiftUI paint over Ventura's
        // traffic-light images while leaving their hit regions active.
        let toolbarDelegate = IntelManagementToolbarDelegate()
        managementToolbarDelegate = toolbarDelegate
        IntelNativeWindowRendering.configureUnifiedTitlebar(
            in: window,
            toolbarIdentifier: "IntelManagementToolbar",
            delegate: toolbarDelegate
        )

        // Phase 11.0-ter: mirror the appearance + opacity + background
        // contract that `ChatWindowManager.createChatPanel` sets on the
        // chat window (which renders correctly on Intel). Without
        // these three lines the Settings window was painting solid
        // black: SwiftUI's semantic colors (`.foregroundStyle(.tertiary)`
        // in `AppleSiliconOnlyTab`, `theme.primaryBackground` etc.)
        // were resolving against an indeterminate appearance, and the
        // window's default transparent background showed through to
        // nothing. Pinning the appearance to the current theme's
        // light/dark mode forces SwiftUI to pick the right colors.
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.appearance = IntelNativeWindowRendering.appearance(
            declaredDark: ThemeManager.shared.currentTheme.isDark,
            backgroundColor: NSColor(ThemeManager.shared.currentTheme.primaryBackground)
        )

        window.contentViewController = host
        IntelNativeWindowRendering.restoreManagementTitlebarControls(in: window)

        let windowLifecycle = IntelManagementWindowLifecycle(window: window)
        managementWindowLifecycle = windowLifecycle

        // Explicitly set the content size so the window starts at the
        // intended dimensions rather than 0x0 before SwiftUI's first layout
        // pass. Upstream #3130 dropped the synchronous pre-layout pass that
        // used to precede this: it hung the main thread creating windows.
        window.setContentSize(defaultSize)

        window.center()
        window.makeKeyAndOrderFront(nil)
        managementWindow = window
        // Re-fit after the window moves to another display.
        if let previous = managementScreenObserver {
            NotificationCenter.default.removeObserver(previous)
        }
        managementScreenObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                guard let window else { return }
                let size = AppDelegate.managementAvailableContentSize(on: window.screen)
                // The floor subscription forwards the re-clamped value into
                // the hosting controller, which mirrors it into `contentMinSize`.
                ManagementStateManager.shared.updateMinimumContentSize(availableContentSize: size)
            }
        }
        windowLifecycle.repairAfterPresentation(reason: "initial-presentation")
    }

    // MARK: - NSPopoverDelegate

    public func popoverDidClose(_ notification: Notification) {
        log.debug("Popover closed")
        // The panel sizes its popover to fit, so a closed popover must not
        // keep a live panel: inbox changes would resize a window that is gone
        // (upstream #3583).
        if let closed = notification.object as? NSPopover {
            closed.contentViewController = nil
            if closed === popover { popover = nil }
        }
    }

    // MARK: - Configuration View Surface
    //
    // Called from `ConfigurationView`'s hotkey picker after a new key chord is
    // captured, and once at launch. Registers the global hotkey via the
    // (un-excluded) Carbon-based `HotKeyManager` — architecture-independent, so
    // it works on Intel. The handler toggles the chat window (show/hide/create)
    // via `ChatWindowManager.toggleLastFocused`. A nil hotkey unregisters.
    @MainActor
    public func applyChatHotkey() {
        let hk = ChatConfiguration.shared.hotkey
        NSLog("[Osaurus] applyChatHotkey: hotkey=\(hk?.displayString ?? "nil")")
        HotKeyManager.shared.register(hotkey: hk) {
            NSLog("[Osaurus] hotkey handler → toggleLastFocused")
            ChatWindowManager.shared.toggleLastFocused()
        }
    }

    /// Server → Settings tab revival (2026-09-04, Renée): persists
    /// `config` to `server.json` and stops + restarts the live
    /// `OsaurusServer` in place so a changed port / CORS allow-list /
    /// request-body cap / network exposure takes effect without quitting
    /// the app. Binds as the launch does (`IntelNetworkExposure`: this Mac
    /// only, or every interface without loopback trust while "Expose to
    /// Network" is on). Called by the Intel `ServerController` stub's
    /// `restartServer()`.
    @MainActor
    func applyServerConfiguration(_ config: ServerConfiguration) async {
        ServerConfigurationStore.save(config)
        RelayTunnelManager.shared.disconnectAll()
        await server.stop()
        let serverConfig = IntelNetworkExposure.serverConfig(for: config)
        do {
            try await server.start(serverConfig, serverConfiguration: config)
            NSLog("[Osaurus Intel] HTTP server restarted on \(serverConfig.host):\(config.port)")
            RelayTunnelManager.shared.reconnectIfNeeded(port: config.port)
        } catch {
            NSLog("[Osaurus Intel] Server restart failed: \(error)")
        }
        IntelNetworkExposure.syncBonjour(for: config)
    }
}

// MARK: - Intel Server Controller Surface
//
// Tiny mirror of upstream `ServerController`'s `configuration: Any?`
// setter, read by `ConfigurationView`'s "Apply server settings"
// affordance. Intel runs `OsaurusServer` directly from `AppDelegate`
// without a separate controller; the surface accepts assignments
// silently so the view's bindings type-check. Added in M11 Phase
// 11.A.3.0.
public final class IntelServerControllerSurface {
    public var configuration: Any?

    init(configuration: Any? = nil) {
        self.configuration = configuration
    }
}

// MARK: - Intel Status Panel (menu-bar popover)
//
// M12 follow-up (Renée 2026-06-03): the rich menu-bar card. The upstream
// `StatusPanelView` is built for local-server lifecycle (start/stop/restart,
// editable port, voice/VAD, model status) — none of which fits the Intel
// always-on cloud server, so restoring it faithfully would mean gating half
// the view. This is a self-contained Intel card mirroring the original's
// visual: app icon, name + version + Intel badge + running dot, server URL
// with copy, live CPU/RAM gauges (SystemMonitorService, NOT excluded), and
// the Ask AI / Settings / Quit quick actions.
struct IntelStatusPanelView: View {
    @ObservedObject private var monitor = SystemMonitorService.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var taskBanner = IntelTaskBanner.shared
    @State private var copied = false

    private var theme: ThemeProtocol { themeManager.currentTheme }
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
    /// Reads the live port from `ServerController.shared` rather than a
    /// hardcoded literal — the Server → Settings tab can now change and
    /// persist the port, so a stale constant here would lie to the user.
    private var serverURL: String { "http://127.0.0.1:\(ServerController.shared.port)" }

    var body: some View {
        ZStack {
            theme.primaryBackground
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                header
                if let entry = taskBanner.entry {
                    taskRow(entry)
                }
                // Notifications inbox (#3583): Needs You and Updates, answerable
                // here. Server status, resources and the quick actions stay.
                MenuBarInboxSection()
                resourceCard
                actionBar
            }
            .padding(16)
        }
        .frame(width: 340)
        .environment(\.theme, theme)
        .tint(theme.accentColor)
    }

    // MARK: Background-task row (M13 — Intel task indicator)

    /// Persistent row tracking the most recent background/scheduled task. The
    /// upstream NotchView indicator is amputated on Intel; this is its
    /// replacement surface. Stays put after completion until the user dismisses
    /// it (the × button) or a new task replaces it.
    @ViewBuilder
    private func taskRow(_ entry: IntelTaskBanner.Entry) -> some View {
        HStack(spacing: 8) {
            // Tapping the body opens the task's chat session, then clears the
            // row. The dismiss × is a separate button so the two tap targets
            // don't collide.
            Button {
                openTaskSession(entry)
            } label: {
                HStack(spacing: 8) {
                    switch entry.status {
                    case .queued:
                        Image(systemName: "clock")
                            .font(.system(size: 14))
                            .foregroundColor(theme.tertiaryText)
                    case .running:
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 16, height: 16)
                    case .waiting:
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 14))
                            .foregroundColor(theme.accentColor)
                    case .cancelled:
                        Image(systemName: "stop.circle")
                            .font(.system(size: 14))
                            .foregroundColor(theme.tertiaryText)
                    case .completed:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(theme.successColor)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(theme.errorColor)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                        Text(taskStatusText(entry.status))
                            .font(.system(size: 10))
                            .foregroundColor(theme.tertiaryText)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .localizedHelp("Open this conversation")

            Button {
                IntelTaskBanner.shared.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
            }
            .buttonStyle(.plain)
            .localizedHelp("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.secondaryBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.07))
                )
        )
    }

    /// Open the chat window for a task's session (loaded from the persisted
    /// store), then clear the card row. Falls back to dismissing the popover
    /// even if the session can't be found (e.g. an empty run).
    private func openTaskSession(_ entry: IntelTaskBanner.Entry) {
        AppDelegate.shared?.dismissStatusPopover()
        if let data = ChatSessionsManager.shared.session(for: entry.id) {
            // As a tab of the open chat window (one is created when none is).
            ChatWindowManager.shared.openSessionAsTab(data)
            NSApp.activate(ignoringOtherApps: true)
        }
        IntelTaskBanner.shared.dismiss()
    }

    private func taskStatusText(_ status: IntelTaskBanner.Status) -> String {
        switch status {
        case .queued: return "Queued — waiting for a free slot"
        case .running: return "Running…"
        case .waiting: return "Waiting for your answer"
        case .completed: return "Finished"
        case .failed: return "Failed"
        case .cancelled: return "Stopped"
        }
    }

    // MARK: Header
    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onTapGesture {
                    AppDelegate.shared?.dismissStatusPopover()
                    AppDelegate.shared?.showManagementWindow(initialTab: .server)
                }
                .localizedHelp("Open Server settings")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: "Osaurus")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundColor(theme.primaryText)
                    Text("v\(appVersion)")
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                    Text(verbatim: "Intel")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(theme.secondaryBackground))
                        .foregroundColor(theme.secondaryText)
                    Spacer()
                    Circle()
                        .fill(theme.successColor)
                        .frame(width: 8, height: 8)
                        .localizedHelp("Server running")
                }
                HStack(spacing: 6) {
                    Text(serverURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(serverURL, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10))
                            .foregroundColor(copied ? theme.successColor : theme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .localizedHelp("Copy server URL")
                }
            }
        }
    }

    // MARK: Resource card
    private var resourceCard: some View {
        HStack(spacing: 16) {
            gauge(icon: "cpu", label: "CPU", value: monitor.cpuUsage)
            gauge(icon: "memorychip", label: "RAM", value: monitor.memoryUsage)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.secondaryBackground.opacity(0.6))
        )
    }

    private func gauge(icon: String, label: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                Text(label).font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("\(Int(value.rounded()))%")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(value > 85 ? theme.warningColor : theme.successColor)
            }
            .foregroundColor(theme.secondaryText)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.primaryText.opacity(0.1))
                    Capsule()
                        .fill(value > 85 ? theme.warningColor : theme.successColor)
                        .frame(width: geo.size.width * CGFloat(min(max(value, 0), 100) / 100))
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Action bar
    /// The chat user-bubble color (accent or custom bubble color at its
    /// configured opacity) — used to tint the menu-card action buttons so they
    /// match the conversation bubbles instead of the darker `buttonBackground`.
    private var bubbleColor: Color {
        (theme.userBubbleColor ?? theme.accentColor).opacity(theme.userBubbleOpacity)
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            askAIButton
            Spacer()
            CircularIconButton(systemName: "gearshape", help: "Settings", fillColor: bubbleColor) {
                AppDelegate.shared?.dismissStatusPopover()
                AppDelegate.shared?.showManagementWindow()
            }
            CircularIconButton(systemName: "questionmark.circle", help: "Documentation", fillColor: bubbleColor) {
                if let url = URL(string: "https://docs.osaurus.ai/") {
                    NSWorkspace.shared.open(url)
                }
            }
            CircularIconButton(systemName: "power", help: "Quit", fillColor: bubbleColor) {
                NSApp.terminate(nil)
            }
        }
    }

    private var askAIButton: some View {
        Button {
            AppDelegate.shared?.openChatFromStatusPanel()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold))
                Text(localized: "Ask AI").font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [theme.accentColor, theme.accentColor.opacity(0.85)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
        }
        .buttonStyle(.plain)
        .localizedHelp("Open chat")
    }
}

// MARK: - Server bind retry (upstream #3018)

extension AppDelegate {
    /// Binds tried, a second apart, while the port is in use.
    static let serverBindAttempts = 6

    static func isAddressInUse(_ error: Error) -> Bool {
        let desc = "\(error) \(error.localizedDescription)".lowercased()
        return desc.contains("address already in use") || desc.contains("eaddrinuse") || desc.contains("errno: 48")
    }
}

// MARK: - Router Announcements Dialog (upstream #2982)

extension AppDelegate {
    /// Upstream's two natural triggers: ~2 s after launch, and foreground
    /// activation (throttled by `AnnouncementsService` to once per 30 min).
    /// Intel's AppDelegate has no `applicationDidBecomeActive`, so activation
    /// is observed here.
    @MainActor
    func startUpstreamAnnouncements() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await AnnouncementsService.shared.refreshIfDue(trigger: .launch)
            self?.presentAnnouncementIfEligible()
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await AnnouncementsService.shared.refreshIfDue(trigger: .activation)
                self?.presentAnnouncementIfEligible()
            }
        }
    }

    /// Present the first unseen router-served announcement when its own gates
    /// allow it AND nothing critical is in progress (upstream). A blocked
    /// attempt does not consume eligibility; the next launch or activation
    /// rechecks. Returns why it deferred, or nil when it presented.
    ///
    /// Intel: the dialog says the announcement is upstream's (banner in
    /// `AnnouncementDialogContent`), offers only `https` links, and adds
    /// "Don't show upstream announcements". Upstream's deferrals for
    /// telemetry consent, Computer Use prompts and in-chat blocking prompts
    /// have no Intel counterpart.
    @MainActor
    @discardableResult
    func presentAnnouncementIfEligible() -> String? {
        let service = AnnouncementsService.shared
        guard let announcement = service.eligibleAnnouncement else {
            return service.isPresenting ? "already presenting" : "no eligible announcement (none live or all seen)"
        }

        guard !OnboardingService.shared.shouldShowOnboarding else { return "onboarding pending" }
        guard NSApp.modalWindow == nil else { return "AppKit modal window up" }
        guard !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return "attached sheet up" }
        guard !ThemedAlertCenter.shared.hasAnyActiveAlert else { return "another themed alert is active" }
        guard !ChatLayoutTour.shared.isActive else { return "layout tour active" }
        guard !ChatWindowManager.shared.isAnySessionStreaming else { return "a chat session is streaming" }
        guard !BackgroundTaskManager.shared.backgroundTasks.values.contains(where: { $0.status.isActive })
        else { return "background agent task active" }

        // Host in the user's landing window so the dialog behaves like an app
        // modal; a hidden chat window must not host it (upstream).
        let scope: ThemedAlertScope
        if let chatId = ChatWindowManager.shared.lastFocusedWindowId,
            ChatWindowManager.shared.getNSWindow(id: chatId)?.isVisible == true
        {
            scope = .chat(chatId)
        } else if managementWindow?.isVisible == true {
            scope = .management
        } else {
            scope = .toastOverlay
        }

        // Seen is persisted at presentation time, so even a force-quit while
        // the dialog is up can't make it reappear.
        service.willPresent(announcement)
        let slug = announcement.slug

        let ctas = AnnouncementsService.intelCTAs(for: announcement)
        let dismissButton = AlertButtonConfig.cancel(ctas.isEmpty ? L("Got it") : L("Close")) {
            service.markSeen(slug)
        }

        // Primary-styled CTA first: the dialog accent-styles (and binds
        // Return to) the first role-nil button.
        let ordered = ctas.enumerated().sorted { lhs, rhs in
            if lhs.element.isPrimary != rhs.element.isPrimary { return lhs.element.isPrimary }
            return lhs.offset < rhs.offset
        }
        var buttons: [AlertButtonConfig] = [dismissButton]
        var seenLabels: Set<String> = [dismissButton.title]
        for (_, cta) in ordered {
            guard let url = cta.resolvedURL else { continue }
            var label = cta.label
            while !seenLabels.insert(label).inserted { label += " " }
            buttons.append(
                .primary(label) {
                    service.markSeen(slug)
                    // `open` can block on LaunchServices while the browser
                    // cold-launches; NSWorkspace is thread-safe (upstream).
                    DispatchQueue.global(qos: .userInitiated).async {
                        NSWorkspace.shared.open(url)
                    }
                })
        }
        buttons.append(
            .destructive(L("Don't show upstream announcements")) {
                service.markSeen(slug)
                service.optOut()
            })

        let requestId = UUID()
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: announcement.title,
                message: nil,
                accessory: AnyView(
                    AnnouncementDialogContent(
                        body: announcement.body,
                        imageURL: announcement.resolvedImageURL
                    )
                ),
                buttons: buttons,
                showsCloseButton: !ctas.isEmpty,
                width: 420,
                onDismiss: {
                    service.didDismiss()
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
        return nil
    }
}

// MARK: - Keyboard Shortcuts Window
extension AppDelegate {
    private static var keyboardShortcutsWindow: NSWindow?

    /// Help ▸ Keyboard Shortcuts and /help (upstream #3597).
    @MainActor public func showKeyboardShortcuts() {
        popover?.performClose(nil)
        if let existingWindow = Self.keyboardShortcutsWindow, existingWindow.isVisible {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = KeyboardShortcutsView()
            .environment(\.theme, ThemeManager.shared.currentTheme)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppShortcut.keyboardShortcuts.title
        window.contentViewController = NSHostingController(rootView: contentView)
        // The hosting controller shrinks the window to the view's minimum.
        window.setContentSize(NSSize(width: 600, height: 640))
        window.center()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        Self.keyboardShortcutsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Onboarding Window (upstream, 2026-10-27)

extension AppDelegate {
    private static var onboardingWindow: NSWindow?

    /// Upstream's onboarding window: a fixed, dark 1000×640 window hosting
    /// `OnboardingView`. On completion it opens chat, then offers the
    /// one-time chat-history import (fresh installs) and any deferred
    /// announcement, holding the layout tour until those dialogs are queued.
    @MainActor public func showOnboardingWindow(forceFresh: Bool = false) {
        if let popover, popover.isShown { popover.performClose(nil) }

        if !forceFresh, let existingWindow = Self.onboardingWindow, existingWindow.isVisible {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        if forceFresh {
            Self.onboardingWindow?.close()
            Self.onboardingWindow = nil
        }

        // Read before building the view: `completeOnboarding()` flips
        // `hasCompletedOnboarding` before `onComplete` runs. Re-onboarding
        // users are not fresh and never see the import prompt.
        let wasFreshInstall = OnboardingService.shared.isFreshInstall
        let contentView = OnboardingView(
            onComplete: { [weak self] in
                Self.onboardingWindow?.close()
                Self.onboardingWindow = nil
                // Only a fresh install welcomes the person to Lessons
                // (the chat empty state's invite); never an existing one.
                if wasFreshInstall { LessonProgressStore.shared.noteFreshInstall() }
                // Providers connected during onboarding must show in the picker.
                ModelPickerItemCache.shared.invalidateCache()
                // Hold the chat window's layout tour until the first-run
                // dialogs below are queued, so its coachmarks don't start
                // underneath the import prompt.
                ChatLayoutTour.shared.holdAutoStart()
                self?.showChatWindow()
                Task { @MainActor [weak self] in
                    defer { ChatLayoutTour.shared.releaseAutoStart() }
                    try? await Task.sleep(for: .seconds(1))
                    if wasFreshInstall {
                        self?.presentImportHistoryPromptIfEligible()
                    }
                    // Fresh installs deferred any live announcement behind
                    // onboarding; recheck now that chat is up to host it.
                    self?.presentAnnouncementIfEligible()
                }
            }
        )

        let windowWidth: CGFloat = OnboardingMetrics.windowWidth
        let windowHeight: CGFloat = OnboardingMetrics.windowHeight

        // Dark-only (Figma kit): an explicit dark theme for nested theme
        // consumers, plus Intel's Ventura caret/control repair for the
        // connect dialog's text fields.
        let theme = DarkTheme()
        let hostingView = NSHostingView(
            rootView: contentView
                .environment(\.theme, theme)
                .intelControlRendering(theme: theme)
        )
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        // The window size is fixed; don't let SwiftUI grow the hosting view.
        hostingView.sizingOptions = []

        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight))
        containerView.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: containerView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = ""
        window.contentView = containerView
        window.center()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(OnboardingPalette.windowBackground)
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        Self.onboardingWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Upstream's one-time post-onboarding "Import your chat history"
    /// suggestion for brand-new users (`ImportHistoryPromptGate`). Defers
    /// behind any competing modal; the sidebar's Import button stays the
    /// discoverable entry point. Intel: no telemetry.
    @MainActor
    func presentImportHistoryPromptIfEligible() {
        let gate = ImportHistoryPromptGate.shared
        guard gate.isEligible else { return }

        guard NSApp.modalWindow == nil else { return }
        guard !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return }
        guard !ThemedAlertCenter.shared.hasAnyActiveAlert else { return }
        guard !ChatLayoutTour.shared.isActive else { return }

        let scope: ThemedAlertScope
        if let chatId = ChatWindowManager.shared.lastFocusedWindowId,
            ChatWindowManager.shared.getNSWindow(id: chatId) != nil
        {
            scope = .chat(chatId)
        } else if managementWindow?.isVisible == true {
            scope = .management
        } else {
            scope = .toastOverlay
        }

        // Seen is persisted at presentation time, so even a force-quit
        // while the dialog is up can't make it reappear.
        gate.willPresent()

        let requestId = UUID()
        let sheet = ImportGuideSheet(showsSkipToggle: false) {
            ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
            // nil agent = default agent; imported sessions refresh every
            // window via `.chatSessionsImported`.
            ChatSessionImportCoordinator.run(agentId: nil, scope: scope, onOpen: nil)
        }
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: L("Import your chat history"),
                message: nil,
                buttons: [.cancel(L("Skip")) {}],
                showsCloseButton: true,
                customContent: AnyView(sheet),
                width: 470,
                onDismiss: { [weak self] in
                    gate.didDismiss()
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                    self?.presentAnnouncementIfEligible()
                }
            ),
            scope: scope
        )
    }
}
