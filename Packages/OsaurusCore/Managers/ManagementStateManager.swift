//
//  ManagementStateManager.swift
//  osaurus
//
//  Manages the session state for the management interface.
//

import Foundation
import Combine

/// Prefill for the MCP provider add sheet, carried when another flow (the
/// API provider form detecting an MCP URL) hands the user off to
/// Tools > Connections.
public struct MCPProviderDraft: Equatable, Sendable {
    public let name: String
    public let url: String
    public let bearerToken: String?

    public init(name: String, url: String, bearerToken: String?) {
        self.name = name
        self.url = url
        self.bearerToken = bearerToken
    }
}

/// Deep-link payload for the Knowledge tab's "Add Collection" sheet.
public struct PendingKnowledgeCreateRequest: Equatable, Sendable {
    /// Prefill for the sheet's Name field (may be empty).
    public let prefillName: String
    /// Project to grant the created collection to, when the request came
    /// from a project page's Add Collection shortcut.
    public let grantProjectId: UUID?

    public init(prefillName: String, grantProjectId: UUID? = nil) {
        self.prefillName = prefillName
        self.grantProjectId = grantProjectId
    }
}

/// A parked setup wizard, by what it sets up (upstream #3172).
enum PendingSetupSubject {
    case agent(AgentSetupSubject)

    var tab: ManagementTab {
        switch self {
        case .agent: return .agents
        }
    }
}

/// Manages the session state for the management interface.
@MainActor
public final class ManagementStateManager: ObservableObject {
    public static let shared = ManagementStateManager()

    /// Persists the last selected tab within the current app session.
    @Published public var selectedTab: ManagementTab = .settings

    /// The agent whose detail page is open on the Agents tab (nil on the grid).
    /// A settings search replaces the tab with results, which tears the page
    /// down, so a landing on the agent's Advanced tab reads it from here
    /// (Rosy build 93, BU).
    @Published public var openAgentId: UUID?

    /// One-shot request to focus a specific sub-tab inside `VoiceView`.
    /// VoiceView observes this and resets it to nil after applying.
    @Published public var voiceSubTabRequest: String?

    /// One-shot request to focus a specific sub-tab inside `MemoryView`
    /// (raw value of `MemoryTab`, e.g. "settings"). `MemoryView` observes
    /// this and resets it to nil after applying.
    @Published public var memorySubTabRequest: String?

    /// One-shot request to focus a specific sub-tab inside `ImageGenerationView`
    /// (raw value of `ImageGenerationTab`, e.g. "Models"). `ImageGenerationView`
    /// observes this and resets it to nil after applying.
    @Published public var imageGenerationSubTabRequest: String?

    /// One-shot request to focus a specific sub-tab inside `ComputerUseSettingsView`
    /// (raw value of `ComputerUseTab`, e.g. "Models"). `ComputerUseSettingsView`
    /// observes this and resets it to nil after applying.
    @Published public var computerUseSubTabRequest: String?

    /// One-shot request to focus a specific sub-tab inside `PrivacyView`
    /// (raw value of `PrivacyTab`, e.g. "rules"). `PrivacyView` observes this
    /// and resets it to nil after applying.
    @Published public var privacySubTabRequest: String?

    /// One-shot request to open a specific section inside the Server → Settings
    /// pane (raw value of `ServerSettingsSection`). `ServerView` switches to its
    /// Settings tab and `ServerSettingsTabContent` scrolls to + glows it, then
    /// resets this to nil.
    @Published public var serverSectionRequest: String?

    /// One-shot request to open the detail page for a specific plugin id from a deeplink.
    /// `PluginsView` observes this and resets it to nil after applying.
    @Published public var pendingPluginDetailId: String?

    /// One-shot request to open the detail sheet for a specific model repo id
    /// on the Models tab — e.g. from a What's New announcement CTA.
    /// `ModelDownloadView` observes this and resets it to nil after applying.
    @Published public var pendingModelDetailId: String?

    /// One-shot request to open an agent's detail page on the Agents tab
    /// (upstream). `AgentsView` resets it to nil after applying. It lives here
    /// because the Settings window is reused: a value passed to its first view
    /// never reached a window that was already open.
    @Published public var pendingAgentDetailId: UUID?

    /// One-shot request to open the Create Agent sheet on the Agents tab,
    /// from the chat navigator's New Agent button. `AgentsView` observes
    /// this and resets it after applying. Upstream.
    @Published public var pendingCreateAgent: Bool = false

    /// One-shot request to pop the "Add Collection" sheet on the Knowledge
    /// tab — e.g. from the project page's Add Collection shortcut, so the
    /// user isn't dropped on the tab just to click the same button again.
    /// `KnowledgeView` observes this and resets it to nil after applying.
    @Published public var pendingKnowledgeCreate: PendingKnowledgeCreateRequest?

    /// One-shot request to open a specific collection's detail sheet on the
    /// Knowledge tab — e.g. from a project page's knowledge row chevron.
    /// `KnowledgeView` observes this and resets it to nil after applying.
    @Published public var pendingKnowledgeDetailId: UUID?

    /// One-shot request to open the detail page for a specific paired remote
    /// agent (`RemoteAgent.id`) — e.g. from the chat empty-state gear button.
    /// `AgentsView` observes this and resets it to nil after applying.
    @Published public var pendingRemoteAgentDetailId: UUID?

    /// One-shot request to reveal a project's shared memory — the namespace
    /// key (`project-<uuid>`). `MemoryView` observes this, switches to its
    /// Agents subtab, opens the project's context preview, and resets it to
    /// nil. Set from a project page's memory section "Open in Memory" button.
    @Published public var pendingMemoryProjectPreview: String?

    /// One-shot request to open the automation editor for one automation.
    /// `AutomationsView` observes this and resets it to nil after applying.
    /// Used by the Claude plugin import summary to deep-link to schedules that
    /// landed disabled because no cron expression was found.
    @Published public var pendingAutomationEditId: UUID?

    /// One-shot request to show one automation's details and history, from
    /// the agent page. `AutomationsView` resets it after applying.
    @Published public var pendingAutomationDetailId: UUID?

    /// One-shot request from the menu bar to leave the details for the list.
    @Published public var pendingAutomationList = false

    /// One-shot request from the menu bar to start a new automation.
    @Published public var pendingNewAutomation = false

    /// One-shot request to focus a specific sub-tab inside `ToolsManagerView`
    /// (`All`, `Connections`, or `Custom`; legacy `Available`/`Remote`/
    /// `Sandbox` values are still accepted). Used by the Claude plugin import
    /// summary to deep-link to the Connections tab after installing OAuth or
    /// bearer-token providers that need finishing touches.
    @Published public var pendingToolsSubTab: String?

    /// One-shot request to open the editor for a specific MCP provider id.
    /// `ProvidersView` observes this and resets it to nil after applying.
    /// Used by the Claude plugin import summary to land the user on the
    /// exact provider whose env vars or OAuth still need attention.
    @Published public var pendingMCPProviderEditId: UUID?

    /// One-shot request to open the MCP provider add sheet prefilled with a
    /// draft — used when the API provider connect test detects that the
    /// pasted URL is actually an MCP server and redirects the user to
    /// Tools > Connections. `ProvidersView` observes this and resets it to
    /// nil after presenting the sheet. The token only lives in memory here;
    /// it reaches the Keychain when the user saves the provider.
    @Published public var pendingMCPProviderDraft: MCPProviderDraft?

    /// One-shot request to install a theme by content hash from a deeplink
    /// (`osaurus://themes-install?hash=<sha256>`). `ThemesView` observes
    /// this and resets it to nil after presenting the import sheet.
    @Published public var pendingThemeInstallHash: String?

    /// One-shot request to open the Set Up Agent wizard for a saved agent,
    /// e.g. from the first-open checklist alert in chat. `AgentsView`
    /// observes this and resets it to nil after presenting (upstream #3172).
    @Published public var pendingAgentSetupId: UUID?

    /// A setup wizard that stepped aside so the user could visit another
    /// tab (adding a tool, say). Carries the unsaved draft with it, so
    /// nothing the user has filled in is lost. `AgentsView` reopens the
    /// wizard from this and resets it to nil.
    @Published var pendingSetupSubject: PendingSetupSubject?

    private init() {}
}
