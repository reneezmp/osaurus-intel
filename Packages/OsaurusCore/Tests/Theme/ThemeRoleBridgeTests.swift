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
            (theme.action.primary.default.background, theme.accentColor), (theme.cursor, theme.cursorColor),
            (theme.border.default, theme.primaryBorder), (theme.status.error.foreground, theme.errorColor),
        ]
        for (role, flat) in pairs { #expect(ThemeRoleSet.hex(role) == ThemeRoleSet.hex(flat)) }
    }

    @Test("labels on filled buttons are readable in every built-in theme", arguments: themes)
    func readableButtons(config: CustomTheme) {
        let action = CustomizableTheme(config: config, fontScale: 1).action
        for state in [action.primary.default, action.destructive.default] {
            #expect(ThemeContrast.ratio(state.foreground, state.background) >= 4.5)
        }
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

    @Test("1.x's system font names mean the system font")
    func systemFamilies() {
        #expect(ThemeFontNameClassifier.kind(of: "system") == .system)
        #expect(ThemeFontNameClassifier.kind(of: "systemMonospaced") == .monospaced)
        #expect(ThemeFontNameClassifier.kind(of: "No Such Font 105") == .system)
        #expect(ThemeFontNameClassifier.isSystemFamily("SF Pro", matching: "sf pro"))
    }
}
