//
//  AutomationDetailView.swift
//  osaurus
//
//  One automation: its three steps, what the source is doing, problems, and
//  the history of its runs.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The buttons and menu actions of one automation, shared by the list, the
/// details and the agent page.
@MainActor
enum AutomationActions {
    static func openChat(_ sessionId: UUID) {
        guard let session = ChatSessionsManager.shared.session(for: sessionId) else {
            ToastManager.shared.error(L("That chat is no longer in History."))
            return
        }
        ChatWindowManager.shared.openSessionAsTab(session)
    }

    static func export(_ event: OsaurusEvent) {
        guard let data = try? AutomationPresentation.exportData(event) else {
            ToastManager.shared.error(L("The automation couldn't be exported."))
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(event.name.replacingOccurrences(of: "/", with: "-")).json"
        panel.title = L("Export Automation")
        Task { @MainActor in
            guard await panel.beginModal() == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                ToastManager.shared.error(L("The automation couldn't be exported."))
            }
        }
    }

    /// Adds the automations in the chosen files, turned off.
    static func importFiles(manager: EventManager) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = L("Import Automations")
        panel.prompt = L("Import")
        Task { @MainActor in
            guard await panel.beginModal() == .OK else { return }
            var added = 0
            for url in panel.urls {
                guard let data = try? Data(contentsOf: url), let event = AutomationPresentation.imported(from: data)
                else {
                    ToastManager.shared.error(
                        String(format: L("%@ couldn't be imported"), url.lastPathComponent),
                        message: L("It isn't an automation this version of Osaurus can run."))
                    continue
                }
                manager.create(event)
                added += 1
            }
            if added > 0 {
                ToastManager.shared.success(L("Imported"), message: L("It's turned off until you turn it on."))
            }
        }
    }

    static func runNow(_ event: OsaurusEvent, manager: EventManager) {
        Task { @MainActor in
            let result = await manager.fireNow(event.id)
            if result.accepted {
                ToastManager.shared.success(String(format: L("Started %@"), event.name))
            } else {
                ToastManager.shared.error(
                    String(format: L("%@ didn't run"), event.name),
                    message: AutomationPresentation.explanation(
                        EventRun(
                            eventId: event.id, eventName: event.name, sourceKind: event.sourceKind,
                            actionKind: event.action.kind, status: result.status, reason: result.reason)))
            }
        }
    }
}

struct AutomationDetailView: View {
    @Environment(\.theme) private var theme
    @ObservedObject var manager: EventManager
    @ObservedObject private var agentManager = AgentManager.shared

    let eventId: UUID
    let onBack: () -> Void
    let onEdit: (OsaurusEvent) -> Void

    @State private var runs: [EventRun] = []
    @State private var hasLoadedRuns = false

    static let runLimit = 50

    var body: some View {
        if let event = manager.event(for: eventId) {
            content(event)
                .task(id: manager.ledgerRevision) {
                    runs = await manager.runs(eventId: eventId, limit: Self.runLimit)
                    hasLoadedRuns = true
                }
        } else {
            // Deleted while it was open.
            Color.clear.onAppear(perform: onBack)
        }
    }

    private func content(_ event: OsaurusEvent) -> some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: event.name, subtitle: AutomationPresentation.flow(event)
            ) {
                HeaderSecondaryButton(L("All Automations"), icon: "chevron.left", action: onBack)
                if manager.isRunning(eventId) {
                    HeaderSecondaryButton(L("Stop Runs"), icon: "stop.fill") {
                        manager.cancelRuns(eventId: eventId)
                    }
                }
                HeaderSecondaryButton(L("Edit"), icon: "pencil") { onEdit(event) }
                HeaderPrimaryButton(L("Run Now"), icon: "play.fill") {
                    AutomationActions.runNow(event, manager: manager)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    problemBanner(event)
                    steps(event)
                    source(event)
                    history(event)
                }
                .padding(24)
                .settingsPageColumn()
            }
        }
    }

    // MARK: - Problem

    private func problem(_ event: OsaurusEvent) -> String? {
        if AutomationPresentation.needsAgent(event) {
            return L("This automation needs an agent, so it won't run. Choose one in Edit.")
        }
        return manager.status(of: eventId).lastError
    }

    @ViewBuilder private func problemBanner(_ event: OsaurusEvent) -> some View {
        if let problem = problem(event) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(theme.warningColor)
                    .accessibilityHidden(true)
                Text(verbatim: problem)
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer()
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.warningColor.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.warningColor.opacity(0.3), lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Steps

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.tertiaryText)
                .frame(width: 110, alignment: .leading)
            Text(verbatim: value)
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func steps(_ event: OsaurusEvent) -> some View {
        SettingsTitledCard(theme: theme, title: L("Steps")) {
            VStack(alignment: .leading, spacing: 10) {
                row(L("When"), event.sourceSummary)
                if !event.filter.isEmptySummary.isEmpty {
                    row(L("Only when"), event.filter.isEmptySummary)
                }
                row(L("Do"), EventInspection.actionLabel(event))
                if let instructions = instructions(event), !instructions.isEmpty {
                    row(L("Instructions"), instructions)
                }
                row(L("Result"), EventInspection.resultLabel(event))
            }
        }
    }

    private func instructions(_ event: OsaurusEvent) -> String? {
        switch event.action {
        case .agent(let action): action.instructions
        case .prompt(let action): action.instructions
        }
    }

    // MARK: - Source

    private func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func source(_ event: OsaurusEvent) -> some View {
        let status = manager.status(of: eventId)
        return SettingsTitledCard(theme: theme, title: L("Source")) {
            VStack(alignment: .leading, spacing: 10) {
                row(L("Status"), event.isEnabled ? (status.note ?? (AutomationPresentation.isOver(event) ? L("Completed") : L("On"))) : L("Off"))
                if let last = status.lastTickAt { row(L("Last check"), date(last)) }
                if event.isEnabled, event.sourceKind != .schedule, !AutomationPresentation.needsAgent(event),
                    let next = status.nextTickAt
                {
                    row(L("Next check"), date(next))
                }
                if let next = event.nextRunDescription, !AutomationPresentation.needsAgent(event) {
                    row(L("Next run"), next)
                }
                if let last = event.lastRunAt { row(L("Last run"), date(last)) }
                let queued = manager.queuedCount(eventId)
                if queued > 0 { row(L("Waiting"), "\(queued)") }
            }
        }
    }

    // MARK: - History

    private func history(_ event: OsaurusEvent) -> some View {
        SettingsTitledCard(theme: theme, title: L("Run history")) {
            if runs.isEmpty {
                Text(verbatim: hasLoadedRuns ? L("It hasn't run yet.") : L("Loading…"))
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(runs) { run in
                        runRow(run)
                    }
                }
            }
        }
    }

    private func runRow(_ run: EventRun) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon(run.status))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(tint(run.status))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: runTitle(run))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                if let detail = AutomationPresentation.explanation(run) {
                    Text(verbatim: detail)
                        .font(.system(size: 11))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            if let session = run.sessionId {
                Button {
                    AutomationActions.openChat(session)
                } label: {
                    Text("Open Chat", bundle: .module)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func runTitle(_ run: EventRun) -> String {
        var parts = [run.status.displayName, date(run.firedAt)]
        if let seconds = run.durationSeconds { parts.append(AutomationPresentation.duration(seconds)) }
        return parts.joined(separator: " · ")
    }

    private func icon(_ status: EventRunStatus) -> String {
        switch status {
        case .succeeded: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .running: "arrow.triangle.2.circlepath"
        case .queued, .received: "clock"
        case .awaitingUser: "person.crop.circle.badge.questionmark"
        case .cancelled: "stop.circle"
        case .filtered, .duplicate, .suppressed: "minus.circle"
        }
    }

    private func tint(_ status: EventRunStatus) -> Color {
        switch status {
        case .succeeded: theme.successColor
        case .failed: theme.errorColor
        case .running, .queued, .received: theme.accentColor
        case .awaitingUser: theme.warningColor
        case .cancelled, .filtered, .duplicate, .suppressed: theme.tertiaryText
        }
    }
}

extension EventFilter {
    /// The filter in one line, empty when it lets everything through.
    var isEmptySummary: String {
        var parts: [String] = []
        if !keywordsAny.isEmpty {
            parts.append(String(format: L("any of: %@"), keywordsAny.joined(separator: ", ")))
        }
        if !keywordsAll.isEmpty {
            parts.append(String(format: L("all of: %@"), keywordsAll.joined(separator: ", ")))
        }
        if !pathGlobs.isEmpty {
            parts.append(String(format: L("files: %@"), pathGlobs.joined(separator: ", ")))
        }
        parts += conditions.map { "\($0.path) = \($0.equals)" }
        return parts.joined(separator: "; ")
    }
}
