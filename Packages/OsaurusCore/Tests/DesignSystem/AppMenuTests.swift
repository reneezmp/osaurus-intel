//
//  AppMenuTests.swift
//  osaurus
//
//  The menu bar: every item carries an SF Symbol that exists, and Help
//  links to this fork (upstream #3787). Closing the Wrapped chip covers one
//  year (upstream #3848).
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

@Suite("App menu")
struct AppMenuTests {
    private static let appFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/osaurus/osaurusApp.swift")

    @Test func everySymbolExists() {
        let missing = AppMenuSymbol.all.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(missing.isEmpty, "Unknown SF Symbols: \(missing)")
    }

    /// macOS 13 to 15: icons are added to the AppKit items, submenus included,
    /// without replacing one that is already there.
    @MainActor
    @Test func olderMacsGetTheIconsThroughAppKit() throws {
        let installer = MenuIconInstaller()
        installer.register("Find", AppMenuSymbol.find)
        installer.register("Find Next", AppMenuSymbol.findNext)
        let menu = NSMenu(title: "Edit")
        let parent = menu.addItem(withTitle: "Find", action: nil, keyEquivalent: "")
        let undo = menu.addItem(withTitle: "Undo", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Find")
        let child = submenu.addItem(withTitle: "Find Next", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        installer.apply(to: menu)
        #expect(parent.image != nil)
        #expect(child.image != nil)
        #expect(undo.image == nil)

        let own = try #require(NSImage(systemSymbolName: "star", accessibilityDescription: nil))
        child.image = own
        installer.apply(to: menu)
        #expect(child.image === own)
    }

    /// Apart from theme rows, which show a checkmark instead.
    @Test func everyMenuItemHasAnIcon() throws {
        let lines = try String(contentsOf: Self.appFile, encoding: .utf8)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var bare: [String] = []
        for (index, line) in lines.enumerated() where line.hasSuffix("label: {") {
            let next = lines[(index + 1)...].first { !$0.isEmpty } ?? ""
            if !next.hasPrefix("MenuLabel("), next != "HStack {" { bare.append("line \(index + 2): \(next)") }
        }
        #expect(bare.isEmpty, "Menu items without an icon: \(bare)")
    }

    @Test func helpUsesThisForksReleasesAndTracker() throws {
        let source = try String(contentsOf: Self.appFile, encoding: .utf8)
        #expect(source.contains("https://github.com/reneezmp/osaurus-intel/releases"))
        #expect(source.contains("https://github.com/reneezmp/osaurus-intel/issues/new/choose"))
        #expect(!source.contains("github.com/osaurus-ai/"))
        #expect(source.components(separatedBy: "https://docs.osaurus.ai/").count == 2)
    }

    @MainActor
    @Test func closingWrappedCoversThatYearOnly() {
        #expect(WrappedWindow.isDismissed(year: WrappedWindow.reviewYear))
        #expect(!WrappedWindow.isDismissed(year: WrappedWindow.reviewYear - 1))
        #expect(!WrappedWindow.isDismissed(year: 0))
    }
}
