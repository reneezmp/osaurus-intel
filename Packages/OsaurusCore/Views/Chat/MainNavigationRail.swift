//
//  MainNavigationRail.swift
//  osaurus
//
//  The narrow bar on the main window's leading edge: Chat at the top,
//  Settings at the foot. Main destinations stay separate from the
//  agent/conversation navigator. Upstream 1.x `MainNavigationRail`
//  (`ChatView.swift`), without the destinations Intel does not have
//  (Spaces, Workflows, Devices). See docs/INTERFACE_REVAMP_INTEL.md.
//

import SwiftUI

struct MainNavigationRail: View {
    static let width = ChatShellLayout.railWidth

    @ObservedObject var windowState: ChatWindowState
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.space.s8) {
            destination(.chat, symbol: "message", label: "Chat")
            Spacer(minLength: theme.space.s8)
            destination(.settings, symbol: "gearshape", label: "Settings")
                .background(TourAnchorMarker(anchor: .settingsButton))
        }
        .padding(.horizontal, theme.space.s6)
        .padding(.vertical, theme.space.s8)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
    }

    private func destination(
        _ surface: ChatWindowState.MainSurface, symbol: String, label: LocalizedStringKey
    ) -> some View {
        MainNavigationRailButton(
            symbol: symbol, label: label, isSelected: windowState.mainSurface == surface
        ) {
            windowState.showMainSurface(surface)
        }
    }
}

private struct MainNavigationRailButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(isSelected ? theme.accentColor : theme.text.secondary)
                .frame(width: 32, height: 32)
                .background(shape.fill(fill))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { isHovered = $0 }
        // A click through to another window never leaves the button lit.
        .onChange(of: controlActiveState) { if $0 != .key { isHovered = false } }
        .animation(theme.motion.quick, value: isHovered)
        .localizedHelp(label)
        .accessibilityLabel(Text(label, bundle: .module))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fill: Color {
        if isSelected { return theme.accentColor.opacity(theme.isDark ? 0.22 : 0.14) }
        return isHovered ? theme.surface.hover : .clear
    }
}
