//
//  ModelPickerOptionsControl.swift
//  osaurus
//
//  Upstream's options-control state for the chat model picker's third column
//  (upstream keeps these types in `ModelPickerView.swift`; Intel's
//  `ModelPickerView` is its own Ventura rewrite, so they live here).
//
//  Intel: no catalog `ModelReasoningCapabilities` (Codex live catalog), so the
//  control carries only profile options; effort rows use the segment label as
//  their help text.
//

import Foundation

/// Semantic Thinking row state for the picker's options column. The stored
/// boolean (including inverted options like `disableThinking`) is resolved
/// by the owner, never in the view.
struct ModelPickerThinkingControl {
    /// Effective on/off state the row shows: the explicit persisted choice
    /// when present, otherwise the model's default.
    let isEnabled: Bool
    /// Whether an explicit persisted override exists.
    let isExplicit: Bool
    /// Persist a semantic enabled state; nil removes the override.
    let onSetEnabled: (Bool?) -> Void
    var supportsUnspecifiedDefault: Bool = false
}

/// The selected model's reasoning default as the chat picker shows it: what a
/// chat gets when it makes no choice of its own, and the one explicit step that
/// keeps the chat's choice for later chats or drops a saved model default.
/// Choosing a level in the picker only ever changes the conversation
/// (upstream #3707).
struct ModelPickerReasoningDefault {
    enum Kind: Equatable {
        /// Keep this conversation's choice as a default (the model's, or the
        /// agent's when the agent saves its own reasoning).
        case save
        /// Remove the saved model default so the bundle/provider default applies.
        case restore

        var icon: String { self == .save ? "pin" : "arrow.uturn.backward" }
    }

    struct Action {
        let kind: Kind
        /// The state beside the action, e.g. "**Medium** in this chat only";
        /// Markdown emphasis marks the choice.
        let summary: String
        let label: String
        /// What the action changes and for whom.
        let help: String
        let perform: () -> Void
    }

    /// Effort level / Thinking state a chat gets without its own choice.
    var inheritedEffort: String? = nil
    var inheritedThinking: Bool? = nil
    /// The inherited choice is the agent's own saved reasoning, not the model's.
    var inheritedFromAgent = false
    /// The model's own default, set only while a saved model default replaces it.
    var builtInEffort: String? = nil
    var builtInThinking: Bool? = nil
    var action: Action? = nil
}

/// Inline model-options state for the picker's selected model: the semantic
/// Thinking row plus every other option the model's profile exposes.
struct ModelPickerOptionsControl {
    /// Catalog-driven reasoning capabilities (Codex live catalog, official
    /// OpenAI contract, Gemini levels), upstream #1991. Supplies per-level
    /// descriptions; nil for profile-only models.
    var capabilities: ModelReasoningCapabilities? = nil
    var thinking: ModelPickerThinkingControl? = nil
    /// Non-thinking option definitions, in profile order.
    let options: [ModelOptionDefinition]
    /// Explicit persisted values. Missing keys mean "use the default".
    let values: [String: ModelOptionValue]
    /// Display-only defaults (profile defaults). Never sent.
    let defaults: [String: ModelOptionValue]
    /// Persist one option; nil removes the explicit override.
    let onChange: (String, ModelOptionValue?) -> Void
    /// Chat picker only: row tags and the lasting-default footer.
    var reasoningDefault: ModelPickerReasoningDefault? = nil

    var isEmpty: Bool { options.isEmpty && thinking == nil }

    /// Selected segment: explicit choice, then the display default, then the
    /// first segment.
    func effectiveSegmentId(for option: ModelOptionDefinition) -> String? {
        if let explicit = values[option.id]?.stringValue { return explicit }
        if let fallback = defaults[option.id]?.stringValue { return fallback }
        if case .segmented(let segments) = option.kind { return segments.first?.id }
        return nil
    }

    /// Toggle state: explicit choice, then the display default, then the
    /// definition's default.
    func effectiveToggleValue(for option: ModelOptionDefinition) -> Bool {
        if let explicit = values[option.id]?.boolValue { return explicit }
        if let fallback = defaults[option.id]?.boolValue { return fallback }
        if case .toggle(let defaultValue) = option.kind { return defaultValue }
        return false
    }
}
