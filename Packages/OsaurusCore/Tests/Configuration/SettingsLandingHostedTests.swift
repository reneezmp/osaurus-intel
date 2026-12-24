//
//  SettingsLandingHostedTests.swift
//  osaurusTests
//
//  CO (Rosy build 95): settings search "Delete Agent" opened the agent's
//  Advanced tab but the page never moved. Three earlier fixes only had logic
//  tests. These host the real Settings view in an offscreen window (never
//  ordered in) and read the real scroll view's offset.
//
//  Two causes: a row inside `SettingsGroup` (split by `_VariadicView`) hid
//  its `.id` from `ScrollViewReader`, and the landing expired 3.2 s after the
//  request even if the page had not appeared yet (a slow Mac).
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

/// The Settings window's content, hosted offscreen.
@MainActor
final class HostedSettings {
    let window: NSWindow
    let host: NSHostingView<AnyView>

    init() {
        _ = NSApplication.shared
        let root = ManagementView(initialTab: .settings).environmentObject(UpdaterViewModel())
        host = NSHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        window = OffscreenKeyWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 1100, height: 620),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func pump(_ seconds: Double) async {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(nanoseconds: 20_000_000)
        } while Date() < end
    }

    /// Polls until `condition` holds or the deadline passes.
    @discardableResult
    func wait(_ seconds: Double = 6, until condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > end { return false }
            await pump(0.05)
        }
        return true
    }

    /// The content pane's page scroll view (right of the sidebar, page sized).
    var page: NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(host)
        return found.last {
            let frame = $0.convert($0.bounds, to: nil)
            return frame.minX > 200 && frame.height > 300
        }
    }

    var offset: CGFloat { page?.contentView.bounds.origin.y ?? -1 }
    var maxOffset: CGFloat {
        guard let page else { return -1 }
        return (page.documentView?.frame.height ?? 0) - page.contentView.bounds.height
    }

    /// The sequence `ManagementView.handleResultSelected` runs.
    func choose(_ id: String, on tab: ManagementTab) {
        ManagementStateManager.shared.selectedTab = tab
        DispatchQueue.main.async { SettingsHighlightCoordinator.shared.request(id) }
    }
}

/// With the display asleep SwiftUI never performs `scrollTo` (even on pages
/// known to work), so the scrolling tests can only run with it awake.
private let displayAwake: @Sendable () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) == 0 }

/// A borderless window that can take keyboard focus without being shown.
final class OffscreenKeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@Suite(.serialized)
@MainActor
struct SettingsLandingHostedTests {
    /// Two custom agents, the second (not first in the list) already open.
    private func withSettings(_ body: @MainActor (HostedSettings) async throws -> Void) async throws {
        let first = Agent(name: "Landing First")
        let second = Agent(name: "Landing Second")
        AgentManager.shared.add(first)
        AgentManager.shared.add(second)
        let settings = HostedSettings()
        let previousTab = ManagementStateManager.shared.selectedTab
        await settings.pump(0.5)
        ManagementStateManager.shared.openAgentId = second.id
        do {
            try await body(settings)
        } catch {
            Issue.record(error)
        }
        SettingsHighlightCoordinator.shared.cancel()
        settings.close()
        ManagementStateManager.shared.selectedTab = previousTab
        ManagementStateManager.shared.openAgentId = nil
        _ = await AgentManager.shared.delete(id: first.id)
        _ = await AgentManager.shared.delete(id: second.id)
    }

    @Test(.enabled(if: displayAwake()), arguments: ["agents.delete", "agents.deleteData"])
    func dangerZoneLandingScrollsTheAgentPage(id: String) async throws {
        try await withSettings { settings in
            settings.choose(id, on: .agents)
            // The Danger Zone is the last section: landing on it means the end.
            await settings.wait { settings.maxOffset > 100 && settings.offset > settings.maxOffset - 60 }
            #expect(settings.maxOffset > 100)
            #expect(settings.offset > settings.maxOffset - 60, "offset \(settings.offset) of \(settings.maxOffset)")
            #expect(SettingsHighlightCoordinator.shared.pending == id, "the row still glows on arrival")
        }
    }

    @Test(.enabled(if: displayAwake())) func generationOverridesLandingScrollsTheAgentPage() async throws {
        try await withSettings { settings in
            settings.choose("agents.generation.overrides", on: .agents)
            await settings.wait { settings.offset > 200 }
            #expect(settings.offset > 200, "offset \(settings.offset)")
        }
    }

    /// A slow Mac: the page appears more than 3.2 s after the request.
    @Test(.enabled(if: displayAwake())) func landingSurvivesAPageThatAppearsLate() async throws {
        try await withSettings { settings in
            SettingsHighlightCoordinator.shared.request("agents.generation.overrides")
            await settings.pump(4)
            ManagementStateManager.shared.selectedTab = .agents
            await settings.wait { settings.offset > 200 }
            #expect(settings.offset > 200, "offset \(settings.offset)")
            #expect(SettingsHighlightCoordinator.shared.pending == "agents.generation.overrides")
        }
    }

    /// The same hidden-`.id` defect on an ordinary settings page.
    @Test(.enabled(if: displayAwake())) func groupedRowOnTheChatPageScrolls() async throws {
        try await withSettings { settings in
            settings.choose("settings.chat.memory", on: .chat)
            await settings.wait { settings.offset > 300 }
            #expect(settings.offset > 300, "offset \(settings.offset)")
        }
    }

    @Test(.enabled(if: displayAwake())) func aPageTheyScrolledAwayFromStaysPut() async throws {
        try await withSettings { settings in
            settings.choose("agents.delete", on: .agents)
            #expect(await settings.wait { settings.offset > 0 })
            let page = try #require(settings.page)
            page.contentView.scroll(to: .zero)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: page)
            // Past the last retry (1.3 s).
            await settings.pump(2)
            #expect(settings.offset == 0, "offset \(settings.offset)")
        }
    }

    // MARK: Opening one agent's settings

    /// The Settings window is reused: "Open Settings" on another agent must
    /// show that agent, not the page left open (Rosy builds 95/96).
    @Test func openSettingsOnAnOpenWindowShowsTheAskedForAgent() async throws {
        try await withSettings { settings in
            let state = ManagementStateManager.shared
            let agents = AgentManager.shared.agents.filter { $0.name.hasPrefix("Landing ") }
            try #require(agents.count == 2)
            state.openAgentId = nil
            for agent in [agents[0], agents[1], agents[0]] {
                state.pendingAgentDetailId = agent.id
                state.selectedTab = .agents
                await settings.wait { state.openAgentId == agent.id }
                #expect(state.openAgentId == agent.id)
                #expect(state.pendingAgentDetailId == nil)
            }
            // One-shot: coming back to the tab later doesn't open it again.
            state.selectedTab = .chat
            await settings.pump(0.5)
            state.openAgentId = nil
            state.selectedTab = .agents
            await settings.pump(1)
            #expect(state.openAgentId == nil)
        }
    }

    // MARK: Coordinator lifetime

    @Test func cancelDropsASearchLandingButNotALessonsRing() {
        let coordinator = SettingsHighlightCoordinator.shared
        coordinator.request("test.search")
        coordinator.cancel()
        #expect(coordinator.pending == nil)

        coordinator.hold("test.lesson")
        coordinator.arrived("test.lesson")
        coordinator.cancel()
        #expect(coordinator.pending == "test.lesson")
        coordinator.release("test.lesson")
        #expect(coordinator.pending == nil)
    }

    @Test func aTargetThatNeverAppearsExpires() async {
        let coordinator = SettingsHighlightCoordinator.shared
        let limit = SettingsHighlightCoordinator.arrivalLimitSeconds
        SettingsHighlightCoordinator.arrivalLimitSeconds = 0.2
        defer { SettingsHighlightCoordinator.arrivalLimitSeconds = limit }
        coordinator.request("test.never")
        let end = Date().addingTimeInterval(3)
        while coordinator.pending != nil, Date() < end {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(coordinator.pending == nil)
    }
}
