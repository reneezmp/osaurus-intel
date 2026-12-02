//
//  TaskDetailSheet.swift
//  osaurus
//
//  One task's detail (`W-task-queue`): what it runs, what started it, how
//  long it waited and ran, its result or error, and its timeline (the
//  journal). Metadata only: the prompt is never stored, so it is never shown.
//

import SwiftUI

struct TaskDetailSheet: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var store = TaskStore.shared
    let taskId: UUID
    let onClose: () -> Void

    @State private var events: [TaskEvent] = []

    private var theme: ThemeProtocol { themeManager.currentTheme }
    private var task: OsaurusTask? { store.task(id: taskId) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let task {
                Text(verbatim: task.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(2)
                Text(
                    verbatim: TaskPresentation.statusLine(
                        for: task, agentName: task.agentId.flatMap { AgentManager.shared.agent(for: $0)?.name },
                        stale: store.isStale(task))
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        summaryRows(task)
                        timeline
                    }
                }
                .frame(maxHeight: 360)
            } else {
                Text(localized: "This task is no longer in the list.")
                    .font(.system(size: 13))
                    .foregroundColor(theme.secondaryText)
            }
            HStack {
                if let task, store.isStale(task) {
                    Button(L("Mark as Failed")) { store.markStaleAsFailed(task.id) }
                        .buttonStyle(SettingsButtonStyle(isDestructive: true))
                }
                Spacer()
                Button(L("Close")) { onClose() }
                    .buttonStyle(SettingsButtonStyle(isPrimary: true))
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .task(id: store.task(id: taskId)?.version) {
            events = await store.events(for: taskId)
        }
    }

    private func summaryRows(_ task: OsaurusTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            row(L("Runs"), task.work.kind.displayName)
            row(L("Started by"), task.origin.displayName)
            row(L("State"), store.isStale(task) ? L("Stale") : task.state.displayName)
            if let queued = task.queuedAt, let admitted = task.startedAt {
                row(L("Waited"), TaskPresentation.duration(from: queued, to: admitted))
            }
            if let started = task.startedAt {
                row(L("Ran"), TaskPresentation.duration(from: started, to: task.finishedAt ?? Date()))
            }
            if let reason = TaskPresentation.finishReasonText(task.reason) { row(L("Reason"), reason) }
            if let error = task.lastError { row(L("Error"), error) }
            if let summary = task.result?.summary { row(L("Result"), summary) }
            row(L("Task id"), task.id.uuidString)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(verbatim: label)
                .font(.system(size: 12))
                .foregroundColor(theme.tertiaryText)
                .frame(width: 80, alignment: .leading)
            Text(verbatim: value)
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localized: "Timeline")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.secondaryText)
            ForEach(events) { event in
                HStack(alignment: .top, spacing: 8) {
                    Text(event.at, style: .time)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.tertiaryText)
                        .frame(width: 70, alignment: .leading)
                    Text(verbatim: eventText(event))
                        .font(.system(size: 12))
                        .foregroundColor(theme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func eventText(_ event: TaskEvent) -> String {
        var text = event.kind.displayName
        if let reason = TaskPresentation.finishReasonText(event.reason) ?? TaskPresentation.waitReasonText(event.reason) {
            text += " · " + reason
        }
        if event.actor?.kind == .user { text += " · " + L("by you") }
        return text
    }
}
