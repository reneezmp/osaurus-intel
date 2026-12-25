//
//  ApprovalsView.swift
//  osaurus
//
//  The Approvals tab (`W-attention-center`, `W-notification-routing`):
//  everything waiting on you in one list, answerable here, on the card
//  itself, or (for ordinary tool calls) from a notification; an "Approve the
//  rest" action that shows exactly what it will approve first; and how each
//  kind of alert reaches you. Intel port of upstream 1.x's Inbox, minus
//  everything that needs Sync or shared agents.
//
//  Nothing here approves on its own: every Allow, Approve and "Approve the
//  rest" is a click, and "Approve the rest" never covers spend, secrets,
//  configuration, network exposure or Computer Use (`AttentionBatch`).
//

import AppKit
import SwiftUI

struct ApprovalsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var center = AttentionCenter.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var hasAppeared = false
    @State private var batchPlan: AttentionBatchPlan?
    @State private var preferences = NotificationPreferencesStore.snapshot()
    @State private var bannersAreOff = false

    /// The note shows only while some alert is meant to reach the desktop.
    static func showsBannersOffNote(bannersAreOff: Bool, preferences: NotificationPreferences) -> Bool {
        bannersAreOff && NotificationCategory.allCases.contains { preferences.isOn($0, .desktop) }
    }

    private var livePlan: AttentionBatchPlan { AttentionBatch.plan(from: center.pending) }

    var body: some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: L("Approvals"),
                subtitle: L("Everything waiting on you, in one place")
            ) {
                HeaderPrimaryButton("Approve the Rest…", icon: "checkmark.circle") {
                    batchPlan = livePlan
                }
                .disabled(livePlan.covered.count < 2)
                .localizedHelp("Review the ordinary tool calls that are waiting and approve them together")
            }
            .managerHeaderEntrance(hasAppeared: hasAppeared)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if Self.showsBannersOffNote(bannersAreOff: bannersAreOff, preferences: preferences) {
                        bannersOffNote
                    }
                    waitingSection
                    recentSection
                    routingSection
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .opacity(hasAppeared ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .onAppear {
            preferences = NotificationPreferencesStore.snapshot()
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) { hasAppeared = true }
        }
        .task { bannersAreOff = await NotificationService.shared.bannersAreOff() }
        // Back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { bannersAreOff = await NotificationService.shared.bannersAreOff() }
        }
        .sheet(
            isPresented: Binding(get: { batchPlan != nil }, set: { if !$0 { batchPlan = nil } })
        ) {
            if let plan = batchPlan {
                ApproveRestSheet(plan: plan) { batchPlan = nil }
                    .intelSheetChrome()
            }
        }
    }

    // MARK: - macOS notifications are off

    private var bannersOffNote: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "bell.slash.fill")
                .foregroundColor(theme.warningColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(localized: "Notifications are off for Osaurus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(localized: "macOS isn't showing them, so you may not notice when an agent is waiting for you.")
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                if let url = NotificationService.systemSettingsURL(bundleId: Bundle.main.bundleIdentifier) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text(localized: "Open System Settings")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.warningColor.opacity(0.1)))
        .accessibilityElement(children: .contain)
    }

    // MARK: - Waiting

    private var waitingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: L("Waiting on you"))
            if center.pending.isEmpty {
                Text(localized: "Nothing is waiting on you.")
                    .font(.system(size: 13))
                    .foregroundColor(theme.secondaryText)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 10) {
                    ForEach(center.pending) { item in
                        ApprovalRow(item: item)
                    }
                }
            }
        }
        .settingsLandingAnchor("approvals.list")
    }

    // MARK: - Recent

    private var recentSection: some View {
        let settled = Array(center.recent.prefix(10))
        return Group {
            if !settled.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsGroupTitle(title: L("Recently answered"))
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(settled) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.kind.systemImage)
                                    .foregroundColor(theme.tertiaryText)
                                    .frame(width: 18)
                                Text(verbatim: item.title)
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.secondaryText)
                                    .lineLimit(1)
                                Spacer()
                                Text(verbatim: Self.outcomeText(item))
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.tertiaryText)
                            }
                        }
                    }
                }
            }
        }
    }

    static func outcomeText(_ item: AttentionItem) -> String {
        guard let resolution = item.resolution else { return L("Withdrawn") }
        switch resolution.outcome {
        case .approved: return L("Approved")
        case .allowedForConversation: return L("Allowed for the task")
        case .replied: return L("Answered")
        case .denied: return L("Denied")
        case .dismissed: return L("Dismissed")
        case .timedOut: return L("Timed out")
        case .abandoned: return L("Ended")
        }
    }

    // MARK: - Routing (`W-notification-routing`)

    private var routingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: L("How you are notified"))
            SettingsGroup {
                ForEach(NotificationCategory.allCases, id: \.self) { category in
                    SettingsRow(
                        title: category.displayName,
                        description: Self.description(for: category)
                    ) {
                        HStack(spacing: 14) {
                            ForEach(NotificationChannelID.allCases, id: \.self) { channel in
                                HStack(spacing: 6) {
                                    Text(verbatim: channel.displayName)
                                        .font(.system(size: 12))
                                        .foregroundColor(theme.secondaryText)
                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: { preferences.isOn(category, channel) },
                                            set: { on in
                                                preferences.set(category, channel, on)
                                                NotificationPreferencesStore.save(preferences)
                                            }
                                        )
                                    )
                                    .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                                    .labelsHidden()
                                }
                            }
                        }
                    }
                }
                SettingsToggle(
                    title: L("Only Notify on Desktop When Osaurus Is in the Background"),
                    description: L("When Osaurus is in front, the card already shows what is needed."),
                    isOn: Binding(
                        get: { preferences.desktopOnlyWhenInactive },
                        set: { on in
                            preferences.desktopOnlyWhenInactive = on
                            NotificationPreferencesStore.save(preferences)
                        }
                    )
                )
            }
            Text(localized: "A desktop notification can only Allow an ordinary tool call, or Deny. Everything else opens Osaurus so you see it in full.")
                .font(.system(size: 12))
                .foregroundColor(theme.tertiaryText)
        }
        .settingsLandingAnchor("approvals.notifications")
    }

    static func description(for category: NotificationCategory) -> String {
        switch category {
        case .approvals:
            return L("Tool approvals, configuration changes, Computer Use, secrets, MCP forms and privacy reviews.")
        case .questions: return L("When an agent stops to ask you something.")
        case .agentNotices: return L("Messages an agent sends you with its notify tool.")
        }
    }
}

// MARK: - Row

private struct ApprovalRow: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    let item: AttentionItem

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.kind.systemImage)
                    .font(.system(size: 15))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    HStack(spacing: 6) {
                        Text(verbatim: item.kind.displayName)
                        if let agent = item.agentName {
                            Text(verbatim: "·")
                            Text(verbatim: agent)
                        }
                        Text(verbatim: "·")
                        Text(item.createdAt, style: .relative)
                    }
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    if !item.body.isEmpty {
                        Text(verbatim: item.body)
                            .font(.system(size: 12))
                            .foregroundColor(theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            if !item.detailLines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(item.detailLines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(theme.secondaryText)
                            .textSelection(.enabled)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
            }
            if let arguments = item.argumentsPreview {
                ScrollView {
                    Text(verbatim: arguments)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
            }
            if model.offersReply {
                replyArea
            }
            HStack(spacing: 8) {
                if model.offersApproval {
                    Button(L("Allow")) { model.answer(.approved) }
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                }
                if model.offersAllowForTask {
                    Button(L("Allow for This Task")) { model.answer(.allowedForConversation) }
                        .buttonStyle(SettingsButtonStyle())
                }
                if model.offersDeny {
                    Button(L("Deny")) { model.answer(.denied) }
                        .buttonStyle(SettingsButtonStyle(isDestructive: true))
                }
                if model.canOpen {
                    Button(L("Open")) { model.open() }
                        .buttonStyle(SettingsButtonStyle())
                }
                if model.offersDismiss {
                    Button(L("Dismiss")) { model.dismiss() }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(theme.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.cardBorder, lineWidth: 1))
        )
    }

    private var model: AttentionAnswerModel { AttentionAnswerModel(item: item) }

    /// A question's suggested answers and a free-text field (#3583), the same
    /// answers the menu-bar card offers, sent through `AttentionAnswerModel`.
    @ViewBuilder
    private var replyArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.replyOptions.isEmpty {
                AttentionReplyChoices(model: model)
            }
            if !model.allowsMultipleReplies {
                AttentionReplyField(
                    model: model, identifiers: (field: "approvals-reply", send: "approvals-reply-send"))
            }
        }
    }
}

// MARK: - Approve the rest

/// Shows exactly which calls "Approve the rest" will approve (once each, no
/// lease and no "Always Allow"), and which stay with you and why.
private struct ApproveRestSheet: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    let plan: AttentionBatchPlan
    let onClose: () -> Void

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Approve \(plan.covered.count) tool calls?"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Text(localized: "Each call below is allowed once. Nothing is remembered, and later requests still ask.")
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(plan.covered) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: item.toolName ?? item.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                            if let agent = item.agentName {
                                Text(verbatim: agent)
                                    .font(.system(size: 11))
                                    .foregroundColor(theme.tertiaryText)
                            }
                            if let arguments = item.argumentsPreview {
                                Text(verbatim: arguments)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(theme.secondaryText)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(theme.tertiaryBackground))
                    }
                    if !plan.kept.isEmpty {
                        Text(localized: "These stay with you:")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(theme.secondaryText)
                            .padding(.top, 6)
                        ForEach(plan.kept, id: \.item.id) { entry in
                            HStack {
                                Text(verbatim: entry.item.toolName ?? entry.item.title)
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.secondaryText)
                                Spacer()
                                Text(verbatim: entry.reason.displayName)
                                    .font(.system(size: 11))
                                    .foregroundColor(theme.tertiaryText)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 340)

            HStack {
                Spacer()
                Button(L("Cancel")) { onClose() }
                    .buttonStyle(SettingsButtonStyle())
                Button(L("Approve \(plan.covered.count) Calls")) {
                    AttentionCenter.shared.approve(plan: plan)
                    onClose()
                }
                .buttonStyle(SettingsButtonStyle(isPrimary: true))
                .disabled(plan.covered.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
    }
}
