//
//  ThemeRoleBridge.swift
//  osaurus
//
//  Intel only. Upstream 1.x views read colours by role (`theme.surface.canvas`,
//  `theme.action.primary`); Intel's themes, theme editor and older views use
//  Classic's flat names (`theme.primaryBackground`, `theme.accentColor`). This
//  file derives the roles from the flat theme, so a 1.x view drawn in a Classic
//  theme uses that theme's own colours. Upstream instead converts Classic
//  themes to the nearest 1.x swatch, which changes them.
//

import AppKit
import SwiftUI

/// Everything a 1.x view reads from the theme, derived once per theme instance.
struct ThemeRoleSet: Sendable {
    var colors: ThemeColorRoles<Color>
    var typography: ThemeRoleTypography
    var radius: ThemeRadii
    var stroke: ThemeStrokes
    var focusOffset: Double = 2
    var space: ThemeSpaceScale = .default
    var controlSize: ThemeControlSizes
    var motion: ThemeMotion
    var elevation: ThemeElevation
    var effects: ThemeEffects = .none
    var windowMaterial: ThemeWindowMaterial
    /// Font zoom, applied once by the text helpers. `typography` is unzoomed.
    var fontScale: Double
    /// Changes whenever anything a chat row draws with changes: colours, fonts,
    /// sizes, corners, code highlighting. Native views compare it to decide
    /// when their text is stale; a font-only check left dark-theme text on a
    /// light background after a live theme change.
    let renderFingerprint: Int
}

extension ThemeProtocol {
    var colors: ThemeColorRoles<Color> { roles.colors }
    var typography: ThemeRoleTypography { roles.typography }
    var radius: ThemeRadii { roles.radius }
    var stroke: ThemeStrokes { roles.stroke }
    var focusOffset: Double { roles.focusOffset }
    var space: ThemeSpaceScale { roles.space }
    var controlSize: ThemeControlSizes { roles.controlSize }
    var motion: ThemeMotion { roles.motion }
    var elevation: ThemeElevation { roles.elevation }
    var effects: ThemeEffects { roles.effects }
    var windowMaterial: ThemeWindowMaterial { roles.windowMaterial }
    var fontScale: Double { roles.fontScale }
    var renderFingerprint: Int { roles.renderFingerprint }

    var surface: ThemeSurfaceRoles<Color> { roles.colors.surface }
    var text: ThemeTextRoles<Color> { roles.colors.text }
    var chat: ThemeChatRoles<Color> { roles.colors.chat }
    var action: ThemeActionRoles<Color> { roles.colors.action }
    var border: ThemeBorderRoles<Color> { roles.colors.border }
    var selection: ThemeSelectionRoles<Color> { roles.colors.selection }
    var cursor: Color { roles.colors.cursor }
    var status: ThemeStatusRoles<Color> { roles.colors.status }
    var danger: ThemeDangerRoles<Color> { roles.colors.danger }
    var scrim: Color { roles.colors.scrim }
    var scrimSubtle: Color { roles.colors.scrim.opacity(0.2) }
    var shadow: Color { roles.colors.shadow }

    /// Text or an icon on a filled `background` (red, orange, the accent):
    /// white as in Classic, or dark where white would be hard to read.
    func ink(on background: Color) -> Color {
        ThemeRoleSet.ink(on: background, preferring: [primaryBackground, primaryText])
    }
}

// MARK: - Flat theme → roles

extension ThemeRoleSet {
    /// Classic's default sizes. Only what a theme changed moves the 1.x type
    /// scale, by upstream's rules (`ClassicThemeMigrator.readabilityOverrides`).
    private enum ClassicDefault {
        static let title = 28.0, heading = 18.0, body = 14.0, smallBody = 14.0, caption = 12.0, code = 13.0
    }

    init(flat theme: ThemeProtocol, fontScale: Double = 1) {
        colors = Self.colors(from: theme)
        typography = Self.typography(from: theme, fontScale: fontScale > 0 ? fontScale : 1)
        radius = ThemeRadii(
            medium: theme.inputCornerRadius, large: theme.cardCornerRadius,
            xlarge: theme.cardCornerRadius + 4, bubble: theme.bubbleCornerRadius)
        stroke = ThemeStrokes(default: theme.defaultBorderWidth)
        controlSize = ThemeControlSizes(chatAvatar: theme.inlineAvatarSize)
        motion = ThemeMotion(
            durationQuick: theme.animationDurationQuick, durationStandard: theme.animationDurationMedium,
            durationSlow: theme.animationDurationSlow,
            spring: ThemeSpringRecipe(
                response: theme.animationSpringResponse, dampingFraction: theme.animationSpringDamping))
        let shadowHex = Self.hex(theme.shadowColor)
        elevation = ThemeElevation(
            raised: ThemeElevationRecipe(
                y: theme.cardShadowY, blur: theme.cardShadowRadius * 2, opacity: theme.shadowOpacity,
                color: shadowHex),
            overlay: ThemeElevationRecipe(
                y: theme.cardShadowYHover, blur: theme.cardShadowRadiusHover * 2, opacity: theme.shadowOpacity,
                color: shadowHex))
        let canvas = Self.hex(theme.primaryBackground)
        windowMaterial = ThemeWindowMaterial(
            tint: canvas, tintOpacity: theme.glassEnabled ? theme.windowBackingOpacity : 1,
            nativeMaterial: ThemeNativeMaterial.allCases.first { $0.nsMaterial == theme.glassMaterial }
                ?? .underWindowBackground,
            fallback: canvas)
        self.fontScale = fontScale > 0 ? fontScale : 1
        renderFingerprint = Self.fingerprint(of: theme)
    }

    private static func fingerprint(of theme: ThemeProtocol) -> Int {
        var hasher = Hasher()
        for color in [
            theme.primaryText, theme.secondaryText, theme.tertiaryText, theme.primaryBackground,
            theme.secondaryBackground, theme.tertiaryBackground, theme.cardBackground, theme.codeBlockBackground,
            theme.accentColor, theme.accentColorLight, theme.primaryBorder, theme.secondaryBorder, theme.cardBorder,
            theme.selectionColor, theme.cursorColor, theme.successColor, theme.warningColor, theme.errorColor,
            theme.infoColor, theme.actionColor ?? theme.accentColor, theme.actionTextColor ?? theme.primaryText,
        ] {
            hasher.combine(hex(color))
        }
        for size in [
            theme.titleSize, theme.headingSize, theme.bodySize, theme.smallBodySize, theme.captionSize, theme.codeSize,
            theme.bubbleCornerRadius, theme.cardCornerRadius, theme.inputCornerRadius,
        ] {
            hasher.combine(Double(size))
        }
        hasher.combine(theme.primaryFontName)
        hasher.combine(theme.monoFontName)
        hasher.combine(theme.isDark)
        hasher.combine(theme.glassEnabled)
        hasher.combine(theme.codeHighlightTheme)
        return hasher.finalize()
    }

    private static func colors(from theme: ThemeProtocol) -> ThemeColorRoles<Color> {
        let accent = theme.accentColor
        let ink = theme.primaryText
        let canvas = theme.primaryBackground
        let button = theme.actionColor ?? accent
        let onButton = theme.actionTextColor ?? Self.ink(on: button, preferring: [canvas, ink])
        let onError = Self.ink(on: theme.errorColor, preferring: [canvas, ink])
        let faded = theme.tertiaryText.opacity(0.6)

        func filled(_ color: Color, _ foreground: Color) -> ThemeActionVariant<Color> {
            ThemeActionVariant(
                default: ThemeActionState(background: color, foreground: foreground),
                hover: ThemeActionState(background: color.opacity(0.88), foreground: foreground),
                pressed: ThemeActionState(background: color.opacity(0.76), foreground: foreground),
                disabled: ThemeActionState(background: theme.tertiaryBackground, foreground: faded))
        }
        func status(_ color: Color) -> ThemeStatusSet<Color> {
            ThemeStatusSet(
                foreground: color, background: color.opacity(0.12), border: color.opacity(0.35), ink: color)
        }

        return ThemeColorRoles(
            surface: ThemeSurfaceRoles(
                canvas: canvas, subtle: theme.secondaryBackground, raised: theme.cardBackground,
                overlay: theme.cardBackground, sidebar: theme.sidebarBackground, code: theme.codeBlockBackground,
                hover: ink.opacity(0.06), pressed: ink.opacity(0.11), selected: theme.sidebarSelectedBackground,
                disabled: theme.tertiaryBackground),
            text: ThemeTextRoles(
                primary: ink, secondary: theme.secondaryText, tertiary: theme.tertiaryText,
                placeholder: theme.placeholderText, disabled: faded, inverse: canvas, onDanger: onError,
                link: accent, linkHover: theme.accentColorLight),
            chat: ThemeChatRoles(
                userBackground: (theme.userBubbleColor ?? accent).opacity(theme.userBubbleOpacity),
                assistantBackground: (theme.assistantBubbleColor ?? theme.secondaryBackground)
                    .opacity(theme.assistantBubbleOpacity)),
            action: ThemeActionRoles(
                primary: filled(button, onButton),
                secondary: ThemeActionVariant(
                    default: ThemeActionState(background: theme.tertiaryBackground, foreground: ink),
                    hover: ThemeActionState(background: theme.sidebarSelectedBackground, foreground: ink),
                    pressed: ThemeActionState(background: theme.tertiaryBackground, foreground: ink),
                    disabled: ThemeActionState(background: theme.tertiaryBackground, foreground: faded)),
                tertiary: ThemeActionVariant(
                    default: ThemeActionState(background: .clear, foreground: ink),
                    hover: ThemeActionState(background: ink.opacity(0.06), foreground: ink),
                    pressed: ThemeActionState(background: ink.opacity(0.11), foreground: ink),
                    disabled: ThemeActionState(background: .clear, foreground: faded)),
                destructive: filled(theme.errorColor, onError),
                border: .clear),
            border: ThemeBorderRoles(
                subtle: theme.secondaryBorder, default: theme.primaryBorder, strong: theme.inputBorder,
                focus: theme.focusBorder, error: theme.errorColor),
            selection: ThemeSelectionRoles(background: theme.selectionColor, foreground: ink),
            cursor: theme.cursorColor,
            status: ThemeStatusRoles(
                success: status(theme.successColor), warning: status(theme.warningColor),
                error: status(theme.errorColor), info: status(theme.infoColor)),
            danger: ThemeDangerRoles(
                default: theme.errorColor, hover: theme.errorColor.opacity(0.88),
                pressed: theme.errorColor.opacity(0.76)),
            scrim: Color.black.opacity(theme.isDark ? 0.5 : 0.4),
            shadow: theme.shadowColor,
            data: (theme.isDark ? ThemeSeries.dark : ThemeSeries.light))
    }

    private static func typography(from theme: ThemeProtocol, fontScale: Double) -> ThemeRoleTypography {
        var styles = ThemeTextStyles.default
        /// Line height keeps its distance from the size, so larger text gets room.
        func move(_ role: ThemeTextStyleRole, to size: Double) {
            let old = styles[role]
            styles[role].size = max(6, size)
            styles[role].lineHeight = max(styles[role].size, old.lineHeight + styles[role].size - old.size)
        }
        func carry(
            _ scaled: Double, classicDefault: Double, exact: [ThemeTextStyleRole], shifted: [ThemeTextStyleRole]
        ) {
            let value = scaled / fontScale
            guard value.isFinite, abs(value - classicDefault) > 0.01 else { return }
            for role in exact { move(role, to: value) }
            for role in shifted { move(role, to: styles[role].size + value - classicDefault) }
        }
        carry(theme.titleSize, classicDefault: ClassicDefault.title, exact: [.title], shifted: [.display])
        carry(theme.headingSize, classicDefault: ClassicDefault.heading, exact: [.heading], shifted: [.subheading, .lead])
        carry(theme.bodySize, classicDefault: ClassicDefault.body, exact: [.chatBody], shifted: [.body, .bodyEmphasis])
        carry(theme.smallBodySize, classicDefault: ClassicDefault.smallBody, exact: [], shifted: [.bodySmall])
        carry(theme.captionSize, classicDefault: ClassicDefault.caption, exact: [.caption], shifted: [.footnote, .micro])
        carry(theme.codeSize, classicDefault: ClassicDefault.code, exact: [.code], shifted: [])
        return ThemeRoleTypography(
            families: ThemeFontFamilies(ui: theme.primaryFontName, code: theme.monoFontName), styles: styles)
    }

    /// White at 3:1 or better (button labels are bold, and macOS puts white on
    /// its own accents, blue at 4:1), else the most legible choice.
    static func ink(on background: Color, preferring candidates: [Color]) -> Color {
        if ThemeContrast.ratio(ThemeContrast.luminance(.white), ThemeContrast.luminance(background)) >= 3 {
            return .white
        }
        return legible(on: background, preferring: candidates)
    }

    /// The first preferred colour with enough contrast on `background` (WCAG
    /// AA), else black or white, whichever reads better.
    static func legible(on background: Color, preferring candidates: [Color]) -> Color {
        let base = ThemeContrast.luminance(background)
        func ratio(_ color: Color) -> Double { ThemeContrast.ratio(ThemeContrast.luminance(color), base) }
        if let match = candidates.first(where: { ratio($0) >= 4.5 }) { return match }
        return ratio(.white) >= ratio(.black) ? .white : .black
    }

    /// `#RRGGBBAA`, for the recipes 1.x stores as text.
    static func hex(_ color: Color) -> String {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return "#000000FF" }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(
            format: "#%02X%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent),
            byte(rgb.blueComponent), byte(rgb.alphaComponent))
    }
}

/// Upstream's eight categorical colours (charts, event kinds). Classic themes
/// have no equivalent.
private enum ThemeSeries {
    static let light = make(
        ["1E40AF", "166534", "9A3412", "6B21A8", "115E59", "9D174D", "4338CA", "155E75"],
        ["3B82F6", "22C55E", "F97316", "A855F7", "14B8A6", "EC4899", "6366F1", "06B6D4"], wash: 0.15)
    static let dark = make(
        ["93C5FD", "86EFAC", "FDBA74", "D8B4FE", "5EEAD4", "F9A8D4", "A5B4FC", "67E8F9"],
        ["60A5FA", "4ADE80", "FB923C", "C084FC", "2DD4BF", "F472B6", "818CF8", "22D3EE"], wash: 0.2)

    private static func make(_ inks: [String], _ washes: [String], wash: Double) -> ThemeDataSeries<Color> {
        var series: ThemeDataSeries<Color> = [:]
        for (index, pair) in zip(inks, washes).enumerated() {
            series["\(index + 1)"] = ThemeDataSwatch(
                ink: Color(themeHex: pair.0), wash: Color(themeHex: pair.1).opacity(wash))
        }
        return series
    }
}
