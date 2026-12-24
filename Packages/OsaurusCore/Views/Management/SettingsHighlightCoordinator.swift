//
//  SettingsHighlightCoordinator.swift
//  osaurus
//
//  Global settings search (upstream #49): after a search result navigates to its
//  tab, this coordinator publishes the target control's anchor id so the tab
//  can scroll to it and the control can glow. The pending id stays armed until
//  the control appears, then auto-clears after a short window so the glow is a
//  one-time landing cue.
//

import AppKit
import SwiftUI

@MainActor
final class SettingsHighlightCoordinator: ObservableObject {
    static let shared = SettingsHighlightCoordinator()

    /// Anchor id of the control to scroll to and glow. Matches `SettingsSearchEntry.id`.
    @Published var pending: String?
    /// The anchor a lesson step points at, ringed as well as glowing until
    /// the step lets it go (upstream #3650). The ring itself is drawn by
    /// the Lessons views.
    @Published private(set) var held: String?

    /// Bumped by every `request`, so a control already on screen reacts to
    /// being asked for again while it is still pending.
    @Published private(set) var requestCount = 0

    /// How long the glow and scroll last once the control is on screen.
    static let glowSeconds: Double = 3.2
    /// Longest a landing waits for its control. A slow Mac can take longer
    /// than the glow to build a page; one that never appears must not fire
    /// much later.
    static var arrivalLimitSeconds: Double = 15

    private var clearTask: Task<Void, Never>?
    private var hasArrived = false
    /// Set when the person scrolls after arrival: no further programmatic
    /// scrolling for this landing.
    private var userScrolled = false
    private var scrollObserver: NSObjectProtocol?

    private init() {
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.didLiveScrollNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteUserScroll() }
        }
    }

    /// Request a landing highlight for `anchorId`. Re-requesting the same id
    /// re-arms the glow (so selecting the same result twice flashes again).
    func request(_ anchorId: String) {
        hasArrived = false
        userScrolled = false
        // Drop then re-set so an identical id still publishes a change.
        pending = nil
        pending = anchorId
        requestCount += 1
        clear(anchorId, after: Self.arrivalLimitSeconds)
    }

    /// The control for `anchorId` is on screen: the glow window starts now.
    func arrived(_ anchorId: String) {
        guard pending == anchorId, held != anchorId, !hasArrived else { return }
        hasArrived = true
        clear(anchorId, after: Self.glowSeconds)
    }

    /// Whether a page may still scroll to `anchorId`.
    func mayScroll(to anchorId: String) -> Bool {
        pending == anchorId && !userScrolled
    }

    /// Drops a search landing (the person picked another tab or started a new
    /// search). A lesson's held ring stays.
    func cancel() {
        guard pending != nil, held == nil || pending != held else { return }
        clearTask?.cancel()
        clearTask = nil
        pending = nil
    }

    private func noteUserScroll() {
        if hasArrived, pending != nil { userScrolled = true }
    }

    private func clear(_ anchorId: String, after seconds: Double) {
        clearTask?.cancel()
        clearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.pending == anchorId { self?.pending = nil }
        }
    }

    /// Keeps `anchorId` glowing until `release`, for a lesson step that
    /// points at a control while the person works.
    func hold(_ anchorId: String) {
        clearTask?.cancel()
        clearTask = nil
        userScrolled = false
        pending = nil
        pending = anchorId
        held = anchorId
    }

    /// Lets a held glow go. A search landing that replaced it stays.
    func release(_ anchorId: String?) {
        guard let anchorId, held == anchorId else { return }
        held = nil
        if pending == anchorId, clearTask == nil { pending = nil }
    }
}

/// The coordinator's current pending anchor, propagated through the environment
/// so every tab's controls react uniformly. `ManagementView` injects this from
/// the (observed) coordinator; relying on an `@ObservedObject` inside the
/// landing modifier alone didn't re-render reliably for tabs that appear after
/// the pending id is set.
private struct SettingsLandingPendingKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var settingsLandingPending: String? {
        get { self[SettingsLandingPendingKey.self] }
        set { self[SettingsLandingPendingKey.self] = newValue }
    }
}

extension View {
    /// Marks a settings control as the scroll target + glow recipient for the
    /// landing anchor `id`. Pairs a scroll target (so a `ScrollViewReader` can
    /// reach it) with a glow that fires while this id is the pending landing
    /// target. A `nil` id is a no-op, so untagged controls are unaffected.
    @ViewBuilder
    func settingsLandingAnchor(_ id: String?) -> some View {
        if let id {
            modifier(SettingsLandingAnchorModifier(anchorId: id))
        } else {
            self
        }
    }
}

/// Registered by rendered controls, so a scroll container need not duplicate
/// the settings catalog to distinguish a control from a section destination.
struct SettingsLandingAnchorsKey: PreferenceKey {
    static let defaultValue: Set<String> = []
    static func reduce(value: inout Set<String>, nextValue: () -> Set<String>) {
        value.formUnion(nextValue())
    }
}

/// Handed down by a page whose scroll view mounts after the landing is
/// requested (the agent detail page). The anchor view itself calls it when it
/// appears, so scrolling never depends on a preference callback or on an
/// environment value captured before the page existed (Rosy builds 93/94, CI).
private struct SettingsLandingRevealKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String) -> Void)? = nil
}

extension EnvironmentValues {
    var settingsLandingReveal: (@MainActor (String) -> Void)? {
        get { self[SettingsLandingRevealKey.self] }
        set { self[SettingsLandingRevealKey.self] = newValue }
    }
}

private struct SettingsLandingAnchorModifier: ViewModifier {
    let anchorId: String
    @Environment(\.settingsLandingPending) private var pending
    @Environment(\.settingsLandingReveal) private var reveal
    /// Read directly as well: the environment copy can lag on a page that is
    /// created after the request, which left the glow off.
    @ObservedObject private var coordinator = SettingsHighlightCoordinator.shared

    private var isPending: Bool { pending == anchorId || coordinator.pending == anchorId }

    private func land() {
        coordinator.arrived(anchorId)
        reveal?(anchorId)
    }

    func body(content: Content) -> some View {
        content
            // Not `content.id(anchorId)`: on a `SettingsGroup` row (split by
            // `_VariadicView`) the outer id is swallowed by the row's `ForEach`
            // and `scrollTo` finds nothing (CO, Rosy builds 92-95).
            .background(Color.clear.id(anchorId))
            // `preference(key:value:)` would hide anchors nested inside this one (#3478).
            .transformPreference(SettingsLandingAnchorsKey.self) { $0.insert(anchorId) }
            .settingsSearchHighlight(isPending)
            .onAppear { if isPending { land() } }
            .onChange(of: isPending) { now in if now { land() } }
            .onChange(of: coordinator.requestCount) { _ in if isPending { land() } }
    }
}

// MARK: - Landing scroll

/// Decides whether a pending landing id can be scrolled to. The id must be one
/// a control on this page actually rendered; ids of other tabs are no-ops.
/// Callers must pass the anchors from the preference callback itself: reading
/// a `@State` copy that the same callback just assigned returns the old (empty)
/// set until the next render, which is why landing never scrolled on pages that
/// mount after the search result is chosen (Rosy build 92, BO/BJ).
enum SettingsLandingScroll {
    /// Scroll attempts for a page that animates in (the agent detail page).
    static let retryDelays: [Double] = [0.15, 0.7, 1.3]

    static func target(pending: String?, rendered: Set<String>) -> String? {
        guard let pending, rendered.contains(pending) else { return nil }
        return pending
    }
}

private struct SettingsLandingScrollModifier: ViewModifier {
    let proxy: ScrollViewProxy
    @Environment(\.settingsLandingPending) private var pending
    @State private var rendered: Set<String> = []

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(SettingsLandingAnchorsKey.self) { anchors in
                rendered = anchors
                scroll(pending, rendered: anchors)
            }
            .onChange(of: pending) { id in scroll(id, rendered: rendered) }
            .onAppear { scroll(pending, rendered: rendered) }
    }

    private func scroll(_ id: String?, rendered: Set<String>) {
        guard let target = SettingsLandingScroll.target(pending: id, rendered: rendered) else { return }
        // Defer a beat so a freshly switched tab / expanded disclosure has laid out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard SettingsHighlightCoordinator.shared.mayScroll(to: target) else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo(target, anchor: .center)
            }
        }
    }
}

extension View {
    /// Scrolls the enclosing `ScrollViewReader` to the pending settings-search
    /// landing anchor once a control with that id has rendered.
    func settingsLandingScroll(proxy: ScrollViewProxy) -> some View {
        modifier(SettingsLandingScrollModifier(proxy: proxy))
    }
}
