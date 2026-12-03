//
//  AppShortcutCatalogTests.swift
//  OsaurusCoreTests
//
//  The app's keyboard shortcuts: no two commands share keys, none takes a
//  key macOS or a standard menu owns, every command has a title, and the
//  chat window's key matching (aliases, ⌃⇥, ⌘1…⌘9) reads the same table.
//
//  Intel fork: ported from upstream #3597 without the Back and workflow
//  commands, plus checks that every command is wired to a menu item or the
//  chat window, is listed in the Keyboard Shortcuts window, and that no
//  command takes the global hotkey's keys.
//

import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI
import Testing

@testable import OsaurusCore

struct AppShortcutCatalogTests {

    /// Keys macOS or a standard menu item owns, plus bindings this app
    /// moved off on purpose (⇧⌘V paste-and-match-style, ⌘; spelling,
    /// ⌥⌘D Dock hiding).
    private static let reserved: [ShortcutKeys] = [
        ShortcutKeys("q"), ShortcutKeys("h"), ShortcutKeys("h", [.command, .option]),
        ShortcutKeys("m"), ShortcutKeys("w"),
        ShortcutKeys("c"), ShortcutKeys("v"), ShortcutKeys("x"), ShortcutKeys("a"),
        ShortcutKeys("z"), ShortcutKeys("z", [.command, .shift]),
        ShortcutKeys("v", [.command, .shift]), ShortcutKeys(";"),
        ShortcutKeys("f", [.command, .control]), ShortcutKeys("d", [.command, .option]),
        ShortcutKeys("q", [.command, .control]),
        ShortcutKeys("3", [.command, .shift]), ShortcutKeys("4", [.command, .shift]),
        ShortcutKeys("5", [.command, .shift]), ShortcutKeys("`"),
        ShortcutKeys(" ", [.command]), ShortcutKeys(.tab),
    ]

    private func allBindings(cmdNStartsNewChat: Bool) -> [(AppShortcut, ShortcutKeys)] {
        AppShortcut.allCases
            .flatMap { command in
                command.boundKeys(cmdNStartsNewChat: cmdNStartsNewChat).map { (command, $0) }
            }
    }

    @Test(arguments: [true, false])
    func noTwoCommandsShareKeys(cmdNStartsNewChat: Bool) {
        var seen: [ShortcutKeys: AppShortcut] = [:]
        for (command, keys) in allBindings(cmdNStartsNewChat: cmdNStartsNewChat) {
            if let other = seen[keys] {
                Issue.record("\(keys.displayString) is bound to both \(other) and \(command)")
            }
            seen[keys] = command
        }
    }

    @Test(arguments: [true, false])
    func noCommandTakesAReservedKey(cmdNStartsNewChat: Bool) {
        let all = AppShortcut.allCases.flatMap { $0.boundKeys(cmdNStartsNewChat: cmdNStartsNewChat) }
        for keys in all {
            #expect(!Self.reserved.contains(keys), "\(keys.displayString) is reserved")
        }
    }

    @Test
    func everyCommandHasAUniqueTitle() {
        let titles = AppShortcut.allCases.map(\.title)
        #expect(titles.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        #expect(Set(titles).count == titles.count)
        for category in AppShortcut.Category.allCases {
            #expect(!category.title.isEmpty)
            #expect(AppShortcut.allCases.contains { $0.category == category }, "\(category) is empty")
        }
    }

    @Test
    func displayStringUsesAppleModifierOrder() {
        #expect(AppShortcut.toggleSidebar.keys.displayString == "⌃⌘S")
        #expect(AppShortcut.findPrevious.keys.displayString == "⇧⌘G")
        #expect(AppShortcut.nextAgent.keys.displayString == "⌥⌘↓")
        #expect(AppShortcut.showPreviousTab.keys.displayString == "⌃⇧⇥")
        #expect(AppShortcut.selectTabByNumber.displayString(cmdNStartsNewChat: true) == "⌘1–⌘9")
    }

    @Test
    func cmdNSettingMovesNewWindowAndDropsNewChat() {
        #expect(AppShortcut.newChat.keys(cmdNStartsNewChat: true) == ShortcutKeys("n"))
        #expect(AppShortcut.newWindow.keys(cmdNStartsNewChat: true) == ShortcutKeys("n", [.command, .shift]))
        #expect(AppShortcut.newChat.keys(cmdNStartsNewChat: false) == nil)
        #expect(AppShortcut.newWindow.keys(cmdNStartsNewChat: false) == ShortcutKeys("n"))
        #expect(AppShortcut.newChat.displayString(cmdNStartsNewChat: false) == nil)
    }

    @Test
    func helpAppendsTheShortcut() {
        let title = "Settings"
        #expect(AppShortcut.settings.help(title) == "Settings (⌘,)")
    }

    // MARK: Event matching

    private func keyEvent(
        _ characters: String, keyCode: Int, _ flags: NSEvent.ModifierFlags
    ) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false,
                keyCode: UInt16(keyCode)))
    }

    @Test
    func aliasesMatchOnlyTheirHiddenKeys() throws {
        let cmdB = try keyEvent("b", keyCode: kVK_ANSI_B, .command)
        let ctrlCmdS = try keyEvent("s", keyCode: kVK_ANSI_S, [.command, .control])
        #expect(AppShortcut.matchingAlias(cmdB, among: [.toggleSidebar]) == .toggleSidebar)
        #expect(AppShortcut.matchingAlias(ctrlCmdS, among: [.toggleSidebar]) == nil)
        #expect(AppShortcut.matching(ctrlCmdS, among: [.toggleSidebar]) == .toggleSidebar)

        let shiftCmdRight = try keyEvent("}", keyCode: kVK_ANSI_RightBracket, [.command, .shift])
        #expect(AppShortcut.matchingAlias(shiftCmdRight, among: [.showNextTab, .showPreviousTab]) == .showNextTab)
    }

    @Test
    func controlTabMatchesByKeyCode() throws {
        let next = try keyEvent("\t", keyCode: kVK_Tab, .control)
        let previous = try keyEvent("\u{19}", keyCode: kVK_Tab, [.control, .shift])
        #expect(AppShortcut.showNextTab.keys.matches(next))
        #expect(!AppShortcut.showPreviousTab.keys.matches(next))
        #expect(AppShortcut.showPreviousTab.keys.matches(previous))
    }

    @Test
    func extraModifiersDoNotMatch() throws {
        let optCmdB = try keyEvent("b", keyCode: kVK_ANSI_B, [.command, .option])
        #expect(AppShortcut.matchingAlias(optCmdB, among: [.toggleSidebar]) == nil)
    }

    @Test
    func tabNumbersPickTheirTab_andNinePicksTheLast() throws {
        let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        func index(_ n: Int, tabs: Int) throws -> Int? {
            AppShortcut.tabIndex(for: try keyEvent("\(n)", keyCode: codes[n - 1], .command), tabCount: tabs)
        }
        #expect(try index(1, tabs: 3) == 0)
        #expect(try index(3, tabs: 3) == 2)
        #expect(try index(4, tabs: 3) == nil)
        #expect(try index(9, tabs: 3) == 2)
        #expect(try index(9, tabs: 12) == 11)
        #expect(try index(1, tabs: 0) == nil)
        let shifted = try keyEvent("1", keyCode: kVK_ANSI_1, [.command, .shift])
        #expect(AppShortcut.tabIndex(for: shifted, tabCount: 3) == nil)
    }

    // MARK: Intel

    private static let sourceRoot: URL = {
        // <repo>/Packages/OsaurusCore/Tests/Shortcuts/<this file>
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }()

    private static func source(_ relative: String) throws -> String {
        try String(contentsOf: sourceRoot.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test
    func intelHasNoCommandsForFeaturesItLacks() {
        let names = Set(AppShortcut.allCases.map(\.rawValue))
        #expect(!names.contains("back"))
        #expect(!names.contains("newWorkflow"))
        #expect(!names.contains("runWorkflow"))
    }

    @Test
    func everyCommandIsWiredToTheMenuOrTheChatWindow() throws {
        let app = try Self.source("App/osaurus/osaurusApp.swift")
        let window = try Self.source("Packages/OsaurusCore/Managers/Chat/ChatWindowManager.swift")
        for command in AppShortcut.allCases {
            let reference = "AppShortcut.\(command.rawValue)"
            #expect(
                app.contains(reference) || window.contains(reference) || window.contains(".\(command.rawValue)"),
                "\(command.rawValue) is in the catalog but nothing uses it"
            )
        }
        // Every menu action names a ChatWindowManager method that exists.
        var names = Set<String>()
        for piece in app.components(separatedBy: "ChatWindowManager.shared.").dropFirst() {
            let name = String(piece.prefix { $0.isLetter || $0.isNumber })
            if !name.isEmpty { names.insert(name) }
        }
        #expect(!names.isEmpty)
        for name in names {
            #expect(
                window.contains("func \(name)("),
                "osaurusApp.swift calls ChatWindowManager.\(name), which does not exist")
        }
    }

    @Test
    func noCommandTakesTheGlobalHotkey() {
        // The chat hotkey is ⌘⌥; (new installs) or ⌘; (existing installs):
        // no in-app command may use either, with or without ⌘N's setting.
        let globals = [ShortcutKeys(";", [.command, .option]), ShortcutKeys(";")]
        for cmdN in [true, false] {
            for command in AppShortcut.allCases {
                for keys in command.boundKeys(cmdNStartsNewChat: cmdN) {
                    #expect(!globals.contains(keys), "\(command.rawValue) uses the global hotkey's keys")
                }
            }
        }
    }

    @Test @MainActor
    func keyboardShortcutsWindowListsEveryCommandThatHasKeys() {
        for cmdN in [true, false] {
            let groups = KeyboardShortcutsView.groups(cmdNStartsNewChat: cmdN, query: "")
            let listed = Set(groups.flatMap(\.rows).map(\.id))
            for command in AppShortcut.allCases where command.displayString(cmdNStartsNewChat: cmdN) != nil {
                #expect(listed.contains(command.id), "\(command.rawValue) is missing from the window")
            }
        }
        // New Chat has no key when ⌘N opens New Window, so the window omits it.
        let off = KeyboardShortcutsView.groups(cmdNStartsNewChat: false, query: "").flatMap(\.rows).map(\.id)
        #expect(!off.contains(AppShortcut.newChat.id))
    }

    @Test @MainActor
    func keyboardShortcutsWindowSearchFiltersByTitleOrKeys() {
        let byTitle = KeyboardShortcutsView.groups(cmdNStartsNewChat: true, query: "sidebar")
        #expect(byTitle.flatMap(\.rows).map(\.id) == [AppShortcut.toggleSidebar.id])
        let byKeys = KeyboardShortcutsView.groups(cmdNStartsNewChat: true, query: "⌃⌘S")
        #expect(byKeys.flatMap(\.rows).map(\.id) == [AppShortcut.toggleSidebar.id])
        #expect(KeyboardShortcutsView.groups(cmdNStartsNewChat: true, query: "zzqxv").isEmpty)
    }

    @Test
    func theShortcutsAreFindableFromSettingsSearch() {
        // The window itself is not a Settings control; the entries that
        // sit next to it point at it.
        let ids = Set(SettingsSearchIndex.search("keyboard shortcuts").map(\.id))
        #expect(ids.contains("settings.general.hotkey"))
        #expect(ids.contains("settings.chat.newChatShortcut"))
    }

    @Test
    func intelsOldBindingsMovedOnPurpose() {
        // Upstream #3597 re-bound these; the old keys must not linger as
        // hidden aliases, except ⌘B which upstream keeps.
        #expect(AppShortcut.toggleSidebar.keys == ShortcutKeys("s", [.command, .control]))
        #expect(AppShortcut.toggleSidebar.aliases == [ShortcutKeys("b")])
        #expect(AppShortcut.nextAgent.keys == ShortcutKeys(.downArrow, [.command, .option]))
        #expect(AppShortcut.toggleVoiceDetection.keys == ShortcutKeys("v", [.command, .control]))
        let all = AppShortcut.allCases.flatMap { $0.boundKeys(cmdNStartsNewChat: true) }
        #expect(!all.contains(ShortcutKeys(".", [.command, .shift])))
        #expect(!all.contains(ShortcutKeys("v", [.command, .shift])))
    }
}
