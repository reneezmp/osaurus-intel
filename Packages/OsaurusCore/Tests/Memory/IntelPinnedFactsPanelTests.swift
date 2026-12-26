//
//  IntelPinnedFactsPanelTests.swift
//  osaurus
//
//  A deleted pinned fact must leave the list. The one-argument `onChange`
//  (macOS 13) can filter the facts from before the change. Not reproduced on
//  the build Mac's macOS, where the previous code passes this too.
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct IntelPinnedFactsPanelTests {
    private final class Model: ObservableObject {
        @Published var facts: [PinnedFact] = []
    }

    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            PinnedFactsPanel(facts: model.facts, onDelete: { _ in }).frame(width: 400).fixedSize()
        }
    }

    private func fact(_ id: String) -> PinnedFact {
        PinnedFact(id: id, agentId: "a", content: "Fact \(id)", salience: 0.5)
    }

    private func height(_ view: NSView) async -> CGFloat {
        for _ in 0 ..< 20 {
            view.window?.layoutIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return view.fittingSize.height
    }

    @Test func aDeletedFactLeavesTheList() async {
        _ = NSApplication.shared
        let model = Model()
        model.facts = [fact("1"), fact("2"), fact("3")]
        let view = NSHostingView(rootView: Host(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 500), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        let three = await height(view)
        model.facts.remove(at: 1)
        let two = await height(view)
        model.facts.append(fact("4"))
        let threeAgain = await height(view)
        #expect(two < three)
        #expect(threeAgain == three)
    }
}
