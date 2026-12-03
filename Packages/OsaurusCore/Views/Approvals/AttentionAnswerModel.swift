//
//  AttentionAnswerModel.swift
//  osaurus
//
//  Which answers a waiting request offers, and how each one is sent. The
//  Approvals page row and the menu-bar card both read this, so a request
//  offers the same choices, through the same checks, wherever it is answered
//  (#3583).
//
//  Intel difference from upstream: every answer goes to `AttentionCenter` as
//  a `.center` resolution, never `.inline`. `AttentionCenter.accepts` trusts
//  `.inline` completely (it is the producer's own card), so a surface that
//  claimed it would skip the checks that keep an oversized payload, a kept
//  kind or a forged action from being approved here. A surface can only give
//  an answer the item offers; the producer's resolver then takes the same
//  path as its card.
//

import SwiftUI

@MainActor
struct AttentionAnswerModel {
    let item: AttentionItem
    var center: AttentionCenter = .shared

    func offers(_ action: AttentionAction) -> Bool { item.actions.contains(action) }

    var offersApproval: Bool { offers(.approve) }
    /// "Allow for This Task": only where the card itself offers a lease.
    var offersAllowForTask: Bool { offers(.allowForConversation) }
    var offersDeny: Bool { offers(.deny) }
    var offersReply: Bool { offers(.reply) }
    /// A question's suggested answers, shown as chips.
    var replyOptions: [String] { offersReply ? item.replyOptions : [] }
    var allowsMultipleReplies: Bool { offersReply && item.allowsMultipleReplies }
    /// Notices are dismissed; a request that blocks a run never is.
    var offersDismiss: Bool { offers(.dismiss) && !item.kind.isBlocking }
    var canOpen: Bool { offers(.open) }
    /// Forms, secrets and reviews are answered where they live: the primary
    /// button opens them.
    var primaryOpens: Bool { !offersApproval && !offersReply && canOpen }

    /// False when the request was already answered elsewhere, or the center
    /// refused the answer (nothing is approved then).
    @discardableResult
    func answer(_ outcome: AttentionResolution.Outcome) -> Bool {
        guard outcome != .replied else { return false }
        return center.resolve(id: item.id, with: AttentionResolution(outcome: outcome, surface: .center))
    }

    static func trimmedReply(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func canReply(_ text: String) -> Bool {
        AttentionLimits.acceptedReply(text) != nil
    }

    /// False when the text is empty or too long, or the request was
    /// already answered elsewhere.
    @discardableResult
    func reply(_ text: String) -> Bool {
        guard offersReply, let accepted = AttentionLimits.acceptedReply(text) else { return false }
        return center.resolve(
            id: item.id, with: AttentionResolution(outcome: .replied, surface: .center, replyText: accepted))
    }

    /// Withdraw a notice (no answer is sent).
    func dismiss() {
        guard offersDismiss else { return }
        center.retract(id: item.id)
    }

    func open() { AttentionOpener.open(item) }
}

/// A question's suggested answers as chips. A tap sends a single choice;
/// when several are allowed the chips toggle and Submit sends them in the
/// agent's order, as the chat's own question card does.
struct AttentionReplyChoices: View {
    let model: AttentionAnswerModel
    var onAnswered: (() -> Void)? = nil

    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var selected: Set<String> = []

    private var theme: ThemeProtocol { themeManager.currentTheme }
    private var options: [String] { model.replyOptions }
    private var allowsMultiple: Bool { model.allowsMultipleReplies }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipFlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(options, id: \.self) { option in
                    chip(option)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if allowsMultiple {
                HStack(spacing: 8) {
                    Group {
                        if selected.isEmpty {
                            Text(localized: "Pick one or more above.")
                        } else {
                            Text(localized: "\(selected.count) selected")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    Spacer(minLength: 8)
                    Button(L("Submit"), action: submitSelection)
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                        .disabled(selected.isEmpty)
                }
            }
        }
    }

    private func chip(_ option: String) -> some View {
        let isSelected = selected.contains(option)
        return Button {
            tap(option)
        } label: {
            HStack(spacing: 4) {
                if allowsMultiple {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 10))
                }
                Text(verbatim: option)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .multilineTextAlignment(.leading)
            }
            .foregroundColor(isSelected ? theme.accentColor : theme.primaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? theme.accentColor.opacity(0.15) : theme.tertiaryBackground.opacity(0.7))
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tap(_ option: String) {
        guard allowsMultiple else {
            if model.reply(option) { onAnswered?() }
            return
        }
        if selected.contains(option) { selected.remove(option) } else { selected.insert(option) }
    }

    private func submitSelection() {
        let ordered = options.filter { selected.contains($0) }
        if model.reply(ordered.joined(separator: ", ")) { onAnswered?() }
    }
}

/// A question's free-text answer: a field and Send. The Approvals row and the
/// menu-bar card both use it, so an answer is typed and sent the same way.
struct AttentionReplyField: View {
    let model: AttentionAnswerModel
    /// Accessibility ids: the field's, then Send's.
    let identifiers: (field: String, send: String)

    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var text = ""

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $text)
                .themedPlaceholder(
                    Text(
                        model.replyOptions.isEmpty
                            ? L("Type your answer…") : L("Or type a custom answer…")),
                    isShown: text.isEmpty
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
                .onSubmit(send)
                .accessibilityIdentifier(identifiers.field)
            Button(L("Send"), action: send)
                .buttonStyle(SettingsButtonStyle(isPrimary: true))
                .disabled(!AttentionAnswerModel.canReply(text))
                .accessibilityIdentifier(identifiers.send)
        }
    }

    private func send() {
        if model.reply(text) { text = "" }
    }
}
