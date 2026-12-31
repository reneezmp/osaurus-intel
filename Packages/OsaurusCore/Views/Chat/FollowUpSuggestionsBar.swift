//
//  FollowUpSuggestionsBar.swift
//  osaurus
//
//  Renders AI-suggested follow-up questions for the most recent completed
//  turn as quiet clickable rows below the assistant message, on the same icon
//  and text columns as activity rows (upstream #3962). Tapping a
//  row submits it as the next user message. Purely presentational: the parent
//  owns generation (`ChatSession.maybeGenerateFollowUps`) and the send
//  callback (`ChatSession.sendFollowUp`). Renders nothing when there are no
//  suggestions, so callers can mount it unconditionally.
//
//  Appearance is animated: the header and each row fade in and rise slightly,
//  staggered top-to-bottom, so the section arrives gently rather than popping
//  in. The animation uses `opacity`/`offset` only (render-time transforms), so
//  it never changes the row's measured height and can't fight the table's
//  height cache.
//

import AppKit
import SwiftUI

struct FollowUpSuggestionsBar: View {
    let suggestions: [String]
    let onSelect: (String) -> Void
    /// Play the entrance animation. False when a recycled table cell re-mounts
    /// a suggestion set the user has already seen (scrolled away and back), so
    /// the section doesn't re-animate on every scroll — mirrors the chart
    /// cell's `hasChartBeenDrawn` suppression.
    let animate: Bool

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredIndex: Int? = nil
    /// Drives the entrance animation. Starts already-revealed when `animate`
    /// is false so a replayed cell renders in its final state immediately.
    @State private var appeared: Bool

    init(suggestions: [String], animate: Bool = true, onSelect: @escaping (String) -> Void) {
        self.suggestions = suggestions
        self.onSelect = onSelect
        self.animate = animate
        _appeared = State(initialValue: !animate)
    }

    /// Base fade/rise duration for each element.
    private let revealDuration: Double = 0.32
    /// Delay added per row so the reveal cascades down the list.
    private let perRowStagger: Double = 0.06

    var body: some View {
        if suggestions.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .modifier(RevealModifier(appeared: appeared, animation: reveal(index: 0)))

                ForEach(Array(suggestions.enumerated()), id: \.offset) { index, suggestion in
                    suggestionRow(index: index, suggestion: suggestion)
                        // Rows start revealing just after the header, then cascade.
                        .modifier(RevealModifier(appeared: appeared, animation: reveal(index: index + 1)))
                }
            }
            // The hosting cell stops one hover outset short of the text
            // column, so the rows' glyphs sit on its edge like activity rows'.
            .padding(.vertical, 8)
            // Reveal cascade starts as soon as the section mounts. `reveal`
            // collapses the motion to an instant for reduced-motion users.
            // Skipped entirely when `animate` is false (already revealed).
            .onAppear { if animate { appeared = true } }
        }
    }

    private var header: some View {
        Text("Follow up", bundle: .module)
            .font(.system(size: CGFloat(theme.captionSize) - 1))
            .foregroundStyle(theme.tertiaryText)
            .padding(.leading, ActivityRowMetrics.hoverOutset)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func suggestionRow(index: Int, suggestion: String) -> some View {
        let isHovered = hoveredIndex == index
        return Button {
            onSelect(suggestion)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "text.append")
                    .accessibilityHidden(true)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHovered ? theme.secondaryText : theme.tertiaryText)
                    .frame(width: ActivityRowMetrics.iconColumn)
                Text(suggestion)
                    .font(.system(size: 13))
                    .foregroundStyle(isHovered ? theme.primaryText : theme.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, ActivityRowMetrics.hoverOutset)
            .padding(.vertical, 4)
            .frame(minHeight: 28)
            .background(isHovered ? theme.surface.hover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredIndex = hovering ? index : (hoveredIndex == index ? nil : hoveredIndex)
            // Pointing-hand cursor over a tappable suggestion. push/pop stays
            // balanced because `onHover` fires exactly once per enter/exit.
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .animation(.easeOut(duration: 0.15), value: hoveredIndex)
        .help(suggestion)
    }

    /// Per-element entrance animation. Reduced motion collapses the stagger and
    /// motion to an instant (no-op) transition.
    private func reveal(index: Int) -> Animation {
        if reduceMotion { return .linear(duration: 0) }
        return .easeOut(duration: revealDuration).delay(Double(index) * perRowStagger)
    }
}

/// Fade + slight upward slide keyed on `appeared`. Extracted so the header
/// and rows share one entrance treatment. Uses render-time
/// transforms only, so it never perturbs the hosting cell's measured height.
private struct RevealModifier: ViewModifier {
    let appeared: Bool
    let animation: Animation

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 6)
            .animation(animation, value: appeared)
    }
}
