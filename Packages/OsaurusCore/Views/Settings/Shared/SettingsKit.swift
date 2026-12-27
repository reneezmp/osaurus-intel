//
//  SettingsKit.swift
//  osaurus
//
//  The shared building blocks every Management tab is composed from, so
//  General, Conversation, Voice, Tools, Privacy and Images all read the same
//  way. Complements `SettingsPrimitives.swift` (section card, fields,
//  toggle) with the page scaffold, generic rows, the collapsed "Advanced"
//  disclosure, and the destructive zone.
//
//  Kit at a glance:
//  - `SettingsPage`               header + scroll + padding + search landing
//  - `SettingsGroup`              the flat grouped-form surface rows sit in
//  - `SettingsRow`                title / description / trailing control
//  - `SettingsToggle`             (SettingsPrimitives) a `SettingsRow` + switch
//  - `SettingsPickerRow`          a `SettingsRow` + segmented / menu picker
//  - `SettingsLinkRow`            "this lives elsewhere" pointer or web link
//  - `SettingsAdvancedDisclosure` collapsed-by-default power-user options
//  - `SettingsDestructiveZone`    reset / wipe actions, always last on a page
//
//  Visual language: the macOS System Settings grouped form. A section is a
//  plain sentence-case title above one flat rounded surface; the rows inside
//  carry no chrome of their own and are separated by inset hairlines. Rows
//  used *outside* a group (channel sheets, server sections) keep a
//  self-contained card so they still read as a control there.
//
//  Intel (macOS 13 Ventura): upstream #2950 file with three changes —
//  `SettingsGroup` splits its rows with `_VariadicView` instead of the
//  macOS 15 `Group(subviews:)`; `onChange` uses the single-value form; the
//  segmented picker is `ThemedSegmentedPicker` (native segmented pickers
//  render blank on Ventura, see `IntelVenturaControlGuardTests`). Colours
//  come from `ThemeManager.shared` like the rest of Intel's settings
//  primitives, not `@Environment(\.theme)`, whose default is the light
//  theme wherever a sheet or panel does not inject it.
//

import SwiftUI

// MARK: - Group Environment

private struct SettingsInGroupKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while rendering inside a `SettingsGroup` / `SettingsSection`
    /// surface. Row chrome reads it to drop its standalone card.
    var settingsInGroup: Bool {
        get { self[SettingsInGroupKey.self] }
        set { self[SettingsInGroupKey.self] = newValue }
    }
}

/// Shared metrics so the group, its rows, and its dividers line up.
enum SettingsGroupMetrics {
    static let horizontalInset: CGFloat = 16
    static let verticalInset: CGFloat = 12
    /// Rows without a description still get a comfortable hit target.
    static let rowMinHeight: CGFloat = 20
}

// MARK: - Settings Group

/// One flat grouped-form surface. Direct children become rows: each is inset
/// 16 × 12 and separated from the next by an inset hairline. Use it bare for
/// an untitled group (a lone toggle at the top of a page) or through
/// `SettingsSection`, which adds the title above.
struct SettingsGroup<Content: View>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        _VariadicView.Tree(SettingsGroupRows()) {
            content
        }
        .environment(\.settingsInGroup, true)
        .background(
            RoundedRectangle(cornerRadius: theme.radius.large, style: .continuous)
                .fill(theme.surface.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radius.large, style: .continuous)
                        .strokeBorder(theme.border.default, lineWidth: theme.stroke.default)
                )
        )
    }
}

/// Lays out a group's direct children as inset rows with a hairline between
/// each pair. `_VariadicView` has resolved a view builder into its children
/// since macOS 10.15; it stands in for `Group(subviews:)` (macOS 15).
private struct SettingsGroupRows: _VariadicView_MultiViewRoot {
    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        let lastID = children.last?.id
        VStack(alignment: .leading, spacing: 0) {
            ForEach(children) { child in
                child
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SettingsGroupMetrics.horizontalInset)
                    .padding(.vertical, SettingsGroupMetrics.verticalInset)
                if child.id != lastID {
                    SettingsGroupDivider()
                }
            }
        }
    }
}

/// The inset hairline between two rows of a group.
struct SettingsGroupDivider: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        Rectangle()
            .fill(theme.isDark ? theme.border.subtle : theme.border.default)
            .frame(height: 1)
            .padding(.leading, SettingsGroupMetrics.horizontalInset)
    }
}

/// The sentence-case label that sits above a group.
struct SettingsGroupTitle: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    let title: String

    var body: some View {
        Text(LocalizedStringKey(title), bundle: .module)
            .textStyle(.label, weight: 600, theme: theme)
            .foregroundColor(theme.text.primary)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 2)
    }
}

/// A group title with an optional live caption beside it ("1 connected ·
/// 12 tools") and a trailing accessory (search field, ⋯ menu). Use this
/// instead of `SettingsSection` when the header needs controls; pair it
/// with a `SettingsGroup` below.
struct SettingsSectionHeader<Accessory: View>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    let title: String
    /// Already-localized, dynamic caption; rendered verbatim.
    var caption: String? = nil
    @ViewBuilder let accessory: Accessory

    init(title: String, caption: String? = nil, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.caption = caption
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            SettingsGroupTitle(title: title)
            if let caption, !caption.isEmpty {
                Text(caption)
                    .textStyle(.footnote, theme: theme)
                    .foregroundColor(theme.text.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            accessory
        }
        .frame(minHeight: 22)
    }
}

/// The small caption below a group, for a one-line explanation of the
/// group as a whole.
struct SettingsGroupFooter: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(LocalizedStringKey(text), bundle: .module)
            .textStyle(.footnote, theme: theme)
            .foregroundColor(theme.text.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

// MARK: - Settings Page

/// Standard scaffold for a Management tab: a header (usually one of the
/// `ManagerHeader*` variants) above a scrolling column of `SettingsSection`
/// cards. Owns the entrance animation and the settings-search landing scroll
/// so tabs don't each carry a copy of that plumbing.
///
/// Landing is anchor-agnostic: any control tagged `settingsLandingAnchor`
/// inside `content` registers itself via `SettingsLandingAnchorsKey`, and the
/// page scrolls to it when the coordinator publishes that id. Ids that live on
/// other tabs are ignored because they never register here.
struct SettingsPage<Header: View, Content: View>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    @ViewBuilder let header: Header
    @ViewBuilder let content: Content

    @State private var hasAppeared = false

    init(@ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.header = header()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .managerHeaderEntrance(hasAppeared: hasAppeared)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        content
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                    .settingsPageColumn()
                }
                .opacity(hasAppeared ? 1 : 0)
                .settingsLandingScroll(proxy: proxy)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .onAppear {
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) {
                hasAppeared = true
            }
        }
    }
}

// MARK: - Settings Row

/// The one row shape used across settings: a title, an optional description
/// beneath it, and a trailing control (switch, picker, button, value). Flat
/// inside a `SettingsGroup` (the group draws the surface and dividers); a
/// self-contained card elsewhere.
struct SettingsRow<Trailing: View, Description: View>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    let title: String
    var badge: String? = nil
    /// Settings-search landing anchor for this row.
    var anchorId: String? = nil
    @ViewBuilder let description: Description
    @ViewBuilder let trailing: Trailing
    /// Intel: set by the plain-string init for "". An empty `Text` still
    /// takes a line, which pushed the title above the trailing control.
    private var omitsDescription = false

    init(
        title: String,
        badge: String? = nil,
        anchorId: String? = nil,
        @ViewBuilder description: () -> Description,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.badge = badge
        self.anchorId = anchorId
        self.description = description()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(title), bundle: .module)
                        .textStyle(.label, theme: theme)
                        .foregroundStyle(theme.text.primary)
                    if let badge {
                        Text(LocalizedStringKey(badge), bundle: .module)
                            .textStyle(.footnote, weight: 500, theme: theme)
                            .foregroundStyle(theme.text.link)
                    }
                }
                if !omitsDescription {
                    description
                        .textStyle(.footnote, theme: theme)
                        .foregroundStyle(theme.text.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            trailing
        }
        .settingsRowChrome()
        .settingsLandingAnchor(anchorId)
    }
}

// MARK: - Row chrome

extension View {
    /// The canonical settings-row surface. Inside a `SettingsGroup` this is
    /// just a min-height so the group's inset + dividers do the framing; on
    /// its own it is the 12pt-padded, 10pt-rounded `inputBackground` card
    /// hand-built rows relied on. `SettingsRow` (and therefore
    /// `SettingsToggle`) uses it; custom-layout rows apply it directly.
    func settingsRowChrome() -> some View {
        modifier(SettingsRowChrome())
    }
}

private struct SettingsRowChrome: ViewModifier {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }
    @Environment(\.settingsInGroup) private var inGroup

    func body(content: Content) -> some View {
        if inGroup {
            content
                .frame(maxWidth: .infinity, minHeight: SettingsGroupMetrics.rowMinHeight, alignment: .leading)
                // Intel (Rosy builds 84 and 85): on Ventura the rows inside the
                // Advanced disclosure were proposed a tiny height and this
                // min-height frame accepted it, so every switch row came out
                // 20 pt tall (plus the group inset) whatever its text, and the
                // text ran over the hairlines. A `fixedSize` inside the frame
                // did not help (build 85); outside it, the row takes its own
                // height. No row using this chrome holds a scroll view.
                .fixedSize(horizontal: false, vertical: true)
        } else {
            content
                .padding(12)
                .settingsControlSurface(theme)
        }
    }
}

extension SettingsRow where Description == Text {
    /// Plain-string description convenience. An empty description renders
    /// nothing beneath the title.
    init(
        title: String,
        description: String,
        badge: String? = nil,
        anchorId: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(
            title: title,
            badge: badge,
            anchorId: anchorId,
            description: { Text(LocalizedStringKey(description), bundle: .module) },
            trailing: trailing
        )
        omitsDescription = description.isEmpty
    }
}

// MARK: - Settings Picker Row

/// A `SettingsRow` whose trailing control is a picker. Segmented for a few
/// short options (permission Ask / Deny / Allow), menu for longer lists.
struct SettingsPickerRow<Value: Hashable>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    enum Style {
        case segmented
        case menu
    }

    struct Option: Identifiable {
        let value: Value
        let label: String
        var id: Value { value }

        init(_ value: Value, _ label: String) {
            self.value = value
            self.label = label
        }
    }

    let title: String
    var description: String = ""
    var anchorId: String? = nil
    var style: Style = .segmented
    let options: [Option]
    @Binding var selection: Value

    init(
        title: String,
        description: String = "",
        anchorId: String? = nil,
        style: Style = .segmented,
        selection: Binding<Value>,
        options: [Option]
    ) {
        self.title = title
        self.description = description
        self.anchorId = anchorId
        self.style = style
        self.options = options
        self._selection = selection
    }

    var body: some View {
        SettingsRow(title: title, description: description, anchorId: anchorId) {
            picker
        }
    }

    @ViewBuilder
    private var picker: some View {
        switch style {
        case .segmented:
            ThemedSegmentedPicker(
                selection: $selection,
                options: options.map { (value: $0.value, title: $0.label) }
            )
            .fixedSize()
        case .menu:
            Menu {
                ForEach(options) { option in
                    Button {
                        selection = option.value
                    } label: {
                        HStack {
                            Text(LocalizedStringKey(option.label), bundle: .module)
                            if option.value == selection {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(
                        LocalizedStringKey(options.first { $0.value == selection }?.label ?? ""),
                        bundle: .module
                    )
                    .textStyle(.caption, weight: 500, theme: theme)
                    .foregroundColor(theme.text.primary)
                    .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(theme.tertiaryText)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: theme.controlSize.compactHeight)
                .settingsControlSurface(theme)
            }
            .themedMenu()
            .fixedSize()
        }
    }
}

// MARK: - Settings Link Row

/// A row that takes the user somewhere else: another settings tab that owns
/// the control ("Context Window Cap lives under Server → Cache"), or a web
/// page (Terms of Service). Keeps pointer rows from being rebuilt as bespoke
/// HStacks on every tab.
struct SettingsLinkRow: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    let title: String
    var description: String = ""
    var icon: String = "arrow.up.right.square"
    var actionTitle: String = "Open"
    var anchorId: String? = nil
    let action: () -> Void

    @State private var isHovering = false

    init(
        title: String,
        description: String = "",
        icon: String = "arrow.up.right.square",
        actionTitle: String = "Open",
        anchorId: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.description = description
        self.icon = icon
        self.actionTitle = actionTitle
        self.anchorId = anchorId
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            SettingsRow(title: title, description: description, anchorId: anchorId) {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(actionTitle), bundle: .module)
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(theme.accentColor)
                .opacity(isHovering ? 0.8 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { isHovering = $0 }
    }
}

// MARK: - Advanced Disclosure

/// Collapsed-by-default home for power-user options, so a page's everyday
/// controls stay short. Opens automatically when a settings-search result
/// lands on one of `anchorIds` (the ids of controls rendered inside), so a
/// tucked-away setting is still one click away from the search field.
struct SettingsAdvancedDisclosure<Content: View>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }
    @Environment(\.settingsLandingPending) private var pendingLanding

    let title: String
    /// Landing anchor ids of the controls inside. A pending landing on any of
    /// them expands the disclosure before the page scrolls to it.
    let anchorIds: Set<String>
    @ViewBuilder let content: Content

    @State private var isExpanded = false

    init(
        title: String = "Advanced",
        anchorIds: Set<String> = [],
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.anchorIds = anchorIds
        self.content = content()
    }

    var body: some View {
        // One group: a disclosure row, then — when open — the tucked-away
        // controls as further rows of the same surface.
        SettingsGroup {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Text(LocalizedStringKey(title), bundle: .module)
                        .textStyle(.label, theme: theme)
                        .foregroundColor(theme.text.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.tertiaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .frame(maxWidth: .infinity, minHeight: SettingsGroupMetrics.rowMinHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isExpanded ? Text("Expanded", bundle: .module) : Text("Collapsed", bundle: .module))

            if isExpanded {
                content
            }
        }
        .onAppear { expandIfLanding(pendingLanding) }
        .onChange(of: pendingLanding) { id in expandIfLanding(id) }
    }

    private func expandIfLanding(_ id: String?) {
        guard let id, !isExpanded, anchorIds.contains(id) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            isExpanded = true
        }
    }
}

// MARK: - Destructive Zone

/// The group that closes a page: factory reset, identity reset, wipe caches.
/// Same surface as every other group — the red lives on the action button,
/// not on a tinted card. Always place this last so nothing routine sits
/// below it.
struct SettingsDestructiveZone<Content: View>: View {
    let title: String
    var anchorId: String? = nil
    @ViewBuilder let content: Content

    init(title: String = "Danger Zone", anchorId: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.anchorId = anchorId
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: title)
            SettingsGroup {
                content
            }
        }
        .settingsLandingAnchor(anchorId)
    }
}

/// One action inside a `SettingsDestructiveZone`.
struct SettingsDestructiveRow: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    enum Severity {
        case warning
        case destructive
    }

    let title: String
    let description: String
    let actionTitle: String
    var severity: Severity = .destructive
    var anchorId: String? = nil
    let action: () -> Void

    init(
        title: String,
        description: String,
        actionTitle: String,
        severity: Severity = .destructive,
        anchorId: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.description = description
        self.actionTitle = actionTitle
        self.severity = severity
        self.anchorId = anchorId
        self.action = action
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title), bundle: .module)
                    .textStyle(.label, theme: theme)
                    .foregroundColor(theme.text.primary)
                Text(LocalizedStringKey(description), bundle: .module)
                    .textStyle(.footnote, theme: theme)
                    .foregroundColor(theme.text.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: action) {
                Text(LocalizedStringKey(actionTitle), bundle: .module)
            }
            .buttonStyle(
                SettingsButtonStyle(isDestructive: severity == .destructive, isCompact: true))
            .pointingHandCursor()
        }
        .settingsRowChrome()
        .settingsLandingAnchor(anchorId)
    }
}
