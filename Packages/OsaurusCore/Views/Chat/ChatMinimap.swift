//
//  ChatMinimap.swift
//  osaurus
//
//  Thin vertical minimap showing one tick per user message. Hovering it
//  (after a short pause, so passing the cursor over the edge does nothing)
//  fades a panel in over the rail: a handle and a single-line preview per
//  message. Clicking a row scrolls the thread to that turn.
//  The rail never changes shape; only the panel comes and goes.
//
//  Long chats (upstream #2912, simplified): the collapsed rail packs its
//  ticks to fit 280 pt, and past about 130 messages each tick stands for a
//  group (lit when the current message is in it), so no tick is clipped.
//

import AppKit
import SwiftUI

struct ChatMinimap: View {
    struct Marker: Identifiable, Equatable {
        /// Turn ID of the user message.
        let id: UUID
        let preview: String
    }

    let markers: [Marker]
    let activeMarkerId: UUID?
    /// Height of the area the minimap floats in; the panel caps to it.
    var availableHeight: CGFloat = .infinity
    let onSelect: (UUID) -> Void

    @Environment(\.theme) private var theme
    // Hoisted to the parent (ChatView) so it survives the `AnyView` identity
    // erasure on the messageThread closure — otherwise scroll-driven re-renders
    // reset it and the expanded minimap collapses mid-scroll. (Renée, 2026-06-13.)
    @Binding var isExpanded: Bool

    @State private var hoverTask: Task<Void, Never>?

    /// Hover this long before the panel opens, so crossing the edge on the
    /// way to the scroller or the window doesn't open it.
    private static let openDelay: Duration = .milliseconds(140)
    /// Grace before closing, so grazing the panel's edge doesn't flicker it.
    private static let closeDelay: Duration = .milliseconds(220)

    /// Collapsed rail width. Bare ticks, narrow enough to sit in the thread's
    /// side gutter instead of over the message column.
    static let collapsedWidth: CGFloat = 14
    static let expandedWidth: CGFloat = 240

    /// Trailing inset that keeps the collapsed ticks off the vertical
    /// scroller, which sits at the thread's right edge. A wide gutter clears
    /// the whole scroller track; a narrow one puts the ticks in the column's
    /// own side margin, clear of the messages (Intel's margin is 16 pt).
    static func trailingInset(threadWidth: CGFloat) -> CGFloat {
        let gutter =
            max(0, (threadWidth - ChatShellLayout.readableColumnWidth) / 2) + ChatShellLayout.columnInset
        let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
        if gutter >= scroller + collapsedWidth + 4 { return scroller + 2 }
        return 1
    }

    /// Collapsed rail layout (upstream #2912, simplified for Intel): ticks
    /// pack tighter to fit `collapsedMaxHeight`; when even 1 pt ticks with
    /// 1 pt gaps cannot fit, each tick stands for a group of messages.
    struct CollapsedLayout: Equatable {
        let tickHeight: CGFloat
        let spacing: CGFloat
        /// Marker groups, one tick each (single-marker groups when every
        /// message fits).
        let groups: [[Marker]]
    }

    nonisolated static let collapsedMaxHeight: CGFloat = 280
    nonisolated private static let collapsedPadding: CGFloat = 10

    nonisolated static func collapsedLayout(for markers: [Marker], maxHeight: CGFloat = collapsedMaxHeight) -> CollapsedLayout {
        let usable = maxHeight - collapsedPadding * 2
        let count = CGFloat(markers.count)
        let gaps = max(count - 1, 0)
        for tick in [CGFloat(2), 1] {
            let spacing = gaps > 0 ? (usable - count * tick) / gaps : 0
            if spacing >= 1 {
                return CollapsedLayout(tickHeight: tick, spacing: min(spacing, 6), groups: markers.map { [$0] })
            }
        }
        // Too many for one tick each: as many 1 pt ticks + 1 pt gaps as fit.
        let slots = max(Int((usable + 1) / 2), 1)
        let perGroup = Int((Double(markers.count) / Double(slots)).rounded(.up))
        let groups = stride(from: 0, to: markers.count, by: perGroup).map {
            Array(markers[$0 ..< min($0 + perGroup, markers.count)])
        }
        return CollapsedLayout(tickHeight: 1, spacing: 1, groups: groups)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            rail
                .opacity(isExpanded ? 0 : 1)
            if isExpanded {
                panel
                    .transition(
                        .asymmetric(
                            insertion: .opacity
                                .combined(with: .offset(x: theme.space.s8))
                                .combined(with: .scale(scale: 0.98, anchor: .trailing)),
                            removal: .opacity
                        )
                    )
            }
        }
        .onHover(perform: hover)
        .onDisappear { hoverTask?.cancel() }
    }

    private func hover(_ hovering: Bool) {
        hoverTask?.cancel()
        guard hovering != isExpanded else { return }
        hoverTask = Task { @MainActor in
            try? await Task.sleep(for: hovering ? Self.openDelay : Self.closeDelay)
            guard !Task.isCancelled else { return }
            withAnimation(theme.motion.standard) { isExpanded = hovering }
        }
    }

    // MARK: - Rail

    /// Quiet neutral ticks; the current turn's is longer and brighter rather
    /// than accented, so the rail doesn't pull the eye while reading.
    private var rail: some View {
        let layout = Self.collapsedLayout(for: markers)
        return VStack(alignment: .trailing, spacing: layout.spacing) {
            ForEach(layout.groups, id: \.first!.id) { group in
                let isActive = group.contains { $0.id == activeMarkerId }
                Capsule(style: .continuous)
                    .fill(isActive ? theme.text.secondary : theme.text.tertiary.opacity(0.6))
                    .frame(width: isActive ? 10 : 7, height: layout.tickHeight)
            }
        }
        .padding(.vertical, Self.collapsedPadding)
        .padding(.horizontal, theme.space.s2)
        .frame(width: Self.collapsedWidth, alignment: .trailing)
        .contentShape(Rectangle())
    }

    // MARK: - Panel

    /// The panel stays clear of the header and the scroll-to-bottom button.
    private var panelCap: CGFloat { max(80, min(460, availableHeight - 120)) }
    private var rowHeight: CGFloat { max(14, theme.lineHeight(.caption)) + theme.space.s8 }

    /// Sized to its rows; a long chat's list scrolls inside the thread's
    /// height and opens on the current message.
    private var panel: some View {
        Group {
            if CGFloat(markers.count) * (rowHeight + 1) + theme.space.s12 <= panelCap {
                VStack(alignment: .leading, spacing: 1) { rows }
                    .padding(.vertical, theme.space.s6)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 1) { rows }
                            .padding(.vertical, theme.space.s6)
                    }
                    .frame(height: panelCap)
                    .onAppear {
                        if let activeMarkerId { proxy.scrollTo(activeMarkerId, anchor: .center) }
                    }
                }
            }
        }
        .padding(.horizontal, theme.space.s6)
        .frame(width: Self.expandedWidth)
        .background(panelBackground)
    }

    private var rows: some View {
        ForEach(markers) { row(for: $0).id($0.id) }
    }

    private var panelBackground: some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius.large, style: .continuous)
        return
            shape
            .fill(theme.surface.canvas)
            .overlay(shape.fill(theme.surface.subtle))
            .overlay(shape.strokeBorder(theme.border.default, lineWidth: theme.stroke.default))
            .themeElevation(theme.elevation.overlay)
    }

    private func row(for marker: Marker) -> some View {
        let isActive = marker.id == activeMarkerId

        return Button {
            onSelect(marker.id)
        } label: {
            HStack(spacing: theme.space.s10) {
                Capsule(style: .continuous)
                    .fill(isActive ? theme.accentColor : theme.text.tertiary)
                    .frame(width: 3, height: 14)

                Text(displayText(for: marker))
                    .textStyle(.caption)
                    .foregroundColor(isActive ? theme.text.primary : theme.text.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, theme.space.s4)
            .padding(.horizontal, theme.space.s6)
            .background(
                RoundedRectangle(cornerRadius: theme.radius.small, style: .continuous)
                    .fill(isActive ? theme.surface.selected : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func displayText(for marker: Marker) -> String {
        let trimmed = marker.preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "(empty message)" }
        return trimmed.replacingOccurrences(of: "\n", with: " ")
    }
}
