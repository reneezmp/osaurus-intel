//
//  SettingsSearchTypingTests.swift
//  osaurusTests
//
//  Build 95 Rosy: typing into the freshly focused settings search stopped
//  after the first character, which swaps the page for Search Results. On
//  build 96 that proved to be the computer-use tool refusing to type while the
//  page was busy, not a lost focus. These keep it that way: they host the real
//  Settings view offscreen and send key events.
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct SettingsSearchTypingTests {
    private func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable,
            field.convert(field.bounds, to: nil).minX < 200
        {
            return field
        }
        for child in view.subviews {
            if let found = searchField(in: child) { return found }
        }
        return nil
    }

    /// Built like `AppDelegate.showManagementWindow`, reporting itself key
    /// without ever being ordered in.
    private final class FakeKeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    private func key(_ character: Character, in window: NSWindow) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: String(character),
                charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: 0))
        window.sendEvent(event)
    }

    @Test(arguments: ManagementTab.allCases.filter(\.isAvailableOnIntel))
    func searchKeepsFocusWhileTypingFromTheFirstCharacter(tab: ManagementTab) async throws {
        try await type(on: tab)
    }

    private func type(on tab: ManagementTab) async throws {
        // Typing starts macOS's AutoFill list, a remote view. A test process has
        // no AppKit run loop, so its replies reach AppKit off the main thread
        // and crash the run ("already on an AppKit thread"). In memory only.
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])
        _ = NSApplication.shared
        let previousTab = ManagementStateManager.shared.selectedTab
        ManagementStateManager.shared.selectedTab = tab
        let root = ManagementView().environmentObject(UpdaterViewModel()).environmentObject(ServerController.shared)
        let (controller, subscription) = AppDelegate.makeManagementHostingController(rootView: root)
        let window = FakeKeyWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 1000, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let toolbar = IntelManagementToolbarDelegate()
        IntelNativeWindowRendering.configureUnifiedTitlebar(
            in: window, toolbarIdentifier: "test.typing", delegate: toolbar)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 1000, height: 700))
        let lifecycle = IntelManagementWindowLifecycle(window: window)
        defer {
            _ = lifecycle
            _ = toolbar
            subscription.cancel()
            window.delegate = nil
            window.contentViewController = nil
            window.close()
            ManagementStateManager.shared.selectedTab = previousTab
        }
        func pump(_ seconds: Double) async {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                window.layoutIfNeeded()
                CATransaction.flush()
                try? await Task.sleep(nanoseconds: 20_000_000)
            } while Date() < end
        }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        await pump(0.6)
        var agent: Agent?
        if tab == .agents {
            // Also the agent page itself, where the search follows a result.
            agent = Agent(name: "Typing Agent")
            AgentManager.shared.add(agent!)
            ManagementStateManager.shared.openAgentId = agent!.id
            SettingsHighlightCoordinator.shared.request("agents.delete")
            await pump(1.5)
            SettingsHighlightCoordinator.shared.cancel()
        }
        let field = try #require(searchField(in: window.contentView!))
        #expect(window.makeFirstResponder(field))
        await pump(0.3)

        var typed = ""
        for character in "Delete Agent" {
            try key(character, in: window)
            typed.append(character)
            await pump(typed.count == 1 ? 0.4 : 0.05)
            let editor = window.firstResponder as? NSTextView
            guard editor?.isFieldEditor == true, editor?.string == typed else {
                Issue.record(
                    "after \"\(typed)\": responder \(String(describing: window.firstResponder)) text \(editor?.string ?? field.stringValue)"
                )
                break
            }
        }
        // CP: typed glyphs keep the theme's text colour.
        let editor = window.firstResponder as? NSTextView
        #expect(editor?.typingAttributes[.foregroundColor] is NSColor)
        ManagementStateManager.shared.openAgentId = nil
        if let agent { _ = await AgentManager.shared.delete(id: agent.id) }
    }
}
