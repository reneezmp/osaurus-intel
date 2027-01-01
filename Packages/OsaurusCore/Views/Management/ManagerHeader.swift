//
//  ManagerHeader.swift
//  osaurus
//
//  Unified header component for all management views.
//  Provides consistent styling for titles, actions, sub-tabs, and search.
//

import SwiftUI

// MARK: - Header Entrance

extension View {
    /// The standard management-tab header entrance (upstream #2950): fade +
    /// small downward settle on the house spring. The −10pt slide collapses to
    /// an opacity-only fade under Reduce Motion.
    func managerHeaderEntrance(hasAppeared: Bool) -> some View {
        modifier(ManagerHeaderEntranceModifier(hasAppeared: hasAppeared))
    }
}

private struct ManagerHeaderEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hasAppeared: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hasAppeared ? 1 : 0)
            .offset(y: hasAppeared || reduceMotion ? 0 : -10)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: hasAppeared)
    }
}

// MARK: - Manager Header

/// A unified header component for management views.
/// Use the specific initializers for different configurations:
/// - `ManagerHeader(title:subtitle:)` for simple headers
/// - `ManagerHeaderWithActions` for headers with action buttons
/// - `ManagerHeaderWithTabs` for headers with tabs row
/// - `ManagerHeaderFull` for headers with both actions and tabs
struct ManagerHeader: View {
    @Environment(\.theme) private var theme

    let title: String
    let subtitle: String?
    let count: Int?

    init(title: String, subtitle: String? = nil, count: Int? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.count = count
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                ManagerHeaderIdentity(title: title, subtitle: subtitle, count: count)

                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .settingsPageColumn()
        // Same surface as the content below: no header band (upstream #2950).
        .background(theme.primaryBackground)
    }
}

/// Title, collection size and one-line explanation, shared by the headers.
struct ManagerHeaderIdentity: View {
    @Environment(\.theme) private var theme

    let title: String
    let subtitle: String?
    let count: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(LocalizedStringKey(title), bundle: .module)
                    .textStyle(.title, theme: theme)
                    .foregroundColor(theme.text.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)

                if let count, count > 0 {
                    Text("\(count)", bundle: .module)
                        .textStyle(.footnote, weight: 600, theme: theme)
                        .foregroundColor(theme.text.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(theme.surface.disabled))
                }
            }

            if let subtitle, !subtitle.isEmpty {
                Text(LocalizedStringKey(subtitle), bundle: .module)
                    .textStyle(.bodySmall, theme: theme)
                    .foregroundColor(theme.text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .layoutPriority(1)
    }
}

/// The title with its buttons beside it. In a narrow window they go under the
/// title, which would otherwise shrink to a few letters, and wrap.
private struct ManagerHeaderTopRow<Actions: View>: View {
    let title: String
    let subtitle: String?
    let count: Int?
    @ViewBuilder let actions: Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ManagerHeaderIdentity(title: title, subtitle: subtitle, count: count)
                    .frame(minWidth: 0, idealWidth: 230, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { actions }
            }
            VStack(alignment: .leading, spacing: 12) {
                ManagerHeaderIdentity(title: title, subtitle: subtitle, count: count)
                FlowLayout(spacing: 8) { actions }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Manager Header With Actions

/// Header with action buttons on the right side
struct ManagerHeaderWithActions<Actions: View>: View {
    @Environment(\.theme) private var theme

    let title: String
    let subtitle: String?
    let count: Int?
    @ViewBuilder let actions: Actions

    init(
        title: String,
        subtitle: String? = nil,
        count: Int? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.subtitle = subtitle
        self.count = count
        self.actions = actions()
    }

    var body: some View {
        ManagerHeaderTopRow(title: title, subtitle: subtitle, count: count) { actions }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .settingsPageColumn()
        // Same surface as the content below: no header band (upstream #2950).
        .background(theme.primaryBackground)
    }
}

// MARK: - Manager Header With Tabs

/// Header with a second row for tabs/search
struct ManagerHeaderWithTabs<Actions: View, TabsRow: View>: View {
    @Environment(\.theme) private var theme

    let title: String
    let subtitle: String?
    let count: Int?
    @ViewBuilder let actions: Actions
    @ViewBuilder let tabsRow: TabsRow

    init(
        title: String,
        subtitle: String? = nil,
        count: Int? = nil,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder tabsRow: () -> TabsRow
    ) {
        self.title = title
        self.subtitle = subtitle
        self.count = count
        self.actions = actions()
        self.tabsRow = tabsRow()
    }

    var body: some View {
        VStack(spacing: 16) {
            ManagerHeaderTopRow(title: title, subtitle: subtitle, count: count) { actions }

            tabsRow
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .settingsPageColumn()
        // Same surface as the content below: no header band (upstream #2950).
        .background(theme.primaryBackground)
    }
}

// MARK: - Header Primary Button

/// Accent-filled button for primary actions (Create, Add, etc.)
struct HeaderPrimaryButton: View {
    @Environment(\.theme) private var theme

    let title: String
    let icon: String?
    let action: () -> Void

    init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(LocalizedStringKey(title), bundle: .module)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(HeaderButtonStyle(theme: theme, kind: .primary))
    }
}

/// The shared 1.x button surface, on the header's own theme.
private struct HeaderButtonStyle: ButtonStyle {
    let theme: ThemeProtocol
    let kind: ThemeActionKind
    var isSquare = false

    func makeBody(configuration: Configuration) -> some View {
        SettingsButtonSurface(
            theme: theme, kind: kind, isPressed: configuration.isPressed, isSquare: isSquare,
            label: configuration.label)
    }
}

// MARK: - Header Secondary Button

/// Subtle background button for secondary actions (Import, Reset, etc.)
struct HeaderSecondaryButton: View {
    @Environment(\.theme) private var theme

    let title: String
    let icon: String?
    let action: () -> Void

    init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                }
                Text(LocalizedStringKey(title), bundle: .module)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(HeaderButtonStyle(theme: theme, kind: .secondary))
    }
}

// MARK: - Header Icon Button

/// Icon-only button for compact actions (Refresh, etc.)
struct HeaderIconButton: View {
    @Environment(\.theme) private var theme

    let icon: String
    let action: () -> Void
    var isLoading: Bool = false
    var help: String? = nil

    init(_ icon: String, isLoading: Bool = false, help: String? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.isLoading = isLoading
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if isLoading {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(HeaderButtonStyle(theme: theme, kind: .secondary, isSquare: true))
        .disabled(isLoading)
        .help(help.map { Text(LocalizedStringKey($0), bundle: .module) } ?? Text(""))
    }
}

// MARK: - Header Tabs Row

/// Standard tabs row with AnimatedTabSelector and optional search
struct HeaderTabsRow<Tab: AnimatedTabItem>: View where Tab.AllCases: RandomAccessCollection {
    @Environment(\.theme) private var theme

    @Binding var selection: Tab
    /// Optional subset of tabs to render (nil == all cases), forwarded to
    /// `AnimatedTabSelector` for callers that hide tabs conditionally.
    var tabs: [Tab]?
    var counts: [Tab: Int]?
    var badges: [Tab: Int]?
    @Binding var searchText: String
    var searchPlaceholder: LocalizedStringKey
    var showSearch: Bool

    init(
        selection: Binding<Tab>,
        tabs: [Tab]? = nil,
        counts: [Tab: Int]? = nil,
        badges: [Tab: Int]? = nil,
        searchText: Binding<String> = .constant(""),
        searchPlaceholder: LocalizedStringKey = "Search",
        showSearch: Bool = true
    ) {
        self._selection = selection
        self.tabs = tabs
        self.counts = counts
        self.badges = badges
        self._searchText = searchText
        self.searchPlaceholder = searchPlaceholder
        self.showSearch = showSearch
    }

    var body: some View {
        HStack(spacing: 12) {
            AnimatedTabSelector(
                selection: $selection,
                tabs: tabs,
                counts: counts,
                badges: badges
            )

            Spacer()

            if showSearch {
                SearchField(text: $searchText, placeholder: searchPlaceholder, width: 200)
            }
        }
    }
}

// Convenience initializer for tabs-only (no search)
extension HeaderTabsRow {
    init(
        selection: Binding<Tab>,
        counts: [Tab: Int]? = nil,
        badges: [Tab: Int]? = nil
    ) {
        self._selection = selection
        self.counts = counts
        self.badges = badges
        self._searchText = .constant("")
        self.searchPlaceholder = ""
        self.showSearch = false
    }
}

// MARK: - Preview

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        VStack(spacing: 0) {
            ManagerHeader(title: "Server", subtitle: "Developer tools and API reference")

            Divider()

            ManagerHeaderWithActions(
                title: "Agents",
                subtitle: "Create custom assistant personalities",
                count: 4
            ) {
                HeaderIconButton("arrow.clockwise", help: "Refresh") {}
                HeaderSecondaryButton("Import", icon: "square.and.arrow.down") {}
                HeaderPrimaryButton("Create Agent", icon: "plus") {}
            }
        }
        .frame(width: 700)
        .background(Color.black)
        .environment(\.theme, DarkTheme())
    }
#endif
