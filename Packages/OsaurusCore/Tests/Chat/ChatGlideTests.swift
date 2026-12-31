//
//  ChatGlideTests.swift
//  osaurusTests
//
//  Following a streaming reply down (#3962): a new line is glided to, a
//  reader who scrolled up stays put, and Reduce Motion jumps.
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ChatGlideTests {
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    private struct Thread {
        let window: NSWindow
        let scrollView: NSScrollView
        let document: NSView
        let anchor: ScrollAnchorManager

        @MainActor init() {
            anchor = ScrollAnchorManager()
            window = NSWindow(
                contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 200),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            document = Flipped(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
            scrollView.documentView = document
            window.contentView = scrollView
            window.orderFront(nil)
            anchor.attach(to: scrollView, tableView: NSTableView())
            anchor.scrollToBottom()
        }

        @MainActor var originY: CGFloat { scrollView.contentView.bounds.origin.y }

        /// The document stands in for the table, whose own growth the manager
        /// watches, so report it.
        @MainActor func grow(_ points: CGFloat) {
            document.setFrameSize(NSSize(width: 300, height: document.frame.height + points))
            anchor.followAppendedRows()
        }

        @MainActor func run(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
    }

    private func withMotion(reduced: Bool, _ body: () -> Void) {
        ChatFrameAnimator.reduceMotionOverride = reduced
        defer { ChatFrameAnimator.reduceMotionOverride = nil }
        body()
    }

    @Test func aNewLineIsGlidedToAndTheReaderStaysPinned() {
        withMotion(reduced: false) {
            let t = Thread()
            defer { t.window.close() }
            t.anchor.easesFollowing = true
            t.grow(100)
            #expect(t.anchor.isGliding)
            #expect(t.originY < 500, "not there yet")
            t.anchor.checkPinnedState()
            #expect(t.anchor.isPinnedToBottom, "further than the threshold, but on the way")
            t.run(0.8)
            #expect(abs(t.originY - 500) <= 1)
            #expect(!t.anchor.isGliding)
            #expect(t.anchor.isPinnedToBottom)
        }
    }

    @Test func aReaderWhoScrollsUpIsNotPulledBack() {
        withMotion(reduced: false) {
            let t = Thread()
            defer { t.window.close() }
            t.anchor.easesFollowing = true
            t.grow(100)
            t.anchor.userWillScroll()
            t.scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: 100))
            #expect(!t.anchor.isGliding)
            #expect(!t.anchor.isPinnedToBottom)
            t.run(0.3)
            #expect(t.originY == 100)
        }
    }

    @Test func reduceMotionAndFinishedThreadsJump() {
        for (reduced, eases) in [(true, true), (false, false)] {
            withMotion(reduced: reduced) {
                let t = Thread()
                defer { t.window.close() }
                t.anchor.easesFollowing = eases
                t.grow(100)
                #expect(!t.anchor.isGliding)
                #expect(abs(t.originY - 500) <= 1)
            }
        }
    }

    @Test func aBigJumpIsNotGlided() {
        withMotion(reduced: false) {
            let t = Thread()
            defer { t.window.close() }
            t.anchor.easesFollowing = true
            t.grow(ScrollAnchorManager.maxGlideDistance + 50)
            #expect(!t.anchor.isGliding)
        }
    }
}
