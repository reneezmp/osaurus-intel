//
//  ChatFrameAnimator.swift
//  osaurus
//
//  Frame-by-frame motion in the chat thread: the streamed-word fade and the
//  glide that follows a reply down.
//
//  Intel: upstream (#3962) drives these from `NSView.displayLink`, which is
//  macOS 14. A `.common`-mode timer serves instead, so motion goes on while
//  the reader drags a scroller or has a menu open. Upstream's disclosure
//  animator belongs to the activity rows and is not ported here.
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
