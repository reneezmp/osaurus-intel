//
//  ChatFrameAnimator.swift
//  osaurus
//
//  Frame-by-frame motion in the chat thread: the streamed-word fade and the
//  glide that follows a reply down, and steps opening and closing.
//
//  Intel: upstream (#3962) drives these from `NSView.displayLink`, which is
//  macOS 14. A `.common`-mode timer serves instead, so motion goes on while
//  the reader drags a scroller or has a menu open.
//

import AppKit
import QuartzCore

@MainActor
enum ChatFrameAnimator {
    /// Set by tests; nil follows the system setting.
    static var reduceMotionOverride: Bool?

    static var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Calls back once per frame until stopped, for motion with no fixed end
/// (text fading in, a scroll chasing a moving bottom). Only ticks while the
/// view's window is on screen.
@MainActor
final class ChatDisplayTicker {
    static let frameInterval: TimeInterval = 1.0 / 60.0

    private var timer: Timer?
    private var body: ((CFTimeInterval) -> Void)?

    var isRunning: Bool { timer != nil }

    /// Does nothing when already running.
    func start(on view: NSView, _ body: @escaping (CFTimeInterval) -> Void) {
        guard timer == nil, view.window?.isVisible == true else { return }
        self.body = body
        // The run loop keeps the timer. It holds the ticker weakly, so a
        // ticker whose owner goes away mid-run is freed and stops itself.
        let timer = Timer(timeInterval: Self.frameInterval, repeats: true) { [weak self] timer in
            nonisolated(unsafe) let timer = timer
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.body?(CACurrentMediaTime())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        body = nil
    }
}

/// A step's height while it opens or closes (thinking, tool rows, activity
/// groups; upstream #3411). Moves from the height on screen toward the view's
/// current measured height, re-read every frame, so content that measures
/// late extends the same motion instead of snapping after it. Each frame goes
/// through the view's own height constraint and `onHeightChanged`, so the
/// group, the cell and the rows below move with it. The view clips to its
/// bounds meanwhile: closing content stays drawn until the edge has passed it.
@MainActor
final class DisclosureHeightAnimation {
    static let fullDuration: CFTimeInterval = 0.24
    static var duration: CFTimeInterval { ChatFrameAnimator.reduceMotion ? 0 : fullDuration }

    private let ticker = ChatDisplayTicker()
    private weak var view: NSView?
    private var restoresMasking: Bool?

    /// The height on screen while running, nil at rest.
    private(set) var displayed: CGFloat?
    var isRunning: Bool { displayed != nil }

    /// Set while the view configures: its children report heights as they are
    /// built, and applying those would move the view to the new height before
    /// a disclosure starts from the old one.
    var isConfiguring = false

    /// Whether a height change should wait: the view applies or animates once
    /// at the end of configure, and a run reads the new height by itself.
    var holdsHeight: Bool { isConfiguring || isRunning }

    /// Replaces a run in flight without calling its `finish`: a closing step
    /// opened again must not hide its content at the end.
    func run(
        on view: NSView,
        from start: CGFloat,
        target: @escaping () -> CGFloat,
        apply: @escaping (CGFloat) -> Void,
        finish: @escaping () -> Void
    ) {
        ticker.stop()
        let duration = Self.duration
        guard duration > 0, view.window?.isVisible == true, abs(target() - start) > 0.5 else {
            displayed = nil
            endMasking()
            apply(target())
            finish()
            return
        }
        self.view = view
        if restoresMasking == nil, let layer = view.layer {
            restoresMasking = layer.masksToBounds
            layer.masksToBounds = true
        }
        displayed = start
        apply(start)
        let startTime = CACurrentMediaTime()
        ticker.start(on: view) { [weak self, weak view] now in
            guard let self else { return }
            let progress = CGFloat((now - startTime) / duration)
            guard progress < 1, view?.window != nil else {
                self.ticker.stop()
                self.displayed = nil
                self.endMasking()
                apply(target())
                finish()
                return
            }
            let height = start + (target() - start) * Self.eased(max(0, progress))
            self.displayed = height
            apply(height)
        }
    }

    /// Drops a run without finishing it, for a view reused for other content.
    func cancel() {
        ticker.stop()
        displayed = nil
        endMasking()
    }

    private static func eased(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    private func endMasking() {
        if let restoresMasking { view?.layer?.masksToBounds = restoresMasking }
        restoresMasking = nil
    }
}
