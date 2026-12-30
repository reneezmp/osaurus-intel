//
//  LessonAnchors.swift
//  osaurus
//
//  Every place a lesson step may point at. Pure Foundation so the catalog
//  can validate step highlights without UI. The views that draw the
//  anchors (the composer, the model picker, the Models list, the Automations
//  page) mark themselves with these ids in a later batch of the Intel port
//  of upstream #3650. Upstream's version of this file also holds the
//  `lessonAnchor` view modifier.
//

import Foundation

enum LessonAnchors {
    /// Anchors marked on a view for lessons only.
    static let lessonOnly: Set<String> = [
        "lessons.composer",
        "lessons.modelPicker",
        "lessons.modelPicker.provider",
        "lessons.modelPicker.model",
        "lessons.modelPicker.effort",
        "lessons.createSchedule",
    ]

    /// Lesson anchors drawn inside the Settings window, and the tab each is on.
    /// Show Me brings that window forward (Rosy build 93: it had gone behind
    /// the chat window and the first click seemed to do nothing).
    static let settingsTab: [String: String] = ["lessons.createSchedule": "automations"]

    /// Settings-search anchors lessons point at. Intel's lessons use none.
    static let settings: Set<String> = []

    static var all: Set<String> { lessonOnly.union(settings) }

    /// Anchors that only exist while something is open, and what to ring
    /// until then, best first: the model picker's column headings show only
    /// while the picker is open, so the model picker button stands in for
    /// them. A model without an Effort section rings the Model heading,
    /// where another model is chosen.
    static let fallback: [String: [String]] = [
        "lessons.modelPicker.provider": ["lessons.modelPicker"],
        "lessons.modelPicker.model": ["lessons.modelPicker"],
        "lessons.modelPicker.effort": ["lessons.modelPicker.model", "lessons.modelPicker"],
    ]

    /// The anchors to look for while `held` is held, best first.
    static func candidates(for held: String) -> [String] {
        [held] + (fallback[held] ?? [])
    }

    /// Whether the control marked `anchorId` is ringed, or may be, while
    /// `held` is held.
    static func isTarget(_ anchorId: String, whileHolding held: String?) -> Bool {
        guard let held else { return false }
        return candidates(for: held).contains(anchorId)
    }
}
