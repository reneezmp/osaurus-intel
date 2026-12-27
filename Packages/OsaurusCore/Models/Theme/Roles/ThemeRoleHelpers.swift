//
//  ThemeRoleHelpers.swift
//  osaurus
//
//  Text, geometry, motion and elevation helpers over the 1.x theme roles.
//  From upstream's `Models/Theme/Theme.swift` (1.x), without the design
//  inspector. `font(size:)` and `monoFont(size:)` stay in Intel's `Theme.swift`.
//

import AppKit
import QuartzCore
import SwiftUI

// MARK: - Typography helpers

extension ThemeProtocol {
    /// The complete named text recipe, scaled once by the user's font zoom.
    func scaledTextStyle(_ role: ThemeTextStyleRole) -> ThemeTextStyle {
        var style = typography.styles[role]
        style.size *= fontScale
        style.lineHeight *= fontScale
        return style
    }

    /// SwiftUI font for a named text style (family + size + weight).
    func textStyle(_ role: ThemeTextStyleRole) -> Font {
        let style = scaledTextStyle(role)
        return font(for: style)
    }

    /// Minimum line height for a named text style, in points.
    func lineHeight(_ role: ThemeTextStyleRole) -> CGFloat {
        CGFloat(scaledTextStyle(role).lineHeight)
    }

    /// Tracking for a named text style, in points.
    func tracking(_ role: ThemeTextStyleRole) -> CGFloat {
        CGFloat(scaledTextStyle(role).tracking)
    }

    /// AppKit font for a named text style (for NSTextView / table cells),
    /// optionally at another weight or set in the other shared family.
    func nsFont(
        _ role: ThemeTextStyleRole, weight: NSFont.Weight? = nil, family: ThemeFontFamilyRole? = nil
    ) -> NSFont {
        var style = scaledTextStyle(role)
        if let family { style.family = family }
        guard let weight else { return nsFont(for: style) }
        let base = nsFont(for: style)
        let isSystem =
            style.family == .ui
            ? ThemeFontNameClassifier.isSystemFamily(typography.families.ui, matching: "sf pro")
            : ThemeFontNameClassifier.isSystemFamily(typography.families.code, matching: "sf mono")
        guard isSystem else {
            return weight >= .semibold ? NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) : base
        }
        return style.family == .code
            ? NSFont.monospacedSystemFont(ofSize: base.pointSize, weight: weight)
            : NSFont.systemFont(ofSize: base.pointSize, weight: weight)
    }

    /// AppKit font for a role with tabular digits, for live counters.
    func nsFont(_ role: ThemeTextStyleRole, weight: NSFont.Weight? = nil, monospacedDigit: Bool) -> NSFont {
        let base = nsFont(role, weight: weight)
        guard monospacedDigit else { return base }
        let style = scaledTextStyle(role)
        if style.family == .ui, ThemeFontNameClassifier.isSystemFamily(typography.families.ui, matching: "sf pro") {
            return NSFont.monospacedDigitSystemFont(ofSize: CGFloat(style.size), weight: weight ?? style.nsFontWeight)
        }
        return base.withMonospacedDigits()
    }

    /// The role's scaled point size, for sizing SF Symbols next to its text.
    func pointSize(_ role: ThemeTextStyleRole) -> CGFloat {
        CGFloat(scaledTextStyle(role).size)
    }

    /// SF Symbol configuration matching a role's size and weight.
    func symbolConfiguration(_ role: ThemeTextStyleRole, weight: NSFont.Weight? = nil) -> NSImage.SymbolConfiguration {
        let style = scaledTextStyle(role)
        return NSImage.SymbolConfiguration(pointSize: CGFloat(style.size), weight: weight ?? style.nsFontWeight)
    }

    func font(for style: ThemeTextStyle) -> Font {
        switch style.family {
        case .ui: return font(size: style.size, weight: style.fontWeight)
        case .code: return monoFont(size: style.size, weight: style.fontWeight)
        }
    }

    func nsFont(for style: ThemeTextStyle) -> NSFont {
        let size = CGFloat(style.size)
        switch style.family {
        case .ui:
            return ThemeFontNameClassifier.nsFont(family: typography.families.ui, size: size, weight: style.nsFontWeight)
        case .code:
            if case .named(let name) = ThemeFontNameClassifier.kind(of: typography.families.code),
                let font = NSFont(name: name, size: size)
            {
                return font
            }
            return NSFont.monospacedSystemFont(ofSize: size, weight: style.nsFontWeight)
        }
    }

    /// Leading added between wrapped lines so each line lands on the
    /// style's target line height. Zero when the font is already taller.
    func lineSpacing(_ role: ThemeTextStyleRole) -> CGFloat {
        let style = scaledTextStyle(role)
        return ThemeTextMetrics.extraLeading(for: nsFont(for: style), lineHeight: CGFloat(style.lineHeight))
    }

    /// Paragraph style carrying the role's minimum line height, for AppKit text.
    func paragraphStyle(
        _ role: ThemeTextStyleRole,
        alignment: NSTextAlignment = .natural,
        lineBreakMode: NSLineBreakMode = .byWordWrapping
    ) -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight(role)
        paragraph.alignment = alignment
        paragraph.lineBreakMode = lineBreakMode
        return paragraph
    }

    /// The complete AppKit attribute set for a role: font, tracking (kern)
    /// and paragraph style with the role's minimum line height.
    func textAttributes(
        _ role: ThemeTextStyleRole,
        color: NSColor? = nil,
        alignment: NSTextAlignment = .natural,
        lineBreakMode: NSLineBreakMode = .byWordWrapping
    ) -> [NSAttributedString.Key: Any] {
        let style = scaledTextStyle(role)
        let font = nsFont(role)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraphStyle(role, alignment: alignment, lineBreakMode: lineBreakMode),
        ]
        if style.tracking != 0 { attributes[.kern] = CGFloat(style.tracking) }
        if let color { attributes[.foregroundColor] = color }
        return attributes
    }
}

// MARK: - Text metrics

/// Natural font metrics used to turn a target line height into the extra
/// leading SwiftUI / AppKit need. Memoized per font name and size.
enum ThemeTextMetrics {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: [String: CGFloat] = [:]

    /// Height of one unadorned line set in `font`.
    static func naturalLineHeight(for font: NSFont) -> CGFloat {
        let key = "\(font.fontName)\u{0}\(font.pointSize)"
        lock.lock()
        let cached = memo[key]
        lock.unlock()
        if let cached { return cached }
        let height = ceil(font.ascender - font.descender + font.leading)
        lock.lock()
        memo[key] = height
        lock.unlock()
        return height
    }

    static func extraLeading(for font: NSFont, lineHeight: CGFloat) -> CGFloat {
        max(0, lineHeight - naturalLineHeight(for: font))
    }
}

// MARK: - Geometry helpers

extension ThemeProtocol {
    /// One physical pixel for the given display scale (`stroke.hairline`).
    func hairline(forBackingScale scale: CGFloat) -> CGFloat {
        stroke.hairlineRule.width(forBackingScale: scale)
    }

    /// One physical pixel on the main display; prefer the display-specific
    /// overload inside views that know their window.
    var hairline: CGFloat {
        hairline(forBackingScale: NSScreen.main?.backingScaleFactor ?? 2)
    }

    /// One physical pixel for the display `view` is on.
    @MainActor
    func hairline(for view: NSView) -> CGFloat {
        hairline(forBackingScale: view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }
}

// MARK: - Motion helpers

extension ThemeMotion {
    /// True when the user asked macOS to reduce motion. Nonessential
    /// animation resolves to an instant state change in that case.
    static var reduceMotionEnabled: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func timing(_ duration: Double) -> Animation {
        if Self.reduceMotionEnabled { return .linear(duration: 0) }
        switch easing {
        case .easeInOut: return .easeInOut(duration: duration)
        case .easeIn: return .easeIn(duration: duration)
        case .easeOut: return .easeOut(duration: duration)
        case .linear: return .linear(duration: duration)
        }
    }

    var quick: Animation { timing(durationQuick) }
    var standard: Animation { timing(durationStandard) }
    var slow: Animation { timing(durationSlow) }

    /// `NSAnimationContext` / Core Animation durations; 0 under Reduce Motion.
    var quickInterval: TimeInterval { Self.reduceMotionEnabled ? 0 : durationQuick }
    var standardInterval: TimeInterval { Self.reduceMotionEnabled ? 0 : durationStandard }
    var slowInterval: TimeInterval { Self.reduceMotionEnabled ? 0 : durationSlow }

    /// The theme easing as a Core Animation timing function.
    var timingFunction: CAMediaTimingFunction {
        switch easing {
        case .easeInOut: return CAMediaTimingFunction(name: .easeInEaseOut)
        case .easeIn: return CAMediaTimingFunction(name: .easeIn)
        case .easeOut: return CAMediaTimingFunction(name: .easeOut)
        case .linear: return CAMediaTimingFunction(name: .linear)
        }
    }

    /// The shared spring recipe; instant under Reduce Motion.
    var springAnimation: Animation {
        if Self.reduceMotionEnabled { return .linear(duration: 0) }
        return .spring(response: spring.response, dampingFraction: spring.dampingFraction)
    }

    /// A repeating animation for spinners, pulses and shimmer. `duration` is
    /// the loop's own period, not a theme duration. Nil under Reduce Motion,
    /// so the state change lands without looping.
    func loop(
        _ curve: ThemeEasing = .linear,
        duration: Double,
        autoreverses: Bool = false,
        delay: Double = 0
    ) -> Animation? {
        if Self.reduceMotionEnabled { return nil }
        let base: Animation
        switch curve {
        case .easeInOut: base = .easeInOut(duration: duration)
        case .easeIn: base = .easeIn(duration: duration)
        case .easeOut: base = .easeOut(duration: duration)
        case .linear: base = .linear(duration: duration)
        }
        return base.repeatForever(autoreverses: autoreverses).delay(delay)
    }

    /// A one-shot animation whose length is part of the effect (a countdown
    /// bar, an attention pulse), not a theme duration. Nil under Reduce Motion.
    func timed(_ curve: ThemeEasing = .linear, duration: Double) -> Animation? {
        if Self.reduceMotionEnabled { return nil }
        switch curve {
        case .easeInOut: return .easeInOut(duration: duration)
        case .easeIn: return .easeIn(duration: duration)
        case .easeOut: return .easeOut(duration: duration)
        case .linear: return .linear(duration: duration)
        }
    }

    func springAnimation(responseMultiplier: Double = 1.0, dampingMultiplier: Double = 1.0) -> Animation {
        if Self.reduceMotionEnabled { return .linear(duration: 0) }
        return .spring(
            response: spring.response * responseMultiplier,
            dampingFraction: min(1.0, spring.dampingFraction * dampingMultiplier)
        )
    }
}

// MARK: - Elevation helpers

extension ThemeElevationRecipe {
    var swiftUIColor: Color { Color(themeHex: color) }
}

struct ThemeElevationModifier: ViewModifier {
    let recipe: ThemeElevationRecipe

    func body(content: Content) -> some View {
        if recipe.opacity <= 0 || recipe.blur <= 0 {
            content
        } else {
            content.shadow(
                color: recipe.swiftUIColor.opacity(recipe.opacity),
                radius: recipe.blur / 2,
                x: recipe.x,
                y: recipe.y
            )
        }
    }
}

extension View {
    /// Applies a shadow recipe. `blur` is treated as the CSS-style blur
    /// diameter and halved for SwiftUI's radius.
    func themeElevation(_ recipe: ThemeElevationRecipe) -> some View {
        modifier(ThemeElevationModifier(recipe: recipe))
    }
}

extension CALayer {
    /// The AppKit twin of `themeElevation(_:)`. Recipe `y` points down the
    /// screen, so it is negated for an unflipped layer.
    func applyThemeElevation(_ recipe: ThemeElevationRecipe) {
        guard recipe.opacity > 0, recipe.blur > 0 else {
            shadowOpacity = 0
            return
        }
        shadowColor = NSColor(recipe.swiftUIColor).cgColor
        shadowOpacity = Float(recipe.opacity)
        shadowRadius = recipe.blur / 2
        shadowOffset = CGSize(width: recipe.x, height: isGeometryFlipped ? recipe.y : -recipe.y)
    }
}
