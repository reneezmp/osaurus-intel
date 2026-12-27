//
//  MenuBarInboxView.swift
//  osaurus
//
//  The menu-bar popover's notifications inbox (upstream #3583): what is
//  waiting on you, answerable in place.
//
//  - Needs You: every blocking request (`MenuBarInboxPresentation.waiting`),
//    oldest first, as cards with their answers.
//  - Updates: notices still pending (an agent's `notify`), newest first.
//
//  Requests come from `AttentionCenter`, the queue the Approvals tab, the chat
//  cards and the notifications answer, so an answer here clears them all. A
//  card gives exactly the answers the Approvals tab gives, through
//  `AttentionAnswerModel`: nothing here is a weaker path.
//
//  Intel: this is a section of `IntelStatusPanelView` (server status, CPU/RAM
//  and the quick actions stay); upstream's `MenuBarPanelView` replaced its
//  whole panel. No Participant avatars (Osaurus ID), no inbound messages or
//  shared-agent items (Sync).
//

import SwiftUI

// MARK: - Presentation

/// Runs an action once the popover has closed, so a window it opens does not
/// appear underneath the popover.
typealias MenuBarPerform = (@escaping @MainActor () -> Void) -> Void

@MainActor
enum MenuBarPresentation {
    static let performAfterClose: MenuBarPerform = { action in
        if let delegate = AppDelegate.shared {
            delegate.performFromMenuBar(action)
        } else {
            Task { @MainActor in action() }
        }
    }
}

/// The inbox's lists and the count beside the menu-bar icon. One definition,
/// so the icon, the popover and the Approvals tab never disagree.
@MainActor
enum MenuBarInboxPresentation {
    /// Blocking requests, oldest first: Needs You, and the count.
    static func waiting(in center: AttentionCenter) -> [AttentionItem] {
        center.pending.filter(\.kind.isBlocking).sorted { $0.createdAt < $1.createdAt }
    }

    /// Notices still pending, newest first: Updates.
    static func updates(in center: AttentionCenter) -> [AttentionItem] {
        center.pending.filter { !$0.kind.isBlocking }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The count beside the menu-bar icon: the same number as the Approvals
    /// tab's sidebar badge (`AttentionCenter.blockingCount`).
    static func waitingCount(in center: AttentionCenter) -> Int { center.blockingCount }

    /// The count as shown; nil when nothing is waiting.
    nonisolated static func countText(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)"
    }

    /// "Agent · Chat title" by name only; the kind when neither is known.
    static func source(of item: AttentionItem, chatTitle: String?) -> String {
        var parts: [String] = []
        if let agent = item.agentName, !agent.isEmpty { parts.append(agent) }
        if let title = chatTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
            title != "New Chat"
        {
            parts.append(title)
        }
        return parts.isEmpty ? item.kind.displayName : parts.joined(separator: " · ")
    }
}

// MARK: - Section

struct MenuBarInboxSection: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var center: AttentionCenter
    /// Runs an action after the popover has closed (opening a window).
    var perform: MenuBarPerform = MenuBarPresentation.performAfterClose

    @State private var listHeight: CGFloat = 0

    /// The list scrolls past this, so the popover fits a small display.
    static let maxListHeight: CGFloat = 380

    private var theme: ThemeProtocol { themeManager.currentTheme }
    private var waiting: [AttentionItem] { MenuBarInboxPresentation.waiting(in: center) }
    private var updates: [AttentionItem] { MenuBarInboxPresentation.updates(in: center) }

    init(
        center: AttentionCenter = .shared,
        perform: MenuBarPerform? = nil
    ) {
        self.center = center
        if let perform { self.perform = perform }
    }

    var body: some View {
        if waiting.isEmpty && updates.isEmpty {
            Text(localized: "Nothing is waiting on you.")
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !waiting.isEmpty { needsYou }
                    if !updates.isEmpty {
                        MenuBarUpdatesSection(items: updates, center: center, perform: perform)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: MenuBarInboxHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            .onPreferenceChange(MenuBarInboxHeightKey.self) { listHeight = $0 }
            .frame(height: min(max(listHeight, 1), Self.maxListHeight))
        }
    }

    private var needsYou: some View {
        VStack(alignment: .leading, spacing: 8) {
            MenuBarSectionHeader(title: "Needs You", badge: waiting.count, prominent: true) {
                Button {
                    perform { AppDelegate.shared?.showManagementWindow(initialTab: .approvals) }
                } label: {
                    HStack(spacing: 3) {
                        Text(localized: "Open Approvals")
                        Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.accentColor)
                }
                .buttonStyle(.plain)
            }
            ForEach(waiting) { item in
                MenuBarInboxCard(item: item, center: center, perform: perform)
            }
        }
    }
}

private struct MenuBarInboxHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A section title with its count and a trailing action.
struct MenuBarSectionHeader<Trailing: View>: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    /// Catalog key.
    let title: String
    let badge: Int
    var prominent = false
    @ViewBuilder let trailing: () -> Trailing

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        HStack(spacing: 6) {
            Text(LocalizedStringKey(title), bundle: .module)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.primaryText)
            if badge > 0 {
                Text(verbatim: "\(badge)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(prominent ? theme.action.primary.default.foreground : theme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        Capsule().fill(prominent ? theme.action.primary.default.background : theme.tertiaryBackground)
                    )
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

// MARK: - Needs You card

/// One request in the Needs You list. The header says who asked and where
/// (click to open that chat); the body is the request itself, with the same
/// arguments and step details the Approvals tab shows; the answers sit
/// underneath: Allow / Deny, a question's choices and reply field, or the
/// button that opens a form or a secret prompt (a secret is never typed
/// here).
struct MenuBarInboxCard: View {
    let item: AttentionItem
    var center: AttentionCenter = .shared
    var perform: MenuBarPerform = MenuBarPresentation.performAfterClose

    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var chatTitle: String?
    @State private var isHeaderHovered = false

    private var theme: ThemeProtocol { themeManager.currentTheme }
    private var model: AttentionAnswerModel { AttentionAnswerModel(item: item, center: center) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            request
            answers
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(theme.cardBorder, lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .onAppear {
            guard chatTitle == nil, let sessionId = item.sessionId else { return }
            chatTitle = ChatSessionsManager.shared.session(for: sessionId)?.title
        }
    }

    // MARK: Header

    private var header: some View {
        Button(action: openConversation) {
            HStack(spacing: 8) {
                Image(systemName: item.kind.systemImage)
                    .font(.system(size: 11))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(theme.accentColor.opacity(0.12)))
                Text(verbatim: MenuBarInboxPresentation.source(of: item, chatTitle: chatTitle))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(isHeaderHovered && model.canOpen ? theme.primaryText : theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if isHeaderHovered && model.canOpen {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(theme.secondaryText)
                } else {
                    Text(item.createdAt, style: .relative)
                        .font(.system(size: 10))
                        .foregroundColor(theme.tertiaryText)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canOpen)
        .onHover { isHeaderHovered = $0 }
        .help(item.kind.displayName)
    }

    // MARK: Request

    private var request: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: item.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            if !item.body.isEmpty {
                Text(verbatim: item.body)
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .lineLimit(item.kind == .clarification ? 10 : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            // Same details as the Approvals tab, so an Allow here is as
            // informed as an Allow there.
            if !item.detailLines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(item.detailLines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(theme.secondaryText)
                            .textSelection(.enabled)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
            }
            if let arguments = item.argumentsPreview {
                ScrollView {
                    Text(verbatim: arguments)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
            }
        }
    }

    // MARK: Answers

    @ViewBuilder
    private var answers: some View {
        if model.offersReply {
            VStack(alignment: .leading, spacing: 8) {
                if !model.replyOptions.isEmpty {
                    AttentionReplyChoices(model: model)
                }
                if !model.allowsMultipleReplies {
                    AttentionReplyField(
                        model: model,
                        identifiers: (field: "menubar-inbox-reply", send: "menubar-inbox-reply-send"))
                }
            }
        } else {
            ChipFlowLayout(spacing: 6, lineSpacing: 6) {
                if model.offersDeny {
                    Button(L("Deny")) { model.answer(.denied) }
                        .buttonStyle(SettingsButtonStyle(isDestructive: true))
                        .accessibilityIdentifier("menubar-inbox-deny")
                }
                if model.offersAllowForTask {
                    Button(L("Allow for This Task")) { model.answer(.allowedForConversation) }
                        .buttonStyle(SettingsButtonStyle())
                        .accessibilityIdentifier("menubar-inbox-allow-task")
                }
                if model.offersApproval {
                    Button(L("Allow")) { model.answer(.approved) }
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                        .accessibilityIdentifier("menubar-inbox-approve")
                } else if model.primaryOpens {
                    Button(L("Open"), action: openConversation)
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                        .accessibilityIdentifier("menubar-inbox-open")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    // MARK: Actions

    private func openConversation() {
        let model = model
        perform { model.open() }
    }
}

// MARK: - Updates

/// The Updates list: notices that don't block a run (an agent's `notify`).
/// Opening one, or dismissing it, retracts it, the same as clicking or
/// swiping away its desktop notification.
struct MenuBarUpdatesSection: View {
    let items: [AttentionItem]
    var center: AttentionCenter = .shared
    var perform: MenuBarPerform

    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var showsAll = false

    static let collapsedLimit = 5

    private var theme: ThemeProtocol { themeManager.currentTheme }
    private var visible: [AttentionItem] {
        showsAll ? items : Array(items.prefix(Self.collapsedLimit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MenuBarSectionHeader(title: "Updates", badge: items.count) {
                Button(action: clearAll) {
                    Text(localized: "Clear")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("menubar-updates-clear")
            }
            VStack(spacing: 2) {
                ForEach(visible) { item in
                    MenuBarUpdateRow(item: item, center: center, perform: perform)
                }
            }
            if !showsAll, items.count > Self.collapsedLimit {
                Button {
                    showsAll = true
                } label: {
                    Text(verbatim: L("Show \(items.count - Self.collapsedLimit) More"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func clearAll() {
        for item in items where !item.kind.isBlocking { center.retract(id: item.id) }
    }
}

struct MenuBarUpdateRow: View {
    let item: AttentionItem
    var center: AttentionCenter = .shared
    var perform: MenuBarPerform

    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var isHovered = false

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.kind.systemImage)
                .font(.system(size: 11))
                .foregroundColor(theme.secondaryText)
                .frame(width: 20, height: 20)
                .background(Circle().fill(theme.tertiaryBackground))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !item.body.isEmpty {
                    Text(verbatim: item.body)
                        .font(.system(size: 11))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isHovered {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(theme.tertiaryText)
                }
                .buttonStyle(.plain)
                .localizedHelp("Dismiss")
                .accessibilityIdentifier("menubar-update-dismiss")
            } else {
                Text(item.createdAt, style: .relative)
                    .font(.system(size: 10))
                    .foregroundColor(theme.tertiaryText)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? theme.tertiaryBackground.opacity(0.6) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(localized: "Dismiss"), dismiss)
    }

    private func open() {
        let item = item
        let center = center
        perform {
            AttentionOpener.open(item)
            center.retract(id: item.id)
        }
    }

    private func dismiss() {
        AttentionAnswerModel(item: item, center: center).dismiss()
    }
}
