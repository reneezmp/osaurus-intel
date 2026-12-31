//
//  ServerSettingsDraftTests.swift
//  OsaurusCoreTests
//
//  Unsaved Network & Access edits outlive the page, and leaving asks.
//

import AppKit
import Testing

@testable import OsaurusCore

@MainActor
@Suite("Server settings draft (Intel)", .serialized)
struct ServerSettingsDraftTests {
    private func isAsking(_ window: UUID) -> Bool { ThemedAlertCenter.shared.active(for: .chat(window)) != nil }

    @Test func untouchedSettingsFollowTheServer() {
        let server = ServerController()
        let draft = ServerSettingsDraft(server: server)
        draft.value.port = 4242
        #expect(draft.hasUnsavedChanges)
        server.configuration.exposeToNetwork = true
        #expect(draft.value.exposeToNetwork)
        #expect(draft.value.port == 4242)
        #expect(draft.unsavedTabs == [.connection])
        draft.discard()
        #expect(!draft.hasUnsavedChanges)
        #expect(draft.value == server.configuration)
    }

    @Test func nothingToSaveNothingToAsk() {
        let window = UUID()
        let draft = ServerSettingsDraft(server: ServerController())
        let asked = draft.askBeforeLeaving(windowId: window)
        #expect(!asked)
        #expect(!isAsking(window))
    }

    @Test func leavingOffersGoBackDiscardAndSave() throws {
        let window = UUID()
        let draft = ServerSettingsDraft(server: ServerController())
        draft.value.port = 4242
        var stayed = 0
        var left = 0
        let asked = draft.askBeforeLeaving(windowId: window, stay: { stayed += 1 }, then: { left += 1 })
        #expect(asked)
        let request = try #require(ThemedAlertCenter.shared.active(for: .chat(window)))
        let buttonCount = request.buttons.count
        #expect(buttonCount == 3)

        // Escape and a click outside are Go Back: the edits stay.
        let goBack = try #require(request.buttons.first { $0.role == .cancel })
        goBack.action()
        #expect(stayed == 1 && left == 0)
        #expect(draft.value.port == 4242)

        let discard = try #require(request.buttons.first { $0.role == .destructive })
        discard.action()
        #expect(left == 1)
        #expect(!draft.hasUnsavedChanges)
        request.onDismiss()
        #expect(!isAsking(window))
    }

    /// The red button asks the window's delegate. Intel's manager had no
    /// answer, so the window closed and the question never showed
    /// (found in the app, 2026-12-31).
    @Test func theRedButtonAsksIntelsWindowManager() {
        #expect(ChatWindowManager.shared.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:))))
        #expect(ChatWindowManager.shared.windowShouldClose(NSWindow()))
    }
}
