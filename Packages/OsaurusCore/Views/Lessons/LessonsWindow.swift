//
//  LessonsWindow.swift
//  osaurus
//
//  The Lessons window: a regular window beside the chat window that walks
//  the person through a lesson while they work. Help ▸ Lessons… opens it
//  (and the chat empty state's invite for a newcomer); closing it keeps
//  progress and the page for next time.
//
//  Intel port of upstream #3650/#3671. Upstream hides the title bar and
//  draws its own header over it; Intel keeps the standard title bar, which
//  Ventura lays out reliably, and draws Back and the overflow menu in a
//  bar below it. The window conforms to `LessonWindowPresenting`;
//  `LessonRunner.shared` hands it to the Intel host.
//

import AppKit
import SwiftUI

@MainActor
final class LessonsWindow: LessonWindowPresenting {
    static let shared = LessonsWindow()

    static let defaultSize = NSSize(width: 460, height: 640)
    /// Wide enough for a 340pt alert with room either side; tall enough for
    /// the header, a step and its footer.
    static let minimumSize = NSSize(width: 440, height: 480)
    /// Past this the lines get too long to follow beside the chat window.
    static let maximumWidth: CGFloat = 640
    private static let autosaveName = "LessonsWindow"
    /// Room between the chat window and this one.
    private static let gap: CGFloat = 12

    private var window: NSWindow?
    private let delegate = Delegate()

    private init() {}

    var isOpen: Bool { window?.isVisible == true }

    /// On screen, not minimized, and no other window of the app over it.
    var isInFront: Bool {
        guard let window, window.isVisible, !window.isMiniaturized else { return false }
        for other in NSApp.orderedWindows {
            if other === window { return true }
            if other.isVisible, !other.ignoresMouseEvents, other.level == window.level,
                other.frame.intersects(window.frame)
            {
                return false
            }
        }
        return true
    }

    func present(activate: Bool) {
        let target = window ?? makeWindow()
        if window == nil {
            window = target
            let restored = target.setFrameUsingName(Self.autosaveName)
            if restored { Self.clampSize(target) }
            if !restored || !Self.isOnScreen(target.frame) { Self.place(target) }
            target.setFrameAutosaveName(Self.autosaveName)
        } else if !target.isVisible, !Self.isOnScreen(target.frame) {
            Self.place(target)
        }
        if target.isMiniaturized { target.deminiaturize(nil) }
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
        } else {
            target.orderFront(nil)
            // Navigation can raise the chat window on the next turn of the
            // run loop; stay over it.
            DispatchQueue.main.async { if target.isVisible { target.orderFront(nil) } }
        }
    }

    func close() {
        guard let window, window.isVisible else { return }
        window.close()
    }

    func revealHighlight() {
        LessonCoach.shared.reveal()
    }

    /// A frame saved before the limits keeps its place but not its size.
    private static func clampSize(_ window: NSWindow) {
        var frame = window.frame
        let size = clamped(frame.size)
        guard size != frame.size else { return }
        frame.origin.y += frame.height - size.height
        frame.size = size
        window.setFrame(frame, display: false)
    }

    private static func isOnScreen(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersection(frame).width >= 120 }
    }

    /// Beside the chat window's trailing edge, else its leading edge, else
    /// inside its trailing edge; top-aligned and kept on its screen.
    private static func place(_ window: NSWindow) {
        let size = window.frame.size
        guard let main = ChatWindowManager.shared.focusedNSWindow ?? NSApp.mainWindow,
            let visible = (main.screen ?? NSScreen.main)?.visibleFrame
        else {
            window.center()
            return
        }
        window.setFrameOrigin(origin(size: size, besides: main.frame, in: visible, avoiding: nil))
    }

    /// Where a window of `size` goes next to `anchor` (the chat window).
    /// Candidates, in order: past its trailing edge, past its leading edge,
    /// inside the screen's trailing edge, inside its leading edge. With
    /// `avoiding` (the highlighted control's screen rect, ring included) the
    /// first candidate that doesn't cover it wins; when every side covers it,
    /// the window slides above or below the control, else it stays beside the
    /// chat as without `avoiding`.
    static func origin(size: NSSize, besides anchor: NSRect, in visible: NSRect, avoiding: NSRect?) -> NSPoint {
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, visible.minX), visible.maxX - size.width) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, visible.minY), visible.maxY - size.height) }
        let topY = clampY(anchor.maxY - size.height)
        let trailing = anchor.maxX + gap
        let leading = anchor.minX - gap - size.width
        // Same choice as before `avoiding` existed.
        let preferredX: CGFloat
        if trailing + size.width <= visible.maxX {
            preferredX = trailing
        } else {
            preferredX = leading >= visible.minX ? leading : visible.maxX - size.width - gap
        }
        let preferred = NSPoint(x: clampX(preferredX), y: topY)
        guard let avoiding else { return preferred }
        let keepClear = avoiding.insetBy(dx: -gap, dy: -gap)
        func clear(_ origin: NSPoint) -> Bool {
            !NSRect(origin: origin, size: size).intersects(keepClear)
        }
        var candidates = [preferred]
        if trailing + size.width <= visible.maxX { candidates.append(NSPoint(x: trailing, y: topY)) }
        if leading >= visible.minX { candidates.append(NSPoint(x: leading, y: topY)) }
        candidates.append(NSPoint(x: clampX(visible.maxX - size.width - gap), y: topY))
        candidates.append(NSPoint(x: clampX(visible.minX + gap), y: topY))
        if let free = candidates.first(where: clear) { return free }
        let x = preferred.x
        let above = keepClear.maxY
        if above + size.height <= visible.maxY { return NSPoint(x: x, y: above) }
        let below = keepClear.minY - size.height
        if below >= visible.minY { return NSPoint(x: x, y: below) }
        return preferred
    }

    /// The anchor the window last moved away for, so a person who drags it
    /// back over the target is left alone.
    private var movedFor: String?

    /// Moves the window off `targetRect` (screen coordinates, the ring's
    /// control) when it covers it. Once per held anchor.
    func keepClear(of targetRect: NSRect, anchorId: String, targetWindow: NSWindow) {
        guard movedFor != anchorId else { return }
        guard let window, window.isVisible, !window.isMiniaturized else { return }
        movedFor = anchorId
        let keepClear = targetRect.insetBy(dx: -Self.gap, dy: -Self.gap)
        guard window.frame.intersects(keepClear),
            let visible = (targetWindow.screen ?? window.screen ?? NSScreen.main)?.visibleFrame
        else { return }
        let moved = Self.origin(
            size: window.frame.size, besides: targetWindow.frame, in: visible, avoiding: targetRect)
        guard moved != window.frame.origin else { return }
        window.setFrame(NSRect(origin: moved, size: window.frame.size), display: true, animate: true)
    }

    /// The held anchor went away; the next one may move the window again.
    func targetReleased() { movedFor = nil }

    private func makeWindow() -> NSWindow {
        let new = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        new.title = L("Lessons")
        new.isReleasedWhenClosed = false
        new.tabbingMode = .disallowed
        new.collectionBehavior.insert(.fullScreenAuxiliary)
        new.delegate = delegate
        let hosting = NSHostingView(rootView: LessonsWindowRoot())
        hosting.sizingOptions = []
        new.contentView = hosting
        // After the content view, which can replace them.
        new.minSize = Self.minimumSize
        new.maxSize = NSSize(width: Self.maximumWidth, height: .greatestFiniteMagnitude)
        return new
    }

    /// A window size within the limits.
    static func clamped(_ size: NSSize) -> NSSize {
        NSSize(
            width: min(max(size.width, minimumSize.width), maximumWidth),
            height: max(size.height, minimumSize.height))
    }

    private final class Delegate: NSObject, NSWindowDelegate {
        func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
            MainActor.assumeIsolated { LessonsWindow.clamped(frameSize) }
        }

        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated { LessonRunner.shared.windowDidClose() }
        }
    }
}

/// The window's content on the app's theme.
private struct LessonsWindowRoot: View {
    @ObservedObject private var themeManager = ThemeManager.shared

    var body: some View {
        let theme = themeManager.currentTheme
        LessonsWindowView(runner: .shared)
            // Its own window: alerts raised in it need a host here, or they
            // never show.
            .themedAlertScope(.lessons)
            .overlay(ThemedAlertHost(scope: .lessons).environment(\.theme, theme))
            .environment(\.theme, theme)
            .intelControlRendering(theme: theme)
    }
}
