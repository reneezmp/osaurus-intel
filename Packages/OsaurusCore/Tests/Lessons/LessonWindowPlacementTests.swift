//
//  LessonWindowPlacementTests.swift
//  osaurusTests
//
//  The Lessons window sits beside the chat, but never over the control a
//  step points at (Rosy build 92: it covered Create Schedule and its ring).
//

import AppKit
import Testing

@testable import OsaurusCore

@MainActor
struct LessonWindowPlacementTests {
    private let screen = NSRect(x: 0, y: 0, width: 1600, height: 900)
    private let size = NSSize(width: 460, height: 640)

    private func frame(_ origin: NSPoint) -> NSRect { NSRect(origin: origin, size: size) }

    @Test func besideTheChatWhenNothingIsHighlighted() {
        let chat = NSRect(x: 100, y: 100, width: 800, height: 700)
        let origin = LessonsWindow.origin(size: size, besides: chat, in: screen, avoiding: nil)
        #expect(origin.x == chat.maxX + 12)
        #expect(origin.y == chat.maxY - size.height)
    }

    @Test func leavesAClearTargetAlone() {
        let chat = NSRect(x: 100, y: 100, width: 800, height: 700)
        let target = NSRect(x: 300, y: 300, width: 100, height: 30)
        let plain = LessonsWindow.origin(size: size, besides: chat, in: screen, avoiding: nil)
        #expect(LessonsWindow.origin(size: size, besides: chat, in: screen, avoiding: target) == plain)
    }

    @Test func movesToTheOtherSideWhenTheTargetIsUnderIt() {
        // Chat flush right: the preferred spot is the leading side, over a target there.
        let chat = NSRect(x: 900, y: 100, width: 700, height: 700)
        let plain = LessonsWindow.origin(size: size, besides: chat, in: screen, avoiding: nil)
        let target = NSRect(x: plain.x + 50, y: plain.y + 200, width: 120, height: 30)
        #expect(frame(plain).intersects(target))
        let moved = LessonsWindow.origin(size: size, besides: chat, in: screen, avoiding: target)
        #expect(!frame(moved).intersects(target.insetBy(dx: -12, dy: -12)))
        #expect(screen.contains(frame(moved)))
    }

    @Test func slidesAboveOrBelowWhenEverySideCoversIt() {
        // A full-width chat window: no free side, the target spans the middle.
        let chat = NSRect(x: 0, y: 0, width: 1600, height: 900)
        let target = NSRect(x: 0, y: 700, width: 1600, height: 40)
        let moved = LessonsWindow.origin(size: NSSize(width: 460, height: 300), besides: chat, in: screen, avoiding: target)
        let placed = NSRect(origin: moved, size: NSSize(width: 460, height: 300))
        #expect(!placed.intersects(target.insetBy(dx: -12, dy: -12)))
        #expect(screen.contains(placed))
    }

    @Test func theCoachAsksTheWindowToKeepClear() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let coach = try String(
            contentsOf: root.appendingPathComponent("Views/Lessons/LessonCoach.swift"), encoding: .utf8)
        #expect(coach.contains("LessonsWindow.shared.keepClear("))
        #expect(coach.contains("LessonsWindow.shared.targetReleased()"))
    }
}
