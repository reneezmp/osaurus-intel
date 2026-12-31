//
//  ManagementTab.swift
//  osaurus
//
//  Defines all available tabs in the management sidebar.
//

import Foundation
import SwiftUI

// MARK: - Management Section

/// Labeled groups the sidebar renders tabs under, in display order.
///
/// Mirrors upstream's section order and tab order wherever this fork has the
/// corresponding surface. Hardware-bound tabs stay together in a trailing
/// unavailable section instead of appearing active in their upstream homes.
public enum ManagementSection: String, CaseIterable, Identifiable, Sendable {
    case general
    case models
    case agents
    case capabilities
    case automation
    case unavailable
    case developerTools

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: LCached("General")
        case .models: LCached("Models")
        case .agents: LCached("Agents")
        case .capabilities: LCached("Capabilities")
        case .automation: LCached("Automation")
        case .unavailable: LCached("Not Available on This Mac")
        case .developerTools: LCached("Developer Tools")
        }
    }

    /// Tabs belonging to this section, in display order.
    public var tabs: [ManagementTab] {
        switch self {
        // Voice sits after Settings as upstream orders it (available on Intel
        // since the Apple Speech port).
        // Upstream #2950: Conversation follows General; Storage folded into
        // General → Advanced → Data & Storage (the `.storage` case stays for
        // deep links and routes to General).
        // `.connect` (Mobile) sits after Credits as upstream orders it
        // (`W-identity-mobile`, 2026-11-02).
        // Approvals leads (`W-attention-center`): everything waiting on the user.
        case .general: [
            .approvals, .settings, .chat, .voice, .themes, .credits, .connect, .keys, .identity, .permissions,
            .privacy,
        ]
        // Upstream 1.x lists Model Defaults under Models, after Providers
        // (`W-model-defaults-page`).
        case .models: [.providers, .modelDefaults]
        case .agents: [.orchestrator, .agents, .agentRuntimes]
        case .capabilities: [.search, .knowledge, .projects, .memory, .tools, .skills, .commands, .plugins]
        case .automation: [.automations, .computerUse, .browser]
        case .unavailable: [.models]
        case .developerTools: [.tasks, .server, .sandbox, .insights]
        }
    }
}

/// Defines all available tabs in the management sidebar.
public enum ManagementTab: String, CaseIterable, Identifiable, Sendable {
    /// Upstream 1.x "Inbox" / "Needs You": everything waiting on the user in
    /// one list (`W-attention-center`).
    case approvals
    /// Upstream 1.x Tasks page: the background-run queue (`W-task-queue`).
    case tasks
    case models
    case providers
    /// Upstream 1.x: every "which model is used for X" choice on one page.
    case modelDefaults
    case credits
    /// Upstream's "Mobile" tab: pair the Osaurus iPhone app
    /// (`W-identity-mobile`).
    case connect
    case agents
    /// Upstream #3175: Settings > Agent Runtimes (`W-harness-runtimes` stage 5).
    case agentRuntimes
    case orchestrator
    case plugins
    case sandbox
    case tools
    case search
    case skills
    case commands
    case knowledge
    /// Upstream's Settings > Projects.
    case projects
    case memory
    case automations
    case voice
    case themes
    case insights
    case server
    case permissions
    case identity
    case storage
    /// Upstream's Privacy tab (`W-privacy-filter` stage 4): the redaction filter.
    case privacy
    case settings
    /// Upstream 1.x Keys page, Intel slice 1 (`W-keys-credentials`): a view
    /// over the existing key stores, nothing migrated.
    case keys
    /// Upstream #2950 "Conversation": how chats look and behave.
    case chat
    /// Upstream's Browser Use settings (`W-browser-use`).
    case browser
    /// Upstream's Computer Use settings (`W-computer-use` stage 5).
    case computerUse

    public var id: String { rawValue }

    /// A tab from an `osaurus://settings?tab=` link (upstream), including the
    /// renamed id upstream still accepts that Intel has a screen for.
    public static func resolved(from rawValue: String) -> ManagementTab? {
        switch rawValue {
        case "dashboard": .credits
        case "needsYou", "needs-you", "inbox": .approvals
        case "defaults", "model-defaults": .modelDefaults
        case "runtimes", "agent-runtimes", "harnesses": .agentRuntimes
        // The pages Automations replaced, for old links and plugins.
        case "schedules", "watchers", "events": .automations
        default: ManagementTab(rawValue: rawValue)
        }
    }

    public var icon: String {
        switch self {
        case .approvals: "tray.full.fill"
        case .tasks: "list.bullet.rectangle"
        case .models: "cube.box.fill"
        case .providers: "cloud.fill"
        case .modelDefaults: "slider.horizontal.3"
        case .credits: "creditcard.fill"
        case .connect: "iphone.radiowaves.left.and.right"
        case .agents: "person.2.fill"
        case .agentRuntimes: "terminal.fill"
        case .orchestrator: "point.3.connected.trianglepath.dotted"
        case .plugins: "puzzlepiece.extension.fill"
        case .sandbox: "shippingbox.fill"
        case .tools: "wrench.and.screwdriver.fill"
        case .search: "globe"
        case .skills: "sparkles"
        case .commands: "command"
        case .knowledge: "books.vertical.fill"
        case .projects: "folder.fill"
        case .memory: "brain.head.profile"  // the `.fill` variant is macOS 14+; renders blank on Ventura
        case .automations: "bolt.fill"
        case .voice: "waveform"
        case .themes: "paintpalette.fill"
        case .insights: "chart.bar.doc.horizontal"
        case .server: "server.rack"
        case .permissions: "lock.shield.fill"
        case .identity: "person.badge.key.fill"
        case .storage: "externaldrive.fill.badge.checkmark"
        case .privacy: "hand.raised.fill"
        case .settings: "gearshape.fill"
        case .keys: "key.fill"
        case .chat: "text.bubble.fill"
        case .browser: "globe"
        case .computerUse: "cursorarrow.rays"
        }
    }

    public var label: String {
        switch self {
        case .approvals: LCached("Approvals")
        case .tasks: LCached("Tasks")
        case .models: LCached("Local Models")
        case .providers: LCached("Cloud Models")
        case .modelDefaults: LCached("Model Defaults")
        case .credits: LCached("Credits")
        case .connect: LCached("Mobile")
        case .agents: LCached("Agents")
        case .agentRuntimes: LCached("Runtimes")
        case .orchestrator: LCached("Orchestrator")
        case .plugins: LCached("Plugins")
        case .sandbox: LCached("Sandbox")
        case .tools: LCached("Tools & MCP")
        case .search: LCached("Web Search")
        case .skills: LCached("Skills")
        case .commands: LCached("Commands")
        case .knowledge: LCached("Knowledge")
        case .projects: LCached("Projects")
        case .memory: LCached("Memory")
        case .automations: LCached("Automations")
        case .voice: LCached("Voice")
        case .themes: LCached("Themes")
        case .insights: LCached("Insights")
        case .server: LCached("Server")
        case .permissions: LCached("Permissions")
        case .identity: LCached("Identity")
        case .storage: LCached("Storage")
        case .privacy: LCached("Privacy")
        case .settings: LCached("General")
        case .keys: LCached("Keys")
        case .chat: LCached("Conversation")
        case .browser: LCached("Browser Use")
        case .computerUse: LCached("Computer Use")
        }
    }

    /// Creates a sidebar item for this tab with an optional badge count and highlight state.
    func sidebarItem(badge: Int? = nil, badgeHighlight: Bool = false) -> SidebarItemData {
        SidebarItemData(
            id: rawValue,
            icon: icon,
            label: label,
            badge: badge,
            badgeHighlight: badgeHighlight
        )
    }

    /// Whether the tab's underlying subsystem is functional on Intel.
    ///
    /// On the Intel fork, the tabs whose upstream backing stack is not
    /// compiled stay visibly disabled in the sidebar. MLX local inference
    /// needs Apple Silicon (the sandbox runs under `sandbox-exec` here). It uses
    /// `SidebarItemData.isDisabled` + a `.help()` tooltip, so users see what
    /// is not available; clicking is a no-op.
    ///
    /// `.voice` is available since 2026-09-29: Apple Speech and the macOS
    /// system voices stand in for upstream's FluidAudio engines
    /// (docs/VOICE_INTEL.md).
    ///
    /// M13 (Group C, Renée 2026-06-03): `.insights` and the automations are
    /// available. `InsightsService` is Foundation+Combine only; the automation
    /// engine (EventManager and its sources) is pure Foundation/Combine/SQLite
    /// and runs agents headless through the cloud pipeline. `.memory` is
    /// available on Intel too — backed by the pure-Swift/cloud embedder +
    /// SQLCipher store (no MLX/VecturaKit).
    ///
    /// Note this deliberately has **no architecture check**, and that is
    /// correct: `Package.swift` defines `OSAURUS_INTEL` for every build of this
    /// fork, so an arm64 build of *this* codebase still amputates MLX and must
    /// still disable that tab. The property name refers
    /// to the fork, not the CPU. Upstream's tree has no equivalent property at
    /// all — there, every tab is simply available.
    public var isAvailableOnIntel: Bool {
        switch self {
        case .models:
            return false
        case .insights, .automations:
            return true
        default:
            return true
        }
    }
}
