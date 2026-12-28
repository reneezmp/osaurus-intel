//
//  ThemeRoleBridgeTests.swift
//  osaurusTests
//
//  The 1.x role view of Intel's Classic themes: a role-based screen must show
//  the user's own colours, sizes and fonts.
//

import SwiftUI
import Testing

@testable import OsaurusCore

@Suite("Theme role bridge")
struct ThemeRoleBridgeTests {
    private static let themes = CustomTheme.allBuiltInPresets

    @Test("every built-in theme keeps its own colours", arguments: themes)
    func exactColours(config: CustomTheme) {
        let theme = CustomizableTheme(config: config, fontScale: 1)
        let pairs: [(Color, Color)] = [
            (theme.surface.canvas, theme.primaryBackground), (theme.surface.sidebar, theme.sidebarBackground),
            (theme.surface.raised, theme.cardBackground), (theme.surface.selected, theme.sidebarSelectedBackground),
            (theme.text.primary, theme.primaryText), (theme.text.secondary, theme.secondaryText),
            (theme.action.primary.default.background, theme.actionColor ?? theme.accentColor), (theme.cursor, theme.cursorColor),
            (theme.border.default, theme.primaryBorder), (theme.status.error.foreground, theme.errorColor),
        ]
        for (role, flat) in pairs { #expect(ThemeRoleSet.hex(role) == ThemeRoleSet.hex(flat)) }
    }

    @Test("labels on filled buttons are readable in every built-in theme", arguments: themes)
    func readableButtons(config: CustomTheme) {
        let action = CustomizableTheme(config: config, fontScale: 1).action
        for state in [action.primary.default, action.destructive.default] {
            // White stays from 3:1 up, as macOS does on its own accents.
            let ratio = ThemeContrast.ratio(state.foreground, state.background)
            #expect(ratio >= (state.foreground == .white ? 3 : 4.5))
        }
    }

    @Test("text is readable on every surface of the 1.x themes", arguments: CustomTheme.modernPresets)
    func modernContrast(config: CustomTheme) {
        let theme = CustomizableTheme(config: config, fontScale: 1)
        let surfaces = [
            theme.primaryBackground, theme.secondaryBackground, theme.cardBackground, theme.sidebarBackground,
            theme.inputBackground,
        ]
        for surface in surfaces {
            for ink in [theme.primaryText, theme.secondaryText, theme.tertiaryText, theme.placeholderText] {
                #expect(ThemeContrast.ratio(ink, surface) >= 4.5, "\(config.metadata.name)")
            }
        }
        let selected = theme.sidebarSelectedBackground
        #expect(ThemeContrast.ratio(theme.primaryText, selected) >= 4.5, "\(config.metadata.name)")
        #expect(ThemeContrast.ratio(theme.secondaryText, selected) >= 4.5, "\(config.metadata.name)")
        // Upstream's own colours: a chat's age on the selected row is 4.0 to 4.3
        // in the dark themes.
        #expect(ThemeContrast.ratio(theme.tertiaryText, selected) >= 4, "\(config.metadata.name)")
    }

    @Test("a 1.x theme keeps its button colour until the accent changes")
    func buttonColour() throws {
        let config = try #require(CustomTheme.modernPresets.first { $0.metadata.name == "Osaurus 1.x Dark" })
        let theme = CustomizableTheme(config: config, fontScale: 1)
        #expect(ThemeRoleSet.hex(theme.action.primary.default.background) == "#C0EC51FF")
        #expect(ThemeRoleSet.hex(theme.text.link) == "#0DB1B5FF")
        let saved = try JSONDecoder().decode(ThemeColors.self, from: JSONEncoder().encode(config.colors))
        #expect(saved == config.colors)
        let picked = config.colors.applyingAccent("#ff0000", isDark: true)
        #expect(picked.actionColor == nil && picked.actionTextColor == nil)
    }

    @Test("icons on a filled colour are white only where white is readable")
    func inkOnFill() {
        let theme = CustomizableTheme(config: .darkDefault, fontScale: 1)
        #expect(theme.ink(on: Color(themeHex: "#007aff")) == .white)
        #expect(ThemeContrast.ratio(theme.ink(on: .white), .white) >= 4.5)
        #expect(ThemeContrast.ratio(theme.ink(on: .yellow), .yellow) >= 4.5)
    }

    @Test("a theme with Classic's default sizes gets 1.x's type scale")
    func defaultScale() {
        #expect(LightTheme().typography.styles == ThemeTextStyles.default)
        #expect(DarkTheme().typography.styles == ThemeTextStyles.default)
    }

    @Test("changed text sizes and corners carry over")
    func carriedSizes() {
        var config = CustomTheme.darkDefault
        config.typography.bodySize = 17
        config.typography.captionSize = 12
        config.borders.cardCornerRadius = 20
        let theme = CustomizableTheme(config: config, fontScale: 1)
        let base = ThemeTextStyles.default
        #expect(theme.typography.styles.chatBody.size == 17)
        #expect(theme.typography.styles.body.size == base.body.size + 3)
        #expect(theme.typography.styles.caption == base.caption)
        #expect(theme.radius.large == 20)
    }

    @Test("font zoom is applied once")
    func zoom() {
        let plain = CustomizableTheme(config: .darkDefault, fontScale: 1)
        let zoomed = CustomizableTheme(config: .darkDefault, fontScale: 1.5)
        #expect(zoomed.typography == plain.typography)
        for role in ThemeTextStyleRole.allCases {
            #expect(abs(zoomed.pointSize(role) - plain.pointSize(role) * 1.5) < 0.001)
        }
    }

    @Test("themes are listed Classic first, then 1.x, then the user's own")
    func libraryOrder() {
        var own = CustomTheme.darkDefault
        own.isBuiltIn = false
        own.metadata.name = "A theme of mine"
        let names = CustomTheme.libraryOrder([own] + CustomTheme.allBuiltInPresets.reversed()).map(\.metadata.name)
        let modern = CustomTheme.modernPresets.map(\.metadata.name)
        #expect(names.last == "A theme of mine")
        #expect(Set(names.dropLast().suffix(modern.count)) == Set(modern))
        #expect(names.first == "Dark")
    }

    @Test("a theme written in SF Mono is drawn in the monospaced system font")
    func monospacedTheme() {
        let theme = CustomizableTheme(config: .terminalPreset, fontScale: 1)
        #expect(theme.font(size: 13) == .system(size: 13, weight: .regular, design: .monospaced))
        #expect(theme.nsFont(.body).isFixedPitch)
    }

    @Test("1.x's system font names mean the system font")
    func systemFamilies() {
        #expect(ThemeFontNameClassifier.kind(of: "system") == .system)
        #expect(ThemeFontNameClassifier.kind(of: "systemMonospaced") == .monospaced)
        #expect(ThemeFontNameClassifier.kind(of: "No Such Font 105") == .system)
        #expect(ThemeFontNameClassifier.isSystemFamily("SF Pro", matching: "sf pro"))
    }
}
