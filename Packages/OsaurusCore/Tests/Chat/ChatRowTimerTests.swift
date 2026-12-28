//
//  ChatRowTimerTests.swift
//  osaurus
//
//  A chat row's timers stop when the row is recycled or thrown away
//  (docs/RELEASE_BUILD_INTEL.md).
//

import AppKit
import Testing

@testable import OsaurusCore

@MainActor
struct ChatRowTimerTests {
    private func streaming(_ text: String, in view: NativeMarkdownView) {
        var prefix = ""
        for character in text {
            prefix.append(character)
            view.configure(
                text: prefix, width: 600, theme: LightTheme(), cacheKey: nil, isStreaming: true)
        }
    }

    private func strings(_ view: NSView) -> [String] {
        if let textView = view as? NSTextView { return [textView.string] }
        return view.subviews.flatMap(strings)
    }

    @Test func leavingTheWindowStopsTheTimerAndTheNextDeltaRestartsIt() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = NativeMarkdownView()
        window.contentView?.addSubview(view)
        streaming("Hello", in: view)
        #expect(view.isIdleTimerRunning)

        view.removeFromSuperview()
        #expect(!view.isIdleTimerRunning)

        window.contentView?.addSubview(view)
        view.configure(
            text: "Hello again", width: 600, theme: LightTheme(), cacheKey: nil, isStreaming: true)
        #expect(view.isIdleTimerRunning)
        view.removeFromSuperview()
    }

    // Upstream 1.0: recycledMarkdownViewRendersOnlyTheNewMessage.
    @Test func recycledMarkdownViewRendersOnlyTheNewMessage() {
        let view = NativeMarkdownView()
        streaming("Old reply that was streaming.\n\nSecond paragraph of the old reply.\n\nThird", in: view)
        view.resetForReuse()
        #expect(!view.isIdleTimerRunning)

        let second = "Old reply that was streaming.\n\nA different message reusing the cell."
        let fresh = NativeMarkdownView()
        for v in [view, fresh] {
            v.configure(text: second, width: 600, theme: LightTheme(), cacheKey: nil, isStreaming: true)
        }
        #expect(strings(view) == strings(fresh))
    }
}
