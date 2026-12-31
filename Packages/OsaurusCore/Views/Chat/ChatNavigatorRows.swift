//
//  ChatNavigatorRows.swift
//  osaurus
//
//  Building blocks of the 1.x chat sidebar: the shared row grid, a one-line
//  destination row, a foldable group header and the compact live-run mark.
//  Picked from upstream 1.x `ChatSessionSidebar`, without its per-component
//  theme overrides (docs/INTERFACE_REVAMP_INTEL.md).
//

import SwiftUI

/// One grid for the navigator's rows, so agent rows, their chats, group
/// headers and links line up: every row is 32 tall, content starts 8 in, a
/// 24-point icon column (an avatar, or empty under an agent), then the text
/// 8 after it.
enum NavigatorRowMetrics {
    static let rowHeight: CGFloat = 32
    static let leadingInset: CGFloat = 8
    static let iconColumn: CGFloat = 24
    static let iconGap: CGFloat = 8
    static let textLeading: CGFloat = leadingInset + iconColumn + iconGap
    static let trailingInset: CGFloat = 8
    static let control: CGFloat = 24
}

// MARK: - Row chrome

private struct NavigatorRowChrome: ViewModifier {
    @Environment(\.theme) private var theme
    let isSelected: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
        content
            .background(
                shape.fill(
                    isSelected ? theme.surface.selected : (isHovered ? theme.surface.hover : Color.clear)))
            .contentShape(shape)
    }
}

extension View {
    /// The navigator row surface with hover and selected states.
    func navigatorRowChrome(isSelected: Bool, isHovered: Bool) -> some View {
        modifier(NavigatorRowChrome(isSelected: isSelected, isHovered: isHovered))
    }
}

// MARK: - Icon button

/// Small symbol button in a navigator row or header.
struct NavigatorIconButton: View {
    let icon: String
    let help: LocalizedStringKey
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .glyphSize(.footnote, weight: .semibold)
                .foregroundStyle(isHovered ? theme.text.primary : theme.text.secondary)
                .frame(width: NavigatorRowMetrics.control, height: NavigatorRowMetrics.control)
                .background(
                    RoundedRectangle(cornerRadius: theme.radius.small, style: .continuous)
                        .fill(isHovered ? theme.surface.hover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .localizedHelp(help)
        .accessibilityLabel(Text(help, bundle: .module))
    }
}

/// The ⋯ that opens a row's menu.
struct NavigatorMoreMenu<Items: View>: View {
    @ViewBuilder let items: () -> Items
    @Environment(\.theme) private var theme

    var body: some View {
        Menu(content: items) {
            Image(systemName: "ellipsis")
                .glyphSize(.caption, weight: .semibold)
                .foregroundColor(theme.text.secondary)
                .frame(width: NavigatorRowMetrics.control, height: NavigatorRowMetrics.control)
                .contentShape(Rectangle())
        }
        .themedMenu()
        .fixedSize()
        .localizedHelp("More actions")
        .accessibilityLabel(Text("More actions", bundle: .module))
    }
}

// MARK: - Link row

/// A navigator row that opens something: glyph in the icon column, a title,
/// and an optional count where a chat row shows its age.
struct NavigatorLinkRow: View {
    let icon: String
    let title: String
    var count: Int?
    var isSelected = false
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .glyphSize(.footnote)
                    .frame(width: NavigatorRowMetrics.iconColumn)
                    .padding(.leading, NavigatorRowMetrics.leadingInset)
                    .padding(.trailing, NavigatorRowMetrics.iconGap)
                Text(verbatim: title)
                    .textStyle(.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let count {
                    Text(verbatim: "\(count)")
                        .textStyle(.caption)
                        .monospacedDigit()
                        .foregroundStyle(theme.text.tertiary)
                }
            }
            .foregroundStyle(isSelected ? theme.text.primary : theme.text.secondary)
            .padding(.trailing, NavigatorRowMetrics.trailingInset)
            .frame(height: NavigatorRowMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .navigatorRowChrome(isSelected: isSelected, isHovered: isHovered)
        .onHover { isHovered = $0 }
        .help(Text(verbatim: title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Group header

/// A foldable group's header ("Pinned", "Agents", a project): the whole row
/// is the toggle, with optional actions on the trailing end that keep their
/// own clicks.
struct NavigatorGroupHeader<Trailing: View>: View {
    let title: String
    let isCollapsed: Bool
    var isToggleEnabled = true
    /// The group's own page is on screen (an open project).
    var isSelected = false
    let help: LocalizedStringKey
    /// Rolled-up live activity of the rows a folded group hides.
    var activityStatus: SessionActivityMonitor.Status?
    let onToggle: () -> Void
    /// Trailing actions, told whether the header is hovered so hover-only
    /// ones can reveal themselves.
    @ViewBuilder var trailing: (Bool) -> Trailing

    @Environment(\.theme) private var theme
    @State private var isHovered = false

    var body: some View {
        // Side by side, never stacked: a fold button running under the trailing
        // actions takes accessibility presses meant for them.
        HStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: theme.space.s4) {
                    Text(verbatim: title)
                        .textStyle(.caption)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .glyphSize(.tiny, weight: .semibold)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    if let activityStatus {
                        NavigatorActivityIndicator(status: activityStatus)
                            .padding(.leading, theme.space.s4)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(
                    isSelected
                        ? theme.text.primary
                        : (isHovered && isToggleEnabled ? theme.text.secondary : theme.text.tertiary))
                .padding(.horizontal, NavigatorRowMetrics.leadingInset)
                .frame(maxWidth: .infinity, minHeight: NavigatorRowMetrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isToggleEnabled)
            .localizedHelp(help)
            .accessibilityValue(isCollapsed ? Text("Collapsed", bundle: .module) : Text("Expanded", bundle: .module))
            HStack(spacing: 0) { trailing(isHovered) }
                .padding(.trailing, 2)
        }
        .navigatorRowChrome(isSelected: isSelected, isHovered: false)
        .onHover { isHovered = $0 }
    }
}

extension NavigatorGroupHeader where Trailing == EmptyView {
    init(
        title: String, isCollapsed: Bool, isToggleEnabled: Bool = true, help: LocalizedStringKey,
        activityStatus: SessionActivityMonitor.Status? = nil, onToggle: @escaping () -> Void
    ) {
        self.init(
            title: title, isCollapsed: isCollapsed, isToggleEnabled: isToggleEnabled, help: help,
            activityStatus: activityStatus, onToggle: onToggle
        ) { _ in EmptyView() }
    }
}

// MARK: - Activity mark

/// Quiet live-run mark for compact rows and folded group headers: a short
/// arc circling a faint track while the run works, a warning dot when it
/// waits on the user.
struct NavigatorActivityIndicator: View {
    let status: SessionActivityMonitor.Status
    /// The size of the avatar the arc rings, or its own size when alone.
    var diameter: CGFloat = 11

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch status {
            case .working:
                ZStack {
                    Circle().stroke(theme.border.subtle, lineWidth: 1.5)
                    if reduceMotion {
                        Circle()
                            .trim(from: 0, to: 0.75)
                            .stroke(theme.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    } else {
                        // A quarter arc: the gradient is clear up to its start.
                        TurningRing(
                            stops: [
                                .init(color: theme.accentColor.opacity(0), location: 0),
                                .init(color: theme.accentColor.opacity(0), location: 0.75),
                                .init(color: theme.accentColor, location: 0.75),
                                .init(color: theme.accentColor, location: 1),
                            ],
                            outline: RoundedRectangle(cornerRadius: diameter / 2),
                            lineWidth: 1.5,
                            period: 1.2
                        )
                    }
                }
                .frame(width: diameter, height: diameter)
            case .waitingForInput:
                if diameter > 11 {
                    Circle().stroke(theme.warningColor, lineWidth: 1.5)
                        .frame(width: diameter, height: diameter)
                } else {
                    Circle().fill(theme.warningColor).frame(width: 6, height: 6)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Compact age

nonisolated(unsafe) private let compactAgeFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .abbreviated
    formatter.maximumUnitCount = 1
    formatter.allowedUnits = [.year, .month, .day, .hour, .minute]
    return formatter
}()

/// A date as the single-unit age a sidebar row has room for ("Now", "5m",
/// "3h", "12d"). Only the largest whole unit is kept, so an age never reads
/// older than it is.
func compactRelativeAge(_ date: Date, now: Date = Date()) -> String {
    guard now.timeIntervalSince(date) >= 60 else { return L("Now") }
    let units: [Calendar.Component] = [.year, .month, .day, .hour, .minute]
    let parts = Calendar.current.dateComponents(Set(units), from: date, to: now)
    guard let unit = units.first(where: { (parts.value(for: $0) ?? 0) > 0 }) else { return L("Now") }
    var largest = DateComponents()
    largest.setValue(parts.value(for: unit), for: unit)
    return compactAgeFormatter.string(from: largest) ?? formatRelativeDate(date)
}
