//
//  TasksView.swift
//  osaurus
//
//  The Tasks tab (`W-task-queue`): every dispatched background run (a
//  schedule, watcher, plugin, API call, self-wake or helper) with its place in
//  the queue: waiting on you, running, waiting for a slot, and the last ones
//  that finished. Stop cancels a run (a waiting one never starts); Pause holds
//  new work without stopping what runs. Intel port of upstream 1.x's Tasks
//  page, with its one Default queue (user-made queues, history filters, the
//  foreground section and automations links are not ported).
//
//  Nothing here starts a task: the list only records, and Resume only lets
//  work that was already waiting in this launch continue.
//

import SwiftUI

struct TasksView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var store = TaskStore.shared
    @ObservedObject private var toast = ToastManager.shared

    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var hasAppeared = false
    @State private var detailTaskId: UUID?

    var body: some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: L("Tasks"),
                subtitle: L("Background runs, waiting and running")
            ) {
                HeaderSecondaryButton(
                    store.policy.paused ? L("Resume Queue") : L("Pause Queue"),
                    icon: store.policy.paused ? "play.fill" : "pause.fill"
                ) {
                    store.setPaused(!store.policy.paused)
                }
                .localizedHelp(
                    "Pausing holds new background runs. Runs already going finish; nothing starts until you resume.")
            }
            .managerHeaderEntrance(hasAppeared: hasAppeared)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if store.policy.paused { pausedBanner }
                    queueSummary
                    section(L("Waiting on you"), tasks: store.waitingOnYouTasks, emptyText: nil)
                    section(L("Running"), tasks: store.runningTasks, emptyText: L("Nothing is running."))
                    section(L("Waiting"), tasks: store.waitingTasks, emptyText: nil)
                    section(L("Finished"), tasks: store.finishedTasks(), emptyText: L("Nothing has finished yet."))
                    limitsSection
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
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) { hasAppeared = true }
        }
        .sheet(
            isPresented: Binding(get: { detailTaskId != nil }, set: { if !$0 { detailTaskId = nil } })
        ) {
            if let id = detailTaskId {
                TaskDetailSheet(taskId: id) { detailTaskId = nil }
                    .intelSheetChrome()
            }
        }
    }

    // MARK: - Summary

    private var queueSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(localized: "Default Queue")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                if store.policy.paused {
                    chip(L("Paused"), color: .orange)
                }
            }
            Text(
                L(
                    "Up to \(toast.configuration.maxConcurrentTasks) run at once; each agent runs at most \(BackgroundTaskManager.maxTasksPerAgent) at a time."
                )
            )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
        }
    }

    /// Shown while the queue is paused. A pause survives a restart (as
    /// upstream), so this is how a forgotten pause gets noticed.
    private var pausedBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 16))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(localized: "Queue is paused")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(
                    localized:
                        "New background runs wait here and nothing starts until you resume. The pause stays after a restart."
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
            }
            Spacer(minLength: 8)
            Button(L("Resume")) { store.setPaused(false) }
                .buttonStyle(SettingsButtonStyle(isPrimary: true))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.orange.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.4), lineWidth: 1))
        )
    }

    // MARK: - Sections

    @ViewBuilder
    private func section(_ title: String, tasks: [OsaurusTask], emptyText: String?) -> some View {
        if !tasks.isEmpty || emptyText != nil {
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroupTitle(title: title)
                if tasks.isEmpty, let emptyText {
                    Text(verbatim: emptyText)
                        .font(.system(size: 13))
                        .foregroundColor(theme.secondaryText)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 8) {
                        ForEach(tasks) { task in
                            TaskRow(task: task, onDetails: { detailTaskId = task.id })
                        }
                    }
                }
            }
        }
    }

    // MARK: - Limits

    private var limitsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: L("Limits"))
            SettingsGroup {
                SettingsRow(
                    title: L("Max Concurrent Tasks"),
                    description: L("How many background runs may run at once. Runs past it wait their turn.")
                ) {
                    Stepper(
                        value: Binding(
                            get: { toast.configuration.maxConcurrentTasks },
                            set: { BackgroundTaskManager.shared.setMaxConcurrentTasks($0) }
                        ),
                        in: ToastConfiguration.maxConcurrentTasksRange
                    ) {
                        Text(verbatim: String(toast.configuration.maxConcurrentTasks))
                            .font(.system(size: 12))
                            .foregroundColor(theme.secondaryText)
                    }
                }
                SettingsRow(
                    title: L("Max Waiting Tasks"),
                    description: L(
                        "How many runs may wait for a turn. Past it, new runs are refused and listed as Skipped. 0 means no limit."
                    )
                ) {
                    Stepper(
                        value: Binding(
                            get: { store.policy.maxPending ?? 0 },
                            set: { store.setMaxPending($0 == 0 ? nil : $0) }
                        ),
                        in: 0 ... TaskQueuePolicy.maxPendingCeiling,
                        step: 5
                    ) {
                        Text(verbatim: store.policy.maxPending.map(String.init) ?? L("No limit"))
                            .font(.system(size: 12))
                            .foregroundColor(theme.secondaryText)
                    }
                }
            }
        }
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}

// MARK: - Row

struct TaskRow: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var store = TaskStore.shared
    let task: OsaurusTask
    let onDetails: () -> Void

    private var isStale: Bool { store.isStale(task) }

    private var theme: ThemeProtocol { themeManager.currentTheme }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: Self.icon(for: task.state))
                .font(.system(size: 14))
                .foregroundColor(Self.color(for: task.state, theme: theme))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: task.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)
                    if isStale { TaskStaleBadge() }
                }
                Text(verbatim: TaskPresentation.statusLine(for: task, agentName: agentName, stale: isStale))
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if canOpenChat {
                Button(L("Open")) { BackgroundTaskManager.shared.openTaskWindow(task.sessionId ?? task.id) }
                    .buttonStyle(SettingsButtonStyle())
            }
            if isStale {
                Button(L("Mark as Failed")) { TaskStore.shared.markStaleAsFailed(task.id) }
                    .buttonStyle(SettingsButtonStyle(isDestructive: true))
                    .localizedHelp(
                        "No sign of life from this run. This only closes the entry in the list; it does not touch the run."
                    )
            } else if !task.state.isTerminal {
                Button(L("Stop")) { stop() }
                    .buttonStyle(SettingsButtonStyle(isDestructive: true))
            }
            Button(L("Details"), action: onDetails)
                .buttonStyle(SettingsButtonStyle())
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(theme.cardBackground)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.cardBorder, lineWidth: 1))
        )
    }

    private var agentName: String? {
        task.agentId.flatMap { AgentManager.shared.agent(for: $0)?.name }
    }

    /// Only a run still held by the manager has a chat to open.
    private var canOpenChat: Bool {
        guard let sessionId = task.sessionId, !task.state.isTerminal else { return false }
        return BackgroundTaskManager.shared.isBackgroundTask(sessionId)
    }

    private func stop() {
        guard let sessionId = task.sessionId else { return }
        TaskStore.shared.noteStoppedByUser(sessionId: sessionId)
        BackgroundTaskManager.shared.cancelTask(sessionId)
    }

    static func icon(for state: TaskState) -> String {
        switch state {
        case .queued, .received, .admitted: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .waitingUser: return "questionmark.circle.fill"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled, .interrupted: return "stop.circle.fill"
        case .suppressed, .filtered, .duplicate: return "minus.circle.fill"
        }
    }

    static func color(for state: TaskState, theme: ThemeProtocol) -> Color {
        switch state {
        case .running, .admitted: return theme.accentColor
        case .waitingUser: return .orange
        case .succeeded: return .green
        case .failed: return .red
        default: return theme.tertiaryText
        }
    }
}

// MARK: - Presentation

/// The one status line of a task row and its detail sheet.
enum TaskPresentation {
    static func statusLine(
        for task: OsaurusTask, agentName: String?, stale: Bool = false, now: Date = Date()
    ) -> String {
        var parts: [String] = [task.origin.displayName]
        if let agentName { parts.append(agentName) }
        switch task.state {
        case .queued, .received:
            parts.append(L("Waiting"))
            if let reason = waitReasonText(task.waitReason) { parts.append(reason) }
        case .admitted, .running:
            parts.append(stale ? L("Stale") : L("Running"))
            if stale { parts.append(L("No heartbeat from this run")) }
            if let started = task.startedAt { parts.append(duration(from: started, to: now)) }
        case .waitingUser:
            parts.append(L("Waiting on you"))
        case .succeeded, .failed, .cancelled, .interrupted, .suppressed, .filtered, .duplicate:
            parts.append(task.state.displayName)
            if let reason = finishReasonText(task.reason) { parts.append(reason) }
            if let started = task.startedAt, let finished = task.finishedAt {
                parts.append(duration(from: started, to: finished))
            }
            if task.state == .failed, let error = task.lastError { parts.append(error) }
        }
        return parts.joined(separator: " · ")
    }

    static func waitReasonText(_ reason: String?) -> String? {
        switch reason {
        case "paused": return L("The queue is paused")
        case "slots_full": return L("All slots are busy")
        case "agent_limit": return L("This agent is at its limit")
        default: return nil
        }
    }

    static func finishReasonText(_ reason: String?) -> String? {
        switch reason {
        case "interrupted": return L("Closed when Osaurus quit")
        case "stopped_by_user": return L("Stopped by you")
        case "queue_full": return L("The waiting list was full")
        case "replaced": return L("Replaced by a newer run")
        case "removed": return L("Removed")
        case "stale_closed": return L("Closed by you after it went stale")
        default: return nil
        }
    }

    static func duration(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }
}

/// "Stale": a running task whose lease expired.
struct TaskStaleBadge: View {
    var body: some View {
        Text(localized: "Stale")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.15)))
    }
}
