//
//  SharedHeaderComponents.swift
//  osaurus
//
//  Shared header components used by chat windows.
//  Ensures consistent styling and behavior across modes.
//
//  M12 Gap 1 (agent picker): un-body-swapped for Intel so the chat
//  toolbar's centered `AgentPill` compiles natively. Every dependency
//  (`AgentAvatarView`, `DiscoveredAgent`, `PairedRelayAgent`,
//  `showManagementWindow(initialTab:deeplinkAgentId:)`) is Intel-ready.
//

import AppKit
import SwiftUI

// `fileprivate` to avoid a module-scope redeclaration clash with the
// `agentColorFor` copies in `AgentsView.swift` and `ChatEmptyState.swift`
// (both also `fileprivate` for the same reason — see the comment in
// AgentsView). Identical behavior, scoped per file so the Intel build,
// which compiles all three into one module, doesn't collide.

// MARK: - Header Action Button

/// An icon-only button for the toolbar, flat as in 1.x: a soft fill on hover
/// and an accent fill while its panel is open, with no glass circle.
struct HeaderActionButton: View {
    let icon: String
    let help: String
    /// Toggle state for buttons that open/close a panel: the icon takes the
    /// accent color and the circle gets a faint accent fill so the open
    /// pane's button reads as pressed. Default off keeps every plain action
    /// button unchanged.
    var isActive: Bool = false
    /// Small count shown at the top-trailing corner of the circle (e.g.
    /// files changed). Hidden when nil or zero; never changes the 28pt
    /// footprint so neighbours keep their spacing.
    var badge: Int? = nil
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.theme) private var theme

    init(
        icon: String,
        help: String,
        isActive: Bool = false,
        badge: Int? = nil,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.help = help
        self.isActive = isActive
        self.badge = badge
        self.action = action
    }

    private var isTinted: Bool { isHovered || isActive }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isTinted ? theme.text.link : theme.text.secondary)
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        isActive
                            ? theme.accentColor.opacity(theme.isDark ? 0.22 : 0.14)
                            : (isHovered ? theme.surface.hover : Color.clear))
                )
                .overlay(alignment: .topTrailing) {
                    if let badge, badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundColor(theme.action.primary.default.foreground)
                            .padding(.horizontal, badge > 9 ? 4 : 0)
                            .frame(minWidth: 14, minHeight: 14)
                            .background(Capsule().fill(theme.action.primary.default.background))
                            .overlay(Capsule().strokeBorder(theme.primaryBackground, lineWidth: 1.5))
                            .offset(x: 4, y: -3)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .help(Text(LocalizedStringKey(help), bundle: .module))
        // Without a name VoiceOver reads the symbol's own ("Split View
        // Horizontally Left" for the sidebar button).
        .accessibilityLabel(Text(LocalizedStringKey(help), bundle: .module))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Settings Button

struct SettingsButton: View {
    let action: () -> Void

    var body: some View {
        HeaderActionButton(icon: "gearshape.fill", help: "Settings", action: action)
    }
}

// MARK: - Close Button

struct CloseButton: View {
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isHovered ? Color.red.opacity(0.9) : theme.secondaryText)
                .frame(width: 28, height: 28)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .localizedHelp("Close window")
    }
}

// MARK: - Pin Button

struct PinButton: View {
    let windowId: UUID

    @State private var isHovered = false
    @State private var isPinned = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            isPinned.toggle()
            ChatWindowManager.shared.setWindowPinned(id: windowId, pinned: isPinned)
        } label: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isPinned || isHovered ? theme.accentColor : theme.secondaryText)
                .rotationEffect(.degrees(isPinned ? 0 : 45))
                .frame(width: 28, height: 28)
                .liquidGlassCircle()
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .help(isPinned ? Text(localized: "Unpin from top") : Text(localized: "Pin to top"))
        .animation(theme.springAnimation(), value: isPinned)
    }
}

// MARK: - Agent Picker Keyboard Controller

/// Drives arrow-key / Enter / Esc navigation for the agent picker popover.
/// Held as a `@StateObject` so the long-lived key-monitor closure captures a
/// stable class reference instead of a stale `View` value — mirroring the
/// coordinator pattern the model picker uses.
@MainActor
final class AgentPickerKeyboardController: ObservableObject {
    /// Index (into the popover's flattened item list) the user has arrowed to.
    @Published var highlightedIndex: Int?

    private var monitor: Any?
    private var itemCount: Int = 0
    private var onActivate: ((Int) -> Void)?
    private var onDismiss: (() -> Void)?

    /// Begin monitoring keys for an open popover. Safe to call repeatedly; the
    /// monitor is installed once and the callbacks/count are refreshed.
    func start(
        itemCount: Int,
        initialIndex: Int?,
        onActivate: @escaping (Int) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.itemCount = itemCount
        self.highlightedIndex = initialIndex
        self.onActivate = onActivate
        self.onDismiss = onDismiss

        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch event.keyCode {
            case 125:  // down arrow
                self.move(by: 1)
                return nil
            case 126:  // up arrow
                self.move(by: -1)
                return nil
            case 36, 76:  // return / numpad enter
                if let index = self.highlightedIndex {
                    self.onActivate?(index)
                    return nil
                }
                return event
            case 53:  // escape
                self.onDismiss?()
                return nil
            default:
                return event
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        highlightedIndex = nil
        onActivate = nil
        onDismiss = nil
    }

    private func move(by offset: Int) {
        guard itemCount > 0 else { return }
        if let current = highlightedIndex {
            highlightedIndex = max(0, min(itemCount - 1, current + offset))
        } else {
            highlightedIndex = offset > 0 ? 0 : itemCount - 1
        }
    }
}

// MARK: - Agent Pill

/// A capsule-shaped agent selector pill used in empty states.
/// Provides a dropdown menu to switch between agents.
struct AgentPill: View {
    let agents: [Agent]
    let activeAgentId: UUID
    let onSelectAgent: (UUID) -> Void
    var discoveredAgents: [DiscoveredAgent] = []
    var onSelectDiscoveredAgent: ((DiscoveredAgent) -> Void)? = nil
    var activeDiscoveredAgent: DiscoveredAgent? = nil
    var pairedRelayAgents: [PairedRelayAgent] = []
    var onSelectRelayAgent: ((PairedRelayAgent) -> Void)? = nil
    var activeRelayAgent: PairedRelayAgent? = nil
    /// Optional callback to open the active agent's settings via the inline
    /// gear button. When `nil`, the gear is hidden entirely so the pill
    /// collapses back to its original single-button form.
    var onOpenActiveAgentSettings: (() -> Void)? = nil
    /// Increment to programmatically open the agent picker popover (e.g. from
    /// the `/agent` slash command). Each change pops the popover open.
    var openPickerTrigger: Int = 0

    @State private var isHovered = false
    @State private var isGearHovered = false
    @State private var isPopoverPresented = false
    @StateObject private var keyboard = AgentPickerKeyboardController()
    @Environment(\.theme) private var theme

    // MARK: - Keyboard Navigation Items

    /// Discovered agents that actually render as selectable rows (the section
    /// is hidden when no selection handler is wired).
    private var selectableDiscoveredAgents: [DiscoveredAgent] {
        onSelectDiscoveredAgent != nil ? discoveredAgents : []
    }

    /// Paired relay agents that actually render as selectable rows.
    private var selectableRelayAgents: [PairedRelayAgent] {
        onSelectRelayAgent != nil ? pairedRelayAgents : []
    }

    /// Total number of arrow-navigable rows, in render order:
    /// local agents → discovered → relay.
    private var menuItemCount: Int {
        agents.count + selectableDiscoveredAgents.count + selectableRelayAgents.count
    }

    /// Flat index of the currently-active item so arrow keys start from the
    /// user's current selection rather than the top of the list.
    private var initialHighlightIndex: Int? {
        if let relay = activeRelayAgent,
            let i = selectableRelayAgents.firstIndex(where: { $0.id == relay.id })
        {
            return agents.count + selectableDiscoveredAgents.count + i
        }
        if let discovered = activeDiscoveredAgent,
            let i = selectableDiscoveredAgents.firstIndex(where: { $0.id == discovered.id })
        {
            return agents.count + i
        }
        if let i = agents.firstIndex(where: { $0.id == activeAgentId }) {
            return i
        }
        return agents.isEmpty ? nil : 0
    }

    /// Activate the row at `index` in the flattened list (Enter key path).
    private func activateMenuItem(at index: Int) {
        let agentCount = agents.count
        let discoveredCount = selectableDiscoveredAgents.count
        if index < agentCount {
            isPopoverPresented = false
            onSelectAgent(agents[index].id)
        } else if index < agentCount + discoveredCount {
            let remote = selectableDiscoveredAgents[index - agentCount]
            isPopoverPresented = false
            onSelectDiscoveredAgent?(remote)
        } else if index < menuItemCount {
            let relay = selectableRelayAgents[index - agentCount - discoveredCount]
            isPopoverPresented = false
            onSelectRelayAgent?(relay)
        }
    }

    private var activeAgent: Agent {
        agents.first { $0.id == activeAgentId } ?? Agent.default
    }

    private func shortHost(_ host: String) -> String {
        host
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .replacingOccurrences(of: "\\.local$", with: "", options: .regularExpression)
    }

    private var displayName: String {
        if let relay = activeRelayAgent { return relay.name }
        guard let discovered = activeDiscoveredAgent else { return activeAgent.name }
        if let host = discovered.host {
            return "\(discovered.name) (\(shortHost(host)))"
        }
        return discovered.name
    }

    private var isRemoteActive: Bool {
        activeDiscoveredAgent != nil || activeRelayAgent != nil
    }

    @ViewBuilder
    private func monogramAvatar(for agent: Agent, size: CGFloat) -> some View {
        AgentAvatarView(
            mascotId: agent.avatar,
            name: agent.name,
            tint: agentColorFor(agent.name),
            diameter: size,
            customImageURL: agent.customAvatarURL,
            monogramFontSize: size * 0.45,
            borderWidth: 0
        )
    }

    @ViewBuilder
    private func remoteAvatar(systemImage: String, size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(theme.accentColorLight.opacity(theme.isDark ? 0.18 : 0.12))
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundColor(theme.accentColorLight)
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private var activeAvatar: some View {
        if activeDiscoveredAgent != nil {
            remoteAvatar(systemImage: "network", size: 20)
        } else if activeRelayAgent != nil {
            remoteAvatar(systemImage: "antenna.radiowaves.left.and.right", size: 20)
        } else {
            monogramAvatar(for: activeAgent, size: 20)
        }
    }

    /// True when either half of the pill is hovered. The chrome
    /// (background, border, shadow) responds to both as a single unit so
    /// the gear and the main tap area share one capsule highlight.
    private var isPillHighlighted: Bool { isHovered || isGearHovered }

    /// Whether the inline gear button should render. Remote/relay agents
    /// don't have local config to edit, so we keep the pill compact in
    /// that case regardless of whether a callback was supplied.
    private var showsGearButton: Bool {
        onOpenActiveAgentSettings != nil && !isRemoteActive
    }

    var body: some View {
        HStack(spacing: 0) {
            mainTapArea

            if showsGearButton {
                gearDivider
                gearButton
            }
        }
        .background(pillBackground)
        .overlay(pillBorder)
        .shadow(
            color: isPillHighlighted ? theme.accentColor.opacity(0.1) : .clear,
            radius: 6,
            x: 0,
            y: 2
        )
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            popoverContent
        }
        .onChange(of: openPickerTrigger) { _ in
            isPopoverPresented = true
        }
        .onChange(of: isPopoverPresented) { presented in
            if presented {
                keyboard.start(
                    itemCount: menuItemCount,
                    initialIndex: initialHighlightIndex,
                    onActivate: { activateMenuItem(at: $0) },
                    onDismiss: { isPopoverPresented = false }
                )
            } else {
                keyboard.stop()
            }
        }
        .onDisappear { keyboard.stop() }
    }

    // MARK: - Subviews

    private var mainTapArea: some View {
        Button {
            isPopoverPresented.toggle()
        } label: {
            HStack(spacing: 8) {
                activeAvatar

                Text(displayName)
                    .font(theme.font(size: CGFloat(theme.bodySize), weight: .medium))
                    .foregroundColor(theme.primaryText)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(isHovered ? theme.secondaryText : theme.tertiaryText)
            }
            .padding(.leading, 14)
            .padding(.trailing, showsGearButton ? 10 : 14)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }

    private var gearButton: some View {
        Button {
            onOpenActiveAgentSettings?()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(isGearHovered ? theme.accentColor : theme.secondaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .localizedHelp("Edit agent settings")
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isGearHovered = hovering
            }
        }
    }

    private var gearDivider: some View {
        Rectangle()
            .fill(theme.primaryBorder.opacity(0.2))
            .frame(width: 1, height: 16)
    }

    // MARK: - Chrome

    private var pillBackground: some View {
        ZStack {
            Capsule()
                .fill(theme.secondaryBackground.opacity(isPillHighlighted ? 0.9 : 0.65))

            if isPillHighlighted {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [theme.accentColor.opacity(0.08), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
    }

    private var pillBorder: some View {
        Capsule()
            .strokeBorder(
                LinearGradient(
                    colors: [
                        theme.glassEdgeLight.opacity(isPillHighlighted ? 0.2 : 0.12),
                        (isPillHighlighted ? theme.accentColor : theme.primaryBorder)
                            .opacity(isPillHighlighted ? 0.25 : 0.15),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
    }

    // MARK: - Popover

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(agents.enumerated()), id: \.element.id) { idx, agent in
                            agentRow(agent, index: idx)
                        }

                        if !selectableDiscoveredAgents.isEmpty {
                            sectionHeader(Text("On This Network", bundle: .module))
                            ForEach(Array(selectableDiscoveredAgents.enumerated()), id: \.element.id) {
                                idx, remote in
                                discoveredRow(remote, index: agents.count + idx)
                            }
                        }

                        if !selectableRelayAgents.isEmpty {
                            sectionHeader(Text("Paired", bundle: .module))
                            ForEach(Array(selectableRelayAgents.enumerated()), id: \.element.id) {
                                idx, relay in
                                relayRow(
                                    relay,
                                    index: agents.count + selectableDiscoveredAgents.count + idx
                                )
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 360)
                .onChange(of: keyboard.highlightedIndex) { index in
                    guard let index else { return }
                    withAnimation(.easeOut(duration: 0.1)) {
                        proxy.scrollTo(index, anchor: .center)
                    }
                }
            }

            Divider().opacity(0.5)

            Button {
                isPopoverPresented = false
                AppDelegate.shared?.showManagementWindow(initialTab: .agents)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.badge.gearshape")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                        .frame(width: 22)
                    Text("Manage Agents...", bundle: .module)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.primaryText)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: 280)
        .background(theme.cardBackground)
    }

    private func sectionHeader(_ text: Text) -> some View {
        text
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(theme.tertiaryText)
            .tracking(0.5)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }

    private func agentRow(_ agent: Agent, index: Int) -> some View {
        let isCurrent = agent.id == activeAgentId && !isRemoteActive
        return PopoverRow(
            isCurrent: isCurrent,
            isHighlighted: keyboard.highlightedIndex == index,
            onTap: {
                isPopoverPresented = false
                onSelectAgent(agent.id)
            }
        ) {
            monogramAvatar(for: agent, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(agent.name.isEmpty ? L("Untitled Agent") : agent.name)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                if !agent.displayDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(agent.displayDescription)
                        .font(.system(size: 10))
                        .foregroundColor(theme.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
        .id(index)
    }

    private func discoveredRow(_ remote: DiscoveredAgent, index: Int) -> some View {
        let isCurrent = activeDiscoveredAgent?.id == remote.id
        return PopoverRow(
            isCurrent: isCurrent,
            isHighlighted: keyboard.highlightedIndex == index,
            onTap: {
                isPopoverPresented = false
                onSelectDiscoveredAgent?(remote)
            }
        ) {
            remoteAvatar(systemImage: "network", size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(remote.name)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                let subtitle = [
                    remote.host.map(shortHost),
                    remote.agentDescription.isEmpty ? nil : remote.agentDescription,
                ].compactMap { $0 }.joined(separator: " · ")
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(theme.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
        .id(index)
    }

    private func relayRow(_ relay: PairedRelayAgent, index: Int) -> some View {
        let isCurrent = activeRelayAgent?.id == relay.id
        return PopoverRow(
            isCurrent: isCurrent,
            isHighlighted: keyboard.highlightedIndex == index,
            onTap: {
                isPopoverPresented = false
                onSelectRelayAgent?(relay)
            }
        ) {
            remoteAvatar(systemImage: "antenna.radiowaves.left.and.right", size: 26)
            Text(relay.name)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                .foregroundColor(theme.primaryText)
                .lineLimit(1)
        }
        .id(index)
    }
}

private struct PopoverRow<Content: View>: View {
    let isCurrent: Bool
    /// Keyboard-focus highlight (arrow-key navigation). Distinct from hover so
    /// the user can tell which row Enter will activate.
    var isHighlighted: Bool = false
    let onTap: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.theme) private var theme
    @State private var isHovered = false

    private var rowBackground: Color {
        if isCurrent { return theme.accentColor.opacity(0.10) }
        if isHighlighted { return theme.secondaryBackground.opacity(0.9) }
        if isHovered { return theme.secondaryBackground.opacity(0.6) }
        return .clear
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                content()
                Spacer(minLength: 4)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(theme.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(rowBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isHighlighted ? theme.accentColor.opacity(0.5) : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Liquid Glass (upstream #1297)

extension View {
    /// The Liquid Glass circle backdrop on macOS 26; unchanged before
    /// (`#available` rule: Intel Macs on Tahoe get it, Ventura keeps the
    /// plain button).
    @ViewBuilder
    func liquidGlassCircle() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .circle)
        } else {
            self
        }
    }
}
