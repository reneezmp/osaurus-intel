//
//  MenuIconInstaller.swift
//  osaurus
//
//  Menu bar icons on macOS 13 to 15. There SwiftUI drops the icon of a menu
//  command's label, while AppKit's `NSMenuItem.image` works on every
//  version. macOS 26 and later draw `MenuLabel`'s icon themselves, so
//  nothing is installed there.
//

import AppKit

@MainActor
public final class MenuIconInstaller {
    public static let shared = MenuIconInstaller()

    /// True where SwiftUI shows the titles alone.
    nonisolated static var isNeeded: Bool {
        if #available(macOS 26.0, *) { return false }
        return true
    }

    /// Title to symbol, filled by `MenuLabel` as SwiftUI builds the menus.
    private var symbols: [String: String] = [:]
    private var observers: [NSObjectProtocol] = []

    init() {}

    func register(_ title: String, _ symbol: String) {
        symbols[title] = symbol
    }

    /// Call once the app has finished launching.
    public func start() {
        guard Self.isNeeded, observers.isEmpty else { return }
        let center = NotificationCenter.default
        // A menu is opening: SwiftUI may have rebuilt items since last time.
        observers.append(
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MenuIconInstaller.shared.applyToMainMenu() }
            })
        // Items added while a menu is open (submenus fill in late).
        observers.append(
            center.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: .main) { note in
                nonisolated(unsafe) let menu = note.object as? NSMenu
                MainActor.assumeIsolated {
                    guard let menu, MenuIconInstaller.isInMainMenu(menu) else { return }
                    MenuIconInstaller.shared.apply(to: menu)
                }
            })
        applyToMainMenu()
    }

    private func applyToMainMenu() {
        // The bar's own titles (File, Chat…) stay text.
        for item in NSApp.mainMenu?.items ?? [] {
            if let submenu = item.submenu { apply(to: submenu) }
        }
    }

    /// Gives every item without an icon the one registered for its title.
    func apply(to menu: NSMenu) {
        for item in menu.items {
            if item.image == nil, let symbol = symbols[item.title] {
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
            if let submenu = item.submenu { apply(to: submenu) }
        }
    }

    private static func isInMainMenu(_ menu: NSMenu) -> Bool {
        var root = menu
        while let parent = root.supermenu { root = parent }
        return root === NSApp.mainMenu && root !== menu
    }
}
