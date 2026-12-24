//
//  SidebarNavigation.swift
//  osaurus
//
//  A reusable sidebar navigation component with collapsible state,
//  animated selection, hover effects, and search functionality.
//  Inspired by macOS System Settings.
//

import SwiftUI

// MARK: - Sidebar Item Data

/// Data model representing a single item in the sidebar navigation.
struct SidebarItemData: Identifiable, Hashable {
    let id: String
    let icon: String
    let label: String
    var badge: Int?
    var badgeHighlight: Bool = false
    /// When `true`, the row is rendered greyed-out and non-interactive.
    /// Used on the Intel fork to flag tabs whose backing subsystem is
    /// amputated (see `ManagementTab.isAvailableOnIntel`). Apple Silicon
    /// builds always pass `false`.
    var isDisabled: Bool = false
    /// Tooltip shown on hover when `isDisabled` is `true`. Defaults to
    /// the item's normal label tooltip when nil.
    var disabledHelp: String? = nil

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: SidebarItemData, rhs: SidebarItemData) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Sidebar Section Data

/// A labeled group of sidebar items. Sections render a small uppercase
/// header when the sidebar is expanded and a thin divider when collapsed.
/// A section with no items is skipped entirely (no header, no divider) —
/// callers don't need to pre-filter empty groups themselves.
struct SidebarSectionData: Identifiable {
    let id: String
    let title: String
    let items: [SidebarItemData]
    /// Collapsible sections hide their rows behind a persistent header switch.
    var isCollapsible: Bool = false
}

enum SidebarSectionExpansion {
    static let defaultsKey = "settingsSidebarExpandedSections"
    /// Posted after the expansion set persists, so open settings tabs can
    /// react to the Developer Tools switch without relaunching (upstream).
    static let changed = Notification.Name("sidebarSectionExpansionChanged")

    static var isDeveloperToolsOn: Bool {
        UserDefaults.standard.stringArray(forKey: defaultsKey)?
            .contains(ManagementSection.developerTools.rawValue) ?? false
    }

    /// Flips one section's switch. Switching a section off while its tab is
    /// selected moves the selection to `fallbackSelection`; otherwise the
    /// selected row would keep the section's tabs on screen (upstream #3621).
    static func toggle(
        _ sectionId: String,
        itemIds: [String],
        in expanded: Set<String>,
        selection: String,
        fallbackSelection: String?
    ) -> (expanded: Set<String>, selection: String?) {
        var expanded = expanded
        guard expanded.remove(sectionId) != nil else {
            expanded.insert(sectionId)
            return (expanded, nil)
        }
        guard itemIds.contains(selection), let fallbackSelection, fallbackSelection != selection else {
            return (expanded, nil)
        }
        return (expanded, fallbackSelection)
    }
}

// MARK: - Layout Constants

private enum SidebarLayout {
    // Wide enough for the longest tab labels ("Local Models", "Cloud
    // Models") to render on one line next to their badges.
    static let expandedWidth: CGFloat = 240
    static let collapsedWidth: CGFloat = 64
    static let topPadding: CGFloat = 26
    static let bottomPadding: CGFloat = 16
    static let expandedHorizontalPadding: CGFloat = 12
    static let collapsedHorizontalPadding: CGFloat = 8
    static let expandedItemSpacing: CGFloat = 4
    static let collapsedItemSpacing: CGFloat = 6
}

// MARK: - Sidebar Navigation

/// A sidebar navigation container that displays a list of items with selection state,
/// optional badges, and a content area that changes based on selection.
struct SidebarNavigation<Content: View, Footer: View>: View {

    // MARK: Properties

    @Environment(\.theme) private var theme
    @Binding var selection: String
    @Binding var searchText: String
    let sections: [SidebarSectionData]
    let content: (String) -> Content
    let footer: () -> Footer

    @State private var isCollapsed = false
    @State private var canScrollDown = true
    @State private var expandedCollapsibleSections: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: SidebarSectionExpansion.defaultsKey) ?? []
    )
    @Namespace private var sidebarNamespace

    private var sidebarWidth: CGFloat {
        isCollapsed ? SidebarLayout.collapsedWidth : SidebarLayout.expandedWidth
    }

    /// Non-empty sections, in order. Filtering here (rather than requiring
    /// callers to pre-filter) is what guarantees a group with no available
    /// tabs never renders an empty header.
    private var visibleSections: [SidebarSectionData] {
        sections.filter { !$0.items.isEmpty }
    }

    // MARK: Initialization

    init(
        selection: Binding<String>,
        searchText: Binding<String>,
        sections: [SidebarSectionData],
        @ViewBuilder content: @escaping (String) -> Content,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self._selection = selection
        self._searchText = searchText
        self.sections = sections
        self.content = content
        self.footer = footer
    }

    /// Convenience for a flat, unlabeled item list (previews, simple uses).
    init(
        selection: Binding<String>,
        searchText: Binding<String>,
        items: [SidebarItemData],
        @ViewBuilder content: @escaping (String) -> Content,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.init(
            selection: selection,
            searchText: searchText,
            sections: [SidebarSectionData(id: "main", title: "", items: items)],
            content: content,
            footer: footer
        )
    }

    // MARK: Body

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            divider
            contentArea
        }
        .ignoresSafeArea(edges: .top)
    }
}

// MARK: - Sidebar Components

private extension SidebarNavigation {

    var sidebar: some View {
        VStack(alignment: isCollapsed ? .center : .leading, spacing: 0) {
            collapseToggle
            if !isCollapsed { searchField }
            itemList
            if !isCollapsed {
                footer()
                    .padding(.top, 8)
                    .overlay(alignment: .top) { footerScrollShadow }
            }
        }
        .padding(.top, SidebarLayout.topPadding)
        .padding(.bottom, SidebarLayout.bottomPadding)
        .padding(
            .horizontal,
            isCollapsed ? SidebarLayout.collapsedHorizontalPadding : SidebarLayout.expandedHorizontalPadding
        )
        .frame(width: sidebarWidth)
        .background(theme.sidebarBackground)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isCollapsed)
    }

    var collapseToggle: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                isCollapsed.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(theme.secondaryText)
                .frame(width: isCollapsed ? 44 : 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.tertiaryBackground.opacity(0.5))
                )
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? Text(localized: "Expand Sidebar") : Text(localized: "Collapse Sidebar"))
        .frame(maxWidth: .infinity, alignment: isCollapsed ? .center : .trailing)
        .padding(.bottom, isCollapsed ? 12 : 8)
    }

    var searchField: some View {
        SettingsSidebarSearchField(text: $searchText)
            .padding(.bottom, 8)
    }

    var itemList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(
                    alignment: isCollapsed ? .center : .leading,
                    spacing: isCollapsed ? SidebarLayout.collapsedItemSpacing : SidebarLayout.expandedItemSpacing
                ) {
                    ForEach(Array(visibleSections.enumerated()), id: \.element.id) { index, section in
                        sectionHeader(for: section, isFirst: index == 0)

                        if showsItems(for: section) {
                            ForEach(section.items) { item in
                                SidebarItemView(
                                    item: item,
                                    isSelected: selection == item.id,
                                    isCollapsed: isCollapsed,
                                    namespace: sidebarNamespace
                                ) {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        selection = item.id
                                    }
                                }
                                .id(item.id)
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .onAppear { canScrollDown = false }
                        .onDisappear { canScrollDown = true }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selection) { newValue in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
            .onAppear {
                // Ensure initial selection is visible
                proxy.scrollTo(selection, anchor: .center)
            }
        }
    }

    func showsItems(for section: SidebarSectionData) -> Bool {
        guard section.isCollapsible else { return true }
        return expandedCollapsibleSections.contains(section.id)
            || section.items.contains { $0.id == selection }
    }

    func toggleSectionExpansion(_ section: SidebarSectionData) {
        let result = SidebarSectionExpansion.toggle(
            section.id,
            itemIds: section.items.map(\.id),
            in: expandedCollapsibleSections,
            selection: selection,
            fallbackSelection: sections.first?.items.first?.id
        )
        withAnimation(.easeOut(duration: 0.2)) {
            expandedCollapsibleSections = result.expanded
            if let newSelection = result.selection {
                selection = newSelection
            }
        }
        UserDefaults.standard.set(
            Array(expandedCollapsibleSections).sorted(),
            forKey: SidebarSectionExpansion.defaultsKey
        )
        NotificationCenter.default.post(name: SidebarSectionExpansion.changed, object: nil)
    }

    /// Group label when expanded; a thin divider between groups when
    /// collapsed (the collapsed rail has no room for text, but a divider
    /// still lets the disabled "not on this Mac" rows read as one cluster
    /// rather than blending into the row above). An untitled section (the
    /// flat-list convenience init) renders neither.
    @ViewBuilder
    func sectionHeader(for section: SidebarSectionData, isFirst: Bool) -> some View {
        if !section.title.isEmpty {
            if isCollapsed {
                if !isFirst {
                    Rectangle()
                        .fill(theme.primaryBorder.opacity(0.6))
                        .frame(width: 24, height: 1)
                        .padding(.vertical, 4)
                }
            } else if section.isCollapsible {
                SidebarCollapsibleSectionHeader(
                    title: section.title,
                    isExpanded: expandedCollapsibleSections.contains(section.id),
                    topPadding: isFirst ? 4 : 16
                ) {
                    toggleSectionExpansion(section)
                }
            } else {
                SidebarSectionHeader(title: section.title, topPadding: isFirst ? 4 : 16)
            }
        }
    }

    var footerScrollShadow: some View {
        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.18), location: 0),
                .init(color: Color.black.opacity(0.06), location: 0.5),
                .init(color: Color.black.opacity(0), location: 1),
            ],
            startPoint: .bottom,
            endPoint: .top
        )
        .frame(height: 24)
        .offset(y: -24)
        .opacity(canScrollDown ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: canScrollDown)
        .allowsHitTesting(false)
    }

    var divider: some View {
        Rectangle()
            .fill(theme.primaryBorder)
            .frame(width: 1)
            .ignoresSafeArea(edges: .top)
    }

    var contentArea: some View {
        ZStack {
            content(selection)
                .id(selection)
                .transition(.opacity.animation(.easeOut(duration: 0.15)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: selection)
    }
}

// MARK: - Convenience Initializer (No Footer)

extension SidebarNavigation where Footer == EmptyView {
    init(
        selection: Binding<String>,
        searchText: Binding<String>,
        items: [SidebarItemData],
        @ViewBuilder content: @escaping (String) -> Content
    ) {
        self.init(
            selection: selection,
            searchText: searchText,
            items: items,
            content: content,
            footer: { EmptyView() }
        )
    }
}

// MARK: - Sidebar Item View

/// Individual item row in the sidebar with selection and hover states.
private struct SidebarItemView: View {

    @Environment(\.theme) private var theme

    let item: SidebarItemData
    let isSelected: Bool
    let isCollapsed: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            if isCollapsed {
                collapsedContent
            } else {
                expandedContent
            }
        }
        .buttonStyle(.plain)
        .disabled(item.isDisabled)
        .opacity(item.isDisabled ? 0.45 : 1.0)
        .help(item.isDisabled ? (item.disabledHelp ?? item.label) : item.label)
        .onHover { hovering in
            // Suppress the hover-state animation when the row is
            // disabled so it doesn't visually "respond" to mouse
            // movement, reinforcing the not-clickable affordance.
            guard !item.isDisabled else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    // MARK: Collapsed State

    private var collapsedContent: some View {
        ZStack {
            Image(systemName: item.icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(isSelected ? theme.accentColor : theme.secondaryText)
                .symbolRenderingMode(.hierarchical)

            if item.badge != nil {
                collapsedBadge
            }
        }
        .frame(width: 44, height: 40)
        .background(collapsedBackground)
        .overlay(collapsedBorder)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .help(item.label)
    }

    private var collapsedBadge: some View {
        Circle()
            .fill(item.badgeHighlight ? theme.accentColor : theme.tertiaryBackground)
            .overlay(
                Circle().stroke(
                    item.badgeHighlight ? theme.accentColor.opacity(0.5) : theme.primaryBorder.opacity(0.5),
                    lineWidth: 0.5
                )
            )
            .frame(width: 8, height: 8)
            .offset(x: 12, y: -12)
    }

    private var collapsedBackground: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(
                isSelected
                    ? theme.sidebarSelectedBackground
                    : (isHovering ? theme.tertiaryBackground.opacity(0.6) : Color.clear)
            )
    }

    private var collapsedBorder: some View {
        RoundedRectangle(cornerRadius: 10)
            .stroke(isSelected ? theme.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
    }

    // MARK: Expanded State

    private var expandedContent: some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(isSelected ? theme.accentColor : theme.secondaryText)
                .frame(width: 24)

            Text(item.label)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular, design: .rounded))
                .foregroundColor(isSelected ? theme.primaryText : theme.secondaryText)

            Spacer()

            if let badge = item.badge, badge > 0 {
                expandedBadge(count: badge)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(expandedBackground)
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }

    private func expandedBadge(count: Int) -> some View {
        Text("\(count)", bundle: .module)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundColor(item.badgeHighlight ? .white : theme.secondaryText)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(item.badgeHighlight ? theme.accentColor : theme.tertiaryBackground))
    }

    private var expandedBackground: some View {
        // Every `SidebarItemView` lives inside a parent `LazyVStack` + `ForEach`
        // and was previously registering `.matchedGeometryEffect(id:"sidebar_selection",
        // in: namespace)` inside the `isSelected` branch. SwiftUI requires that
        // exactly one view own a given (id, namespace) pair at a time, but during
        // selection transitions the outgoing selected row and the incoming one
        // can briefly both be `isSelected == true`, tripping a Swift runtime
        // precondition in Debug builds (EXC_BREAKPOINT at the geometry-effect
        // source check). Release builds compile the precondition away, which is
        // why the DMG looked fine while Xcode builds crashed on Settings open.
        //
        // Switching to a plain conditional fill + `.animation()` keeps the
        // selected-highlight visual (cross-fade between selected / hover / none)
        // without the single-source invariant. We lose the cross-row pill slide,
        // which was subtle enough that it's not worth the crash surface.
        RoundedRectangle(cornerRadius: 8)
            .fill(
                isSelected
                    ? theme.sidebarSelectedBackground
                    : (isHovering ? theme.tertiaryBackground.opacity(0.5) : Color.clear)
            )
            .animation(.easeOut(duration: 0.2), value: isSelected)
            .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}

// MARK: - Sidebar Section Header

/// Optional section header for grouping sidebar items.
struct SidebarSectionHeader: View {
    @Environment(\.theme) private var theme
    let title: String
    var topPadding: CGFloat = 16

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundColor(theme.tertiaryText)
            .padding(.horizontal, 12)
            .padding(.top, topPadding)
            .padding(.bottom, 4)
    }
}

/// Upstream-style section header whose switch reveals optional developer tabs.
struct SidebarCollapsibleSectionHeader: View {
    @Environment(\.theme) private var theme
    let title: String
    let isExpanded: Bool
    var topPadding: CGFloat = 16
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(theme.tertiaryText)
            Spacer(minLength: 0)
            Toggle(
                "",
                isOn: Binding(
                    get: { isExpanded },
                    set: { _ in action() }
                )
            )
            .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
            .controlSize(.mini)
            .labelsHidden()
            .help(Text(localized: "Show Developer Tools in the sidebar"))
        }
        .padding(.horizontal, 12)
        .padding(.top, topPadding)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isExpanded ? Text(localized: "Shown") : Text(localized: "Hidden"))
    }
}

// MARK: - Sidebar Search Field

/// Search field component for the settings sidebar.
private struct SettingsSidebarSearchField: View {
    @Environment(\.theme) private var theme
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @State private var isClearHovering = false

    var body: some View {
        HStack(spacing: 8) {
            searchIcon
            textField
            if !text.isEmpty { clearButton }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(fieldBackground)
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }

    private var searchIcon: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(isFocused ? theme.accentColor : theme.tertiaryText)
    }

    private var textField: some View {
        ZStack(alignment: .leading) {
            if text.isEmpty {
                Text("Search Settings", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .allowsHitTesting(false)
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
                .focused($isFocused)
                .background(SettingsSearchFocusKeeper(hasQuery: !text.isEmpty, isFocused: isFocused))
        }
    }

    private var clearButton: some View {
        Button {
            text = ""
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundColor(isClearHovering ? theme.secondaryText : theme.tertiaryText)
        }
        .buttonStyle(.plain)
        .onHover { isClearHovering = $0 }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(theme.tertiaryBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isFocused ? theme.accentColor.opacity(0.6) : theme.primaryBorder.opacity(0.5),
                        lineWidth: 1
                    )
            )
    }
}

// MARK: - Search focus

/// On Rosy (build 95, macOS 14) the first character typed into the search
/// dropped keyboard focus as the page swapped to Search Results. The cause has
/// not been reproduced, so this logs what happened (class names only, never
/// the query) and puts focus back if nothing else took it.
private struct SettingsSearchFocusKeeper: NSViewRepresentable {
    let hasQuery: Bool
    let isFocused: Bool

    final class Coordinator {
        var hadQuery = false
        weak var field: NSTextField?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let state = context.coordinator
        if let editor = view.window?.firstResponder as? NSTextView, editor.isFieldEditor,
            let field = editor.delegate as? NSTextField,
            field.convert(field.bounds, to: nil).intersects(view.convert(view.bounds, to: nil))
        {
            state.field = field
        }
        let began = hasQuery && !state.hadQuery
        state.hadQuery = hasQuery
        guard began, state.field != nil else { return }
        // Once right after the page swap, once after it has settled.
        for delay in [0.0, 0.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak view, weak state] in
                guard let window = view?.window, let field = state?.field else {
                    NSLog("[Osaurus Intel][SettingsSearch] after first character: field or window gone")
                    return
                }
                Self.restore(field, in: window)
            }
        }
    }

    @MainActor
    private static func restore(_ field: NSTextField, in window: NSWindow) {
        if let editor = field.currentEditor(), window.firstResponder === editor { return }
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        NSLog(
            "[Osaurus Intel][SettingsSearch] focus left after first character: responder=%@ fieldInWindow=%d",
            responder, field.window === window ? 1 : 0)
        // Only when nothing holds focus: never steal it from another control.
        guard window.firstResponder === window, field.window === window else { return }
        window.makeFirstResponder(field)
        // Focusing selects everything; keep typing after the first character.
        if let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
        }
    }
}

// MARK: - Sidebar Update Button

/// Footer button that shows update status and triggers update checks.
struct SidebarUpdateButton: View {
    @Environment(\.theme) private var theme

    let updateAvailable: Bool
    let availableVersion: String?
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            if updateAvailable {
                updateAvailableContent
            } else {
                checkForUpdatesContent
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .help(updateAvailable ? Text(localized: "Install the latest update") : Text(localized: "Check for app updates"))
        .animation(.easeOut(duration: 0.2), value: updateAvailable)
    }

    private var updateAvailableContent: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 16, weight: .medium))

            VStack(alignment: .leading, spacing: 2) {
                Text("Update Available", bundle: .module)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                if let version = availableVersion {
                    Text("v\(version)", bundle: .module)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .opacity(0.8)
                }
            }

            Spacer()
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHovering ? theme.accentColor.opacity(0.9) : theme.accentColor)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }

    private var checkForUpdatesContent: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.circle")
                .font(.system(size: 14, weight: .medium))

            Text("Check for Updates", bundle: .module)
                .font(.system(size: 12, weight: .medium))

            Spacer()
        }
        .foregroundColor(theme.secondaryText)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? theme.tertiaryBackground : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Preview

#if DEBUG && canImport(PreviewsMacros)
    #Preview {
        struct PreviewWrapper: View {
            @State private var selection = "models"
            @State private var searchText = ""

            var body: some View {
                SidebarNavigation(
                    selection: $selection,
                    searchText: $searchText,
                    items: [
                        SidebarItemData(id: "models", icon: "cube.box.fill", label: "Models"),
                        SidebarItemData(id: "tools", icon: "wrench.and.screwdriver.fill", label: "Tools", badge: 2),
                        SidebarItemData(id: "settings", icon: "gearshape.fill", label: "Settings"),
                    ]
                ) { selected in
                    Text("Content for \(selected)", bundle: .module)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: 800, height: 600)
            }
        }

        return PreviewWrapper()
    }
#endif
