//
//  ClaudeCodeOptionsSection.swift
//  osaurus
//
//  The "Claude Code Options" section for the Default agent while it runs on
//  Claude Code (upstream #3478): Settings > Orchestrator shows it, because the
//  Default agent has no agent editor of its own. Custom agents keep the
//  section in Agents > Configure (`AgentsView.claudeCodeSection`).
//
//  Intel difference: themed menus and switches instead of upstream's
//  segmented picker (Ventura control rules).
//

import SwiftUI

struct ClaudeCodeOptionsSection: View {
    let agentId: UUID
    @Binding var config: ClaudeCodeAgentConfig
    /// Each control lands search on `"\(anchorPrefix).<control>"`; the
    /// permission switches land on the prefix itself.
    let anchorPrefix: String
    var onSave: () -> Void = {}

    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    private var isDefaultAgent: Bool { agentId == Agent.defaultId }

    var body: some View {
        SettingsSection(title: "Claude Code Options", icon: "terminal") {
            VStack(alignment: .leading, spacing: 14) {
                labeledMenu(
                    L("Claude model"),
                    selection: Binding(
                        get: { config.resolvedModel },
                        set: { model in update { $0.model = model } }
                    ),
                    options: ClaudeCodeModel.allCases.map { (value: $0.rawValue, title: $0.rawValue.capitalized) }
                        + (ClaudeCodeModel(rawValue: config.resolvedModel) == nil
                            ? [(value: config.resolvedModel, title: config.resolvedModel)] : [])
                )
                .settingsLandingAnchor(anchor("model"))

                labeledMenu(
                    L("Claude effort"),
                    selection: Binding(
                        get: { config.resolvedEffort?.rawValue ?? "" },
                        set: { effort in update { $0.effort = effort.isEmpty ? nil : effort } }
                    ),
                    options: [(value: "", title: L("Default"))]
                        + ClaudeCodeEffort.allCases.map { (value: $0.rawValue, title: $0.displayName) }
                )
                .settingsLandingAnchor(anchor("effort"))

                labeledMenu(
                    L("Execution mode"),
                    selection: Binding(
                        get: { config.mode },
                        set: { mode in update { $0.mode = mode } }
                    ),
                    options: [(value: ClaudeCodeMode.agent, title: L("Agent")), (value: .textOnly, title: L("Text only"))]
                )

                Text(
                    config.mode == .agent
                        ? "Claude Code can inspect files in the selected chat folder. Wider access is opt-in below."
                        : "Claude Code answers as a text model with all of its built-in tools disabled.",
                    bundle: .module
                )
                .font(.system(size: 11))
                .foregroundColor(theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)

                if config.mode == .agent {
                    toggle(
                        title: "Allow file changes",
                        description: "Auto-approve Edit, Write, and NotebookEdit inside the chat folder, or the chat's private scratch folder when none is set.",
                        isOn: Binding(
                            get: { config.allowWrites },
                            set: { enabled in update { $0.allowWrites = enabled } }
                        )
                    )
                    toggle(
                        title: "Allow shell commands",
                        description: "Auto-approve Bash and Monitor under your macOS account. Osaurus can't confine shell commands to the chat folder, and this is not the Osaurus sandbox. When off, Claude isn't offered any tool that runs commands.",
                        isOn: Binding(
                            get: { config.allowShell },
                            set: { enabled in update { $0.allowShell = enabled } }
                        )
                    )
                    toggle(
                        title: "Use Osaurus Tools",
                        description: "Give Claude the tools this agent has in Osaurus (its plugins, apps, and MCP servers, plus osaurus_inspect and osaurus_help), with this agent's approvals. Needs the Osaurus server running.",
                        isOn: Binding(
                            get: { config.osaurusTools },
                            set: { enabled in
                                update {
                                    $0.osaurusTools = enabled
                                    if !enabled { $0.allowOsaurusConfigWrites = false }
                                }
                            }
                        )
                    )
                    .settingsLandingAnchor(anchor("osaurusTools"))
                    toggle(
                        title: "Allow Osaurus configuration changes",
                        description: isDefaultAgent
                            ? "Also attach osaurus_config, which changes agents, providers, models, plugins, and MCP servers."
                            : "Only the Default agent can change Osaurus configuration.",
                        isOn: Binding(
                            get: { config.allowOsaurusConfigWrites && isDefaultAgent },
                            set: { enabled in update { $0.allowOsaurusConfigWrites = enabled } }
                        )
                    )
                    .disabled(!config.osaurusTools || !isDefaultAgent)
                    .settingsLandingAnchor(anchor("configWrites"))
                }
            }
            .settingsLandingAnchor(anchorPrefix)
        }
    }

    private func anchor(_ suffix: String) -> String { "\(anchorPrefix).\(suffix)" }

    private func update(_ mutate: (inout ClaudeCodeAgentConfig) -> Void) {
        var next = config
        mutate(&next)
        config = next
        AgentManager.shared.updateClaudeCodeConfig(next, for: agentId)
        onSave()
    }

    private func labeledMenu<Value: Hashable>(
        _ title: String, selection: Binding<Value>, options: [(value: Value, title: String)]
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(theme.primaryText)
            ThemedMenuPicker(selection: selection, options: options)
                .accessibilityLabel(Text(title))
        }
    }

    private func toggle(
        title: LocalizedStringKey, description: LocalizedStringKey, isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(description, bundle: .module)
                    .font(.system(size: 10))
                    .foregroundColor(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
        }
    }
}
