//
//  PromptCard.swift
//  osaurus
//
//  Shared chrome for in-chat prompt overlays (secrets, clarify, …).
//  Owns the header pill, markdown description, optional footnote, surface,
//  border, elevation, and the spring entry/exit animation. Concrete cards
//  (`SecretPromptCard`, `ClarifyPromptCard`) plug a body and an input row
//  into the slots.
//
//  Layout and spacing follow 1.x. Intel keeps the accent tint on the pill
//  and at the top of the card, over an opaque surface.
//

import AppKit
import SwiftUI

// MARK: - Cursor helper

extension View {
    /// Set the macOS cursor to a pointing hand while hovered, restore
    /// the default on exit. Matches the existing pattern used in
    /// `ModelRowView` and `PopoverHoverTracking`. No-op on platforms
    /// without `NSCursor` (none today, but keeps the call site clean).
    func pointingHandCursor() -> some View {
        modifier(PointingHandCursorModifier())
    }
}

private struct PointingHandCursorModifier: ViewModifier {
    // Tracks whether THIS instance currently has a cursor pushed, so push/pop
    // stay strictly balanced. Without it, view-identity churn during frequent
    // re-renders (e.g. the input card's chips repainting every streamed token)
    // can deliver an `onHover(false)` with no matching `true`, popping a cursor
    // this view never pushed — corrupting the process-wide `NSCursor` stack and
    // leaving the wrong cursor stuck. `onDisappear` releases a push left
    // outstanding when a hovered view is torn down.
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                if hovering {
                    guard !pushed else { return }
                    NSCursor.pointingHand.push()
                    pushed = true
                } else {
                    guard pushed else { return }
                    NSCursor.pop()
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
    }
}

/// Cursor via AppKit's cursor-rect system rather than push/pop on hover.
/// Needed where the window manages cursor rects itself (the title bar /
/// NSToolbar area), which re-resolves the cursor on every mouse move and
/// immediately overrides a pushed `NSCursor`. Place as a `.background` so
/// it spans the interactive area.
struct PointingHandCursorRect: NSViewRepresentable {
    final class CursorRectView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    func makeNSView(context: Context) -> CursorRectView { CursorRectView() }
    func updateNSView(_ nsView: CursorRectView, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

// MARK: - Public model

/// Optional small footnote shown at the bottom of the description block
/// (e.g. "Stored securely in Keychain as <key>"). Kept structured so
/// callers don't have to redo the formatting.
struct PromptCardFootnote {
    let icon: String
    let text: LocalizedStringKey
}

/// Wraps the description stack in either a boxed (rounded inset) or
/// plain (light padding) treatment. Pulled out as a `ViewModifier` so
/// `PromptCard.descriptionRegion` stays a single ternary-style branch
/// instead of a forked view-builder.
private struct DescriptionTreatment: ViewModifier {
    let boxed: Bool
    let background: Color
    let border: Color

    @Environment(\.theme) private var theme

    @ViewBuilder
    func body(content: Content) -> some View {
        if boxed {
            content
                .padding(theme.space.s16)
                .background(
                    RoundedRectangle(cornerRadius: theme.radius.large, style: .continuous)
                        .fill(background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radius.large, style: .continuous)
                        .strokeBorder(border, lineWidth: theme.stroke.default)
                )
        } else {
            content
        }
    }
}

// MARK: - PromptCard

/// Generic prompt card. Both `SecretPromptCard` and `ClarifyPromptCard`
/// render through this so visual changes apply to all in-chat prompts
/// in one place.
struct PromptCard<BodyContent: View, InputRow: View>: View {
    let pillIcon: String
    let pillLabel: LocalizedStringKey
    let title: String?
    let descriptionMarkdown: String?
    let footnote: PromptCardFootnote?
    let onCancel: () -> Void
    /// The description is the question itself: it reads as the card's
    /// headline instead of secondary body text.
    var emphasizesDescription = false
    /// Already localized. A quiet line beside the pill ("1 more question
    /// after this").
    var headerNote: String? = nil
    // Slot names intentionally distinct from the `View.body` requirement
    // (`bodyContent` / `inputRow`) so they don't collide with SwiftUI's
    // protocol-required `body` property below.
    @ViewBuilder let bodyContent: () -> BodyContent
    @ViewBuilder let inputRow: () -> InputRow

    @Environment(\.theme) private var theme

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.radius.xlarge, style: .continuous)
    }

    var body: some View {
        VStack(spacing: theme.space.s16) {
            header
            // The header and actions stay put; only the middle scrolls, and
            // only once the card is taller than the space the host offers.
            // Both branches build the body slot, so its state must live
            // outside it or it resets when the window resizes across the fit.
            ViewThatFits(in: .vertical) {
                middle
                ScrollView { middle.padding(1) }
                    .padding(.horizontal, -1)
            }
            inputRow()
        }
        .padding(.horizontal, theme.space.s24)
        .padding(.top, theme.space.s16)
        .padding(.bottom, theme.space.s24)
        .background(overlayBackground)
        .clipShape(cardShape)
        .overlay(cardShape.strokeBorder(theme.border.default, lineWidth: theme.stroke.default))
        .themeElevation(theme.elevation.overlay)
    }

    private var middle: some View {
        VStack(spacing: theme.space.s16) {
            descriptionRegion
            bodyContent()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: theme.space.s12) {
            pill
            if let headerNote {
                Text(verbatim: headerNote)
                    .textStyle(.footnote)
                    .foregroundColor(theme.text.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            cancelButton
        }
    }

    private var pill: some View {
        HStack(spacing: theme.space.s6) {
            Image(systemName: pillIcon)
                .glyphSize(.caption, weight: .semibold)
            Text(pillLabel, bundle: .module)
                .textStyle(.caption, weight: 600)
        }
        .foregroundColor(theme.accentColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(theme.accentColor.opacity(theme.isDark ? 0.15 : 0.1)))
    }

    private var cancelButton: some View {
        Button(action: onCancel) {
            Text("Cancel", bundle: .module)
                .textStyle(.footnote, weight: 500)
                .foregroundColor(theme.text.tertiary)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .pointingHandCursor()
    }

    // MARK: - Description

    /// Description region. Renders nothing when the card has no
    /// description content. Picks one of two visual treatments:
    ///
    /// - **Boxed** (when `title` or `footnote` is set): structured
    ///   secrets case — title + markdown body + keychain footnote
    ///   share an inset rounded background, so the structured info
    ///   reads as one unit.
    /// - **Plain** (clarify — markdown only): just the markdown text
    ///   with comfortable padding. Nesting another rounded rect inside
    ///   the card chrome made clarify feel boxy; for a single
    ///   paragraph question, plain text inside the card is cleaner.
    @ViewBuilder
    private var descriptionRegion: some View {
        if title != nil || descriptionMarkdown != nil || footnote != nil {
            let needsBox = title != nil || footnote != nil
            descriptionStack
                .modifier(
                    DescriptionTreatment(
                        boxed: needsBox,
                        background: theme.surface.raised,
                        border: theme.border.default
                    )
                )
        }
    }

    private var descriptionStack: some View {
        VStack(alignment: .leading, spacing: theme.space.s12) {
            if let title {
                Text(title)
                    .textStyle(.heading, weight: 500)
                    .foregroundColor(theme.text.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if let descriptionMarkdown {
                Group {
                    if emphasizesDescription {
                        question(descriptionMarkdown)
                    } else {
                        markdownText(descriptionMarkdown, role: .body, color: theme.text.secondary)
                    }
                }
                // Model-written links never reach NSWorkspace unchecked (#3741).
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        MainActor.assumeIsolated {
                            ChatLinkHandler.handle(rawLink: url, context: ChatLinkContext())
                        }
                        return .handled
                    }
                )
            }

            if let footnote {
                VStack(alignment: .leading, spacing: theme.space.s8) {
                    if title != nil || descriptionMarkdown != nil {
                        ThemeHairlineDivider()
                    }
                    HStack(spacing: theme.space.s4) {
                        Image(systemName: footnote.icon)
                            .glyphSize(.micro)
                        Text(footnote.text, bundle: .module)
                            .textStyle(.footnote)
                    }
                    .foregroundColor(theme.text.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The question as the card's headline. One that lists several parts
    /// reads as a list: its lead-in as the headline, each part on its own
    /// row with its number or bullet.
    @ViewBuilder
    private func question(_ raw: String) -> some View {
        let lines = PromptQuestionText.lines(raw)
        if !lines.contains(where: { $0.marker != nil }) {
            headline(raw)
        } else {
            VStack(alignment: .leading, spacing: theme.space.s8) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    if let marker = line.marker {
                        HStack(alignment: .firstTextBaseline, spacing: theme.space.s8) {
                            Text(verbatim: marker)
                                .textStyle(.body, monospacedDigit: true, weight: 500)
                                .foregroundColor(theme.text.tertiary)
                                .frame(minWidth: theme.space.s16, alignment: .trailing)
                            markdownText(line.text, role: .body, weight: 500, color: theme.text.primary)
                        }
                    } else if !lines[..<index].contains(where: { $0.marker != nil }) {
                        headline(line.text)
                    } else {
                        markdownText(line.text, role: .body, color: theme.text.secondary)
                    }
                }
            }
        }
    }

    private func headline(_ text: String) -> some View {
        markdownText(text, role: .heading, weight: 500, color: theme.text.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private func markdownText(_ raw: String, role: ThemeTextStyleRole, weight: Int? = nil, color: Color) -> some View {
        Text(parsedMarkdown(raw, color: color))
            .textStyle(role, weight: weight)
            .foregroundColor(color)
            .tint(theme.accentColor)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    /// Parse markdown inline (`**bold**`, `_italic_`, `[link](url)`,
    /// inline `code`) while preserving whitespace and newlines. We stay
    /// on `.inlineOnlyPreservingWhitespace` because SwiftUI `Text` won't
    /// render block-level constructs (list bullets, headings, code
    /// fences) from `AttributedString` anyway — `.full` would strip the
    /// `1.` / `-` markers without giving us bullets in return, leaving
    /// numbered menus unreadable. Inline-only keeps the literal markers
    /// and the line breaks so the menu still reads naturally.
    private func parsedMarkdown(_ raw: String, color: Color) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if var attributed = try? AttributedString(markdown: raw, options: options) {
            attributed.foregroundColor = color
            BareURLLinker.apply(to: &attributed)
            return attributed
        }
        var fallback = AttributedString(raw)
        fallback.foregroundColor = color
        BareURLLinker.apply(to: &fallback)
        return fallback
    }

    // MARK: - Background

    /// Opaque, so the thread never shows through the question, with the
    /// theme's accent as a soft tint at the top.
    private var overlayBackground: some View {
        ZStack {
            Rectangle().fill(theme.surface.canvas)
            Rectangle().fill(theme.surface.overlay)
            LinearGradient(
                colors: [theme.accentColor.opacity(theme.isDark ? 0.08 : 0.05), Color.clear],
                startPoint: .top,
                endPoint: .center
            )
        }
    }
}

// MARK: - Question text

/// Splits a question into its lead-in and the parts it lists.
enum PromptQuestionText {
    struct Line: Equatable {
        /// "1." for a numbered line, "•" for a bulleted one.
        var marker: String?
        var text: String
    }

    nonisolated static func lines(_ raw: String) -> [Line] {
        raw.split(whereSeparator: \.isNewline).compactMap { piece in
            let line = piece.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            if let match = line.firstMatch(of: /^(\d{1,2})[.)]\s+(.+)$/) {
                return Line(marker: "\(match.1).", text: String(match.2))
            }
            if let match = line.firstMatch(of: /^[-*•]\s+(.+)$/) {
                return Line(marker: "•", text: String(match.1))
            }
            return Line(marker: nil, text: line)
        }
    }
}

// MARK: - PromptOverlayHost

/// Bottom-pinned host shared by all prompt overlays. Owns the entry
/// animation (fade + slight rise + scale-in) so concrete overlays only
/// need to wire up their card.
///
/// Concrete overlays (e.g. `SecretPromptOverlay`, `ClarifyPromptOverlay`)
/// embed their card via this host so animation/placement stays
/// identical across all prompt types.
struct PromptOverlayHost<Card: View>: View {
    let onCancelDismiss: () -> Void
    @ViewBuilder let card: () -> Card

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAppearing = false

    var body: some View {
        VStack(spacing: 0) {
            // Keeps a tall card clear of the window's header.
            Spacer(minLength: 64)

            card()
                .frame(maxWidth: ChatShellLayout.readableTextWidth)
                .opacity(isAppearing ? 1 : 0)
                .offset(y: isAppearing ? 0 : (reduceMotion ? 0 : 30))
                .scaleEffect(isAppearing ? 1.0 : (reduceMotion ? 1.0 : 0.985))
                .padding(.horizontal, ChatShellLayout.columnInset)
                .padding(.bottom, ChatShellLayout.columnInset)
        }
        // Center the capped-width card horizontally so it sits in the
        // middle of wide chat windows instead of pinning to the leading
        // edge with a huge empty trailing margin.
        .frame(maxWidth: .infinity, alignment: .center)
        .onAppear {
            if reduceMotion {
                isAppearing = true
            } else {
                withAnimation(theme.springAnimation()) {
                    isAppearing = true
                }
            }
        }
        .onExitCommand { onCancelDismiss() }
    }
}
