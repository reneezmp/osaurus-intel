//
//  AgentLockedComposerOptionsTests.swift
//  OsaurusCoreTests
//
//  Upstream #3753 on Intel: an agent locked to its model keeps that model's
//  options (reasoning effort, Thinking) adjustable from the composer, while the
//  model itself stays out of reach. The options-only card lists no providers
//  or models and its selection is a constant.
//

import Foundation
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct AgentLockedComposerOptionsTests {
    private let model = "fixture-org/locked-fixture-model"
    private var key: String { ChatModelControls.key(for: model) }

    private func effortControl() -> ModelPickerOptionsControl {
        let effort = ModelOptionDefinition(
            id: "reasoningEffort", label: "Reasoning Effort",
            kind: .segmented([.init(id: "low", label: "Low"), .init(id: "high", label: "High")]))
        return ModelPickerOptionsControl(
            options: [effort], values: ["reasoningEffort": .string("high")],
            defaults: ["reasoningEffort": .string("low")], onChange: { _, _ in })
    }

    @Test("an effort from the composer reaches the chat's controls, reset inherits again")
    func effortFromComposerReachesChatControls() throws {
        let session = ChatSession()
        let updated = try #require(
            FloatingInputCard.updatedModelControls(session.modelControls, model: model) {
                $0.chooseReasoningEffort("high")
            })
        session.updateModelControls(updated)
        #expect(session.modelControls[key] == ChatModelControls(reasoningEffort: "high"))
        #expect(session.effectiveGenerationSettings(for: UUID(), model: model)?.reasoningEffort == "high")

        let reset = try #require(
            FloatingInputCard.updatedModelControls(session.modelControls, model: model) {
                $0.chooseReasoningEffort(nil)
            })
        #expect(reset[key] == nil)
    }

    @Test("a Thinking choice and an effort replace each other in the chat's controls")
    func thinkingAndEffortReplaceEachOther() throws {
        let thinking = try #require(
            FloatingInputCard.updatedModelControls([key: .init(reasoningEffort: "high")], model: model) {
                $0.chooseThinking(false)
            })
        #expect(thinking[key] == ChatModelControls(enableThinking: false))
        let effort = try #require(
            FloatingInputCard.updatedModelControls(thinking, model: model) { $0.chooseReasoningEffort("low") })
        #expect(effort[key] == ChatModelControls(reasoningEffort: "low"))
        // No model, no write.
        #expect(FloatingInputCard.updatedModelControls([:], model: nil) { $0.chooseThinking(true) } == nil)
    }

    @Test("the options card lists no models and cannot move the chat off its model")
    func optionsCardCannotChangeModel() {
        var card = ChatModelPickerCard.modelOptions(model: model, optionsControl: nil, onSizeChange: { _ in })
        #expect(card.optionsOnly)
        #expect(card.providers.isEmpty)
        card.selectedModel = "fixture-org/other-model"
        #expect(card.selectedModel == model)
    }

    @Test("the chip opens options only when the locked model can run and has options")
    func lockedChipInteractivity() {
        #expect(FloatingInputCard.lockedChipOffersModelOptions(isLockedModelUnavailable: false, hasOptions: true))
        #expect(!FloatingInputCard.lockedChipOffersModelOptions(isLockedModelUnavailable: true, hasOptions: true))
        #expect(!FloatingInputCard.lockedChipOffersModelOptions(isLockedModelUnavailable: false, hasOptions: false))
    }

    @Test("the options card shows the same option rows as the full picker")
    func optionsCardReusesPickerRows() throws {
        let control = effortControl()
        let snapshot = try #require(ChatPickerOptionsSnapshot.make(modelID: model, control: control))
        #expect(snapshot.sections.map(\.id) == ["reasoningEffort"])
        let size = ChatModelPickerCard.modelOptionsSize(model: model, optionsControl: control)
        #expect(size.width > 0 && size.height > 0)
        #expect(ChatModelPickerCard.modelOptionsSize(model: model, optionsControl: nil).height < size.height)
    }
}
