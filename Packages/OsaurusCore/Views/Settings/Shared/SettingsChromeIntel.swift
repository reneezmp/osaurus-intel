//
//  SettingsChromeIntel.swift
//  osaurus
//
//  The 1.x look shared by Intel's settings kit: the centred page column and
//  the button and control surfaces (upstream `MainPageLayout`,
//  `SettingsPage`, `SettingsButtons`). Pages keep Intel's own components and
//  read these, instead of upstream's 12k-line kit. See
//  `docs/INTERFACE_REVAMP_INTEL.md`.
//

import SwiftUI

// MARK: - Page column

extension MainPageLayout {
    /// Leading and trailing inset of Settings page headers and bodies.
    static let pageInset: CGFloat = 24
}

private struct SettingsPageFillsWidthKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True on workspace pages (Insights) that use the whole width.
    var settingsPageFillsWidth: Bool {
        get { self[SettingsPageFillsWidthKey.self] }
        set { self[SettingsPageFillsWidthKey.self] = newValue }
    }
}

extension View {
    /// Caps a page's header or scroll content at the 1.x page width and
    /// centres it. Apply after the page's own 24 pt inset and inside the
    /// scroll view, so the scroller stays at the window's edge.
    func settingsPageColumn() -> some View {
        modifier(SettingsPageColumnModifier())
    }

    func settingsPageFillsWidth() -> some View {
        environment(\.settingsPageFillsWidth, true)
    }
}

private struct SettingsPageColumnModifier: ViewModifier {
    @Environment(\.settingsPageFillsWidth) private var fillsWidth

    func body(content: Content) -> some View {
        content
            .frame(
                maxWidth: fillsWidth ? .infinity : MainPageLayout.contentWidth + 2 * MainPageLayout.pageInset,
                alignment: .leading
            )
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Control surface

extension View {
    /// A field, menu button or search box: raised, a 1 pt border that takes
    /// the focus colour, `radius.medium`.
    func settingsControlSurface(_ theme: ThemeProtocol, isFocused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
        return background(shape.fill(theme.inputBackground))
            .overlay(
                shape.strokeBorder(
                    isFocused ? theme.border.focus : theme.border.strong,
                    lineWidth: isFocused ? 1.5 : theme.stroke.default
                )
                .allowsHitTesting(false))
    }
}

// MARK: - Button surface

/// Text buttons across Settings: one height, radius and set of states per
/// role (upstream `SettingsButtonStyle`).
struct SettingsButtonSurface<Label: View>: View {
    let theme: ThemeProtocol
    let kind: ThemeActionKind
    var isPressed = false
    var isCompact = false
    /// Icon-only buttons are square.
    var isSquare = false
    let label: Label

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    private var state: ThemeActionState<Color> {
        let variant = theme.action[kind]
        if !isEnabled { return variant.disabled }
        if isPressed { return variant.pressed }
        return isHovering ? variant.hover : variant.default
    }

    private var height: CGFloat {
        isCompact ? theme.controlSize.compactHeight : theme.controlSize.defaultHeight
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
        label
            .textStyle(isCompact ? .caption : .label, weight: 500, theme: theme)
            .foregroundColor(state.foreground)
            .padding(.horizontal, isSquare ? 0 : (isCompact ? 10 : 14))
            .frame(width: isSquare ? height : nil)
            .frame(minHeight: height)
            .background(shape.fill(state.background))
            .overlay(
                shape.strokeBorder(
                    kind == .secondary ? theme.border.strong : Color.clear, lineWidth: theme.stroke.default))
            .contentShape(shape)
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Card surface

extension View {
    /// The 1.x card: raised, a hairline border, `radius.large`, no shadow.
    func settingsCardSurface(_ theme: ThemeProtocol) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius.large, style: .continuous)
        return background(shape.fill(theme.surface.raised))
            .overlay(
                shape.strokeBorder(theme.border.default, lineWidth: theme.stroke.default).allowsHitTesting(false))
    }
}

/// A section of a hand-built page: its title above the card, like
/// `SettingsSection`, with an optional count, note and trailing actions.
/// `title` is already localized.
struct SettingsTitledCard<Trailing: View, Content: View>: View {
    let theme: ThemeProtocol
    let title: String
    var count: Int?
    var note: String?
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(spacing: 8, textWidth: 110, controlSpacing: 8) {
                Text(verbatim: LCached(title))
                    .textStyle(.label, weight: 600, theme: theme)
                    .foregroundColor(theme.text.primary)
                    .accessibilityAddTraits(.isHeader)
                if let count {
                    Text(verbatim: "\(count)")
                        .textStyle(.footnote, weight: 600, theme: theme)
                        .foregroundColor(theme.text.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.surface.disabled))
                }
                if let note {
                    Text(verbatim: LCached(note))
                        .textStyle(.footnote, theme: theme)
                        .foregroundColor(theme.text.tertiary)
                        .lineLimit(1)
                }
            } trailing: {
                trailing()
            }
            .padding(.leading, 2)

            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsCardSurface(theme)
        }
    }
}

extension SettingsTitledCard where Trailing == EmptyView {
    init(theme: ThemeProtocol, title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(theme: theme, title: title, trailing: { EmptyView() }, content: content)
    }
}
