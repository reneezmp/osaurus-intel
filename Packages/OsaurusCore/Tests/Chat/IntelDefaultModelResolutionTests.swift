//
//  IntelDefaultModelResolutionTests.swift
//  osaurusTests
//
//  Rosy build 93: a custom agent whose model is "Default (from global
//  settings)" started new chats on an Osaurus Cloud model although the global
//  default was on the user's own provider. These tests pin the resolution
//  order and the picker's behaviour when the default is present, loads late,
//  or is missing. Pure functions only: no store, keychain or ~/.osaurus access.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct IntelDefaultModelResolutionTests {

    private let cloud = UUID()
    private let own = UUID()
    private let globalDefault = "deepseek/deepseek-v4-flash"

    private func cloudItems() -> [ModelPickerItem] {
        [
            ModelPickerItem(
                id: "osaurus/abliterated-large-flash", displayName: "Abliterated Large Flash",
                source: .remote(providerName: "Osaurus Cloud", providerId: cloud)),
            ModelPickerItem(
                id: "osaurus/other", displayName: "Other",
                source: .remote(providerName: "Osaurus Cloud", providerId: cloud)),
        ]
    }

    private func ownItems() -> [ModelPickerItem] {
        [
            ModelPickerItem(
                id: globalDefault, displayName: "deepseek-v4-flash",
                source: .remote(providerName: "deepseek", providerId: own))
        ]
    }

    // MARK: AgentManager.resolveEffectiveModel

    @Test func agentWithoutModelUsesTheGlobalDefault() {
        let model = AgentManager.resolveEffectiveModel(
            agentModel: nil, globalDefault: globalDefault, legacyDefault: "legacy/old", builtIn: "deepseek-v4-pro")
        #expect(model == globalDefault)
    }

    @Test func agentModelOutranksTheGlobalDefault() {
        let model = AgentManager.resolveEffectiveModel(
            agentModel: "p/mine", globalDefault: globalDefault, legacyDefault: nil, builtIn: "deepseek-v4-pro")
        #expect(model == "p/mine")
    }

    @Test func blankValuesCountAsUnset() {
        let model = AgentManager.resolveEffectiveModel(
            agentModel: "  ", globalDefault: "\n", legacyDefault: "legacy/old", builtIn: "deepseek-v4-pro")
        #expect(model == "legacy/old")
        let last = AgentManager.resolveEffectiveModel(
            agentModel: nil, globalDefault: nil, legacyDefault: "", builtIn: "deepseek-v4-pro")
        #expect(last == "deepseek-v4-pro")
    }

    // MARK: Picker behaviour around the resolved default

    @Test func defaultPresentAtOpenIsSelected() {
        let items = cloudItems() + ownItems()
        let selected = ChatSession.modelAfterDiscovery(
            manual: nil, restored: nil, agentDefault: globalDefault, previous: nil, among: items)
        #expect(selected == globalDefault)
    }

    @Test func defaultLoadingLateReplacesTheTemporaryFallback() {
        // The chat opens while only Osaurus Cloud models are known.
        let early = cloudItems()
        let temporary = ChatSession.modelAfterDiscovery(
            manual: nil, restored: nil, agentDefault: globalDefault, previous: nil, among: early)
        #expect(temporary == early.firstChatCapable?.id)
        // The provider's models arrive: the fallback is not kept.
        let late = early + ownItems()
        let settled = ChatSession.modelAfterDiscovery(
            manual: nil, restored: nil, agentDefault: globalDefault, previous: temporary, among: late)
        #expect(settled == globalDefault)
    }

    @Test func lateDefaultDoesNotOverrideAManualPick() {
        let late = cloudItems() + ownItems()
        let selected = ChatSession.modelAfterDiscovery(
            manual: "osaurus/other", restored: nil, agentDefault: globalDefault,
            previous: "osaurus/abliterated-large-flash", among: late)
        #expect(selected == "osaurus/other")
    }

    @Test func missingDefaultFallsBackToTheFirstChatModelWithoutPersisting() {
        let items = cloudItems()
        let selected = ChatSession.modelAfterDiscovery(
            manual: nil, restored: nil, agentDefault: globalDefault, previous: nil, among: items)
        #expect(selected == items.firstChatCapable?.id)
        // Resolution is pure: the stored default text is untouched and still
        // resolves once the provider appears.
        #expect(ChatSession.resolvePickerModel(globalDefault, among: items) == nil)
        #expect(ChatSession.resolvePickerModel(globalDefault, among: items + ownItems()) == globalDefault)
    }

    @Test func bareGlobalDefaultResolvesToItsProviderRow() {
        #expect(ChatSession.resolvePickerModel("deepseek-v4-flash", among: cloudItems() + ownItems()) == globalDefault)
    }
}
