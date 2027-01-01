//
//  AnimatedTabSelector.swift
//  osaurus
//
//  Modern animated tab selector with sliding indicator using matchedGeometryEffect.
//  Used for sub-navigation within Models and Tools views.
//

import SwiftUI

// MARK: - Tab Item Protocol

protocol AnimatedTabItem: Hashable, CaseIterable {
    var title: String { get }
}

// MARK: - Animated Tab Selector

struct AnimatedTabSelector<Tab: AnimatedTabItem>: View where Tab.AllCases: RandomAccessCollection {
    @Environment(\.theme) private var theme
    @Binding var selection: Tab
    /// Tabs to render, in order. Defaults to every case; callers with a
    /// dynamic subset (e.g. Themes only shows filters that have results) pass
    /// their own list so empty tabs don't clutter the selector.
    let tabs: [Tab]
    let counts: [Tab: Int]?
    let badges: [Tab: Int]?
    /// Tabs with unsaved edits, shown with a dot.
    let marked: Set<Tab>

    @Namespace private var tabNamespace

    init(
        selection: Binding<Tab>,
        tabs: [Tab]? = nil,
        counts: [Tab: Int]? = nil,
        badges: [Tab: Int]? = nil,
        marked: Set<Tab> = []
    ) {
        self._selection = selection
        self.tabs = tabs ?? Array(Tab.allCases)
        self.counts = counts
        self.badges = badges
        self.marked = marked
    }

    /// Tabs never shrink, so a row wider than its place scrolls sideways
    /// instead of pushing the page past the window (German Voice tabs in a
    /// narrow window, 2026-12-31).
    var body: some View {
        ScrollViewReader { proxy in
            SidewaysScroll { strip }
                // A tab opened from Settings search can be past the edge.
                .onAppear { proxy.scrollTo(selection) }
                .onChange(of: selection) { proxy.scrollTo($0) }
        }
        // Beside a Spacer, take the width the tabs need first.
        .layoutPriority(1)
    }

    private var strip: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.self) { tab in
                AnimatedTabButton(
                    tab: tab,
                    isSelected: selection == tab,
                    count: counts?[tab],
                    badge: badges?[tab],
                    isMarked: marked.contains(tab),
                    namespace: tabNamespace
                ) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        selection = tab
                    }
                }
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
                .fill(theme.surface.raised)
        )
    }
}

// MARK: - Animated Tab Button

private struct AnimatedTabButton<Tab: AnimatedTabItem>: View {
    @Environment(\.theme) private var theme

    let tab: Tab
    let isSelected: Bool
    let count: Int?
    let badge: Int?
    let isMarked: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(tab.title)
                    .textStyle(.label, theme: theme)
                    .foregroundColor(isSelected ? theme.primaryText : theme.secondaryText)

                if let count = count {
                    Text("\(count)", bundle: .module)
                        .textStyle(.footnote, weight: 600, theme: theme)
                        .foregroundColor(isSelected ? theme.text.secondary : theme.text.tertiary)
                }

                if isMarked {
                    Circle()
                        .fill(theme.warningColor)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel(Text("Unsaved changes", bundle: .module))
                }

                if let badge = badge, badge > 0 {
                    Text("\(badge)", bundle: .module)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(theme.ink(on: theme.warningColor))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(theme.warningColor)
                        )
                }
            }
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(minHeight: 24)
            .background(
                // Previously used `.matchedGeometryEffect(id: "tab_indicator",
                // in: namespace)` inside the `isSelected` branch. Every
                // `AnimatedTabButton` shares the same namespace + id, so during
                // selection transitions SwiftUI can briefly have two rows both
                // claim to be the geometry source, tripping a Debug-only
                // precondition (same crash signature as SidebarNavigation).
                // Switched to a conditional fill + animation: keeps the
                // selected fade, drops the cross-row slide that the
                // geometry effect was providing.
                RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.surface.selected
                            : (isHovering ? theme.surface.hover : Color.clear)
                    )
                    // Light themes paint the selected fill close to the track,
                    // so a hairline marks it (upstream).
                    .overlay(
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .strokeBorder(
                                isSelected && !theme.isDark ? theme.border.strong : Color.clear,
                                lineWidth: theme.stroke.default)
                    )
                    .animation(.easeOut(duration: 0.2), value: isSelected)
                    .animation(.easeOut(duration: 0.15), value: isHovering)
            )
            .contentShape(RoundedRectangle(cornerRadius: segmentRadius))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .buttonStyle(PlainButtonStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }

    private var segmentRadius: CGFloat { max(0, theme.radius.medium - 4) }
}

// MARK: - Tools Tab (for ToolsManagerView)

enum ToolsTab: String, CaseIterable, AnimatedTabItem {
    /// MCP services: configured services + the browsable Directory. Default tab.
    case services = "Services"
    /// Every usable tool grouped by source, with per-tool permissions.
    case all = "All"
    /// Raw value predates the "Plugins" title; kept for deep-link stability.
    case nativePlugins = "Native Plugins"

    var title: String {
        switch self {
        case .services: return L("Services")
        case .all: return L("All Tools")
        case .nativePlugins: return L("Plugins")
        }
    }

    /// Resolves a deep-link raw value, accepting the legacy tab names
    /// ("Connections" / "MCP" / "Remote" / "Available" / "Sandbox") that
    /// pre-date the current Services / All Tools / Plugins layout (upstream
    /// #2950; Intel's own old names were Available / Remote / Sandbox).
    static func resolved(from rawValue: String) -> ToolsTab? {
        if let tab = ToolsTab(rawValue: rawValue) { return tab }
        switch rawValue.lowercased() {
        case "connections", "connection", "mcp", "remote", "services", "service": return .services
        case "available", "all tools": return .all
        case "sandbox", "custom": return .all
        case "plugins", "native plugins": return .nativePlugins
        default: return nil
        }
    }
}

// MARK: - Skills Tab (for SkillsView)

/// Source-based filters for the Skills library (upstream #2050). Every
/// installed skill is automatically available to custom agents, so the tabs
/// slice by where a skill came from rather than by an enablement state.
/// The third tab (Claude Plugins) is the marketplace (`W-skills-plugins-import`).
enum SkillsTab: String, CaseIterable, AnimatedTabItem {
    case all = "All"
    case custom = "Custom"
    case claudePlugins = "Claude Plugins"

    var title: String {
        switch self {
        case .all: return L("All")
        case .custom: return L("Custom")
        case .claudePlugins: return L("Claude Plugins")
        }
    }
}

// MARK: - Plugins Tab (for PluginsView)

enum PluginsTab: String, CaseIterable, AnimatedTabItem {
    case installed = "Installed"
    case browse = "Browse"

    var title: String {
        switch self {
        case .installed: return L("Installed")
        case .browse: return L("Browse")
        }
    }
}

// MARK: - Preview

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        struct PreviewWrapper: View {
            @State private var modelTab: ModelListTab = .all
            @State private var toolsTab: ToolsTab = .available
            @State private var pluginsTab: PluginsTab = .installed

            var body: some View {
                VStack(spacing: 40) {
                    AnimatedTabSelector(
                        selection: $modelTab,
                        counts: [.all: 150, .downloaded: 3]
                    )

                    AnimatedTabSelector(
                        selection: $toolsTab,
                        counts: [.available: 8, .remote: 2]
                    )

                    AnimatedTabSelector(
                        selection: $pluginsTab,
                        counts: [.installed: 3, .browse: 24],
                        badges: [.browse: 2]
                    )
                }
                .padding(40)
                .background(Color(hex: "f9fafb"))
            }
        }

        return PreviewWrapper()
    }
#endif
