// Copyright © 2026 osaurus.

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Theme editor tabs")
struct ThemeEditorTabTests {
    @Test("every section is on exactly one tab")
    func sectionsAppearOnce() {
        let shown = ThemeEditorTab.allCases.flatMap(\.sections)
        #expect(shown.count == ThemeEditorSection.allCases.count)
        #expect(Set(shown) == Set(ThemeEditorSection.allCases))
    }

    @Test("every theme search anchor opens the tab holding its control")
    func searchAnchorsHaveATab() {
        // Entries that open the Themes page itself, not the editor.
        let pageLevel: Set<String> = ["themes.overview", "themes.create"]
        for entry in SettingsSearchIndex.entries
        where entry.tab == .themes && !pageLevel.contains(entry.id) {
            #expect(ThemeEditorTab.tab(forLandingAnchor: entry.id) != nil, "\(entry.id)")
        }
        #expect(ThemeEditorTab.tab(forLandingAnchor: "themes.borders.width") == .window)
        #expect(ThemeEditorTab.tab(forLandingAnchor: "themes.typography.smallBody") == .textAndCode)
    }

    @Test("opening and saving without edits keeps the theme's JSON")
    func untouchedThemeEncodesTheSame() throws {
        for theme in [CustomTheme.darkDefault, CustomTheme.lightDefault] {
            let json = try ThemeJSONEditorCodec.encode(theme)
            let reopened = try ThemeJSONEditorCodec.decodePreservingEditorIdentity(json, currentTheme: theme)
            #expect(try ThemeJSONEditorCodec.encode(reopened) == json)
        }
    }
}
