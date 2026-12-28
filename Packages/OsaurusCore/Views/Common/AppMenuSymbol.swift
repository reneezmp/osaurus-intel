//
//  AppMenuSymbol.swift
//  osaurus
//
//  SF Symbols for the menu bar (upstream #3787). macOS 26 and later draws
//  them beside the titles; on macOS 13 to 15 `MenuIconInstaller` adds them.
//  Items the system provides (Undo, Close, Minimize, Hide, Quit…)
//  bring their own icons.
//

import SwiftUI

public enum AppMenuSymbol {
    // App menu
    public static let about = "info.circle"
    public static let checkForUpdates = "arrow.down.circle"
    public static let settings = "gearshape"
    public static let agents = "person.2"

    // File
    public static let newChat = "square.and.pencil"
    public static let newTab = "plus.square.on.square"
    public static let newWindow = "macwindow.badge.plus"
    public static let newWindowWithAgent = "person.crop.circle.badge.plus"
    public static let agent = "person.crop.circle"
    public static let reopenClosedTab = "arrow.uturn.backward"
    public static let schedules = "calendar.badge.clock"
    public static let watchers = "eye"
    public static let add = "plus"
    public static let manage = "slider.horizontal.3"

    // Edit ▸ Find
    public static let find = "magnifyingglass"
    public static let findNext = "chevron.down"
    public static let findPrevious = "chevron.up"
    public static let searchChats = "text.magnifyingglass"

    // View
    public static let toggleSidebar = "sidebar.left"
    public static let toggleContextPanel = "sidebar.right"
    public static let theme = "paintpalette"
    public static let zoomIn = "plus.magnifyingglass"
    public static let zoomOut = "minus.magnifyingglass"
    public static let actualSize = "1.magnifyingglass"

    // Chat
    public static let stopGenerating = "stop.circle"
    public static let focusMessageField = "character.cursor.ibeam"
    public static let nextAgent = "arrow.right.circle"
    public static let previousAgent = "arrow.left.circle"
    public static let voiceDetectionOff = "waveform"
    public static let voiceDetectionOn = "waveform.slash"

    // Window
    public static let nextTab = "chevron.right"
    public static let previousTab = "chevron.left"
    public static let models = "cube"
    public static let tools = "wrench.and.screwdriver"
    public static let server = "server.rack"

    // Help
    public static let help = "questionmark.circle"
    public static let keyboardShortcuts = "keyboard"
    public static let lessons = "graduationcap"
    public static let layoutTour = "map"
    public static let wrapped = "snowflake"
    public static let changelog = "list.bullet.rectangle"
    public static let reportIssue = "ladybug"
    public static let acknowledgements = "heart.text.square"

    /// Every symbol above, for the test that checks each one exists.
    public static let all: [String] = [
        about, checkForUpdates, settings, agents,
        newChat, newTab, newWindow, newWindowWithAgent, agent, reopenClosedTab, schedules, watchers, add, manage,
        find, findNext, findPrevious, searchChats,
        toggleSidebar, toggleContextPanel, theme, zoomIn, zoomOut, actualSize,
        stopGenerating, focusMessageField, nextAgent, previousAgent, voiceDetectionOff, voiceDetectionOn,
        nextTab, previousTab, models, tools, server,
        help, keyboardShortcuts, lessons, layoutTour, wrapped, changelog, reportIssue, acknowledgements,
    ]
}

/// A menu item's title with its SF Symbol. macOS 27 hides menu symbols
/// unless the label style asks for the icon.
public struct MenuLabel: View {
    let title: String
    let symbol: String

    public init(_ title: String, _ symbol: String) {
        self.title = title
        self.symbol = symbol
        MenuIconInstaller.shared.register(title, symbol)
    }

    public var body: some View {
        Label {
            Text(verbatim: title)
        } icon: {
            Image(systemName: symbol)
        }
        .labelStyle(.titleAndIcon)
    }
}
