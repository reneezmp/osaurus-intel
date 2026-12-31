//
//  AgentAutomationsSection.swift
//  osaurus
//
//  One agent's automations, on the agent's page.
//

import SwiftUI

struct AgentAutomationsSection: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var manager = EventManager.shared

    let agentId: UUID

    @State private var editorRequest: AutomationEditorRequest?
    @State private var pendingDelete: OsaurusEvent?

    var body: some View {
        let events = manager.events(targeting: agentId)
        AgentDetailSection(
            title: L("Automations"),
            icon: "bolt.fill",
            subtitle: events.isEmpty ? L("None") : "\(events.count)"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if events.isEmpty {
                    AgentSectionEmptyState(
                        icon: "bolt.slash",
                        title: "No automations yet",
                        hint: "Have this agent run on a schedule, or when something happens.",
                        actionLabel: "Add Automation",
                        action: { add() }
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(events) { event in
                            if event.id != events.first?.id { Divider().opacity(0.5) }
                            AutomationRow(
                                event: event,
                                manager: manager,
                                onOpen: { showDetails(event.id) },
                                onEdit: { editorRequest = AutomationEditorRequest(existing: event) },
                                onDelete: { pendingDelete = event }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .settingsControlSurface(theme)

                    Button {
                        add()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 11))
                            Text("Add Automation", bundle: .module)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(theme.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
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
    }

    private func add() {
        editorRequest = AutomationEditorRequest(initialAgentId: agentId)
    }

    private func showDetails(_ id: UUID) {
        ManagementStateManager.shared.pendingAutomationDetailId = id
        ManagementStateManager.shared.selectedTab = .automations
    }
}
