//
//  ReasoningStickyDefaultsTests.swift
//  osaurusTests
//
//  Upstream #3707 on Intel: a chosen effort fully replaces a saved model
//  reasoning default (no stale "Thinking Off" beside High), the picker's
//  "Make default" step, and agent reasoning translation across models.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ReasoningStickyDefaultsTests {
    private typealias Choices = AgentGenerationReasoningChoices

    private static func efforts(_ ids: [String]) -> [Choices.Effort] {
        ids.map { .init(id: $0, label: $0) }
    }

    // MARK: Shadowing

    @Test("a higher-layer effort drops the saved model Thinking, keeps other options")
    func effortShadowsSavedThinking() {
        let stored: [String: ModelOptionValue] = ["disableThinking": .bool(true), "customFlag": .string("kept")]
        let shadowed = ChatTurnGenerationControls.modelOptions(
            stored, shadowedBy: AgentGenerationSettings(reasoningEffort: "high"))
        #expect(shadowed == ["customFlag": .string("kept")])
        let controls = ChatTurnGenerationControls.capture(
            activeModelOptions: shadowed, agentSettings: AgentGenerationSettings(reasoningEffort: "high"))
        #expect(controls.enableThinking == nil)
        #expect(controls.reasoningEffort == "high")
    }

    @Test("without a reasoning choice the saved model default stays")
    func noChoiceKeepsDefault() {
        let stored: [String: ModelOptionValue] = ["disableThinking": .bool(true)]
        #expect(ChatTurnGenerationControls.modelOptions(stored, shadowedBy: nil) == stored)
        #expect(
            ChatTurnGenerationControls.modelOptions(stored, shadowedBy: AgentGenerationSettings(topK: 5)) == stored)
        #expect(
            ChatTurnGenerationControls.modelOptions(stored, shadowedBy: nil, overrides: ChatTurnOverrides(reasoningEffort: "low"))
                .isEmpty)
    }

    // MARK: Save target

    @Test("the default goes to the agent only when it saves its own reasoning")
    func saveTarget() {
        let id = UUID()
        #expect(ChatReasoningDefault.target(agentId: id, savedAgentSettings: nil) == .model)
        #expect(ChatReasoningDefault.target(agentId: id, savedAgentSettings: .init(topK: 3)) == .model)
        #expect(ChatReasoningDefault.target(agentId: id, savedAgentSettings: .init(reasoningEffort: "low")) == .agent(id))
        #expect(ChatReasoningDefault.hasModelDefault(["reasoningEffort": .string("low")]))
        #expect(!ChatReasoningDefault.hasModelDefault(["other": .bool(true)]))
    }

    // MARK: Translation

    @Test("effort none becomes the new model's own Off spelling")
    func noneToInstruct() {
        let rail = Choices(efforts: Self.efforts(["instruct", "low", "high"]), supportsThinking: false)
        let result = rail.translate(.init(reasoningEffort: "none"))
        #expect(result.settings == .init(reasoningEffort: "instruct"))
        #expect(result.clearedLabels.isEmpty)
        #expect(rail.reasoningIssue(settings: result.settings) == nil)
        let off = rail.translate(.init(enableThinking: false))
        #expect(off.settings == .init(reasoningEffort: "instruct"))
    }

    @Test("an Off effort prefers the new model's Thinking switch")
    func offToSwitch() {
        let switchOnly = Choices(efforts: [], supportsThinking: true)
        let result = switchOnly.translate(.init(reasoningEffort: "instruct"))
        #expect(result.settings == .init(enableThinking: false))
        #expect(result.clearedLabels.isEmpty)
    }

    @Test("exact matches stay, other values are cleared without snapping")
    func exactOrCleared() {
        let rail = Choices(efforts: Self.efforts(["low", "medium", "high"]), supportsThinking: false)
        let saved = AgentGenerationSettings(topK: 20, reasoningEffort: "high")
        #expect(!rail.translate(saved).isChanged)
        let cleared = rail.translate(.init(topK: 20, reasoningEffort: "xhigh"))
        #expect(cleared.settings == .init(topK: 20))
        #expect(cleared.clearedLabels.count == 1)
        #expect(cleared.clearedNotice(agentName: "A", modelName: "M") != nil)
        let thinking = rail.translate(.init(enableThinking: true))
        #expect(thinking.settings == .init())
        #expect(thinking.clearedLabels.count == 1)
    }

    @Test("a cleared low effort is named Low, as the setting is labelled")
    func clearedLowIsNamedLow() {
        let rail = Choices(efforts: Self.efforts(["medium", "high"]), supportsThinking: false)
        let cleared = rail.translate(.init(reasoningEffort: "low"))
        #expect(cleared.clearedLabels == [L("Low")])
        let notice = cleared.clearedNotice(agentName: "A", modelName: "M")
        #expect(notice?.message.contains("Light") == false)
    }

    // MARK: Family ids

    @Test("the DeepSeek V4.1 family accepts the hyphenated id")
    func dsv41Hyphen() {
        #expect(ModelFamilyNames.isDSV41Family("deepseek-v4-1-flash-1017"))
        #expect(ModelFamilyNames.isDSV41Family("DeepSeek-V4.1-Flash"))
        #expect(!ModelFamilyNames.isDSV41Family("DeepSeek-V4-Flash-0731"))
        #expect(!ModelFamilyNames.isDSV41Family("deepseek-v4-flash-1017"))
    }

    // MARK: Picker presentation

    private func effortControl(_ reasoning: ModelPickerReasoningDefault?) -> ModelPickerOptionsControl {
        let option = ModelOptionDefinition(
            id: "reasoningEffort", label: "Reasoning Effort",
            kind: .segmented([.init(id: "low", label: "Low"), .init(id: "high", label: "High")]))
        return ModelPickerOptionsControl(
            options: [option], values: [:], defaults: ["reasoningEffort": .string("low")],
            onChange: { _, _ in }, reasoningDefault: reasoning)
    }

    @Test("the picker tags the inherited row and offers one footer action")
    func pickerFooterAndTags() throws {
        var performed = false
        var reasoning = ModelPickerReasoningDefault(inheritedFromAgent: false)
        reasoning.inheritedEffort = "low"
        reasoning.action = .init(kind: .save, summary: "**High** in this chat only", label: "Make default", help: "h") {
            performed = true
        }
        let snapshot = try #require(ChatPickerOptionsSnapshot.make(modelID: "m", control: effortControl(reasoning)))
        let rows = try #require(snapshot.sections.first?.rows)
        #expect(rows.first { $0.id == "option:reasoningEffort:low" }?.tag?.outlined == false)
        #expect(rows.first { $0.id == "option:reasoningEffort:high" }?.tag == nil)
        #expect(snapshot.sections.first?.reset == nil)
        let footer = try #require(snapshot.footer)
        #expect(footer.link.action == .reasoningDefault(.save))
        #expect(snapshot.focusKeys.contains(footer.link.id))
        reasoning.action?.perform()
        #expect(performed)
        let size = ChatModelPickerCard.modelOptionsSize(model: "m", optionsControl: effortControl(reasoning))
        let plain = ChatModelPickerCard.modelOptionsSize(model: "m", optionsControl: effortControl(nil))
        #expect(size.height > plain.height)
        let none = try #require(ChatPickerOptionsSnapshot.make(modelID: "m", control: effortControl(nil)))
        #expect(none.footer == nil)
    }

    @Test("option help moves behind an info icon and notice stays a footnote (#3678)")
    func pickerInfoAndNotice() throws {
        let effort = try #require(ChatPickerOptionsSnapshot.make(modelID: "m", control: effortControl(nil)))
        #expect(effort.sections.first?.info == ChatPickerOptionsSnapshot.effortInfo)
        #expect(effort.sections.first?.footnote == nil)
        let option = ModelOptionDefinition(
            id: "disableThinking", label: "Disable Thinking", kind: .toggle(default: true),
            help: "About it", notice: "Blocked here")
        let control = ModelPickerOptionsControl(options: [option], values: [:], defaults: [:], onChange: { _, _ in })
        let toggle = try #require(ChatPickerOptionsSnapshot.make(modelID: "m", control: control))
        #expect(toggle.sections.first?.info == "About it")
        #expect(toggle.sections.first?.footnote == "Blocked here")
    }
}
