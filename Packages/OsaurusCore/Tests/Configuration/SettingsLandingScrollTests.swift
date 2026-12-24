//
//  SettingsLandingScrollTests.swift
//  osaurusTests
//
//  Settings-search landing must scroll to the control (Rosy build 92, BO and
//  BJ: "Delete Agent" and "Max Steps per Run" glowed or opened but never
//  scrolled). Three causes: the page compared the pending id with a @State
//  copy of the rendered anchors that the same preference callback had just
//  assigned (still empty), and the Computer Use / Browser Use pages had no
//  ScrollViewReader at all.
//

import Foundation
import Testing

@testable import OsaurusCore

struct SettingsLandingScrollTests {
    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func source(_ relative: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test func targetNeedsARenderedAnchor() {
        #expect(SettingsLandingScroll.target(pending: "agents.delete", rendered: ["agents.delete"]) == "agents.delete")
        #expect(SettingsLandingScroll.target(pending: "agents.delete", rendered: []) == nil)
        #expect(SettingsLandingScroll.target(pending: "browser.maxSteps", rendered: ["agents.delete"]) == nil)
        #expect(SettingsLandingScroll.target(pending: nil, rendered: ["agents.delete"]) == nil)
    }

    /// Pages whose search entries sit below the fold scroll through the shared modifier.
    @Test func everyScrollingSettingsPageHasALandingScroll() throws {
        for file in [
            "Views/Settings/BrowserSettingsView.swift",
            "Views/Settings/ComputerUseSettingsView.swift",
            "Views/Settings/Shared/SettingsKit.swift",
        ] {
            let text = try Self.source(file)
            #expect(text.contains("ScrollViewReader"), "\(file)")
            #expect(text.contains(".settingsLandingScroll(proxy: proxy)"), "\(file)")
        }
        // Max Steps are real anchors with index entries.
        #expect(SettingsSearchIndex.entries.contains { $0.id == "computerUse.maxSteps" })
        #expect(SettingsSearchIndex.entries.contains { $0.id == "browser.maxSteps" })
    }

    /// The agent's Advanced tab passes the callback's own anchors, never the
    /// stale @State copy.
    @Test func agentAdvancedTabScrollsWithTheCallbackAnchors() throws {
        let text = try Self.source("Views/Agent/AgentsView.swift")
        #expect(text.contains("scrollToLanding(settingsLandingPending, anchors: anchors, proxy: proxy)"))
        #expect(!text.contains("guard let id, landingAnchors.contains(id)"))
        #expect(AgentAdvancedSettingsLanding.matches("agents.delete"))
    }

    // MARK: Build 93 BU: landing on the open agent, scroll retries

    @Test func landingTargetsTheOpenAgentElseTheFirst() {
        let first = Agent(name: "First")
        let second = Agent(name: "Second")
        let list = [first, second]
        #expect(AgentAdvancedSettingsLanding.targetAgent(openAgentId: second.id, customAgents: list)?.id == second.id)
        #expect(AgentAdvancedSettingsLanding.targetAgent(openAgentId: nil, customAgents: list)?.id == first.id)
        // A deleted or built-in (not in the custom list) agent falls back to the first.
        #expect(AgentAdvancedSettingsLanding.targetAgent(openAgentId: UUID(), customAgents: list)?.id == first.id)
        #expect(AgentAdvancedSettingsLanding.targetAgent(openAgentId: nil, customAgents: []) == nil)
    }

    @Test func agentLandingRetriesAfterTheSlideInAndRemembersTheOpenAgent() throws {
        #expect(SettingsLandingScroll.retryDelays.count >= 3)
        #expect(SettingsLandingScroll.retryDelays.last ?? 0 > 0.6)
        let text = try Self.source("Views/Agent/AgentsView.swift")
        #expect(text.contains("SettingsLandingScroll.retryDelays"))
        #expect(text.contains("ManagementStateManager.shared.openAgentId = id"))
        #expect(text.contains("openAgentId: ManagementStateManager.shared.openAgentId"))
    }

    /// CI (Rosy builds 93/94): the Advanced tab's anchors must reveal themselves
    /// from their own onAppear through a closure installed INSIDE the page's
    /// ScrollViewReader, next to the content that holds the anchors.
    @Test func agentAdvancedAnchorsRevealThroughTheProxiedScrollView() throws {
        let agents = try Self.source("Views/Agent/AgentsView.swift")
        let reader = try #require(agents.range(of: "ScrollViewReader { proxy in\n                ScrollView {\n                    VStack(alignment: .leading, spacing: 16) {\n                        scrollableTabContent"))
        let tail = String(agents[reader.lowerBound...].prefix(1200))
        #expect(tail.contains("\\.settingsLandingReveal"))
        #expect(tail.contains("revealLanding(id, proxy: proxy)"))
        // The Advanced tab (with the Danger Zone) is rendered by that content.
        #expect(agents.contains("dangerZoneSection\n    }"))
        #expect(agents.contains("anchorId: \"agents.delete\""))

        let coordinator = try Self.source("Views/Management/SettingsHighlightCoordinator.swift")
        #expect(coordinator.contains(".onAppear { if isPending { land() } }"))
        #expect(coordinator.contains("reveal?(anchorId)"))
        #expect(coordinator.contains("coordinator.pending == anchorId"))
        // The anchor registered by the destructive row is the shared modifier.
        let kit = try Self.source("Views/Settings/Shared/SettingsKit.swift")
        #expect(kit.contains(".settingsLandingAnchor(anchorId)"))
    }
}
