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
        let frame = main.frame
        var x = frame.maxX + gap
        if x + size.width > visible.maxX {
            let leading = frame.minX - gap - size.width
            x = leading >= visible.minX ? leading : visible.maxX - size.width - gap
        }
        x = min(max(x, visible.minX), visible.maxX - size.width)
        var y = frame.maxY - size.height
        y = min(max(y, visible.minY), visible.maxY - size.height)
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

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
