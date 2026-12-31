//
//  AutomationsView.swift
//  osaurus
//
//  Settings → Automations: everything that runs by itself, grouped by what
//  starts it. It replaces the Schedules and Watchers pages.
//

import SwiftUI

struct AutomationsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var manager: EventManager
    @ObservedObject private var agentManager = AgentManager.shared
    @ObservedObject private var managementState = ManagementStateManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var query = ""
    @State private var editorRequest: AutomationEditorRequest?
    @State private var detailId: UUID?
    @State private var pendingDelete: OsaurusEvent?
    @State private var hasAppeared = false

    init(manager: EventManager = .shared) {
        self.manager = manager
    }

    var body: some View {
        Group {
            if let detailId {
                AutomationDetailView(
                    manager: manager, eventId: detailId,
                    onBack: { self.detailId = nil },
                    onEdit: { edit($0) })
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, theme)
        .sheet(item: $editorRequest) { request in
            AutomationEditorSheet(request: request, manager: manager)
                .intelSheetChrome()
        }
        .themedAlert(
            L("Delete this automation?"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            message: String(format: L("\"%@\" and its run history will be removed."), pendingDelete?.name ?? ""),
            primaryButton: .destructive(L("Delete")) {
                if let event = pendingDelete { manager.delete(id: event.id) }
                pendingDelete = nil
            },
            secondaryButton: .cancel(L("Cancel")) { pendingDelete = nil }
        )
        .onAppear {
            openPendingRequests()
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) { hasAppeared = true }
        }
        .onChange(of: managementState.pendingAutomationEditId) { _ in openPendingRequests() }
        .onChange(of: managementState.pendingAutomationDetailId) { _ in openPendingRequests() }
        .onChange(of: managementState.pendingNewAutomation) { _ in openPendingRequests() }
        .onChange(of: managementState.pendingAutomationList) { _ in openPendingRequests() }
    }

    private func edit(_ event: OsaurusEvent) {
        editorRequest = AutomationEditorRequest(existing: event)
    }

    private func add(_ request: AutomationEditorRequest = AutomationEditorRequest()) {
        editorRequest = request
    }

    /// Another screen asked to edit one of the automations.
    private func openPendingRequests() {
        if managementState.pendingAutomationList {
            managementState.pendingAutomationList = false
            detailId = nil
        }
        if managementState.pendingNewAutomation {
            managementState.pendingNewAutomation = false
            detailId = nil
            add()
        }
        if let id = managementState.pendingAutomationDetailId {
            managementState.pendingAutomationDetailId = nil
            detailId = id
        }
        guard let id = managementState.pendingAutomationEditId else { return }
        managementState.pendingAutomationEditId = nil
        if let event = manager.event(for: id) {
            detailId = nil
            edit(event)
        }
    }

    // MARK: - List

    private var list: some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: L("Automations"),
                subtitle: L("Let agents do things on their own: on a schedule, or when something happens."),
                count: manager.events.isEmpty ? nil : manager.events.count
            ) {
                HeaderSecondaryButton(L("Import"), icon: "square.and.arrow.down") {
                    AutomationActions.importFiles(manager: manager)
                }
                HeaderPrimaryButton(L("Add Automation"), icon: "plus") { add() }
                    .lessonAnchor("lessons.createSchedule", radius: 8)
            }
            .managerHeaderEntrance(hasAppeared: hasAppeared)

            if manager.events.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        SearchField(text: $query, placeholder: "Search automations", width: 280)
                        let groups = AutomationPresentation.groups(manager.events, query: query)
                        if groups.isEmpty {
                            Text("No automation matches your search.", bundle: .module)
                                .font(.system(size: 13))
                                .foregroundColor(theme.secondaryText)
                        }
                        ForEach(groups, id: \.kind) { group in
                            section(group.kind, group.events)
                        }
                    }
                    .padding(24)
                    .settingsPageColumn()
                }
                .opacity(hasAppeared ? 1 : 0)
            }
        }
    }

    private func section(_ kind: EventSourceKind, _ events: [OsaurusEvent]) -> some View {
        SettingsTitledCard(theme: theme, title: kind.descriptor.listTitle) {
            VStack(spacing: 0) {
                ForEach(events) { event in
                    if event.id != events.first?.id { Divider().opacity(0.5) }
                    AutomationRow(
                        event: event,
                        manager: manager,
                        onOpen: { detailId = event.id },
                        onEdit: { edit(event) },
                        onDelete: { pendingDelete = event }
                    )
                }
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 24) {
                SettingsEmptyState(
                    icon: "bolt.fill",
                    title: L("Nothing runs by itself yet"),
                    subtitle: L("An automation starts an agent or asks a model when something happens."),
                    examples: [],
                    primaryAction: .init(title: L("Add Automation"), icon: "plus") { add() },
                    hasAppeared: hasAppeared
                )
                VStack(spacing: 8) {
                    ForEach(AutomationIdea.all) { idea in
                        Button {
                            add(idea.request)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: idea.kind.icon)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(theme.accentColor)
                                    .frame(width: 30, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8).fill(theme.accentColor.opacity(0.1)))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: idea.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(theme.primaryText)
                                    Text(verbatim: idea.summary)
                                        .font(.system(size: 11))
                                        .foregroundColor(theme.tertiaryText)
                                }
                                Spacer()
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(theme.tertiaryText)
                                    .accessibilityHidden(true)
                            }
                            .padding(12)
                            .contentShape(Rectangle())
                            .settingsCardSurface(theme)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Ideas

/// Ready-made starts for the empty page.
struct AutomationIdea: Identifiable {
    let kind: EventSourceKind
    let title: String
    let summary: String
    let instructions: String
    var frequency: ScheduleFrequency?

    var id: String { kind.rawValue }

    var request: AutomationEditorRequest {
        AutomationEditorRequest(kind: kind, name: title, instructions: instructions, frequency: frequency)
    }

    static var all: [AutomationIdea] {
        [
            AutomationIdea(
                kind: .schedule, title: L("Morning summary"), summary: L("Every day at 9:00."),
                instructions: L("Write a short summary of what I should look at today."),
                frequency: .daily(hour: 9, minute: 0)),
            AutomationIdea(
                kind: .folder, title: L("Tidy a folder"), summary: L("When files in a folder change."),
                instructions: L("Look at the new files and suggest where each one belongs.")),
            AutomationIdea(
                kind: .rss, title: L("News digest"), summary: L("When a feed has something new."),
                instructions: L("Summarize this item in three sentences.")),
        ]
    }
}

// MARK: - Row

struct AutomationRow: View {
    @Environment(\.theme) private var theme

    let event: OsaurusEvent
    @ObservedObject var manager: EventManager
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var state: AutomationPresentation.State {
        AutomationPresentation.state(
            event, isRunning: manager.isRunning(event.id), queued: manager.queuedCount(event.id))
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(
                isOn: Binding(
                    get: { event.isEnabled },
                    set: { manager.setEnabled(event.id, enabled: $0) })
            ) {
                Text(verbatim: String(format: L("Turn %@ on or off"), event.name))
            }
            .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))

            Button(action: onOpen) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: event.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                        Text(verbatim: AutomationPresentation.flow(event))
                            .font(.system(size: 11))
                            .foregroundColor(theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    badge
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows details and run history", bundle: .module))

            Button {
                AutomationActions.runNow(event, manager: manager)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.accentColor)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(theme.accentColor.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help(L("Run Now"))
            .accessibilityLabel(Text(verbatim: String(format: L("Run %@ now"), event.name)))

            AutomationActionMenu(
                event: event, manager: manager, onEdit: onEdit, onDelete: onDelete)
        }
        .padding(.vertical, 10)
    }

    private var badge: some View {
        let tint: Color =
            switch state {
            case .needsAgent: theme.warningColor
            case .running: theme.accentColor
            case .last(.failed): theme.errorColor
            default: theme.secondaryText
            }
        return Text(verbatim: AutomationPresentation.label(state))
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.1)))
            .lineLimit(1)
    }
}

// MARK: - "..." menu

struct AutomationActionMenu: View {
    @Environment(\.theme) private var theme

    let event: OsaurusEvent
    let manager: EventManager
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Menu {
            Button(action: onEdit) { Label(localized: "Edit", systemImage: "pencil") }
            Button {
                manager.create(AutomationPresentation.duplicate(event))
            } label: {
                Label(localized: "Duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                AutomationActions.export(event)
            } label: {
                Label(localized: "Export…", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive, action: onDelete) { Label(localized: "Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.secondaryText)
                .frame(width: 26, height: 26)
                .background(Circle().fill(theme.tertiaryBackground))
                .contentShape(Circle())
        }
        .themedMenu()
        .fixedSize()
        .accessibilityLabel(Text(verbatim: String(format: L("More actions for %@"), event.name)))
    }
}
