//
//  AutomationEditorSheet.swift
//  osaurus
//
//  Create or edit one automation: When → Only when → Do → Delivery.
//

import SwiftUI

struct AutomationEditorSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var agentManager = AgentManager.shared

    let request: AutomationEditorRequest
    var manager: EventManager = .shared

    @State private var draft: AutomationDraft
    /// The draft as the sheet opened it: only what differs is written back.
    private let loaded: AutomationDraft?
    /// The source is chosen first when nothing was preset.
    @State private var isChoosingSource: Bool

    @State private var modelItems: [ModelPickerItem] = ModelPickerItemCache.shared.items
    @State private var modelCatalogLoaded = false

    init(request: AutomationEditorRequest, manager: EventManager = .shared) {
        self.request = request
        self.manager = manager
        var draft: AutomationDraft
        if let existing = request.existing {
            draft = AutomationDraft(event: existing)
            loaded = draft
        } else {
            draft = AutomationDraft(kind: request.kind ?? .schedule)
            draft.name = request.name
            draft.instructions = request.instructions
            draft.target = request.initialAgentId.map { .local($0) }
            if let frequency = request.frequency {
                draft.schedule = ScheduleFrequencyDraft(frequency)
            }
            loaded = nil
        }
        _draft = State(initialValue: draft)
        _isChoosingSource = State(initialValue: request.existing == nil && request.kind == nil)
    }

    private var isEditing: Bool { request.existing != nil }

    private var customAgents: [Agent] {
        agentManager.agents.filter { Agent.canRunAutomations($0.id) }
    }

    private var problem: String? {
        draft.problem(loaded: loaded, agentExists: { agentManager.agent(for: $0) != nil })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isChoosingSource {
                sourcePicker
            } else {
                form
            }
            footer
        }
        .fittedSheetFrame(width: 620, height: 700)
        .background(theme.primaryBackground)
        .intelSheetChrome(theme)
        .task {
            await ModelPickerItemCache.shared.prewarmModelCache()
            modelCatalogLoaded = true
        }
        .onReceive(ModelPickerItemCache.shared.$items) { items in
            modelItems = items
            if !items.isEmpty { modelCatalogLoaded = true }
        }
    }

    // MARK: - Chrome

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: isChoosingSource ? "bolt.fill" : draft.kind.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(theme.accentColor)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.accentColor.opacity(0.12)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: isEditing ? L("Edit Automation") : L("New Automation"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    verbatim: isChoosingSource
                        ? L("Choose what starts it.") : draft.kind.descriptor.friendlyTitle
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(theme.tertiaryBackground))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close", bundle: .module))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !isChoosingSource, let problem {
                Label {
                    Text(verbatim: problem)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.system(size: 11))
                .foregroundColor(theme.warningColor)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("Cancel", bundle: .module)
            }
            .buttonStyle(AutomationSecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)
            if !isChoosingSource {
                Button(action: save) {
                    Text(verbatim: isEditing ? L("Save") : L("Add Automation"))
                }
                .buttonStyle(AutomationPrimaryButtonStyle())
                .disabled(problem != nil)
                .keyboardShortcut("s", modifiers: .command)
                .help(problem ?? L("Save"))
                .accessibilityHint(Text(verbatim: problem ?? ""))
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(theme.secondaryBackground)
    }

    private func save() {
        guard problem == nil else { return }
        let current = request.existing.map { manager.event(for: $0.id) ?? $0 }
        let event = draft.build(loaded: loaded, current: current)
        if current == nil {
            manager.create(event)
        } else {
            manager.update(event)
        }
        dismiss()
    }

    // MARK: - Source picker

    private var sourcePicker: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(EventSourceRegistry.pickerKinds, id: \.self) { kind in
                    Button {
                        choose(kind)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: kind.icon)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(theme.accentColor)
                                .frame(width: 34, height: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: 8).fill(theme.accentColor.opacity(0.1)))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: kind.descriptor.friendlyTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(theme.primaryText)
                                Text(verbatim: kind.descriptor.friendlyExample)
                                    .font(.system(size: 11))
                                    .foregroundColor(theme.tertiaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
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
            .padding(24)
        }
    }

    private func choose(_ kind: EventSourceKind) {
        var next = AutomationDraft(kind: kind)
        next.name = draft.name
        next.instructions = draft.instructions
        next.target = draft.target
        draft = next
        isChoosingSource = false
    }

    // MARK: - Form

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsTitledCard(theme: theme, title: L("Name")) {
                    AutomationTextField(
                        label: L("Name"), placeholder: L("Morning summary"), text: $draft.name, icon: "textformat")
                }
                SettingsTitledCard(theme: theme, title: L("When")) {
                    VStack(alignment: .leading, spacing: 12) {
                        if !isEditing {
                            Button {
                                isChoosingSource = true
                            } label: {
                                Text("Change Source", bundle: .module)
                            }
                            .buttonStyle(AutomationSecondaryButtonStyle())
                        }
                        AutomationSourceEditor(draft: $draft)
                    }
                }
                if !draft.filterClauses.isEmpty {
                    SettingsTitledCard(theme: theme, title: L("Only when")) { filters }
                }
                SettingsTitledCard(theme: theme, title: L("Do")) { action }
                if draft.hasQueue {
                    SettingsTitledCard(theme: theme, title: L("If it happens again")) { delivery }
                }
            }
            .padding(24)
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.secondaryText)
            content()
        }
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            if draft.filterClauses.contains(.keywords) {
                labelled(L("Has any of these words")) {
                    AutomationTextField(
                        label: L("Has any of these words"), placeholder: L("release, security"),
                        text: $draft.keywordsAny)
                }
                labelled(L("Has all of these words")) {
                    AutomationTextField(
                        label: L("Has all of these words"), placeholder: "", text: $draft.keywordsAll)
                }
            }
            if draft.filterClauses.contains(.pathGlobs) {
                labelled(L("Only files matching")) {
                    AutomationTextField(
                        label: L("Only files matching"), placeholder: "*.pdf, *.md", text: $draft.pathGlobs)
                }
            }
            if draft.filterClauses.contains(.conditions) {
                labelled(L("Conditions, one per line")) {
                    AutomationTextEditor(
                        label: L("Conditions, one per line"),
                        placeholder: conditionExample,
                        text: $draft.conditions, minHeight: 60)
                }
            }
            hint(
                draft.filterClauses == [.conditions]
                    ? L("Leave this empty to run every time.")
                    : L("Leave these empty to run every time. Separate words with commas."))
        }
    }

    /// A value this kind really has, so a condition written like it can match.
    private var conditionExample: String {
        let paths = draft.kind.descriptor.triggerValues(sample: nil).map(\.path)
        let path = paths.first { $0.hasSuffix(".name") || $0.hasSuffix(".title") } ?? paths.first ?? "event.name"
        return "\(path) = …"
    }

    @ViewBuilder private var action: some View {
        VStack(alignment: .leading, spacing: 12) {
            labelled(L("Action")) {
                ThemedMenuPicker(
                    selection: $draft.actionKind,
                    options: EventActionKind.allCases.map { ($0, $0.displayName) },
                    width: 220)
            }
            if draft.actionKind == .agent {
                labelled(L("Agent")) {
                    AgentPicker(selectedTarget: $draft.target, agents: customAgents)
                }
            } else {
                labelled(L("Model")) {
                    ModelSearchablePicker(
                        items: modelItems,
                        selection: $draft.model,
                        noneTitle: L("Use the chat model"),
                        catalogLoaded: modelCatalogLoaded,
                        accessibilityName: L("Model"))
                }
                hint(L("One answer from the model, without tools or files."))
            }
            labelled(L("Instructions")) {
                AutomationTextEditor(
                    label: L("Instructions"), placeholder: L("What should it do?"), text: $draft.instructions)
            }
            values
            if draft.actionKind == .agent, draft.kind != .folder {
                labelled(L("Working folder (optional)")) {
                    AutomationFolderField(
                        path: $draft.folderPath, bookmark: $draft.folderBookmark,
                        accessibilityName: L("Choose a working folder"))
                }
            }
            if draft.actionKind == .agent {
                Toggle(isOn: $draft.freshSession) {
                    Text("Start a new chat each time", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundColor(theme.primaryText)
                }
                .toggleStyle(ThemedCheckboxToggleStyle())
            }
        }
    }

    /// Buttons that add what the trigger knows to the instructions.
    @ViewBuilder private var values: some View {
        // A schedule has no main text.
        let catalog = EventTriggerValues.catalog(for: draft.kind).filter { draft.kind != .schedule || $0.path != "text" }
        if !catalog.isEmpty {
            labelled(L("Add a value")) {
                FlowLayout(spacing: 6) {
                    ForEach(catalog) { value in
                        Button {
                            insert(value.template)
                        } label: {
                            Text(verbatim: value.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(theme.accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(theme.accentColor.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                        .help(value.template)
                    }
                }
            }
            if draft.kind == .rss {
                hint(L("Each value is filled in as short quoted text when it runs."))
            }
        }
    }

    private func insert(_ template: String) {
        let text = draft.instructions
        draft.instructions = text.isEmpty || text.last?.isWhitespace == true ? text + template : "\(text) \(template)"
    }

    @ViewBuilder private var delivery: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $draft.allowsOverlap) {
                Text("Run even if the last run is still going", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)
            }
            .toggleStyle(ThemedCheckboxToggleStyle())
            if !draft.allowsOverlap {
                Stepper(value: $draft.maxQueued, in: 0...EventDeliveryPolicy.maxQueuedCeiling) {
                    Text(
                        verbatim: draft.maxQueued == 0
                            ? L("If it's still running, skip it")
                            : String(format: L("Up to %d can wait their turn"), draft.maxQueued)
                    )
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)
                }
                .fixedSize()
            }
            if draft.kind == .schedule {
                labelled(L("If Osaurus was closed at that time")) {
                    ThemedMenuPicker(
                        selection: $draft.missedFire,
                        options: EventMissedFirePolicy.allCases.map { ($0, $0.displayName) },
                        width: 260)
                }
            } else if draft.dedupesForGood {
                hint(L("Each item is handled once, even after a restart."))
            }
        }
    }
}
