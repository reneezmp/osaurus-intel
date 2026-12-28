//
//  osaurusApp.swift
//  osaurus
//
//  Created by Terence on 8/17/25.
//
//  Intel fork: upstream's menu bar (W-app-menus, 2026-10-10). Intel
//  differences: the About panel names the Intel build and its upstream
//  base; Help omits Discord, and Report an Issue opens the fork's own
//  tracker. See docs/UPSTREAM_AUDIT_2026-10-09.md.
//
//  2026-12-03: upstream #3597 (Apple-standard shortcuts). Every binding
//  comes from `AppShortcut`; File gains New Tab and Reopen Closed Tab, Edit
//  gains Find, View/Window/Help get the new items and Chat is a new menu.
//  Intel leaves out Back (no page history) and the workflow commands.
//

import AppKit
import Combine
import Foundation
import OsaurusCore
import SwiftUI

/// Process entry point.
///
/// `OSAURUS_SPAWN_CHECK=1` makes the binary print a sentinel and exit before any
/// app singleton initializes. CI's launch gate (`scripts/build/verify_launch.sh`)
/// relies on this: a signed-but-unspawnable build (e.g. AMFI rejecting a
/// restricted entitlement, the failure that bricked 0.19.3) produces no sentinel
/// and a nonzero exit, so the release fails instead of shipping a dead app.
@main
enum OsaurusMain {
    static func main() {
        if ProcessInfo.processInfo.environment["OSAURUS_SPAWN_CHECK"] == "1" {
            print("OSAURUS_SPAWN_OK")
            exit(0)
        }
        // A second copy of this bundle (for example `open -n`) would share
        // `~/.osaurus` and the server port: hand focus to the first and exit
        // before any singleton touches the data folder (upstream #3517).
        SingleInstanceGuard.exitIfAlreadyRunning()
        // Writes to a peer-closed socket or pipe (a local HTTP client
        // disconnecting mid-response, a plugin process exiting with
        // stdio still open) raise SIGPIPE, which terminates the process
        // by default. Ignore it so those writes fail with EPIPE and
        // surface as ordinary errors on the write path instead.
        signal(SIGPIPE, SIG_IGN)
        // Applies pending Space work and resolves the active Space before any
        // singleton reads UserDefaults, OsaurusPaths.root() or the Keychain
        // (upstream Spaces; a no-op until a Space is created).
        SpaceLauncher.prepareProcess()
        osaurusApp.main()
    }
}

struct osaurusApp: SwiftUI.App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    // NOTE: Do not add `@ObservedObject` singletons here. Every `@Published`
    // change on an object observed by the App struct re-evaluates the whole
    // `Commands` tree and rebuilds the main menu on the main thread. High-churn
    // publishers (e.g. `VADService.audioLevel`, `SpeechModelManager`
    // download progress) did exactly that and hung the UI. Observe state from
    // small, dedicated menu-item views instead (see `VADToggleMenuItem`,
    // `ThemeMenuItems`).
    private var scheduleManager = ScheduleManager.shared
    private var watcherManager = WatcherManager.shared
    /// Chat settings toggle: ⌘N starts a new chat in the frontmost chat
    /// window instead of opening a new window (see `NewChatShortcutSetting`).
    @AppStorage(NewChatShortcutSetting.defaultsKey)
    private var cmdNStartsNewChatInCurrentWindow: Bool = NewChatShortcutSetting.defaultValue

    var body: some SwiftUI.Scene {
        Settings {
            EmptyView()
        }
        .commands {
            fileMenuCommands
            fileMenuExtras
            settingsCommand
            aboutCommand
            findMenuCommands
            viewMenuCommands
            chatMenuCommands
            windowMenuCommands
            helpMenuCommands
        }
    }
}

// MARK: - Menu Commands

private extension osaurusApp {

    // MARK: File Menu

    var fileMenuCommands: some Commands {
        CommandGroup(replacing: .newItem) {
            // With the Chat setting on, ⌘N starts a new chat in the frontmost
            // window, staying in the current project (open project page or
            // the current chat's project) so a mid-project "out of context"
            // restart keeps its instructions, knowledge, and folder, and New
            // Window moves to ⇧⌘N. With it off, ⌘N is New Window.
            if cmdNStartsNewChatInCurrentWindow {
                Button {
                    Task { @MainActor in ChatWindowManager.shared.newChatTabInFrontmostWindow() }
                } label: {
                    Text(verbatim: AppShortcut.newChat.title)
                }
                .keyboardShortcut(shortcut(.newChat))
            }

            Button {
                Task { @MainActor in ChatWindowManager.shared.newTabInFrontmostWindow() }
            } label: {
                Text(verbatim: AppShortcut.newTab.title)
            }
            .keyboardShortcut(shortcut(.newTab))

            Button {
                Task { @MainActor in
                    _ = ChatWindowManager.shared.createWindow()
                }
            } label: {
                Text(verbatim: AppShortcut.newWindow.title)
            }
            .keyboardShortcut(shortcut(.newWindow))

            Menu {
                AgentWindowMenuItems()
            } label: {
                Text(verbatim: LCached("New Window with Agent"))
            }

            Divider()

            Button {
                Task { @MainActor in ChatWindowManager.shared.reopenLastClosedTabInFocusedWindow() }
            } label: {
                Text(verbatim: AppShortcut.reopenClosedTab.title)
            }
            .keyboardShortcut(shortcut(.reopenClosedTab))
        }
    }

    var fileMenuExtras: some Commands {
        CommandGroup(after: .newItem) {
            Divider()

            schedulesMenu
            watchersMenu
            agentsMenu
        }
    }

    // MARK: Edit ▸ Find

    var findMenuCommands: some Commands {
        CommandGroup(after: .textEditing) {
            Menu {
                Button {
                    Task { @MainActor in ChatWindowManager.shared.showFindInFocusedWindow() }
                } label: {
                    Text(verbatim: AppShortcut.find.title)
                }
                .keyboardShortcut(shortcut(.find))

                Button {
                    Task { @MainActor in ChatWindowManager.shared.stepFindInFocusedWindow(by: 1) }
                } label: {
                    Text(verbatim: AppShortcut.findNext.title)
                }
                .keyboardShortcut(shortcut(.findNext))

                Button {
                    Task { @MainActor in ChatWindowManager.shared.stepFindInFocusedWindow(by: -1) }
                } label: {
                    Text(verbatim: AppShortcut.findPrevious.title)
                }
                .keyboardShortcut(shortcut(.findPrevious))

                Divider()

                Button {
                    Task { @MainActor in ChatWindowManager.shared.searchChatsInFocusedWindow() }
                } label: {
                    Text(verbatim: AppShortcut.searchChats.title)
                }
                .keyboardShortcut(shortcut(.searchChats))
            } label: {
                Text(verbatim: LCached("Find"))
            }
        }
    }

    // MARK: Settings

    var settingsCommand: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button {
                openManagementTab(nil)
            } label: {
                Text(verbatim: AppShortcut.settings.title)
            }
            .keyboardShortcut(AppShortcut.settings.keys.keyboardShortcut)
        }
    }

    // MARK: About

    var aboutCommand: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button {
                // Intel: name the fork and the upstream build it tracks.
                let shortVersion =
                    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                let versionLine =
                    OsaurusBuildInfo.upstreamShortLabel.map { "\(shortVersion) · \($0)" } ?? shortVersion
                NSApp.orderFrontStandardAboutPanel(options: [
                    .applicationName: "Osaurus (Intel)",
                    .applicationVersion: versionLine,
                    .version: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1",
                ])
            } label: {
                Text(verbatim: "About Osaurus (Intel)")
            }
        }
    }

    // MARK: View Menu

    var viewMenuCommands: some Commands {
        CommandGroup(after: .sidebar) {
            Button {
                Task { @MainActor in
                    ChatWindowManager.shared.toggleSidebarInFocusedWindow()
                }
            } label: {
                Text(verbatim: AppShortcut.toggleSidebar.title)
            }
            .keyboardShortcut(shortcut(.toggleSidebar))

            Button {
                Task { @MainActor in ChatWindowManager.shared.toggleContextPanelInFocusedWindow() }
            } label: {
                Text(verbatim: AppShortcut.toggleContextPanel.title)
            }
            .keyboardShortcut(shortcut(.toggleContextPanel))

            Divider()

            ThemeMenuItems()
        }
    }

    // MARK: Chat Menu

    var chatMenuCommands: some Commands {
        CommandMenu(Text(verbatim: LCached("Chat"))) {
            Button {
                Task { @MainActor in ChatWindowManager.shared.stopGeneratingInFocusedWindow() }
            } label: {
                Text(verbatim: AppShortcut.stopGenerating.title)
            }
            .keyboardShortcut(shortcut(.stopGenerating))

            Button {
                Task { @MainActor in ChatWindowManager.shared.focusMessageFieldInFocusedWindow() }
            } label: {
                Text(verbatim: AppShortcut.focusMessageField.title)
            }
            .keyboardShortcut(shortcut(.focusMessageField))

            Divider()

            Button {
                Task { @MainActor in ChatWindowManager.shared.cycleAgentInFocusedWindow(offset: 1) }
            } label: {
                Text(verbatim: AppShortcut.nextAgent.title)
            }
            .keyboardShortcut(shortcut(.nextAgent))

            Button {
                Task { @MainActor in ChatWindowManager.shared.cycleAgentInFocusedWindow(offset: -1) }
            } label: {
                Text(verbatim: AppShortcut.previousAgent.title)
            }
            .keyboardShortcut(shortcut(.previousAgent))

            Divider()

            VADToggleMenuItem()
        }
    }

    // MARK: Window Menu

    var windowMenuCommands: some Commands {
        CommandGroup(after: .windowList) {
            Divider()
            Button {
                Task { @MainActor in ChatWindowManager.shared.selectAdjacentTabInFocusedWindow(offset: 1) }
            } label: {
                Text(verbatim: AppShortcut.showNextTab.title)
            }
            .keyboardShortcut(shortcut(.showNextTab))

            Button {
                Task { @MainActor in ChatWindowManager.shared.selectAdjacentTabInFocusedWindow(offset: -1) }
            } label: {
                Text(verbatim: AppShortcut.showPreviousTab.title)
            }
            .keyboardShortcut(shortcut(.showPreviousTab))

            Divider()
            Button {
                openManagementTab(.models)
            } label: {
                Text(verbatim: LCached("Models"))
            }
            Button {
                openManagementTab(.tools)
            } label: {
                Text(verbatim: LCached("Tools"))
            }
            Button {
                openManagementTab(.server)
            } label: {
                Text(verbatim: LCached("Server"))
            }
        }
    }

    // MARK: Help Menu

    var helpMenuCommands: some Commands {
        CommandGroup(replacing: .help) {
            Button {
                openURL("https://docs.osaurus.ai/")
            } label: {
                Text(verbatim: AppShortcut.help.title)
            }
            .keyboardShortcut(shortcut(.help))

            Button {
                Task { @MainActor in appDelegate.showKeyboardShortcuts() }
            } label: {
                Text(verbatim: AppShortcut.keyboardShortcuts.title)
            }
            .keyboardShortcut(shortcut(.keyboardShortcuts))

            Divider()

            Button {
                openURL("https://docs.osaurus.ai/")
            } label: {
                Text(verbatim: LCached("Documentation"))
            }

            // Intel: this fork's own issue tracker; upstream's Discord is
            // omitted.
            Button {
                openURL("https://github.com/reneezmp/osaurus-intel/issues/new/choose")
            } label: {
                Text(verbatim: LCached("Report an Issue…"))
            }

            Divider()

            Button {
                Task { @MainActor in appDelegate.showLessons() }
            } label: {
                Text(verbatim: LCached("Lessons…"))
            }

            Button {
                Task { @MainActor in ChatLayoutTour.shared.start() }
            } label: {
                Text(verbatim: LCached("Chat Layout Tour"))
            }

            // Seasonal (Dec 1 to Jan 2) and only for users with enough history.
            WrappedHelpMenuItem()

            Divider()

            Button {
                Task { @MainActor in
                    appDelegate.showAcknowledgements()
                }
            } label: {
                Text(verbatim: LCached("Acknowledgements…"))
            }
        }
    }
}

// MARK: - Submenus

private extension osaurusApp {

    var schedulesMenu: some View {
        Menu {
            ForEach(scheduleManager.schedules) { schedule in
                Button {
                    openManagementTab(.schedules)
                } label: {
                    Text(verbatim: schedule.name)
                }
            }

            if !scheduleManager.schedules.isEmpty {
                Divider()
            }

            Button {
                openManagementTab(.schedules)
            } label: {
                Text(verbatim: LCached("New Schedule…"))
            }

            Button {
                openManagementTab(.schedules)
            } label: {
                Text(verbatim: LCached("Manage Schedules…"))
            }
        } label: {
            Text(verbatim: LCached("Schedules"))
        }
    }

    var watchersMenu: some View {
        Menu {
            ForEach(watcherManager.watchers) { watcher in
                Button {
                    openManagementTab(.watchers)
                } label: {
                    Text(verbatim: watcher.name)
                }
            }

            if !watcherManager.watchers.isEmpty {
                Divider()
            }

            Button {
                openManagementTab(.watchers)
            } label: {
                Text(verbatim: LCached("New Watcher…"))
            }

            Button {
                openManagementTab(.watchers)
            } label: {
                Text(verbatim: LCached("Manage Watchers…"))
            }
        } label: {
            Text(verbatim: LCached("Watchers"))
        }
    }

    var agentsMenu: some View {
        Menu {
            AgentWindowMenuItems()

            Divider()

            Button {
                openManagementTab(.agents)
            } label: {
                Text(verbatim: LCached("Manage Agents…"))
            }
        } label: {
            Text(verbatim: LCached("Agents"))
        }
    }
}

/// Keep both agent lists current after creation, rename and deletion without
/// observing the manager from the App and rebuilding every command group
/// (upstream #3291).
private struct AgentWindowMenuItems: View {
    @ObservedObject private var agentManager = AgentManager.shared

    var body: some View {
        ForEach(agentManager.agents, id: \.id) { agent in
            Button {
                Task { @MainActor in
                    _ = ChatWindowManager.shared.createWindow(agentId: agent.id)
                }
            } label: {
                Text(verbatim: agent.displayName)
            }
        }
    }
}

// MARK: - VAD Menu Item

/// Chat-menu Voice Detection toggle.
///
/// Owns its own (narrow) state so VAD / speech-model changes only invalidate
/// this menu item instead of the whole App `Commands` tree. It intentionally
/// does NOT observe `VADService` (whose `audioLevel` publishes per audio
/// buffer while listening) or the full `SpeechModelManager` (whose
/// `downloadStates` publish on every download-progress tick).
private struct VADToggleMenuItem: View {
    @State private var isVADEnabled: Bool = VADConfigurationStore.load().vadModeEnabled
    @State private var hasSelectedModel: Bool = SpeechModelManager.shared.selectedModel != nil

    var body: some View {
        Button(label) {
            toggleVAD()
        }
        .keyboardShortcut(AppShortcut.toggleVoiceDetection.keys.keyboardShortcut)
        .disabled(!hasSelectedModel)
        .onReceive(
            NotificationCenter.default.publisher(for: .voiceConfigurationChanged)
                .receive(on: RunLoop.main)
        ) { _ in
            let enabled = VADConfigurationStore.load().vadModeEnabled
            if enabled != isVADEnabled { isVADEnabled = enabled }
        }
        .onReceive(
            SpeechModelManager.shared.$selectedModelId
                .removeDuplicates()
                .receive(on: RunLoop.main)
        ) { _ in
            let hasModel = SpeechModelManager.shared.selectedModel != nil
            if hasModel != hasSelectedModel { hasSelectedModel = hasModel }
        }
    }

    private var label: String {
        guard hasSelectedModel else { return LCached("Toggle Voice Detection") }
        return isVADEnabled
            ? LCached("Disable Voice Detection") : LCached("Enable Voice Detection")
    }

    private func toggleVAD() {
        Task { @MainActor in
            let vadService = VADService.shared
            var config = VADConfigurationStore.load()
            let newState = !config.vadModeEnabled
            config.vadModeEnabled = newState
            VADConfigurationStore.save(config)
            isVADEnabled = newState
            vadService.loadConfiguration()

            do {
                if newState {
                    try await vadService.start()
                } else {
                    await vadService.stop()
                }
            } catch {
                if newState {
                    config.vadModeEnabled = false
                    VADConfigurationStore.save(config)
                    isVADEnabled = false
                    vadService.loadConfiguration()
                }
            }
        }
    }
}

// MARK: - Theme Menu Items

/// View-menu Theme submenu + font zoom items.
///
/// Observes `ThemeManager` locally so theme changes only invalidate these
/// items rather than re-evaluating every App-level `Commands` builder.
private struct ThemeMenuItems: View {
    @ObservedObject private var themeManager = ThemeManager.shared

    var body: some View {
        Menu {
            appearanceButton(LCached("System"), mode: .system)
            appearanceButton(LCached("Light"), mode: .light)
            appearanceButton(LCached("Dark"), mode: .dark)

            Divider()

            ForEach(themeMenuThemeItems, id: \.metadata.id) { theme in
                Button {
                    if let mode = ThemeManager.appearanceMode(forBuiltInTheme: theme) {
                        themeManager.setAppearanceMode(mode, clearActiveTheme: true)
                    } else {
                        themeManager.applyCustomTheme(theme)
                    }
                } label: {
                    HStack {
                        Text(theme.metadata.name)
                        if isThemeMenuItemActive(theme) {
                            Spacer()
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            Button {
                Task { @MainActor in
                    AppDelegate.shared?.showManagementWindow(initialTab: .themes)
                }
            } label: {
                Text(verbatim: LCached("Manage Themes…"))
            }
        } label: {
            Text(verbatim: LCached("Theme"))
        }

        Divider()

        Button {
            themeManager.zoomFontIn()
        } label: {
            Text(verbatim: AppShortcut.zoomIn.title)
        }
        .keyboardShortcut(AppShortcut.zoomIn.keys.keyboardShortcut)
        .disabled(!themeManager.canZoomFontIn)

        Button {
            themeManager.zoomFontOut()
        } label: {
            Text(verbatim: AppShortcut.zoomOut.title)
        }
        .keyboardShortcut(AppShortcut.zoomOut.keys.keyboardShortcut)
        .disabled(!themeManager.canZoomFontOut)

        Button {
            themeManager.resetFontScale()
        } label: {
            Text(verbatim: AppShortcut.actualSize.title)
        }
        .keyboardShortcut(AppShortcut.actualSize.keys.keyboardShortcut)
        .disabled(themeManager.isDefaultFontScale)
    }

    private func appearanceButton(_ title: String, mode: AppearanceMode) -> some View {
        Button {
            themeManager.setAppearanceMode(mode, clearActiveTheme: true)
        } label: {
            HStack {
                Text(verbatim: title)
                if themeManager.activeCustomTheme == nil && themeManager.appearanceMode == mode {
                    Spacer()
                    Image(systemName: "checkmark")
                }
            }
        }
    }

    private func isThemeMenuItemActive(_ theme: CustomTheme) -> Bool {
        if let mode = ThemeManager.appearanceMode(forBuiltInTheme: theme) {
            return themeManager.activeCustomTheme == nil && themeManager.appearanceMode == mode
        }
        return themeManager.activeCustomTheme?.metadata.id == theme.metadata.id
    }

    private var themeMenuThemeItems: [CustomTheme] {
        CustomTheme.libraryOrder(themeManager.installedThemes)
            .filter { ThemeManager.appearanceMode(forBuiltInTheme: $0) == nil }
    }
}

// MARK: - Utilities

private extension osaurusApp {

    /// The menu binding for `command` under the current ⌘N setting.
    func shortcut(_ command: AppShortcut) -> KeyboardShortcut? {
        command.keyboardShortcut(cmdNStartsNewChat: cmdNStartsNewChatInCurrentWindow)
    }

    func openManagementTab(_ tab: ManagementTab?) {
        Task { @MainActor in
            AppDelegate.shared?.showManagementWindow(initialTab: tab)
        }
    }

    /// Opens `string` in its default handler app without blocking the main thread.
    ///
    /// `NSWorkspace.shared.open(_:)` waits on a LaunchServices mach reply until the
    /// handler (usually the browser) has launched; from a Help menu action that
    /// froze the UI for seconds on a cold launch (upstream #3419, Sentry
    /// APPLE-MACOS-3V1). Uses the shared `openAsync` helper.
    func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        Task {
            let opened = await NSWorkspace.shared.openAsync(url)
            if !opened {
                NSLog("[osaurus] Failed to open URL %@", url.absoluteString)
            }
        }
    }
}
