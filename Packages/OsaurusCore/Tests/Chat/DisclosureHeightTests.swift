//
//  DisclosureHeightTests.swift
//  osaurusTests
//
//  Steps open and close over a few frames instead of popping (upstream
//  #3411), and at once with Reduce Motion.
//

import AppKit
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct DisclosureHeightTests {
    /// A thinking step in a window on screen, and every height it reported.
    @MainActor
    private final class Step {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered,
            defer: false)
        let view = NativeThinkingView()
        private(set) var heights: [CGFloat] = []

        init() {
            window.isReleasedWhenClosed = false
            window.contentView!.addSubview(view)
            view.widthAnchor.constraint(equalToConstant: 560).isActive = true
            view.topAnchor.constraint(equalTo: window.contentView!.topAnchor).isActive = true
            view.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor).isActive = true
            window.orderFront(nil)
            configure(expanded: false)
            heights = []
        }

        func configure(expanded: Bool, block: String = "a") {
            view.configure(
                thinking: Array(repeating: "One line of reasoning.", count: 12).joined(separator: "\n\n"),
                thinkingLength: nil, width: 560, isStreaming: false, isExpanded: expanded, theme: DarkTheme(),
                blockId: block, onToggle: {},
                onHeightChanged: { [weak self] in
                    guard let self else { return }
                    self.heights.append(self.view.displayedHeight())
                })
        }

        var closedHeight: CGFloat { ActivityRowMetrics(DarkTheme()).height }
        func settle() async { try? await Task.sleep(nanoseconds: 500_000_000) }
    }

    private func with(reduceMotion: Bool, _ body: () async throws -> Void) async rethrows {
        ChatFrameAnimator.reduceMotionOverride = reduceMotion
        defer { ChatFrameAnimator.reduceMotionOverride = nil }
        try await body()
    }

    @Test func aStepOpensAndClosesInSmallMoves() async {
        await with(reduceMotion: false) {
            let step = Step()
            defer { step.window.close() }
            step.configure(expanded: true)
            #expect(step.view.displayedHeight() == step.closedHeight)
            await step.settle()
            let open = step.view.measuredHeight()
            #expect(open > step.closedHeight + 100)
            #expect(step.view.displayedHeight() == open)
            #expect(step.heights.count > 4)
            #expect(step.heights == step.heights.sorted())
            #expect(step.view.layer?.masksToBounds == false)

            step.configure(expanded: false)
            #expect(step.view.displayedHeight() == open)
            await step.settle()
            #expect(step.view.displayedHeight() == step.closedHeight)
        }
    }

    @Test func openingAgainWhileClosingEndsOpen() async {
        await with(reduceMotion: false) {
            let step = Step()
            defer { step.window.close() }
            step.configure(expanded: true)
            await step.settle()
            step.configure(expanded: false)
            try? await Task.sleep(nanoseconds: 100_000_000)
            step.configure(expanded: true)
            await step.settle()
            #expect(step.view.displayedHeight() == step.view.measuredHeight())
            #expect(step.view.displayedHeight() > step.closedHeight + 100)
        }
    }

    /// Rosy runs with Reduce Motion.
    @Test func reduceMotionOpensAtOnce() async {
        await with(reduceMotion: true) {
            let step = Step()
            defer { step.window.close() }
            step.configure(expanded: true)
            #expect(step.view.displayedHeight() > step.closedHeight + 100)
            #expect(step.view.displayedHeight() == step.view.measuredHeight())
            step.configure(expanded: false)
            #expect(step.view.displayedHeight() == step.closedHeight)
        }
    }

    /// A row the table hands to another message shows that message at once.
    @Test func anotherMessageInTheSameViewDoesNotAnimate() async {
        await with(reduceMotion: false) {
            let step = Step()
            defer { step.window.close() }
            step.configure(expanded: true, block: "b")
            #expect(step.view.displayedHeight() == step.view.measuredHeight())
            #expect(step.view.displayedHeight() > step.closedHeight + 100)
        }
    }

    @Test func aChangedFileOpensAndClosesInSmallMoves() async {
        await with(reduceMotion: false) {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NativeFileDiffView()
            window.contentView!.addSubview(view)
            window.orderFront(nil)
            let lines = (0 ..< 20).map { FileDiff.Line(kind: .added, text: "line \($0)") }
            let diff = FileDiff(path: "a.txt", language: nil, lines: lines, addedCount: 20, removedCount: 0, isPreview: false,
                truncated: false, rawDiff: "")
            var heights: [CGFloat] = []
            view.configure(diff: diff, collapsed: true, width: 560, theme: DarkTheme())
            view.onHeightChanged = { heights.append(view.displayedHeight(cardWidth: 560)) }
            let closed = view.displayedHeight(cardWidth: 560)
            view.configure(diff: diff, collapsed: false, width: 560, theme: DarkTheme())
            try? await Task.sleep(nanoseconds: 500_000_000)
            #expect(heights.count > 4 && heights == heights.sorted())
            #expect(view.displayedHeight(cardWidth: 560) > closed + 100)
            view.configure(diff: diff, collapsed: true, width: 560, theme: DarkTheme())
            try? await Task.sleep(nanoseconds: 500_000_000)
            #expect(view.displayedHeight(cardWidth: 560) == closed)
        }
    }
}
