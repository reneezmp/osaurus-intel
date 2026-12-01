//
//  IntelSheetPlacement.swift
//  OsaurusCore — Intel fork
//
//  Sheets can be dragged, and never open cut off (Rosy, 2026-11-28).
//
//  AppKit keeps an attached sheet centred on its parent window and ignores
//  `setFrameOrigin` on the sheet itself; moving the parent carries the sheet
//  along. So dragging the top of a sheet moves the window behind it, and a
//  sheet that opens partly off screen shifts that window just far enough to
//  show it. One app-wide handler covers every sheet.
//

import AppKit

@MainActor
final class IntelSheetPlacement {
    static let shared = IntelSheetPlacement()

    /// Height of the strip at the top of a sheet that drags the window.
    nonisolated static let dragBandHeight: CGFloat = 64
    /// Pointer travel before a press becomes a drag; shorter ones stay clicks.
    nonisolated static let dragThreshold: CGFloat = 4
    /// How much of a dragged sheet always stays on screen, sideways.
    nonisolated static let minimumVisibleWidth: CGFloat = 80

    /// Test seam.
    var mouseLocation: () -> NSPoint = { NSEvent.mouseLocation }

    private struct Press {
        weak var sheet: NSWindow?
        weak var root: NSWindow?
        let mouse: NSPoint
        let origin: NSPoint
        var isDragging = false
    }

    private var press: Press?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { event in
            // Local monitors run on the main thread; `NSEvent` isn't Sendable.
            nonisolated(unsafe) let input = event
            nonisolated(unsafe) var output: NSEvent? = event
            MainActor.assumeIsolated { output = IntelSheetPlacement.shared.handle(input) }
            return output
        }
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) {
                note in
                guard let parent = note.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    IntelSheetPlacement.shared.showSheetWhenAttached(to: parent)
                }
            })
        observers.append(
            center.addObserver(forName: NSWindow.didResizeNotification, object: nil, queue: .main) {
                note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    guard window.sheetParent != nil, !window.inLiveResize else { return }
                    // After AppKit has re-centred the resized sheet.
                    DispatchQueue.main.async { IntelSheetPlacement.shared.bringIntoView(window) }
                }
            })
    }

    // MARK: - Opening

    private func showSheetWhenAttached(to parent: NSWindow) {
        // The notification precedes attachment; SwiftUI content may also
        // settle its size a moment later.
        for delay in [0.0, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak parent] in
                guard let sheet = parent?.attachedSheet else { return }
                self?.bringIntoView(sheet)
            }
        }
    }

    /// Moves the window behind `sheet` just enough to show a cut-off sheet.
    func bringIntoView(_ sheet: NSWindow, visibleFrame: NSRect? = nil) {
        guard Self.isMovableSheet(sheet), press?.isDragging != true else { return }
        let root = Self.rootWindow(of: sheet)
        guard root !== sheet, !root.styleMask.contains(.fullScreen),
            let visible = visibleFrame ?? (sheet.screen ?? root.screen ?? NSScreen.main)?.visibleFrame
        else { return }
        let shift = Self.shiftToShow(sheet.frame, in: visible)
        guard shift != .zero else { return }
        root.setFrameOrigin(NSPoint(x: root.frame.minX + shift.width, y: root.frame.minY + shift.height))
    }

    // MARK: - Dragging

    /// Returns the event to deliver, or nil when the drag consumes it.
    func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            press = nil
            guard let sheet = event.window, Self.isMovableSheet(sheet) else { return event }
            let root = Self.rootWindow(of: sheet)
            guard root !== sheet, !root.styleMask.contains(.fullScreen),
                Self.isInDragBand(event.locationInWindow, sheetHeight: sheet.frame.height),
                !Self.startsOnTextOrControl(event.locationInWindow, in: sheet)
            else { return event }
            press = Press(sheet: sheet, root: root, mouse: mouseLocation(), origin: root.frame.origin)
            return event

        case .leftMouseDragged:
            guard var current = press, let sheet = current.sheet, let root = current.root else { return event }
            let mouse = mouseLocation()
            let travel = CGSize(width: mouse.x - current.mouse.x, height: mouse.y - current.mouse.y)
            let startsNow = !current.isDragging
            if startsNow {
                guard hypot(travel.width, travel.height) >= Self.dragThreshold else { return event }
                current.isDragging = true
                press = current
            }
            let proposed = NSPoint(x: current.origin.x + travel.width, y: current.origin.y + travel.height)
            let visible = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? sheet.screen)?
                .visibleFrame
            // The sheet's offset inside its window stays fixed while dragging.
            let sheetInRoot = sheet.frame.offsetBy(dx: -root.frame.minX, dy: -root.frame.minY)
            root.setFrameOrigin(
                visible.map { Self.reachableOrigin(proposed, sheetInRoot: sheetInRoot, in: $0) } ?? proposed)
            // A release far outside cancels any button pressed in the header.
            return startsNow ? Self.cancellingMouseUp(for: event) : nil

        case .leftMouseUp:
            let consumed = press?.isDragging == true
            press = nil
            return consumed ? nil : event

        default:
            return event
        }
    }

    // MARK: - Rules

    static func isMovableSheet(_ window: NSWindow) -> Bool {
        window.sheetParent != nil && !(window is NSSavePanel)
    }

    static func rootWindow(of window: NSWindow) -> NSWindow {
        var current = window
        while let parent = current.sheetParent { current = parent }
        return current
    }

    nonisolated static func isInDragBand(_ point: NSPoint, sheetHeight: CGFloat) -> Bool {
        point.y >= sheetHeight - dragBandHeight && point.y <= sheetHeight
    }

    private static func startsOnTextOrControl(_ point: NSPoint, in window: NSWindow) -> Bool {
        var view = window.contentView?.superview?.hitTest(point) ?? window.contentView?.hitTest(point)
        while let current = view {
            if current is NSTextView || current is NSSlider || current is NSScroller { return true }
            if let field = current as? NSTextField, field.isEditable || field.isSelectable { return true }
            view = current.superview
        }
        return false
    }

    /// The smallest move that puts `sheet` inside `visible`. A sheet larger
    /// than the screen keeps its top in view and is centred sideways.
    nonisolated static func shiftToShow(_ sheet: NSRect, in visible: NSRect) -> CGSize {
        var shift = CGSize.zero
        if sheet.width > visible.width {
            shift.width = visible.midX - sheet.midX
        } else if sheet.minX < visible.minX {
            shift.width = visible.minX - sheet.minX
        } else if sheet.maxX > visible.maxX {
            shift.width = visible.maxX - sheet.maxX
        }
        if sheet.height > visible.height || sheet.maxY > visible.maxY {
            shift.height = visible.maxY - sheet.maxY
        } else if sheet.minY < visible.minY {
            shift.height = visible.minY - sheet.minY
        }
        return shift
    }

    /// Limits a dragged window so the sheet's drag band stays reachable.
    nonisolated static func reachableOrigin(
        _ proposed: NSPoint, sheetInRoot: NSRect, in visible: NSRect
    ) -> NSPoint {
        let minX = visible.minX + minimumVisibleWidth - sheetInRoot.maxX
        let maxX = visible.maxX - minimumVisibleWidth - sheetInRoot.minX
        let minY = visible.minY + dragBandHeight - sheetInRoot.maxY
        let maxY = visible.maxY - sheetInRoot.maxY
        return NSPoint(
            x: min(max(proposed.x, minX), maxX),
            y: min(max(proposed.y, minY), maxY))
    }

    private static func cancellingMouseUp(for event: NSEvent) -> NSEvent? {
        NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000),
            modifierFlags: event.modifierFlags, timestamp: event.timestamp,
            windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
            clickCount: 1, pressure: 0)
    }
}
