//
//  IntelControlRendering.swift
//  osaurus
//
//  Keeps AppKit's hosting window in step with SwiftUI's active theme on the
//  Intel build.  Ventura otherwise keeps the launch appearance for native
//  controls, which can leave switches, bordered buttons, hover tracking, and
//  the field-editor caret visually stale until their first interaction.
//

@preconcurrency import AppKit
import SwiftUI

/// Ventura can leave AppKit's standard window buttons logically present but
/// paint them underneath a full-size SwiftUI hosting view. This strip owns the
/// visible controls instead, while preserving the native close/minimize/zoom
/// actions and the expected muted-grey inactive state.
@MainActor
final class IntelTrafficLightStripView: NSView {
    static let viewIdentifier = NSUserInterfaceItemIdentifier("IntelTrafficLightStrip")

    private enum Kind: CaseIterable {
        case close, minimize, zoom

        var activeColor: NSColor {
            switch self {
            case .close: return .systemRed
            case .minimize: return .systemYellow
            case .zoom: return .systemGreen
            }
        }

        var help: String {
            switch self {
            case .close: return L("Close")
            case .minimize: return L("Minimize")
            case .zoom: return L("Full Screen")
            }
        }

        /// The symbol AppKit's own buttons show while the pointer is over
        /// the group.
        var glyph: String {
            switch self {
            case .close: return "xmark"
            case .minimize: return "minus"
            case .zoom: return "arrow.up.left.and.arrow.down.right"
            }
        }
    }

    private var buttons: [(Kind, NSButton)] = []
    private var isHovering = false
    private var hoverTracking: NSTrackingArea?
    /// The window these buttons act on. In full screen macOS moves the
    /// titlebar, and this view with it, into a window of its own.
    weak var owner: NSWindow?
    /// The hidden native close button, when this strip sits beside it.
    private weak var anchor: NSButton?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.viewIdentifier
        wantsLayer = true

        for kind in Kind.allCases {
            let button = NSButton(frame: .zero)
            button.isBordered = false
            button.title = ""
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.layer?.borderWidth = 0.5
            button.toolTip = LCached(kind.help)
            button.setAccessibilityLabel(LCached(kind.help))
            button.target = self
            switch kind {
            case .close: button.action = #selector(closeWindow)
            case .minimize: button.action = #selector(minimizeWindow)
            case .zoom: button.action = #selector(zoomWindow)
            }
            addSubview(button)
            buttons.append((kind, button))
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowKeyStateChanged(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowKeyStateChanged(_:)),
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func layout() {
        super.layout()
        for (index, entry) in buttons.enumerated() {
            entry.1.frame = NSRect(x: CGFloat(index) * 20, y: 3, width: 12, height: 12)
        }
    }

    /// AppKit shows the three symbols together while the pointer is anywhere
    /// over the group (the strip had none until 2026-11-01).
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAppearance()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Keeps the strip where AppKit puts its own buttons. The titlebar is
    /// lower without a toolbar, so in full screen a strip that kept its
    /// distance from the top hung over the bar's edge (Renée, build 113).
    func follow(_ close: NSButton) {
        if anchor !== close {
            if let anchor {
                NotificationCenter.default.removeObserver(
                    self, name: NSView.frameDidChangeNotification, object: anchor)
            }
            anchor = close
            close.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(anchorMoved), name: NSView.frameDidChangeNotification, object: close)
        }
        anchorMoved()
    }

    @objc private func anchorMoved() {
        guard let anchor, let superview, anchor.superview === superview else { return }
        frame = NSRect(x: anchor.frame.minX, y: anchor.frame.midY - 9, width: 52, height: 18)
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        if anchor != nil { anchorMoved() } else { super.resize(withOldSuperviewSize: oldSize) }
    }

    func updateAppearance() {
        // Hovering lights an inactive window's buttons too, as AppKit does.
        let isActive = owner?.isKeyWindow == true || isHovering
        let isFullScreen = owner?.styleMask.contains(.fullScreen) == true
        for (kind, button) in buttons {
            // A full-screen window can't be minimized; AppKit greys it too.
            let isAvailable = !(kind == .minimize && isFullScreen)
            button.isEnabled = isAvailable
            let help = kind == .zoom && isFullScreen ? L("Exit Full Screen") : LCached(kind.help)
            if button.toolTip != help {
                button.toolTip = help
                button.setAccessibilityLabel(help)
            }
            let glyph: String
            switch kind {
            case .zoom where isFullScreen: glyph = "arrow.down.right.and.arrow.up.left"
            case .zoom where !entersFullScreen: glyph = "plus"
            default: glyph = kind.glyph
            }
            if isHovering, isAvailable, let symbol = NSImage(systemSymbolName: glyph, accessibilityDescription: nil) {
                let configured = symbol.withSymbolConfiguration(.init(pointSize: 7, weight: .bold)) ?? symbol
                button.image = configured
                button.imagePosition = .imageOnly
                button.contentTintColor = NSColor.black.withAlphaComponent(0.55)
            } else {
                button.image = nil
            }
            let color = isActive && isAvailable ? kind.activeColor : NSColor(calibratedWhite: 0.72, alpha: 1)
            button.layer?.backgroundColor = color.cgColor
            button.layer?.borderColor = (isActive
                ? NSColor.black.withAlphaComponent(0.18)
                : NSColor.black.withAlphaComponent(0.12)).cgColor
            button.needsDisplay = true
        }
    }

    @objc private func windowKeyStateChanged(_ notification: Notification) {
        guard notification.object as? NSWindow === owner else { return }
        updateAppearance()
    }

    /// Red closes the whole window, like Safari; ⌘W keeps closing the active
    /// tab (Renée, 2026-11-01). Upstream routes both through `performClose`,
    /// so its red button closes a tab.
    @objc private func closeWindow() {
        if let chat = owner as? IntelChatWindow {
            chat.closeWindowWithAllTabs(nil)
        } else {
            owner?.performClose(nil)
        }
    }
    @objc private func minimizeWindow() { owner?.miniaturize(nil) }

    /// Green goes full screen, as macOS's own button does; with Option held,
    /// or in a window that has no full screen, it zooms. Until build 112 it
    /// only zoomed, which left macOS 13 to 15 without a way in (Rosy,
    /// 2026-12-31).
    @objc private func zoomWindow() {
        if entersFullScreen { owner?.toggleFullScreen(nil) } else { owner?.performZoom(nil) }
    }

    private var entersFullScreen: Bool {
        guard let window = owner else { return false }
        // The way out, whatever is held.
        if window.styleMask.contains(.fullScreen) { return true }
        // The click's own modifiers too: a key held only for the click is
        // not always in the global state (Rosy build 113).
        let modifiers = NSEvent.modifierFlags.union(NSApp.currentEvent?.modifierFlags ?? [])
        return Self.entersFullScreen(
            behavior: window.collectionBehavior, optionHeld: modifiers.contains(.option))
    }

    static func entersFullScreen(behavior: NSWindow.CollectionBehavior, optionHeld: Bool) -> Bool {
        behavior.contains(.fullScreenPrimary) && !optionHeld
    }
}

/// A small hosting-view bridge for settings-style windows.
///
/// A window made by hand exists before SwiftUI has rendered its active
/// theme.  Native AppKit controls inherit that early appearance,
/// while SwiftUI redraws with the current one.  Reapplying the appearance as
/// the theme changes keeps both systems in agreement and gives Ventura a
/// correctly coloured text field editor from the first focus.
private struct IntelControlRenderingBridge: NSViewRepresentable {
    let isDark: Bool
    let backgroundColor: NSColor
    let cursorColor: NSColor
    let textColor: NSColor
    let accentColor: NSColor
    let followsThemeAppearance: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isDark: isDark,
            followsThemeAppearance: followsThemeAppearance,
            backgroundColor: backgroundColor,
            cursorColor: cursorColor,
            textColor: textColor,
            accentColor: accentColor
        )
    }

    func makeNSView(context: Context) -> HostingProbeView {
        let view = HostingProbeView()
        view.onWindowChanged = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.apply(to: view)
        }
        context.coordinator.install(on: view)
        return view
    }

    func updateNSView(_ nsView: HostingProbeView, context: Context) {
        context.coordinator.update(
            isDark: isDark,
            backgroundColor: backgroundColor,
            cursorColor: cursorColor,
            textColor: textColor,
            accentColor: accentColor
        )
        context.coordinator.apply(to: nsView)
    }

    @MainActor
    final class Coordinator {
        private var isDark: Bool
        private var backgroundColor: NSColor
        private var cursorColor: NSColor
        private var textColor: NSColor
        private var accentColor: NSColor
        private let followsThemeAppearance: Bool
        private weak var hostView: HostingProbeView?

        init(
            isDark: Bool,
            followsThemeAppearance: Bool,
            backgroundColor: NSColor,
            cursorColor: NSColor,
            textColor: NSColor,
            accentColor: NSColor
        ) {
            self.isDark = isDark
            self.followsThemeAppearance = followsThemeAppearance
            self.backgroundColor = backgroundColor
            self.cursorColor = cursorColor
            self.textColor = textColor
            self.accentColor = accentColor
        }

        func install(on hostView: HostingProbeView) {
            self.hostView = hostView
            hostView.cursorColor = cursorColor
            hostView.textColor = textColor
            NotificationCenter.default.addObserver(
                hostView,
                selector: #selector(HostingProbeView.textDidBeginEditing(_:)),
                name: NSText.didBeginEditingNotification,
                object: nil
            )
        }

        func update(
            isDark: Bool,
            backgroundColor: NSColor,
            cursorColor: NSColor,
            textColor: NSColor,
            accentColor: NSColor
        ) {
            self.isDark = isDark
            self.backgroundColor = backgroundColor
            self.cursorColor = cursorColor
            self.textColor = textColor
            self.accentColor = accentColor
            hostView?.cursorColor = cursorColor
            hostView?.textColor = textColor
        }

        func apply(to hostView: HostingProbeView) {
            guard let window = hostView.window else { return }

            // Keep native controls in the same appearance family as SwiftUI.
            // Settings now sits inside the main window, whose appearance and
            // backing follow the chat's theme (`IntelChatWindowBackingColor`):
            // forcing Aqua there turned the toolbar's glass buttons light
            // grey in a dark window, also after leaving Settings.
            if !(window is IntelChatWindow) {
                window.appearance =
                    followsThemeAppearance
                    ? IntelNativeWindowRendering.sheetAppearance(isDark: isDark)
                    : IntelNativeWindowRendering.appearance(
                        declaredDark: isDark,
                        backgroundColor: backgroundColor
                    )
                window.backgroundColor = backgroundColor
            }
            // `onHover` depends on mouse-move delivery in manually-created
            // settings windows.  Chat windows already set this themselves.
            window.acceptsMouseMovedEvents = true

            applyFieldEditor(in: window)
            applyAccent(to: window.contentView)
            IntelNativeWindowRendering.restoreManagementTitlebarControls(in: window)
            window.contentView?.needsDisplay = true

            // SwiftUI can materialize AppKit-backed controls after this bridge
            // updates. Reapply on the next main-loop turn so untouched toggles
            // and bordered buttons are coloured before their first click.
            DispatchQueue.main.async { [weak self, weak hostView] in
                guard let self, let hostView, hostView.window === window else { return }
                self.applyFieldEditor(in: window)
                self.applyAccent(to: hostView.window?.contentView)
                IntelNativeWindowRendering.restoreManagementTitlebarControls(in: window)
                hostView.window?.contentView?.needsDisplay = true
            }
        }

        private func applyFieldEditor(in window: NSWindow) {
            guard let editor = window.fieldEditor(false, for: nil) as? NSTextView else { return }
            IntelFieldEditorStyle.apply(to: editor, textColor: textColor, cursorColor: cursorColor)
        }

        private func applyAccent(to view: NSView?) {
            IntelNativeWindowRendering.applyAccent(accentColor, to: view)
        }
    }

    final class HostingProbeView: NSView {
        var onWindowChanged: (() -> Void)?
        var cursorColor: NSColor = .textColor
        var textColor: NSColor = .textColor
        private var firstResponderObservation: NSKeyValueObservation?

        /// `NSText.didBeginEditingNotification` is posted on the first CHANGE,
        /// after the first typed glyph was already inserted with the field
        /// editor's stale typing attributes (dark on a dark theme, CL). Style
        /// the field editor the moment it becomes first responder instead.
        @objc func textDidBeginEditing(_ notification: Notification) {
            guard
                let editor = notification.object as? NSTextView,
                editor.window === window
            else { return }
            IntelFieldEditorStyle.apply(to: editor, textColor: textColor, cursorColor: cursorColor)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            firstResponderObservation = nil
            if let window {
                firstResponderObservation = window.observe(\.firstResponder, options: [.new]) {
                    [weak self] window, _ in
                    guard let self, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor
                    else { return }
                    IntelFieldEditorStyle.apply(
                        to: editor, textColor: self.textColor, cursorColor: self.cursorColor)
                }
            }
            onWindowChanged?()
        }
    }
}

/// Text and caret colours for the shared field editor. Setting only
/// `textColor` leaves `typingAttributes` stale, so the first typed glyph kept
/// the previous (appearance default) colour; set both.
enum IntelFieldEditorStyle {
    @MainActor
    static func apply(to editor: NSTextView, textColor: NSColor, cursorColor: NSColor) {
        editor.insertionPointColor = cursorColor
        editor.textColor = textColor
        var attributes = editor.typingAttributes
        attributes[.foregroundColor] = textColor
        editor.typingAttributes = attributes
        editor.needsDisplay = true
    }
}

/// Shared AppKit repairs for manually-created Intel windows. Ventura can defer
/// titlebar-button installation until after a toolbar/content view is attached,
/// while native controls can retain the launch appearance after SwiftUI repaints.
@MainActor
enum IntelNativeWindowRendering {
    /// Recolours native controls below `view` after a theme change.
    static func applyAccent(_ accentColor: NSColor, to view: NSView?) {
        // Chat rows colour their own icons. Settings shares the chat's window,
        // so this sweep would otherwise paint grey activity icons in the
        // accent colour (red, in the default theme).
        guard let view, !(view is NativeMessageCellView) else { return }
        // `contentTintColor` lives on the concrete AppKit controls that
        // render template content, not on NSControl itself. Keep the walk
        // deliberately narrow so text fields retain their own foreground
        // colours while buttons, switches, and image-backed controls pick
        // up the active agent accent before first interaction.
        if let button = view as? NSButton {
            // Do not force an accent tint onto text-bearing AppKit controls.
            // On Ventura that tint is also applied to switch labels, menu
            // titles, and disabled button text; the result is white glyphs
            // on the Settings paper background until the control is used.
            // SwiftUI's explicit button/toggle styles own accent colour.
            button.contentTintColor = nil
            button.needsDisplay = true
        } else if let imageView = view as? NSImageView {
            imageView.contentTintColor = accentColor
            imageView.needsDisplay = true
        }
        for child in view.subviews {
            applyAccent(accentColor, to: child)
        }
    }

    static func appearance(declaredDark _: Bool, backgroundColor _: NSColor) -> NSAppearance? {
        // The Intel Settings shell uses the upstream light paper palette even
        // when an agent's chat theme is dark. Tying native controls to the
        // active agent made Ventura produce dark (white) glyphs on this light
        // surface. Keep Settings AppKit controls in Aqua; chat windows retain
        // their independent per-agent appearance path.
        NSAppearance(named: .aqua)
    }

    /// A sheet draws its own theme's surface, so its native controls follow
    /// that theme: forcing Aqua there would put black text on a dark sheet.
    static func sheetAppearance(isDark: Bool) -> NSAppearance? {
        NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    /// Lets a debug build on a newer Mac use what macOS 13 to 15 use
    /// (`OSAURUS_DRAWN_TRAFFIC_LIGHTS=1`), so the strip can be checked there.
    static let drawsTrafficLightsForTesting: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.environment["OSAURUS_DRAWN_TRAFFIC_LIGHTS"] == "1"
        #else
            false
        #endif
    }()

    static func restoreTitlebarControls(in window: NSWindow) {
        guard window.styleMask.contains(.titled) else { return }
        // macOS 26 and later give the space of hidden or transparent window
        // buttons to the toolbar, which put the sidebar button under the
        // strip (measured on macOS 27: 22 pt from the edge instead of 92).
        // The native buttons draw correctly there, so they stay; only red is
        // redirected, to close the whole window like the strip's.
        if #available(macOS 26.0, *), !drawsTrafficLightsForTesting {
            if window is IntelChatWindow, let close = window.standardWindowButton(.closeButton) {
                close.target = window
                close.action = #selector(IntelChatWindow.closeWindowWithAllTabs(_:))
            }
            return
        }
        installTrafficLightStrip(in: window)
    }

    static func installTrafficLightStrip(in window: NSWindow) {
        // The native buttons remain the semantic source of the window's style
        // mask, but their Ventura rendering is unreliable below full-size
        // SwiftUI content. Hide only their drawing and install one shared,
        // topmost strip for Settings and chat.
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind) else { continue }
            button.isHidden = true
        }

        guard
            let nativeClose = window.standardWindowButton(.closeButton),
            let titlebarView = nativeClose.superview
        else { return }

        let strip: IntelTrafficLightStripView
        if let existing = titlebarView.subviews.first(where: {
            $0.identifier == IntelTrafficLightStripView.viewIdentifier
        }) as? IntelTrafficLightStripView {
            strip = existing
        } else {
            // `NSTitlebarAccessoryViewController.layoutAttribute = .left`
            // participates in toolbar layout; on Ventura that placed the
            // strip below and far to the right of the native button cluster,
            // and Settings did not display it at all. The standard close
            // button's superview is the actual titlebar layer. Install our
            // strip there and use the native close frame as the coordinate
            // source, so both Settings and chat land at the normal location.
            strip = IntelTrafficLightStripView(frame: .zero)
            strip.autoresizingMask = [.maxXMargin, .minYMargin]
            titlebarView.addSubview(strip, positioned: .above, relativeTo: nil)
        }
        titlebarView.addSubview(strip, positioned: .above, relativeTo: nil)
        strip.owner = window
        strip.follow(nativeClose)
        strip.updateAppearance()
    }

    /// Windows of their own (Lessons, Insights), not the main one, which
    /// owns its traffic lights and shows Settings.
    ///
    /// Rosy's lifecycle diagnostics proved that a strip attached beside the
    /// native close button can be present, correctly framed, and owned by a
    /// visible immediate parent while still producing no pixels. The native
    /// button container therefore sits below a later-composited content layer
    /// on Ventura. Install the strip directly in the persistent window
    /// frame root instead. That root owns both the titlebar and content layers;
    /// adding the strip last places it above both without changing chat's
    /// already-correct native-titlebar installation.
    static func restoreManagementTitlebarControls(in window: NSWindow) {
        // The main window installs and owns its traffic lights itself, and
        // Settings lives inside it: a second strip would cover the first.
        guard !(window is IntelChatWindow) else { return }
        guard window.styleMask.contains(.titled) else { return }
        // Sheets run this bridge too and must never grow traffic lights. A
        // resizable sheet still reports a close button, and its first pass can
        // run before AppKit attaches it to the parent, so also clear a strip.
        guard window.styleMask.contains(.closable), window.sheetParent == nil else {
            managementTrafficLightStrip(in: window)?.removeFromSuperview()
            return
        }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }

        guard
            let nativeClose = window.standardWindowButton(.closeButton),
            let nativeParent = nativeClose.superview,
            let frameRoot = window.contentView?.superview
        else { return }

        // Remove the now-known-invisible installation from the native button
        // plane. There must be exactly one replacement strip per window.
        for stale in nativeParent.subviews where
            stale.identifier == IntelTrafficLightStripView.viewIdentifier
        {
            stale.removeFromSuperview()
        }

        let strip: IntelTrafficLightStripView
        if let existing = frameRoot.subviews.first(where: {
            $0.identifier == IntelTrafficLightStripView.viewIdentifier
        }) as? IntelTrafficLightStripView {
            strip = existing
        } else {
            strip = IntelTrafficLightStripView(frame: .zero)
            strip.autoresizingMask = [.maxXMargin, .minYMargin]
        }

        // Convert the native close button's canonical position through window
        // coordinates into the frame root's coordinate space. This preserves
        // the exact system placement without sharing the native parent's
        // invisible composition plane.
        let closeInWindow = nativeClose.convert(nativeClose.bounds, to: nil)
        let closeInFrame = frameRoot.convert(closeInWindow, from: nil)
        strip.frame = NSRect(
            x: closeInFrame.minX,
            y: closeInFrame.midY - 9,
            width: 52,
            height: 18
        )
        frameRoot.addSubview(strip, positioned: .above, relativeTo: nil)
        strip.owner = window
        strip.updateAppearance()
    }

    static func managementTrafficLightStrip(in window: NSWindow) -> IntelTrafficLightStripView? {
        window.contentView?.superview?.subviews.first {
            $0.identifier == IntelTrafficLightStripView.viewIdentifier
        } as? IntelTrafficLightStripView
    }
}

extension View {
    /// Synchronize AppKit controls embedded by SwiftUI with the active theme.
    /// Settings and windows made by hand use it;
    /// sheets go through `intelSheetChrome`.
    func intelControlRendering(theme: ThemeProtocol, followsThemeAppearance: Bool = false) -> some View {
        background(
            IntelControlRenderingBridge(
                isDark: theme.isDark,
                backgroundColor: NSColor(theme.primaryBackground),
                cursorColor: NSColor(theme.cursorColor),
                textColor: NSColor(theme.primaryText),
                accentColor: NSColor(theme.accentColor),
                followsThemeAppearance: followsThemeAppearance
            )
            .frame(width: 0, height: 0)
        )
    }
}
