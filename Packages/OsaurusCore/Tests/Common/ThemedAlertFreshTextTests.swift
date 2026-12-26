//
//  ThemedAlertFreshTextTests.swift
//  osaurus
//
//  Rosy build 100, DH3: "Don't ask again for this folder…" opened a dialog
//  titled "Always Allow "shell_run"?". The presenter observed `isPresented`
//  with the one-argument `onChange`, whose closure belongs to the body from
//  before the click, so it showed the text of the previous state.
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ThemedAlertFreshTextTests {
    private final class Model: ObservableObject {
        @Published var choice: String?
        var confirmed: [String] = []
    }

    private struct Probe: View {
        @ObservedObject var model: Model
        let scope: ThemedAlertScope
        var body: some View {
            let choice = model.choice
            Color.clear
                .themedAlert(
                    choice.map { "Title \($0)" } ?? "Default title",
                    isPresented: Binding(get: { model.choice != nil }, set: { if !$0 { model.choice = nil } }),
                    message: choice.map { "Message \($0)" } ?? "Default message",
                    primaryButton: .primary(choice.map { "Button \($0)" } ?? "Default button") {
                        model.confirmed.append(choice ?? "default")
                    },
                    secondaryButton: .cancel("Cancel")
                )
                .themedAlertScope(scope)
        }
    }

    private func wait(_ window: NSWindow, until done: () -> Bool) async {
        for _ in 0 ..< 100 where !done() {
            window.layoutIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @Test func theAlertShowsTheChoiceJustMade() async throws {
        _ = NSApplication.shared
        let model = Model()
        let scope = ThemedAlertScope.toolPermission(UUID())
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 200), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Probe(model: model, scope: scope))
        defer {
            window.contentView = nil
            window.close()
        }
        await wait(window) { false }

        for choice in ["folder", "agent"] {
            model.choice = choice
            await wait(window) { ThemedAlertCenter.shared.active(for: scope) != nil }
            let alert = try #require(ThemedAlertCenter.shared.active(for: scope))
            #expect(alert.title == "Title \(choice)")
            #expect(alert.message == "Message \(choice)")
            #expect(alert.buttons.last?.title == "Button \(choice)")
            alert.buttons.last?.action()
            #expect(model.confirmed.last == choice)
            model.choice = nil
            await wait(window) { ThemedAlertCenter.shared.active(for: scope) == nil }
            #expect(ThemedAlertCenter.shared.active(for: scope) == nil)
        }
    }
}
