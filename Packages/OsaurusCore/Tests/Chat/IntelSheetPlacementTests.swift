//
//  IntelSheetPlacementTests.swift
//  osaurusTests
//
//  Sheets can be dragged (the window behind moves with them) and a sheet
//  that opens partly off screen is shifted into view (Rosy, 2026-11-28).
//

import AppKit
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct IntelSheetPlacementTests {
    private static let screen = NSRect(x: 0, y: 0, width: 1280, height: 775)

    @Test func aSheetFullyOnScreenStaysPut() {
        let sheet = NSRect(x: 200, y: 100, width: 600, height: 400)
        #expect(IntelSheetPlacement.shiftToShow(sheet, in: Self.screen) == .zero)
    }

    @Test func aCutOffSheetMovesOnlyAsFarAsNeeded() {
        let left = NSRect(x: -150, y: -40, width: 600, height: 400)
        #expect(IntelSheetPlacement.shiftToShow(left, in: Self.screen) == CGSize(width: 150, height: 40))
        let right = NSRect(x: 900, y: 500, width: 600, height: 400)
        #expect(IntelSheetPlacement.shiftToShow(right, in: Self.screen) == CGSize(width: -220, height: -125))
    }

    @Test func anOversizedSheetKeepsItsTopInView() {
        let sheet = NSRect(x: 0, y: -50, width: 1400, height: 900)
        let shift = IntelSheetPlacement.shiftToShow(sheet, in: Self.screen)
        #expect(sheet.maxY + shift.height == Self.screen.maxY)
        #expect(sheet.midX + shift.width == Self.screen.midX)
    }

    @Test func onlyTheTopOfASheetDrags() {
        #expect(IntelSheetPlacement.isInDragBand(NSPoint(x: 10, y: 399), sheetHeight: 400))
        #expect(IntelSheetPlacement.isInDragBand(NSPoint(x: 10, y: 340), sheetHeight: 400))
        #expect(!IntelSheetPlacement.isInDragBand(NSPoint(x: 10, y: 300), sheetHeight: 400))
    }

    @Test func draggingKeepsTheSheetTopReachable() {
        // A 600x400 sheet sitting at (100, 50) inside its window.
        let inRoot = NSRect(x: 100, y: 50, width: 600, height: 400)
        let up = IntelSheetPlacement.reachableOrigin(
            NSPoint(x: 0, y: 5000), sheetInRoot: inRoot, in: Self.screen)
        #expect(up.y + inRoot.maxY == Self.screen.maxY)
        let far = IntelSheetPlacement.reachableOrigin(
            NSPoint(x: -5000, y: -5000), sheetInRoot: inRoot, in: Self.screen)
        #expect(far.x + inRoot.maxX == Self.screen.minX + IntelSheetPlacement.minimumVisibleWidth)
        #expect(far.y + inRoot.maxY == Self.screen.minY + IntelSheetPlacement.dragBandHeight)
    }

    private func window(_ frame: NSRect) -> NSWindow {
        let window = NSWindow(
            contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        return window
    }

    /// An attached sheet over an invisible window.
    private func withSheet(_ body: (_ parent: NSWindow, _ sheet: NSWindow) async throws -> Void) async rethrows {
        _ = NSApplication.shared
        let parent = window(NSRect(x: 120, y: 120, width: 700, height: 500))
        let sheet = window(NSRect(x: 0, y: 0, width: 400, height: 300))
        parent.orderFront(nil)
        parent.beginSheet(sheet) { _ in }
        defer {
            parent.endSheet(sheet)
            parent.close()
        }
        for _ in 0 ..< 100 where sheet.sheetParent == nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        try await body(parent, sheet)
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
    }

    @Test func draggingTheSheetTopMovesTheWindowBehindIt() async throws {
        try await withSheet { parent, sheet in
            let placement = IntelSheetPlacement()
            var mouse = NSPoint(x: 400, y: 400)
            placement.mouseLocation = { mouse }
            let top = NSPoint(x: 200, y: sheet.frame.height - 10)
            let before = parent.frame.origin
            let sheetBefore = sheet.frame.origin

            let down = try event(.leftMouseDown, at: top, in: sheet)
            #expect(placement.handle(down) === down)
            // A twitch is still a click.
            mouse.x += 2
            let twitch = try event(.leftMouseDragged, at: top, in: sheet)
            #expect(placement.handle(twitch) === twitch)
            #expect(parent.frame.origin == before)

            mouse = NSPoint(x: 440, y: 380)
            let cancel = placement.handle(try event(.leftMouseDragged, at: top, in: sheet))
            #expect(cancel?.type == .leftMouseUp)
            #expect(parent.frame.origin == NSPoint(x: before.x + 40, y: before.y - 20))
            #expect(sheet.frame.origin == NSPoint(x: sheetBefore.x + 40, y: sheetBefore.y - 20))
            #expect(placement.handle(try event(.leftMouseUp, at: top, in: sheet)) == nil)
        }
    }

    @Test func pressesElsewhereAreLeftAlone() async throws {
        try await withSheet { parent, sheet in
            let placement = IntelSheetPlacement()
            var mouse = NSPoint(x: 400, y: 400)
            placement.mouseLocation = { mouse }
            let before = parent.frame.origin
            for (point, target) in [
                (NSPoint(x: 200, y: 40), sheet),  // below the band
                (NSPoint(x: 200, y: parent.frame.height - 10), parent),  // not a sheet
            ] {
                _ = placement.handle(try event(.leftMouseDown, at: point, in: target))
                mouse.x += 60
                let dragged = try event(.leftMouseDragged, at: point, in: target)
                #expect(placement.handle(dragged) === dragged)
            }
            #expect(parent.frame.origin == before)
        }
    }

    @Test func aCutOffSheetShiftsTheWindowBehindIt() async throws {
        try await withSheet { parent, sheet in
            // Pretend the screen ends just inside the sheet's left edge.
            var visible = NSRect(x: sheet.frame.minX + 100, y: 0, width: 2000, height: 2000)
            let before = parent.frame.origin
            IntelSheetPlacement().bringIntoView(sheet, visibleFrame: visible)
            #expect(parent.frame.origin == NSPoint(x: before.x + 100, y: before.y))
            #expect(sheet.frame.minX == visible.minX)
            visible.origin.x -= 50
            IntelSheetPlacement().bringIntoView(sheet, visibleFrame: visible)
            #expect(parent.frame.origin.x == before.x + 100)
        }
    }
}
