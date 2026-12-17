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
}
