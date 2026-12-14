//
//  LocalizationCacheTests.swift
//  osaurus / Utils Tests
//
//  `LCached` replaces `L` for static labels rendered from SwiftUI body
//  getters (e.g. ConfigurationView.generalSection, production hang
//  APPLE-MACOS-3BN). It must resolve to exactly what `L` returns, and be
//  stable across repeated calls.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("LCached localization memo")
struct LocalizationCacheTests {

    private static let settingsLabels = [
        "General",
        "App behavior, models on this Mac, and notifications",
        "Global Hotkey",
        "Start at Login",
        "Hide Dock Icon",
        "Beta Updates",
        "Use models already on this Mac",
        "Show Notifications",
    ]

    @Test("LCached matches L for settings labels", arguments: settingsLabels)
    func matchesUncachedLookup(key: String) {
        #expect(LCached(key) == L(String.LocalizationValue(key)))
    }

    @Test("LCached is stable across repeated calls", arguments: settingsLabels)
    func stableAcrossCalls(key: String) {
        let first = LCached(key)
        for _ in 0..<10 {
            #expect(LCached(key) == first)
        }
    }

    /// Composer placeholder strings rendered from
    /// `FloatingInputCard.placeholderText` (production hang APPLE-MACOS-1E7).
    private static let composerPlaceholders = [
        "Describe the image...",
        "Describe the video...",
        "Attach one image, then describe the video...",
        "Describe how the image should move...",
        "Message or attach files...",
    ]

    @Test("LCached matches L for composer placeholders", arguments: composerPlaceholders)
    func matchesUncachedLookupForPlaceholders(key: String) {
        #expect(LCached(key) == L(String.LocalizationValue(key)))
    }

    /// Static labels rendered from `FileChangesPanel` body getters and the
    /// `ManagementTab` sidebar (upstream #3534 / #3556).
    private static let panelAndSidebarLabels = [
        "Timeline", "Files", "Revert All", "Roll Back", "Reverted", "Partly reverted",
        "Created", "Modified", "Deleted", "Skip Edited Files",
        "General", "Local Models", "Cloud Models", "Tools & MCP", "Developer Tools",
    ]

    @Test("LCached matches L for file changes and sidebar labels", arguments: panelAndSidebarLabels)
    func matchesUncachedLookupForPanelAndSidebar(key: String) {
        #expect(LCached(key) == L(String.LocalizationValue(key)))
    }

    /// Hover / VoiceOver details from `FloatingInputCard.modelSelectorDetails`
    /// and `harnessChipHelp`, evaluated on every model chip render (upstream
    /// #3595, production hang APPLE-MACOS-2Z9).
    private static let modelChipLabels = [
        "thinking.mode.label",
        "Default",
        "Thinking on",
        "Thinking off",
        "Vision",
        "Model ready",
        "This agent's runtime was deleted. Pick another runtime or a model.",
        "This agent runs on %@, which uses its own tools. Click to switch runtimes or models.",
    ]

    @Test("LCached matches L for model chip labels", arguments: modelChipLabels)
    func matchesUncachedLookupForModelChip(key: String) {
        #expect(LCached(key) == L(String.LocalizationValue(key)))
    }

    @Test("ManagementTab labels are stable across reads")
    func managementTabLabelsAreStable() {
        for tab in ManagementTab.allCases {
            let first = tab.label
            #expect(!first.isEmpty, "\(tab.rawValue) needs a label")
            #expect(tab.label == first, "\(tab.rawValue) label must be stable across reads")
        }
        for section in ManagementSection.allCases {
            #expect(!section.title.isEmpty, "\(section.rawValue) needs a title")
        }
    }

    @Test("LCached returns empty key unchanged")
    func emptyKey() {
        #expect(LCached("") == "")
    }
}
