//
//  LessonHost.swift
//  osaurus
//
//  Everything a lesson does to the app goes through `LessonHost`: reading
//  where the person is, taking them somewhere, filling an empty field,
//  switching the model when they ask, and holding a highlight. The live
//  host works on the window the person is in; tests use a fake.
//
//  Intel port of upstream #3650 / #3668 / #3671 (batch 2). Upstream's
//  `LiveLessonHost` reads the 1.x stores (workflows, spaces, widgets,
//  EventManager, AgentCreatorController). Intel's `IntelLessonHost` reads
//  its own: chat sessions, the focused window's model picker and Effort
//  choice, custom agents, Schedules, and macOS permissions. Not ported:
//  `openSupport` (Intel has no in-app report form) and the 1.x
//  destinations (Home, Spaces, Workflows, new agent, Tools, Permissions,
//  Privacy).
//

import AppKit
import Foundation

@MainActor
protocol LessonHost: AnyObject {
    func snapshot() -> LessonSnapshot
    func go(_ destination: LessonDestination)
    /// Puts `text` in `field` when it is empty. Never sends.
    @discardableResult func offerText(_ text: String, in field: LessonField) -> Bool
    /// The model `choice` would pick, to name it on the offer's button.
    func modelName(_ choice: LessonModelChoice) -> String?
    /// Selects `choice` where the person is. Only called from a button.
    @discardableResult func selectModel(_ choice: LessonModelChoice) -> Bool
    /// Holds the highlight on `anchor` until the next call; nil lets it go.
    func highlight(_ anchor: String?)
    /// Scrolls the held anchor into view again and pulses its ring.
    func revealHighlight()
    /// Shows the Lessons window. `activate` makes it the window the person
    /// types in; otherwise it only comes in front of the main window.
    func presentWindow(activate: Bool)
    func closeWindow()
    /// The Lessons window is on screen with nothing of the app covering it.
    var isWindowInFront: Bool { get }
    /// Brings the main window forward, for Show Me on a step that stays
    /// where the person already is.
    func focusMainWindow()
    /// Opens the model picker in the message box, or says why the model
    /// can't change. Leaves an open picker open.
    func openModelPicker()
}

extension Notification.Name {
    /// Posted by Show Me to open the model picker in the window whose id
    /// is the notification's object.
    static let lessonOpenModelPicker = Notification.Name("lessonOpenModelPicker")
}

/// The Lessons window, as the host drives it. The window itself (batch 3)
/// conforms and sets `IntelLessonHost.windowPresenter`; until then the
/// host's window calls do nothing.
@MainActor
protocol LessonWindowPresenting: AnyObject {
    func present(activate: Bool)
    func close()
    var isInFront: Bool { get }
    /// Scrolls the held anchor into view and pulses its ring.
    func revealHighlight()
}

// MARK: - Sources

/// What the Intel host reads and does, as closures, so a test can stand in
/// for the app. `live` is the real wiring.
@MainActor
struct IntelLessonHostSources {
    /// The chat session the person is looking at: the focused window's
    /// active tab.
    var activeSession: () -> ChatSession?
    /// Saved chats (`ChatSessionsManager`).
    var chatCount: () -> Int
    /// Agents the person made, not the built-in ones.
    var customAgentCount: () -> Int
    /// Schedules the person made (`ScheduleManager`).
    var scheduleCount: () -> Int
    var grantedPermissions: () -> Set<SystemPermission>
    /// The tab shown by the Settings window while it is the key window;
    /// nil when the person is in a chat window.
    var managementTab: () -> ManagementTab?
    /// Whether the agent runs in a harness, which owns reasoning itself.
    var harnessActive: (UUID) -> Bool

    static let live = IntelLessonHostSources(
        activeSession: { IntelLessonHost.focusedWindowState()?.session },
        chatCount: { ChatSessionsManager.shared.sessions.count },
        customAgentCount: { AgentManager.shared.agents.filter { !$0.isBuiltIn }.count },
        scheduleCount: { ScheduleManager.shared.schedules.count },
        grantedPermissions: {
            Set(SystemPermissionService.shared.permissionStates.compactMap { $0.value ? $0.key : nil })
        },
        managementTab: {
            AppDelegate.shared?.isManagementWindowKey == true ? ManagementStateManager.shared.selectedTab : nil
        },
        harnessActive: { AgentManager.shared.effectiveHarness(for: $0) != nil }
    )
}

/// Where a destination goes, as closures for the same reason.
@MainActor
struct IntelLessonNavigation {
    var openChat: () -> Void
    var newChat: () -> Void
    var openSettings: (ManagementTab) -> Void
    /// The window id the model picker should open in.
    var chatWindowId: () -> UUID?

    static let live = IntelLessonNavigation(
        openChat: { IntelLessonHost.showChatWindow() },
        newChat: {
            let manager = ChatWindowManager.shared
            if !manager.startNewChatInLastFocusedWindow() {
                _ = manager.createWindow(agentId: nil, focusesRememberedChat: false)
            }
        },
        openSettings: { AppDelegate.shared?.showManagementWindow(initialTab: $0) },
        chatWindowId: { IntelLessonHost.focusedWindowState()?.windowId }
    )
}

// MARK: - Intel host

@MainActor
final class IntelLessonHost: LessonHost {
    private let sources: IntelLessonHostSources
    private let navigation: IntelLessonNavigation
    private var heldAnchor: String?
    private let coordinator: SettingsHighlightCoordinator

    /// The Lessons window (batch 3). Nil until the window exists.
    weak var windowPresenter: LessonWindowPresenting?

    init(
        sources: IntelLessonHostSources = .live,
        navigation: IntelLessonNavigation = .live,
        coordinator: SettingsHighlightCoordinator = .shared
    ) {
        self.sources = sources
        self.navigation = navigation
        self.coordinator = coordinator
    }

    // MARK: Reading

    func snapshot() -> LessonSnapshot {
        var snapshot = LessonSnapshot()
        snapshot.surface = Self.surface(for: sources.managementTab())
        if let session = sources.activeSession() {
            snapshot.fields[.chatInput] = session.unsentComposerText
            snapshot.model = Self.model(selected: session.selectedModel, items: session.pickerItems)
            if let model = snapshot.model?.id {
                snapshot.model?.kinds.formUnion(
                    Self.effortKinds(model: model, in: session, harnessActive: sources.harnessActive))
            }
            snapshot.counts[.localModels] = session.pickerItems.filter {
                guard case .local = $0.source else { return false }
                return $0.isLikelyChatCapable
            }.count
        }
        snapshot.grantedPermissions = sources.grantedPermissions()
        snapshot.counts[.chats] = sources.chatCount()
        snapshot.counts[.customAgents] = sources.customAgentCount()
        snapshot.counts[.automations] = sources.scheduleCount()
        return snapshot
    }

    /// Where the person is: a Settings tab while that window is in front,
    /// else a chat. Intel's Settings window is separate from the chat
    /// windows, so there is no main-window surface to read.
    static func surface(for tab: ManagementTab?) -> LessonSurface {
        guard let tab else { return .chat }
        switch tab {
        case .agents, .orchestrator, .agentRuntimes: return .agents
        case .models, .providers, .modelDefaults: return .models
        case .schedules: return .schedules
        default: return .settings
        }
    }

    static func model(selected: String?, items: [ModelPickerItem]) -> LessonSnapshot.Model? {
        guard let selected, !selected.isEmpty else { return nil }
        guard let item = items.first(where: { $0.id == selected }) else {
            return LessonSnapshot.Model(id: selected, displayName: selected, kinds: [])
        }
        return LessonSnapshot.Model(
            id: item.id, displayName: item.displayName, kinds: LessonModelReading.kinds(of: item))
    }

    /// What the model picker's Effort section offers for `model` and the
    /// level the next message goes with: the chat's own choice over the
    /// agent's, the same layering the composer and the send path use.
    static func effortKinds(
        model: String, in session: ChatSession, harnessActive: (UUID) -> Bool
    ) -> Set<LessonModelKind> {
        let agentId = session.agentId ?? Agent.defaultId
        guard !harnessActive(agentId) else { return [] }
        let settings = session.effectiveGenerationSettings(for: agentId, model: model)
        return effortKinds(model: model, activeModelOptions: session.activeModelOptions, agentSettings: settings)
    }

    static func effortKinds(
        model: String, activeModelOptions: [String: ModelOptionValue], agentSettings: AgentGenerationSettings?
    ) -> Set<LessonModelKind> {
        let options = ChatTurnGenerationControls.capture(
            activeModelOptions: ChatTurnGenerationControls.modelOptions(activeModelOptions, shadowedBy: agentSettings),
            agentSettings: agentSettings
        ).reasoningOptions(for: model)
        return LessonModelReading.effortKinds(
            levels: effortLevels(model: model),
            hasThinking: ModelProfileRegistry.profile(for: model)?.thinkingOption != nil,
            effort: ModelProfileRegistry.effectiveReasoningEffort(for: model, values: options)
        )
    }

    /// The ids the Effort section lists: the provider catalog first, then
    /// the static profile's segmented `reasoningEffort` option.
    static func effortLevels(model: String) -> [String]? {
        if let capabilities = ModelProfileRegistry.reasoningCapabilities(for: model), !capabilities.isEmpty {
            return capabilities.levels.map(\.id)
        }
        guard let option = ModelProfileRegistry.options(for: model).first(where: { $0.id == "reasoningEffort" }),
            case .segmented(let segments) = option.kind
        else { return nil }
        return segments.map(\.id)
    }

    // MARK: Destinations

    /// The Settings tab a destination opens, nil for the chat ones.
    /// `models` is Cloud Models on Intel: the Local Models tab is not
    /// available on this build.
    static func managementTab(for destination: LessonDestination) -> ManagementTab? {
        switch destination {
        case .chat, .newChat: return nil
        case .agents: return .agents
        case .models: return .providers
        case .automations: return .schedules
        }
    }

    func go(_ destination: LessonDestination) {
        switch destination {
        case .chat: navigation.openChat()
        case .newChat: navigation.newChat()
        case .agents, .models, .automations:
            if let tab = Self.managementTab(for: destination) { navigation.openSettings(tab) }
        }
    }

    // MARK: Filling and choosing

    @discardableResult
    func offerText(_ text: String, in field: LessonField) -> Bool {
        switch field {
        case .chatInput: return sources.activeSession()?.offerComposerText(text) ?? false
        }
    }

    func modelName(_ choice: LessonModelChoice) -> String? {
        guard let session = sources.activeSession() else { return nil }
        return Self.pick(choice, in: session.pickerItems)?.displayName
    }

    @discardableResult
    func selectModel(_ choice: LessonModelChoice) -> Bool {
        guard let session = sources.activeSession(), let item = Self.pick(choice, in: session.pickerItems) else {
            return false
        }
        session.selectedModel = item.id
        return true
    }

    static func pick(_ choice: LessonModelChoice, in items: [ModelPickerItem]) -> ModelPickerItem? {
        func osaurusCloud(_ items: [ModelPickerItem]) -> ModelPickerItem? {
            items.first {
                guard case .remote(_, let providerId) = $0.source else { return false }
                return providerId == RemoteProviderManager.osaurusRouterProviderId && $0.isLikelyChatCapable
            }
        }
        func hasLevels(_ item: ModelPickerItem) -> Bool {
            LessonModelReading.effortKinds(levels: effortLevels(model: item.id), hasThinking: false, effort: nil)
                .contains(.effortLevels)
        }
        switch choice {
        case .largestLocal: return LessonModelReading.largestLocal(in: items)
        case .osaurusCloud: return osaurusCloud(items)
        case .effortModel:
            let local = items.filter {
                guard case .local = $0.source else { return false }
                return $0.isLikelyChatCapable && hasLevels($0)
            }
            if let largest = LessonModelReading.largestLocal(in: local) { return largest }
            return osaurusCloud(items).flatMap { hasLevels($0) ? $0 : nil }
        }
    }

    // MARK: Highlight and windows

    func highlight(_ anchor: String?) {
        guard anchor != heldAnchor else { return }
        if heldAnchor != nil { coordinator.release(heldAnchor) }
        heldAnchor = anchor
        if let anchor { coordinator.hold(anchor) }
    }

    func revealHighlight() {
        guard let heldAnchor else { return }
        coordinator.hold(heldAnchor)
        windowPresenter?.revealHighlight()
    }

    func presentWindow(activate: Bool) { windowPresenter?.present(activate: activate) }

    func closeWindow() { windowPresenter?.close() }

    var isWindowInFront: Bool { windowPresenter?.isInFront ?? false }

    func focusMainWindow() {
        // A target inside Settings: bring that window forward, not the chat one.
        if let heldAnchor, let raw = LessonAnchors.settingsTab[heldAnchor],
            let tab = ManagementTab(rawValue: raw)
        {
            navigation.openSettings(tab)
        } else {
            navigation.openChat()
        }
    }

    func openModelPicker() {
        guard let windowId = navigation.chatWindowId() else { return }
        NotificationCenter.default.post(name: .lessonOpenModelPicker, object: windowId)
    }

    // MARK: Live window lookup

    /// The chat window the person last used, else any.
    static func focusedWindowState() -> ChatWindowState? {
        let manager = ChatWindowManager.shared
        if let id = manager.lastFocusedWindowId, let state = manager.windowState(id: id) { return state }
        return manager.windows.keys.compactMap { manager.windowState(id: $0) }.first
    }

    /// Brings the chat window forward, opening one when there is none.
    static func showChatWindow() {
        let manager = ChatWindowManager.shared
        if let state = focusedWindowState() {
            manager.showWindow(id: state.windowId)
        } else {
            _ = manager.createWindowRestoringLastChat()
        }
    }
}

extension ChatSession {
    /// Puts `text` in an empty composer without sending it. Returns false,
    /// changing nothing, when the person has already typed something.
    /// Upstream's version also bumps `composerGeneration`; Intel's composer
    /// follows `input` through its binding (the quick-action path).
    @discardableResult
    func offerComposerText(_ text: String) -> Bool {
        guard unsentComposerText.isEmpty, !text.isEmpty else { return false }
        input = text
        return true
    }
}
