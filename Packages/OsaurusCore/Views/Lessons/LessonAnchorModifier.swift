//
//  LessonAnchorModifier.swift
//  osaurus
//
//  Marks the places a lesson step can point at (`LessonAnchors`). While
//  `SettingsHighlightCoordinator` holds an id, `LessonCoach` rings the
//  control carrying it.
//
//  Intel port of the `lessonAnchor` half of upstream's
//  `Views/Lessons/LessonAnchors.swift` (#3650). Upstream injects the held
//  id through `settingsLandingEnvironment()` at each window's root. Intel's
//  anchors also sit in the model picker's own panel and the Settings
//  window, each a separate hosting root, so the modifier reads the held id
//  itself; `lessonHeldAnchor` overrides it (previews, tests). The modifier
//  is its own view, so a composer that carries an anchor never observes
//  the coordinator.
//

import SwiftUI

private struct LessonHeldAnchorKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The anchor a lesson step holds. Nil means "ask the coordinator".
    var lessonHeldAnchor: String? {
        get { self[LessonHeldAnchorKey.self] }
        set { self[LessonHeldAnchorKey.self] = newValue }
    }
}

extension View {
    /// Marks a place a lesson step can point at with `id`. It leaves the
    /// view's identity alone, so it is safe on the composer and other live
    /// controls. `radius` is the control's own corner radius, so the ring
    /// follows its shape.
    func lessonAnchor(_ id: String?, radius: CGFloat? = nil) -> some View {
        modifier(LessonAnchorModifier(anchorId: id, radius: radius))
    }
}

private struct LessonAnchorModifier: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.lessonHeldAnchor) private var overridden
    @ObservedObject private var coordinator = SettingsHighlightCoordinator.shared
    let anchorId: String?
    let radius: CGFloat?

    func body(content: Content) -> some View {
        if let anchorId {
            content.lessonCoachTarget(
                anchorId, isHeld: LessonAnchors.isTarget(anchorId, whileHolding: overridden ?? coordinator.held),
                radius: radius ?? CGFloat(theme.cardCornerRadius))
        } else {
            content
        }
    }
}
