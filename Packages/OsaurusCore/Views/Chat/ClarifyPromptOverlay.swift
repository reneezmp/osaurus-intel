//
//  ClarifyPromptOverlay.swift
//  osaurus
//
//  Inline prompt for the agent's `clarify` tool. Renders bottom-pinned
//  through `PromptOverlayHost` + `PromptCard` so visual chrome stays
//  identical to `SecretPromptOverlay`. The clarify-specific bits live
//  here: the list of answer rows and the optional free-form text field
//  shown beneath it (or instead of it, when no options are provided).
//
//  Three answer shapes, modeled by `ClarifyMode`:
//
//    - `.freeForm`     — no options; user types into a single text
//                        field and submits with the arrow / Return.
//    - `.singleSelect` — answer rows above + text field below. Clicking a row
//                        submits immediately; typing + Return submits
//                        the typed value (escape hatch for "my answer
//                        isn't on the menu").
//    - `.multiSelect`  — rows become checkboxes; user picks any
//                        number then taps the explicit Submit button.
//                        No free-form input here — it would muddy the
//                        structured answer ("did the typed value win
//                        or the chip selection?").
//

import AppKit
import SwiftUI

// MARK: - Overlay

struct ClarifyPromptOverlay: View {
    let state: ClarifyPromptState
    /// Questions waiting behind this one.
    var questionsAfter = 0
    /// True while the owning chat's queue still holds the question. The chat
    /// view is rebuilt on a tab or window change with the question pending;
    /// the rebuilt view mounts it again, so the teardown must not cancel it.
    var isStillQueued: () -> Bool = { false }
    let onDismiss: () -> Void

    var body: some View {
        PromptOverlayHost(onCancelDismiss: cancelAndDismiss) {
            ClarifyPromptCard(
                state: state, questionsAfter: questionsAfter, onCancel: cancelAndDismiss, onSubmitted: onDismiss)
        }
        .onDisappear {
            // Safety net: matches `SecretPromptOverlay` so the queue
            // never gets stuck when SwiftUI tears the view down for
            // unrelated reasons (window close, session switch). Deferred one
            // turn so a rebuilt chat view that mounts the same question
            // (tab switch) is seen before deciding (Rosy 93, BZ).
            let state = state
            let isStillQueued = isStillQueued
            DispatchQueue.main.async {
                if !isStillQueued() { state.cancel() }
            }
        }
    }

    private func cancelAndDismiss() {
        // User-initiated dismissal (Cancel button / Esc) — lets the
        // session preserve the question in the transcript, unlike the
        // silent `cancel()` used by teardown safety nets.
        state.cancelByUser()
        onDismiss()
    }
}

// MARK: - Mode

/// Which interaction mode the card is rendering. Derived from
/// `state.options` + `state.allowMultiple` once at the top of `body` so
/// every downstream check (`hasChips`, `wantsTextInput`, …) reads off a
/// single source of truth rather than re-deriving from raw fields.
private enum ClarifyMode {
    case freeForm
    case singleSelect
    case multiSelect

    init(options: [String], allowMultiple: Bool) {
        if options.isEmpty {
            self = .freeForm
        } else if allowMultiple {
            self = .multiSelect
        } else {
            self = .singleSelect
        }
    }

    var hasChips: Bool { self != .freeForm }
    var wantsTextInput: Bool { self != .multiSelect }
    var isMultiSelect: Bool { self == .multiSelect }
}

// MARK: - Card

private struct ClarifyPromptCard: View {
    let state: ClarifyPromptState
    var questionsAfter = 0
    let onCancel: () -> Void
    let onSubmitted: () -> Void

    @State private var freeFormAnswer: String = ""
    @State private var selectedOptions: Set<String> = []
    @State private var isInputFocused: Bool = false
    @State private var isComposing: Bool = false
    @Environment(\.theme) private var theme
    /// Settings ▸ Chat ▸ Check Spelling While Typing, applied live.
    @AppStorage(ComposerSpellCheckSetting.defaultsKey)
    private var spellCheckEnabled: Bool = ComposerSpellCheckSetting.defaultValue

    private var mode: ClarifyMode {
        ClarifyMode(options: state.options, allowMultiple: state.allowMultiple)
    }

    private var canSubmitFreeForm: Bool {
        !freeFormAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputFontSize: CGFloat { CGFloat(theme.bodySize) - 1 }

    /// Cap the free-form editor at ~4 lines (matching the previous
    /// `lineLimit(1...4)`); beyond that it scrolls.
    private var inputMaxHeight: CGFloat {
        let font = NSFont.systemFont(ofSize: inputFontSize)
        let lineHeight = font.ascender - font.descender + font.leading
        // 4 lines + the text view's vertical container insets (2pt × 2).
        return ceil(lineHeight * 4) + 4
    }

    private var canSubmitMultiSelect: Bool {
        mode.isMultiSelect && !selectedOptions.isEmpty
    }

    var body: some View {
        PromptCard(
            pillIcon: "questionmark.bubble.fill",
            pillLabel: "Question",
            title: nil,
            descriptionMarkdown: state.question,
            footnote: nil,
            onCancel: onCancel,
            emphasizesDescription: true,
            headerNote: queueNote,
            bodyContent: { optionList },
            inputRow: { inputRow }
        )
        .onAppear { autoFocusIfNeeded() }
    }

    private var queueNote: String? {
        switch questionsAfter {
        case 0: return nil
        case 1: return L("1 more question after this")
        default: return L("\(questionsAfter) more questions after this")
        }
    }

    private func autoFocusIfNeeded() {
        guard mode.wantsTextInput else { return }
        // `EditableTextView.syncFocus` claims first responder from the
        // binding on the next runloop tick, so no entry-animation delay
        // race: keystrokes land in the field as soon as it's mounted.
        isInputFocused = true
    }

    // MARK: - Body slot: options

    /// One full-width row per answer, so long answers read whole and each
    /// is an easy target. ⌘1–⌘9 pick the first nine.
    @ViewBuilder
    private var optionList: some View {
        if mode.hasChips {
            VStack(spacing: theme.space.s6) {
                ForEach(Array(state.options.enumerated()), id: \.offset) { index, option in
                    ClarifyOptionRow(
                        index: index,
                        title: option,
                        allowMultiple: mode.isMultiSelect,
                        isSelected: selectedOptions.contains(option)
                    ) { handleOptionTap(option) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func handleOptionTap(_ option: String) {
        switch mode {
        case .multiSelect:
            // Toggle membership; user submits via the Submit button.
            if selectedOptions.contains(option) {
                selectedOptions.remove(option)
            } else {
                selectedOptions.insert(option)
            }
        case .singleSelect:
            // Single-select: tapping IS the submission.
            state.submit(option)
            onSubmitted()
        case .freeForm:
            // No rows in this mode — `optionList` doesn't render any.
            break
        }
    }

    // MARK: - Input slot

    @ViewBuilder
    private var inputRow: some View {
        switch mode {
        case .multiSelect:
            multiSelectSubmitRow
        case .singleSelect, .freeForm:
            freeFormInputRow
        }
    }

    private var multiSelectSubmitRow: some View {
        HStack {
            Text(
                selectedOptions.isEmpty
                    ? L("Pick one or more above.")
                    : L("\(selectedOptions.count) selected")
            )
            .textStyle(.caption)
            .foregroundColor(theme.text.tertiary)
            Spacer()
            Button(action: submitMultiSelect) {
                Text(localized: "Submit")
                    .textStyle(.label, weight: 600)
                    .foregroundColor(
                        canSubmitMultiSelect
                            ? theme.action.primary.default.foreground : theme.action.primary.disabled.foreground
                    )
                    .padding(.horizontal, theme.space.s14)
                    .padding(.vertical, theme.space.s8)
                    .background(
                        RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
                            .fill(
                                canSubmitMultiSelect
                                    ? theme.action.primary.default.background
                                    : theme.action.primary.disabled.background
                            )
                    )
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.plain)
            .disabled(!canSubmitMultiSelect)
            .pointingHandCursor()
        }
    }

    private var freeFormInputRow: some View {
        HStack(spacing: theme.space.s10) {
            freeFormTextField
            submitArrowButton
        }
    }

    /// NSTextView-backed editor so the chat input conventions hold:
    /// Enter submits, Shift+Enter inserts a newline, Esc cancels the
    /// prompt. The previous SwiftUI `TextField(axis: .vertical)` had
    /// its own Return semantics that didn't match the main composer.
    private var freeFormTextField: some View {
        EditableTextView(
            text: $freeFormAnswer,
            fontSize: inputFontSize,
            textColor: theme.text.primary,
            cursorColor: theme.accentColor,
            isFocused: $isInputFocused,
            isComposing: $isComposing,
            maxHeight: inputMaxHeight,
            spellCheckEnabled: spellCheckEnabled,
            onCommit: { submitFreeForm() },
            onShiftCommit: nil,  // Shift+Enter → newline
            onEscape: {
                onCancel()
                return true
            }
        )
        // Pin to the intrinsic height (1 line empty → ~4 lines, then
        // scrolls via the text view's own cap). The representable is
        // height-flexible and the overlay proposes the full window, so
        // without this the field balloons to fill the card; an outer
        // `.frame(maxHeight:)` would instead adopt the cap height and
        // vertically center the smaller editor inside it.
        .fixedSize(horizontal: false, vertical: true)
        // EditableTextView carries a 6pt/2pt internal container inset;
        // pad the remainder so the visual frame matches the old 12/9.
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .overlay(alignment: .topLeading) {
            if freeFormAnswer.isEmpty {
                // Different placeholder when answer rows exist: signals
                // the input is an alternate path ("type instead")
                // rather than the only path.
                Text(
                    mode.hasChips ? "Or type a custom answer…" : "Type your answer…",
                    bundle: .module
                )
                .font(theme.font(size: inputFontSize, weight: .regular))
                .foregroundColor(theme.placeholderText)
                .padding(.leading, 12)
                .padding(.top, 9)
                .allowsHitTesting(false)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
                .fill(theme.surface.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
                .strokeBorder(
                    isInputFocused ? theme.border.focus : theme.border.default, lineWidth: theme.stroke.default)
        )
    }

    private var submitArrowButton: some View {
        Button(action: submitFreeForm) {
            Image(systemName: "arrow.up")
                .glyphSize(.caption, weight: .bold)
                .foregroundColor(canSubmitFreeForm ? theme.action.primary.default.foreground : theme.action.primary.disabled.foreground)
                .frame(width: 32, height: 32)
                .background(
                    Circle()
                        .fill(canSubmitFreeForm ? theme.action.primary.default.background : theme.action.primary.disabled.background)
                )
        }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.plain)
        .accessibilityLabel(L("Send"))
        .help(L("Send"))
        .disabled(!canSubmitFreeForm)
        .pointingHandCursor()
    }

    // MARK: - Submission

    private func submitFreeForm() {
        guard canSubmitFreeForm else { return }
        state.submit(freeFormAnswer)
        onSubmitted()
    }

    private func submitMultiSelect() {
        guard canSubmitMultiSelect else { return }
        // Preserve the order the model gave us so chip positions reflect
        // intent (e.g. "Recommended first"); ad-hoc Set iteration would
        // shuffle them.
        let ordered = state.options.filter { selectedOptions.contains($0) }
        state.submit(ordered.joined(separator: ", "))
        onSubmitted()
    }
}

// MARK: - Option row

/// One answer: a checkbox when several can be picked, the answer in full,
/// and its ⌘-number. Single-select rows send on click.
private struct ClarifyOptionRow: View {
    @Environment(\.theme) private var theme
    let index: Int
    let title: String
    let allowMultiple: Bool
    let isSelected: Bool
    let onTap: () -> Void

    @State private var isHovered = false

    private var shortcut: KeyboardShortcut? {
        guard index < 9 else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.radius.medium, style: .continuous)
    }

    private var fill: Color {
        if isSelected { return theme.surface.selected }
        return isHovered ? theme.surface.hover : theme.surface.raised
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: theme.space.s10) {
                if allowMultiple {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .glyphSize(.body, weight: .medium)
                        .foregroundStyle(isSelected ? theme.action.primary.default.background : theme.text.tertiary)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title)
                    .textStyle(.body)
                    .foregroundColor(theme.text.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if shortcut != nil {
                    Text(verbatim: "⌘\(index + 1)")
                        .textStyle(.caption, monospacedDigit: true)
                        .foregroundColor(theme.text.tertiary)
                        .accessibilityHidden(true)
                } else if !allowMultiple {
                    Image(systemName: "arrow.right")
                        .glyphSize(.micro, weight: .semibold)
                        .foregroundStyle(theme.text.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, theme.space.s12)
            .padding(.vertical, theme.space.s10)
            .contentShape(Rectangle())
            .background(shape.fill(fill))
            .overlay(
                shape.strokeBorder(
                    isSelected ? theme.accentColor.opacity(0.55) : theme.border.default,
                    lineWidth: theme.stroke.default)
            )
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut)
        .onHover { isHovered = $0 }
        .animation(theme.motion.quick, value: isHovered)
        .animation(theme.motion.quick, value: isSelected)
        .pointingHandCursor()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(
            allowMultiple
                ? Text("Adds or removes this answer.", bundle: .module)
                : Text("Sends this answer.", bundle: .module))
    }
}

// MARK: - ChipFlowLayout

/// Minimal flow layout: places children left-to-right with `spacing`
/// between them and wraps to a new line when the next child would
/// overflow the proposed width. Each child gets exactly its ideal
/// size — no equal-width column squashing.
///
/// Internal (not file-private) so other clarify surfaces can
/// reuse the same wrapping behavior as the in-chat prompt card.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGSize {
        arrange(in: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) {
        for placement in arrange(in: bounds.width, subviews: subviews).placements {
            placement.subview.place(
                at: CGPoint(
                    x: bounds.minX + placement.origin.x,
                    y: bounds.minY + placement.origin.y
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(
                    width: placement.size.width,
                    height: placement.size.height
                )
            )
        }
    }

    private struct Placement {
        var subview: LayoutSubview
        var origin: CGPoint
        var size: CGSize
    }

    private struct Arrangement {
        var placements: [Placement]
        var size: CGSize
    }

    private func arrange(in maxWidth: CGFloat, subviews: Subviews) -> Arrangement {
        var placements: [Placement] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            // Measure each subview at its ideal size (unbounded width
            // proposal) so chips like "Restaurant / cafe" claim their
            // intrinsic width instead of being squeezed to a column.
            let size = subview.sizeThatFits(.unspecified)
            // Wrap when the next chip wouldn't fit on the current line.
            // The `x > 0` guard guarantees at least one chip per line so
            // a single overlong label doesn't infinite-loop or vanish.
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            placements.append(
                Placement(
                    subview: subview,
                    origin: CGPoint(x: x, y: y),
                    size: size
                )
            )
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            totalWidth = max(totalWidth, x - spacing)
        }
        return Arrangement(
            placements: placements,
            size: CGSize(width: totalWidth, height: y + lineHeight)
        )
    }
}
