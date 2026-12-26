//
//  ChatModelPickerCard.swift
//  osaurus
//
//  Upstream's column picker (#2947, #2958, #3017). Intel adaptations:
//  - Keyboard: no SwiftUI focus (`FocusState`, `.focusable()`,
//    `focusEffectDisabled`, `onKeyPress` and `onMoveCommand` need macOS 14 or
//    misbehave on Ventura). `focus` is plain state, and `PickerCardKeyMonitor`
//    drives arrows and Return inside the card's panel; Escape is the
//    presenter's. Rows only draw the `focused` underline.
//  - Single-value `onChange` (macOS 13); `initial:` runs from `onAppear`.
//  - Effort rows use the live catalog's level description as help when it
//    has one (Codex), else the segment label. Option `help` shows behind an
//    info icon beside the section title and `notice` as a footnote (#3678).
//

import AppKit
import SwiftUI

private enum ChatPickerLayout {
    static let rowHeight = PickerCardMetrics.rowHeight
    static let rowSpacing = PickerCardMetrics.rowSpacing
    static let columnWidth: CGFloat = 240
    static let optionsColumnWidth: CGFloat = 200
    /// The options column alone (agent-locked chip) is a little wider.
    static let optionsOnlyColumnWidth: CGFloat = 280
    static let columnSpacing: CGFloat = 20
    static let padding = PickerCardMetrics.padding
    /// Vertical gap between option sections in the third column.
    static let sectionSpacing = PickerCardMetrics.sectionSpacing
    /// Height of a section sub-heading (e.g. "Reasoning Effort") in the
    /// options column, including its bottom gap.
    static let sectionTitleHeight = PickerCardMetrics.sectionTitleHeight
    /// Estimated height of a help footnote under a section.
    static let sectionFootnoteHeight: CGFloat = 44
    /// Height of the quiet "Reset to default" link row.
    static let resetLinkHeight: CGFloat = 32
    /// Height of the reasoning-default bar under the columns, divider included.
    static let footerHeight: CGFloat = 40
}

/// Presentation-only projection of the selected model's `ModelPickerOptionsControl`
/// into the picker's third column. Only presentation values survive while the
/// outgoing column is clipped away; actions always resolve against the
/// currently selected model's live control.
struct ChatPickerOptionsSnapshot: Equatable {
    enum Action: Equatable {
        /// Semantic Thinking: `nil` clears the override (model default).
        case thinking(Bool?)
        case segment(optionID: String, segmentID: String)
        case toggle(optionID: String)
        case reset(optionID: String)
        /// The control's lasting-default action (make default / restore built-in).
        case reasoningDefault(ModelPickerReasoningDefault.Kind)
    }

    /// Capsule after a row's label naming where its value comes from.
    struct Tag: Equatable {
        let label: String
        /// Outlined for a value that is not in effect (the replaced built-in).
        let outlined: Bool
    }

    struct Row: Identifiable, Equatable {
        /// Doubles as the focus key.
        let id: String
        let label: String
        let help: String
        let selected: Bool
        let action: Action
        var tag: Tag? = nil
    }

    /// Full-width bar under the columns: the chat's reasoning state in words,
    /// and the one action that keeps or drops a lasting default.
    struct Footer: Equatable {
        let summary: String
        let link: Row
    }

    struct Section: Identifiable, Equatable {
        let id: String
        /// Sub-heading above the rows; nil for a single self-labelled row
        /// (toggle options) where a heading would only repeat the label.
        let title: String?
        let rows: [Row]
        /// What the section's feature does; shown behind an info icon (#3678).
        var info: String? = nil
        /// State the user must see without hovering (validation, blocked).
        let footnote: String?
        /// Quiet "Reset to default" link shown when the user has an explicit
        /// value and the section has no dedicated Default row.
        let reset: Row?
    }

    let modelID: String?
    let sections: [Section]
    var footer: Footer? = nil

    var focusKeys: [String] {
        sections.flatMap { section in section.rows.map(\.id) + (section.reset.map { [$0.id] } ?? []) }
            + (footer.map { [$0.link.id] } ?? [])
    }

    func row(forKey key: String) -> Row? {
        for section in sections {
            if let row = section.rows.first(where: { $0.id == key }) { return row }
            if let reset = section.reset, reset.id == key { return reset }
        }
        if let link = footer?.link, link.id == key { return link }
        return nil
    }

    static let thinkingSectionID = "thinking"
    private static let effortSectionIDs = ["reasoningEffort", "reasoning-unsupported", thinkingSectionID]

    static var effortInfo: String {
        L("How much the model thinks before it answers. Higher effort helps with harder questions but takes longer and uses more tokens.")
    }

    /// The section that says how hard the model thinks: its effort levels,
    /// else its Thinking on/off row.
    var effortSectionID: String? { Self.effortSectionID(in: sections) }

    private static func effortSectionID(in sections: [Section]) -> String? {
        effortSectionIDs.first { id in sections.contains { $0.id == id } }
    }

    static func make(modelID: String?, control: ModelPickerOptionsControl?) -> ChatPickerOptionsSnapshot? {
        guard let control, !control.isEmpty else { return nil }
        var sections: [Section] = []

        if let thinking = control.thinking {
            var rows: [Row] = []
            let explicitID: String? = thinking.isExplicit ? (thinking.isEnabled ? "on" : "off") : nil
            if thinking.supportsUnspecifiedDefault {
                rows.append(
                    Row(
                        id: "thinking:default",
                        label: L("Default"),
                        help: L("Use the model's own thinking default"),
                        selected: explicitID == nil,
                        action: .thinking(nil)
                    )
                )
            }
            // Without a Default row the effective on/off state is what shows.
            let shownID = explicitID ?? (thinking.isEnabled ? "on" : "off")
            let selectedID = thinking.supportsUnspecifiedDefault ? explicitID : shownID
            rows.append(
                Row(
                    id: "thinking:on",
                    label: L("On"),
                    help: L("Let the model reason before it answers"),
                    selected: selectedID == "on",
                    action: .thinking(true)
                )
            )
            rows.append(
                Row(
                    id: "thinking:off",
                    label: L("Off"),
                    help: L("Answer directly without a reasoning pass"),
                    selected: selectedID == "off",
                    action: .thinking(false)
                )
            )
            // On/Off is the coarsest reasoning effort; keep "Thinking" only
            // when a real effort option sits beside it, so titles stay unique.
            let hasEffortOption = control.options.contains { $0.id == "reasoningEffort" }
            sections.append(
                Section(
                    id: thinkingSectionID,
                    title: hasEffortOption ? L("thinking.mode.label") : L("Reasoning Effort"),
                    rows: rows,
                    footnote: nil,
                    reset: thinking.isExplicit && !thinking.supportsUnspecifiedDefault
                        ? Row(
                            id: "reset:thinking",
                            label: L("Reset to default"),
                            help: L("Reset to default"),
                            selected: false,
                            action: .thinking(nil)
                        )
                        : nil
                )
            )
        }

        for option in control.options {
            let isExplicit = control.values[option.id] != nil
            let resetRow =
                isExplicit
                ? Row(
                    id: "reset:\(option.id)",
                    label: L("Reset to default"),
                    help: L("Reset to default"),
                    selected: false,
                    action: .reset(optionID: option.id)
                )
                : nil
            switch option.kind {
            case .segmented(let segments):
                let selectedID = control.effectiveSegmentId(for: option)
                let hasDefaultSegment = segments.contains { $0.id == ModelOptionSegment.defaultID }
                let rows = segments.map { segment in
                    Row(
                        id: "option:\(option.id):\(segment.id)",
                        label: segment.label,
                        // The catalog's own copy for the level when it has
                        // one (upstream #1991), else the label.
                        help: option.id == "reasoningEffort"
                            ? control.capabilities?.levels.first { $0.id == segment.id }?.description ?? segment.label
                            : segment.label,
                        selected: selectedID == segment.id,
                        action: .segment(optionID: option.id, segmentID: segment.id)
                    )
                }
                sections.append(
                    Section(id: option.id, title: option.label, rows: rows, info: option.help, footnote: option.notice, reset: hasDefaultSegment ? nil : resetRow)
                )
            case .toggle:
                let isOn = control.effectiveToggleValue(for: option)
                sections.append(
                    Section(
                        id: option.id,
                        title: nil,
                        rows: [
                            Row(
                                id: "option:\(option.id)",
                                label: option.label,
                                help: option.label,
                                selected: isOn,
                                action: .toggle(optionID: option.id)
                            )
                        ],
                        info: option.help,
                        footnote: option.notice,
                        reset: resetRow
                    )
                )
            }
        }

        guard !sections.isEmpty else { return nil }
        let effortID = effortSectionID(in: sections)
        if let index = sections.firstIndex(where: { $0.id == effortID }), sections[index].info == nil {
            sections[index].info = effortInfo
        }
        guard let reasoning = control.reasoningDefault else {
            return ChatPickerOptionsSnapshot(modelID: modelID, sections: sections)
        }
        sections = sections.map { tagInheritedRows($0, reasoning) }
        let footer = reasoning.action.map { action in
            Footer(
                summary: action.summary,
                link: Row(
                    id: "reasoning-default:\(action.kind == .save ? "save" : "restore")",
                    label: action.label,
                    help: action.help,
                    selected: false,
                    action: .reasoningDefault(action.kind)
                )
            )
        }
        return ChatPickerOptionsSnapshot(modelID: modelID, sections: sections, footer: footer)
    }

    /// Tags the row a chat gets without its own choice ("Default", or "Agent"
    /// for the agent's own reasoning) and, while a saved default replaces it,
    /// the model's built-in one. Choosing the default row clears the chat's
    /// choice, so the section needs no Reset link (upstream #3707).
    private static func tagInheritedRows(_ section: Section, _ reasoning: ModelPickerReasoningDefault) -> Section {
        let inheritedID: String?
        let builtInID: String?
        let clear: Action
        if section.id == "reasoningEffort" {
            inheritedID = reasoning.inheritedEffort.map { "option:reasoningEffort:\($0)" }
            builtInID = reasoning.builtInEffort.map { "option:reasoningEffort:\($0)" }
            clear = .reset(optionID: "reasoningEffort")
        } else if section.id == thinkingSectionID, !section.rows.contains(where: { $0.id == "thinking:default" }) {
            inheritedID = reasoning.inheritedThinking.map { $0 ? "thinking:on" : "thinking:off" }
            builtInID = reasoning.builtInThinking.map { $0 ? "thinking:on" : "thinking:off" }
            clear = .thinking(nil)
        } else {
            return section
        }
        guard let inheritedID, section.rows.contains(where: { $0.id == inheritedID }) else { return section }
        let rows = section.rows.map { row in
            if row.id == inheritedID {
                return Row(id: row.id, label: row.label, help: row.help, selected: row.selected, action: clear,
                           tag: Tag(label: reasoning.inheritedFromAgent ? L("Agent") : L("Default"), outlined: false))
            }
            guard row.id == builtInID else { return row }
            var builtIn = row
            builtIn.tag = Tag(label: L("Built-in"), outlined: true)
            return builtIn
        }
        return Section(id: section.id, title: section.title, rows: rows,
                       info: section.info, footnote: section.footnote, reset: nil)
    }

    /// Estimated rendered height of the column body (below the column
    /// heading), for the card frame.
    var estimatedHeight: CGFloat {
        var total: CGFloat = 0
        for (index, section) in sections.enumerated() {
            if index > 0 { total += ChatPickerLayout.sectionSpacing }
            if section.title != nil { total += ChatPickerLayout.sectionTitleHeight }
            total += CGFloat(section.rows.count) * ChatPickerLayout.rowHeight
                + CGFloat(max(0, section.rows.count - 1)) * ChatPickerLayout.rowSpacing
            if section.footnote != nil { total += ChatPickerLayout.sectionFootnoteHeight }
            if section.reset != nil { total += ChatPickerLayout.resetLinkHeight }
        }
        return total
    }
}

/// The chat-only, column-based picker. Selection and option persistence remain
/// owned by FloatingInputCard; browsing another provider never changes a model.
///
/// Every option the selected model exposes (Thinking, reasoning level,
/// speculative depth, profile toggles) renders in one consistent third column
/// using the same rows as Provider and Model, so there is no separate options
/// page.
struct ChatModelPickerCard: View {
    let providers: [ChatModelPickerProvider]
    @Binding var selectedModel: String?
    let optionsControl: ModelPickerOptionsControl?
    /// The harness row the agent runs on; nil on the built-in loop, where
    /// `selectedModel` is the live choice.
    var selectedHarnessID: String? = nil
    /// Options for the selected harness row (Claude Code's effort). Shown in
    /// place of `optionsControl`, which belongs to the built-in model.
    var harnessOptionsControl: ModelPickerOptionsControl? = nil
    /// While a turn runs, rows that would move the agent to another runtime
    /// are disabled; the running turn keeps its process.
    var runtimeSwitchLocked = false
    /// A harness row was picked, or nil when a model row moves the agent
    /// back to the built-in loop.
    var onSelectHarness: (ChatHarnessPickerOption?) -> Void = { _ in }
    let onExploreLocal: () -> Void
    let onExploreCloud: () -> Void
    let onSizeChange: (CGSize) -> Void
    /// Only the options column: no provider or model list. Built through
    /// `modelOptions(model:optionsControl:onSizeChange:)` (upstream #3753).
    private(set) var optionsOnly = false

    /// The model's option sections alone, for a chat that must not change its
    /// model (an agent locked to it). There is no model row to pick, and the
    /// selection is a constant, so nothing here can move the chat off `model`.
    static func modelOptions(
        model: String,
        optionsControl: ModelPickerOptionsControl?,
        onSizeChange: @escaping (CGSize) -> Void
    ) -> ChatModelPickerCard {
        var card = ChatModelPickerCard(
            providers: [],
            selectedModel: .constant(model),
            optionsControl: optionsControl,
            onExploreLocal: {},
            onExploreCloud: {},
            onSizeChange: onSizeChange
        )
        card.optionsOnly = true
        return card
    }

    @Environment(\.theme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.anchoredCardMetrics) private var cardMetrics
    @State private var browsedProviderID: String?
    @State private var search = ""
    @ObservedObject var favorites = FavoriteModelsStore.shared
    @State private var focus: String?
    /// Previous options snapshot, for the retained-column logic upstream
    /// gets from the two-value `onChange`.
    @State private var lastOptions: ChatPickerOptionsSnapshot?
    @State private var keyboardNavigation = false
    @State private var retainedOptions: ChatPickerOptionsSnapshot?
    @State private var visibleOptionsWidth: CGFloat = 0

    private var provider: ChatModelPickerProvider? {
        providers.first { $0.id == browsedProviderID }
            ?? Self.selectedProvider(in: providers, selectedModel: selectedModel, selectedHarnessID: selectedHarnessID)
            ?? providers.first { $0.isActive }
    }

    private static func selectedProvider(
        in providers: [ChatModelPickerProvider],
        selectedModel: String?,
        selectedHarnessID: String?
    ) -> ChatModelPickerProvider? {
        if let selectedHarnessID {
            return providers.first { $0.harnessOptions.contains { $0.id == selectedHarnessID } }
        }
        return providers.first { $0.models.contains { $0.id == selectedModel } }
    }

    private var harnessOptions: [ChatHarnessPickerOption] {
        provider?.harnessOptions ?? []
    }

    /// A model row is the live choice only on the built-in loop.
    private var builtInSelectedModel: String? {
        selectedHarnessID == nil ? selectedModel : nil
    }

    private var models: [ModelPickerItem] {
        guard let provider else { return [] }
        return provider.models.filter {
            search.isEmpty || $0.displayName.localizedStandardContains(search)
                || $0.id.localizedStandardContains(search)
        }
    }

    private var control: ModelPickerOptionsControl? {
        if optionsOnly { return optionsControl }
        return Self.visibleControl(
            provider: provider,
            selectedModel: selectedModel,
            selectedHarnessID: selectedHarnessID,
            optionsControl: optionsControl,
            harnessOptionsControl: harnessOptionsControl
        )
    }

    /// Options show only beside the live choice: the harness row the agent
    /// runs on, or the built-in model when it runs on none.
    private static func visibleControl(
        provider: ChatModelPickerProvider?,
        selectedModel: String?,
        selectedHarnessID: String?,
        optionsControl: ModelPickerOptionsControl?,
        harnessOptionsControl: ModelPickerOptionsControl?
    ) -> ModelPickerOptionsControl? {
        if let selectedHarnessID {
            guard provider?.harnessOptions.contains(where: { $0.id == selectedHarnessID }) == true else { return nil }
            return harnessOptionsControl
        }
        guard provider?.models.contains(where: { $0.id == selectedModel }) == true else { return nil }
        return optionsControl
    }

    /// The row the options column belongs to, so a retained snapshot can't
    /// write into a different row's options.
    private var optionsOwnerID: String? {
        selectedHarnessID ?? selectedModel
    }

    private var columnWidth: CGFloat {
        guard let availableWidth = cardMetrics?.availableSize.width else { return ChatPickerLayout.columnWidth }
        let threeColumnChrome = 2 * ChatPickerLayout.padding + 2 * ChatPickerLayout.columnSpacing
        let fullColumnsWidth = 2 * ChatPickerLayout.columnWidth + ChatPickerLayout.optionsColumnWidth
        let scale = min(1, max(0, availableWidth - threeColumnChrome) / fullColumnsWidth)
        return max(1, ChatPickerLayout.columnWidth * scale)
    }

    private var optionsColumnWidth: CGFloat {
        columnWidth * ChatPickerLayout.optionsColumnWidth / ChatPickerLayout.columnWidth
    }

    private var twoColumnWidth: CGFloat {
        2 * columnWidth + ChatPickerLayout.columnSpacing + 2 * ChatPickerLayout.padding
    }

    private var optionsAreRevealed: Bool {
        currentOptions != nil
            && (optionsOnly || visibleOptionsWidth >= optionsColumnWidth + ChatPickerLayout.columnSpacing - 0.5)
    }

    private var currentOptions: ChatPickerOptionsSnapshot? {
        ChatPickerOptionsSnapshot.make(modelID: optionsOwnerID, control: control)
    }

    static func initialSize(
        providers: [ChatModelPickerProvider],
        selectedModel: String?,
        optionsControl: ModelPickerOptionsControl?,
        selectedHarnessID: String? = nil,
        harnessOptionsControl: ModelPickerOptionsControl? = nil
    ) -> CGSize {
        let provider = selectedProvider(in: providers, selectedModel: selectedModel, selectedHarnessID: selectedHarnessID)
            ?? providers.first { $0.isActive }
        let control = visibleControl(
            provider: provider,
            selectedModel: selectedModel,
            selectedHarnessID: selectedHarnessID,
            optionsControl: optionsControl,
            harnessOptionsControl: harnessOptionsControl
        )
        return cardSize(provider: provider, providerCount: providers.count,
                        options: ChatPickerOptionsSnapshot.make(modelID: selectedHarnessID ?? selectedModel, control: control),
                        columnWidth: ChatPickerLayout.columnWidth,
                        optionsColumnWidth: ChatPickerLayout.optionsColumnWidth)
    }

    /// Size of the options-only card (`modelOptions`) before it measures itself.
    static func modelOptionsSize(model: String, optionsControl: ModelPickerOptionsControl?) -> CGSize {
        optionsOnlySize(ChatPickerOptionsSnapshot.make(modelID: model, control: optionsControl))
    }

    private static func optionsOnlySize(_ options: ChatPickerOptionsSnapshot?) -> CGSize {
        CGSize(width: ChatPickerLayout.optionsOnlyColumnWidth + 2 * ChatPickerLayout.padding,
               height: min(480, 68 + (options?.estimatedHeight ?? 0))
                   + (options?.footer == nil ? 0 : ChatPickerLayout.footerHeight))
    }

    private var preferredSize: CGSize {
        if optionsOnly { return Self.optionsOnlySize(currentOptions) }
        return Self.cardSize(provider: provider, providerCount: providers.count, options: currentOptions,
                      columnWidth: columnWidth, optionsColumnWidth: optionsColumnWidth)
    }

    private static func cardSize(
        provider: ChatModelPickerProvider?,
        providerCount: Int,
        options: ChatPickerOptionsSnapshot?,
        columnWidth: CGFloat,
        optionsColumnWidth: CGFloat
    ) -> CGSize {
        let twoColumnWidth = 2 * columnWidth + ChatPickerLayout.columnSpacing + 2 * ChatPickerLayout.padding
        let count = min(8, max(providerCount, provider?.rowCount ?? 0))
        let modelFooter = provider?.isLocal == true || provider?.isOsaurusCloud == true ? 44 : 0
        let searchHeight = (provider?.models.count ?? 0) > 10 ? 38 : 0
        let rowsHeight = CGFloat(count) * ChatPickerLayout.rowHeight
            + CGFloat(max(0, count - 1)) * ChatPickerLayout.rowSpacing
        let listHeight = rowsHeight + CGFloat(modelFooter + searchHeight)
        let optionsHeight = options?.estimatedHeight ?? 0
        let footerHeight = options?.footer == nil ? 0 : ChatPickerLayout.footerHeight
        return CGSize(width: twoColumnWidth + (options == nil ? 0 : optionsColumnWidth + ChatPickerLayout.columnSpacing),
                      height: min(480, max(236, 68 + max(listHeight, optionsHeight))) + footerHeight)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .pickerCardSurface()
            .contentShape(Rectangle())
            .background(
                PickerCardKeyMonitor { key in
                    keyboardNavigation = true
                    switch key {
                    case .up: moveFocus(.up)
                    case .down: moveFocus(.down)
                    case .left: moveFocus(.left)
                    case .right: moveFocus(.right)
                    case .return: activateFocused()
                    }
                    return true
                }
            )
            .onAppear {
                keyboardNavigation = NSApp.currentEvent?.type == .keyDown
                reportSize()
                if optionsOnly {
                    focus = currentOptions?.focusKeys.first
                } else {
                    focus = provider.map { "provider:\($0.id)" } ?? providers.first.map { "provider:\($0.id)" }
                }
                optionsChanged(to: currentOptions)
            }
            // The new size itself: `reportSize()` would measure the values
            // from before the change (one-argument `onChange`, macOS 13).
            .onChange(of: preferredSize) { size in
                DispatchQueue.main.async { onSizeChange(size) }
            }
            .onChange(of: currentOptions) { current in optionsChanged(to: current) }
            .onChange(of: optionsAreRevealed) { revealed in
                if !revealed { restoreOptionsFocusIfNeeded(nil) }
            }
            .onChange(of: providers) { updated in
                if !updated.contains(where: { $0.id == browsedProviderID && $0.isActive }) {
                    browsedProviderID = nil
                }
            }
            .accessibilityIdentifier(optionsOnly ? "chat-model-options" : "chat-model-picker")
    }

    private var optionsOnlyColumn: some View {
        Group {
            if let snapshot = currentOptions ?? retainedOptions {
                optionsColumn(snapshot)
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
        .frame(width: ChatPickerLayout.optionsOnlyColumnWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(ChatPickerLayout.padding)
    }

    /// Upstream's `onChange(of: currentOptions, initial: true)` body.
    private func optionsChanged(to current: ChatPickerOptionsSnapshot?) {
        let previous = lastOptions
        lastOptions = current
        if let current {
            retainedOptions = current
        } else {
            retainedOptions = visibleOptionsWidth > 0 ? previous ?? retainedOptions : nil
        }
        restoreOptionsFocusIfNeeded(current)
    }

    /// Return on the focused row (Intel key monitor; upstream used each row's
    /// `onKeyPress(.return)`).
    private func activateFocused() {
        guard let key = focus else { return }
        if key.hasPrefix("provider:") {
            if let item = providers.first(where: { "provider:\($0.id)" == key }) { chooseProvider(item) }
        } else if key.hasPrefix("model:") {
            selectedModel = String(key.dropFirst(6))
        } else if key.hasPrefix("favorite:") {
            let id = String(key.dropFirst(9))
            if let model = models.first(where: { $0.id == id }) { favorites.toggle(model.favoriteKey) }
        } else if key == "more" {
            if let provider { provider.isLocal ? onExploreLocal() : onExploreCloud() }
        } else if Self.isOptionsFocusKey(key), let snapshot = currentOptions, let row = snapshot.row(forKey: key) {
            perform(row.action, displayedFor: snapshot)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if optionsOnly { optionsOnlyColumn } else { columns }
            if let snapshot = currentOptions, let footer = snapshot.footer {
                reasoningFooter(footer, in: snapshot)
            }
        }
    }

    private var columns: some View {
        GeometryReader { geometry in
            let slotWidth = min(optionsColumnWidth + ChatPickerLayout.columnSpacing,
                                max(0, geometry.size.width - twoColumnWidth))
            HStack(alignment: .top, spacing: 0) {
                providerColumn.frame(width: columnWidth)
                Color.clear.frame(width: ChatPickerLayout.columnSpacing).accessibilityHidden(true)
                modelColumn.frame(width: columnWidth)
                optionsSlot(width: slotWidth)
            }
            .padding(ChatPickerLayout.padding)
            .onAppear { slotWidthChanged(slotWidth) }
            .onChange(of: slotWidth) { width in slotWidthChanged(width) }
        }
    }

    private func slotWidthChanged(_ width: CGFloat) {
        visibleOptionsWidth = width
        if width == 0, currentOptions == nil { retainedOptions = nil }
    }

    private func optionsSlot(width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: ChatPickerLayout.columnSpacing).accessibilityHidden(true)
            Group {
                if let snapshot = currentOptions ?? retainedOptions {
                    optionsColumn(snapshot)
                } else {
                    Color.clear.accessibilityHidden(true)
                }
            }
            .frame(width: optionsColumnWidth)
        }
        .frame(width: optionsColumnWidth + ChatPickerLayout.columnSpacing, alignment: .leading)
        .frame(width: width, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .disabled(!optionsAreRevealed)
        .allowsHitTesting(optionsAreRevealed)
        .accessibilityHidden(!optionsAreRevealed)
    }

    private static func isOptionsFocusKey(_ key: String) -> Bool {
        key.hasPrefix("thinking:") || key.hasPrefix("option:") || key.hasPrefix("reset:")
            || key.hasPrefix("reasoning-default:")
    }

    private func restoreOptionsFocusIfNeeded(_ snapshot: ChatPickerOptionsSnapshot?) {
        guard let focus, Self.isOptionsFocusKey(focus) else { return }
        guard snapshot?.row(forKey: focus) == nil else { return }
        if optionsOnly {
            self.focus = snapshot?.focusKeys.first
        } else if let selectedHarnessID, harnessOptions.contains(where: { $0.id == selectedHarnessID }) {
            self.focus = selectedHarnessID
        } else if let selectedModel, models.contains(where: { $0.id == selectedModel }) {
            self.focus = "model:\(selectedModel)"
        } else {
            self.focus = models.first.map { "model:\($0.id)" } ?? provider.map { "provider:\($0.id)" }
        }
    }

    private func reportSize() {
        let size = preferredSize
        DispatchQueue.main.async { onSizeChange(size) }
    }

    /// `lessonAnchor` marks the heading for a Lessons step (upstream #3650).
    private func heading(_ title: String, info: String? = nil, lessonAnchor anchor: String? = nil) -> some View {
        PickerCardHeading(title: title, info: info) { EmptyView() }
            .lessonAnchor(anchor, radius: 4)
    }

    private var providerColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("Provider"), lessonAnchor: "lessons.modelPicker.provider")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: ChatPickerLayout.rowSpacing) {
                        ForEach(providers) { item in
                            let key = "provider:\(item.id)"
                            let title = item.isLocal ? L("Local") : item.title
                            ChatPickerRow(
                                title: title,
                                selected: item.id == provider?.id,
                                muted: !item.isActive,
                                explore: !item.isActive,
                                focused: keyboardNavigation && focus == key,
                                icon: { providerIcon(item) },
                                action: { chooseProvider(item) }
                            )
                            .id(key)
                            .accessibilityLabel(item.isActive ? title : "\(L("Explore")) \(title)")
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .onChange(of: focus) { key in
                    if let key, key.hasPrefix("provider:") { proxy.scrollTo(key) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private struct ModelListIdentity: Hashable {
        let providerID: String?
        let search: String
    }

    private var modelColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("Model"), lessonAnchor: "lessons.modelPicker.model")
            if (provider?.models.count ?? 0) > 10 {
                TextField(L("Find a model"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L("Find a model"))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: ChatPickerLayout.rowSpacing) {
                        if provider?.needsSignIn == true {
                            Text(L("Not signed in"))
                                .font(.system(size: 12))
                                .foregroundColor(theme.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(L("Picking a model asks you to sign in to Claude Code first."))
                                .accessibilityIdentifier("chat-model-picker-not-signed-in")
                        }
                        ForEach(harnessOptions) { option in
                            let selected = option.id == selectedHarnessID
                            let locked = runtimeSwitchLocked && !selected
                            ChatPickerRow(title: option.title, selected: selected, muted: locked,
                                          focused: keyboardNavigation && focus == option.id, icon: { EmptyView() }) {
                                guard !locked, !selected else { return }
                                onSelectHarness(option)
                            }
                            .disabled(locked)
                            .id(option.id)
                            .help(locked ? L("Wait for the current reply to finish before switching runtimes.") : option.title)
                        }
                        ForEach(models) { model in
                            let key = "model:\(model.id)"
                            let locked = runtimeSwitchLocked && selectedHarnessID != nil
                            HStack(spacing: 0) {
                                ChatPickerRow(title: model.displayName, selected: model.id == builtInSelectedModel,
                                              muted: locked,
                                              focused: keyboardNavigation && focus == key, icon: { EmptyView() }) {
                                    guard !locked else { return }
                                    if selectedHarnessID != nil { onSelectHarness(nil) }
                                    selectedModel = model.id
                                }
                                .disabled(locked)
                                if provider?.isOsaurusCloud == true {
                                    let saved = favorites.isFavorite(model.favoriteKey)
                                    Button {
                                        favorites.toggle(model.favoriteKey)
                                    } label: {
                                        Image(systemName: saved ? "star.fill" : "star")
                                            .font(.system(size: 13))
                                            .frame(width: 28, height: ChatPickerLayout.rowHeight)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(ModelFavoriteButtonStyle())
                                    .overlay {
                                        if keyboardNavigation && focus == "favorite:\(model.id)" {
                                            VStack {
                                                Spacer()
                                                Rectangle().fill(theme.secondaryText).frame(height: 1).padding(.horizontal, 6)
                                            }
                                        }
                                    }
                                    .accessibilityLabel("\(saved ? L("Remove from favorites") : L("Add to favorites")): \(model.displayName)")
                                    .help(saved ? L("Remove from favorites") : L("Add to favorites"))
                                }
                            }
                            .id(key)
                            .help(model.displayName)
                        }
                        if models.isEmpty && harnessOptions.isEmpty {
                            Text(search.isEmpty ? L("Choose a provider to browse models.") : L("No matching models. Try another name."))
                                .foregroundStyle(theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 12)
                        }
                        if let provider, provider.isLocal || provider.isOsaurusCloud {
                            footerButton(L("More models"), key: "more", icon: "arrow.forward") {
                                provider.isLocal ? onExploreLocal() : onExploreCloud()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel(provider.isLocal ? L("More local models") : L("More Osaurus Cloud models"))
                            .id("more")
                        }
                    }
                }
                // Filtering can remove the selected row far below the first match.
                // Reset the scroll container so LazyVStack cannot retain an offset
                // beyond the new result set and display an empty model column.
                .id(ModelListIdentity(providerID: provider?.id, search: search))
                .onAppear {
                    if search.isEmpty, let selectedModel,
                        models.contains(where: { $0.id == selectedModel }) {
                        proxy.scrollTo("model:\(selectedModel)", anchor: .center)
                    }
                }
                .onChange(of: focus) { key in
                    if let key {
                        if key.hasPrefix("model:") || key.hasPrefix("harness:") || key == "more" { proxy.scrollTo(key) }
                        if key.hasPrefix("favorite:") { proxy.scrollTo("model:" + key.dropFirst(9)) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func optionsColumn(_ snapshot: ChatPickerOptionsSnapshot) -> some View {
        // A lone titled section names the column itself instead of nesting
        // under a generic heading.
        let promotedTitle = snapshot.sections.count == 1 ? snapshot.sections.first?.title : nil
        let effortIsPromoted = promotedTitle != nil && snapshot.sections.first?.id == snapshot.effortSectionID
        return VStack(alignment: .leading, spacing: 8) {
            heading(
                promotedTitle ?? L("Model options"),
                info: promotedTitle != nil ? snapshot.sections.first?.info : nil,
                lessonAnchor: effortIsPromoted ? "lessons.modelPicker.effort" : nil)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: ChatPickerLayout.sectionSpacing) {
                        ForEach(snapshot.sections) { section in
                            optionsSection(section, in: snapshot, showsTitle: promotedTitle == nil)
                        }
                    }
                }
                .onChange(of: focus) { key in
                    if let key, Self.isOptionsFocusKey(key) { proxy.scrollTo(key) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func optionsSection(
        _ section: ChatPickerOptionsSnapshot.Section,
        in snapshot: ChatPickerOptionsSnapshot,
        showsTitle: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTitle, let title = section.title {
                PickerCardSectionTitle(title: title, info: section.info, bold: true) { EmptyView() }
                    .lessonAnchor(
                        section.id == snapshot.effortSectionID ? "lessons.modelPicker.effort" : nil, radius: 4)
            }
            VStack(spacing: ChatPickerLayout.rowSpacing) {
                ForEach(section.rows) { row in
                    ChatPickerRow(title: row.label,
                                  selected: row.selected,
                                  focused: keyboardNavigation && focus == row.id, icon: { EmptyView() },
                                  tag: row.tag) {
                        perform(row.action, displayedFor: snapshot)
                    }
                    .id(row.id)
                    .help(row.help)
                }
            }
            if let footnote = section.footnote {
                PickerCardFootnote(text: footnote)
                    .padding(.top, 6)
            }
            if let reset = section.reset {
                footerButton(reset.label, key: reset.id, icon: "arrow.uturn.backward") {
                    perform(reset.action, displayedFor: snapshot)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(reset.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(section.title ?? section.rows.first?.label ?? "")
    }

    private func reasoningFooter(_ footer: ChatPickerOptionsSnapshot.Footer, in snapshot: ChatPickerOptionsSnapshot) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.secondaryText.opacity(0.18)).frame(height: 1)
            HStack(spacing: 12) {
                Text(footerSummary(footer.summary))
                    .font(theme.font(size: CGFloat(theme.smallBodySize) - 1))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if case .reasoningDefault(let kind) = footer.link.action {
                    PickerCardTextLink(title: footer.link.label, icon: kind.icon,
                                       focused: keyboardNavigation && focus == footer.link.id,
                                       fillsWidth: false) {
                        perform(footer.link.action, displayedFor: snapshot)
                    }
                    .fixedSize()
                    .help(footer.link.help)
                }
            }
            .padding(.leading, ChatPickerLayout.padding + PickerCardMetrics.rowInset)
            .padding(.trailing, ChatPickerLayout.padding)
            .frame(maxHeight: .infinity)
        }
        .frame(height: ChatPickerLayout.footerHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-model-picker-reasoning-default")
    }

    /// The footer's state line, with the Markdown-emphasized choice in primary ink.
    private func footerSummary(_ markdown: String) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        let emphasized = text.runs
            .filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
            .map(\.range)
        for range in emphasized { text[range].foregroundColor = theme.primaryText }
        return text
    }

    /// Apply an options-column action against the live control. Guarded so a
    /// retained (clipping-away) snapshot for a previous model can never write
    /// into the newly selected model's options.
    private func perform(_ action: ChatPickerOptionsSnapshot.Action, displayedFor snapshot: ChatPickerOptionsSnapshot) {
        guard optionsAreRevealed, let control, optionsOwnerID == snapshot.modelID else { return }
        switch action {
        case .thinking(let enabled):
            guard let thinking = control.thinking else { return }
            thinking.onSetEnabled(enabled)
        case .segment(let optionID, let segmentID):
            guard let option = control.options.first(where: { $0.id == optionID }),
                case .segmented(let segments) = option.kind,
                segments.contains(where: { $0.id == segmentID })
            else { return }
            control.onChange(optionID, .string(segmentID))
        case .toggle(let optionID):
            guard let option = control.options.first(where: { $0.id == optionID }),
                case .toggle = option.kind
            else { return }
            control.onChange(optionID, .bool(!control.effectiveToggleValue(for: option)))
        case .reset(let optionID):
            guard control.options.contains(where: { $0.id == optionID }) else { return }
            control.onChange(optionID, nil)
        case .reasoningDefault(let kind):
            guard let action = control.reasoningDefault?.action, action.kind == kind else { return }
            action.perform()
        }
    }

    private func footerButton(_ title: String, key: String, icon: String, action: @escaping () -> Void) -> some View {
        PickerCardTextLink(title: title, icon: icon, focused: keyboardNavigation && focus == key, action: action)
    }

    private func chooseProvider(_ item: ChatModelPickerProvider) {
        guard item.isActive else {
            item.isLocal ? onExploreLocal() : onExploreCloud()
            return
        }
        browsedProviderID = item.id
        search = ""
    }

    @ViewBuilder private func providerIcon(_ provider: ChatModelPickerProvider) -> some View {
        if case .harness(let kind) = provider.kind {
            if kind == .claudeCode {
                Image("provider-logo-anthropic", bundle: .module).resizable().scaledToFit().frame(width: 16, height: 16)
            } else {
                Image(systemName: "terminal").frame(width: 16)
            }
        } else if provider.isLocal {
            Image(systemName: "desktopcomputer").frame(width: 16)
        } else if provider.isOsaurusCloud {
            Image("osaurus-logo", bundle: .module).resizable().renderingMode(.template).scaledToFit().frame(width: 16, height: 16)
        } else {
            let name = provider.title.lowercased()
            if name.contains("openai") || name.contains("chatgpt") {
                Image("provider-logo-openai", bundle: .module).resizable().scaledToFit().frame(width: 16, height: 16)
            } else if name.contains("claude") || name.contains("anthropic") {
                Image("provider-logo-anthropic", bundle: .module).resizable().scaledToFit().frame(width: 16, height: 16)
            } else {
                Image(systemName: "network").frame(width: 16)
            }
        }
    }

    private var focusColumns: [[String]] {
        if optionsOnly { return [currentOptions?.focusKeys ?? []] }
        var modelKeys = harnessOptions.map(\.id) + models.flatMap { model in
            provider?.isOsaurusCloud == true
                ? ["model:\(model.id)", "favorite:\(model.id)"] : ["model:\(model.id)"]
        }
        if provider?.isLocal == true || provider?.isOsaurusCloud == true { modelKeys.append("more") }
        var columns = [providers.map { "provider:\($0.id)" }, modelKeys]
        if optionsAreRevealed, let currentOptions {
            columns.append(currentOptions.focusKeys)
        }
        return columns
    }

    private func moveFocus(_ direction: MoveCommandDirection) {
        guard focus != "search" else { return }
        let columns = focusColumns
        let column = columns.firstIndex { $0.contains(focus ?? "") } ?? 0
        let row = columns[column].firstIndex(of: focus ?? "") ?? 0
        let logicalDirection: MoveCommandDirection
        if layoutDirection == .rightToLeft && direction == .left { logicalDirection = .right }
        else if layoutDirection == .rightToLeft && direction == .right { logicalDirection = .left }
        else { logicalDirection = direction }
        switch logicalDirection {
        case .up: if !columns[column].isEmpty { focus = columns[column][max(0, row - 1)] }
        case .down: if !columns[column].isEmpty { focus = columns[column][min(columns[column].count - 1, row + 1)] }
        case .left: focus = columns[max(0, column - 1)].first
        case .right: focus = columns[min(columns.count - 1, column + 1)].first
        default: break
        }
    }
}

/// A native button supplies activation and accessibility; focus and hover use
/// the same row shape, with a neutral keyboard underline distinct from selection.
private struct ChatPickerRow<Icon: View>: View {
    let title: String
    let selected: Bool
    var muted = false
    var explore = false
    var focused = false
    @ViewBuilder let icon: () -> Icon
    var tag: ChatPickerOptionsSnapshot.Tag? = nil
    var trailingSymbol: String? = nil
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovered = false

    private var subduedTextColor: Color { theme.isDark ? theme.tertiaryText : theme.secondaryText }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon().accessibilityHidden(true)
                Text(title)
                    .font(theme.font(size: CGFloat(theme.smallBodySize)))
                    .foregroundStyle(muted && !hovered && !focused ? subduedTextColor : theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if let tag {
                    Text(tag.label)
                        .font(theme.font(size: 10, weight: .medium))
                        .foregroundStyle(tag.outlined ? theme.tertiaryText : theme.accentColor)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .overlay(Capsule().stroke(tag.outlined ? theme.tertiaryText : theme.accentColor, lineWidth: 1))
                        .accessibilityHidden(true)
                }
                if explore && (hovered || focused) {
                    Text("Explore", bundle: .module)
                        .font(theme.font(size: 11))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(theme.primaryBackground, in: Capsule())
                } else if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .medium))
                        .accessibilityHidden(true)
                } else if let trailingSymbol {
                    Image(systemName: trailingSymbol).font(.system(size: 11)).accessibilityHidden(true)
                }
            }
            .foregroundStyle(muted && !hovered && !focused ? theme.tertiaryText : theme.primaryText)
            .pickerCardRowChrome(highlighted: selected || hovered || focused)
            .overlay {
                if focused {
                    VStack {
                        Spacer()
                        Rectangle().fill(theme.secondaryText).frame(height: 1).padding(.horizontal, 12)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityValue([selected ? L("Selected") : nil, tag?.label].compactMap { $0 }.joined(separator: ", "))
        .help(title)
    }
}

/// Intel: keyboard driver for picker cards on Ventura. Swallows arrows and
/// Return in the hosting window (the card's panel) unless a text field is
/// editing; Escape stays with `AnchoredCardPresenter`.
struct PickerCardKeyMonitor: NSViewRepresentable {
    enum Key { case up, down, left, right, `return` }
    /// Returns true when the key was handled (the event is swallowed).
    let onKey: (Key) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onKey = onKey
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.onKey = onKey
    }

    final class MonitorView: NSView {
        var onKey: ((Key) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                    !(window.firstResponder is NSText),
                    event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                    let onKey = self.onKey, let key = Self.key(for: event.keyCode)
                else { return event }
                return onKey(key) ? nil : event
            }
        }

        static func key(for keyCode: UInt16) -> Key? {
            switch keyCode {
            case 126: return .up
            case 125: return .down
            case 123: return .left
            case 124: return .right
            case 36, 76: return .return
            default: return nil
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
