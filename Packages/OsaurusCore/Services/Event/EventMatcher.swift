//
//  EventMatcher.swift
//  osaurus
//
//  Pure matching: which events a channel message selects, and whether an
//  occurrence passes its event's filter.
//

import Foundation

enum EventMatcher {
    // MARK: - Filter

    /// nil when the occurrence passes, otherwise the reason it was
    /// filtered (`filtered:<clause>`).
    static func filterRejection(_ filter: EventFilter, payload: JSONValue) -> String? {
        guard !filter.isEmpty else { return nil }
        let text = (payload.value(atPath: "text")?.stringValue ?? "").lowercased()
        if !filter.keywordsAny.isEmpty, !filter.keywordsAny.contains(where: { text.contains($0.lowercased()) }) {
            return "filtered:keywords_any"
        }
        if !filter.keywordsAll.isEmpty, !filter.keywordsAll.allSatisfy({ text.contains($0.lowercased()) }) {
            return "filtered:keywords_all"
        }
        if !filter.pathGlobs.isEmpty {
            let paths = (payload.value(atPath: "folder.changed_paths")?.arrayValue ?? []).compactMap(\.stringValue)
            // A run with no diff (first pass, Fire now) still runs: the
            // agent inspects the whole folder.
            if !paths.isEmpty, !paths.contains(where: { matchesAnyGlob($0, filter.pathGlobs) }) {
                return "filtered:path_globs"
            }
        }
        for condition in filter.conditions {
            let actual = EventTemplate.text(of: payload.value(atPath: condition.path))
            guard actual.caseInsensitiveCompare(condition.equals.trimmingCharacters(in: .whitespaces)) == .orderedSame
            else { return "filtered:condition:\(condition.path)" }
        }
        return nil
    }

    static func matchesAnyGlob(_ path: String, _ globs: [String]) -> Bool {
        let cleaned = path.hasSuffix(" (removed)") ? String(path.dropLast(" (removed)".count)) : path
        let name = (cleaned as NSString).lastPathComponent
        return globs.contains { glob in
            fnmatch(glob, name, 0) == 0 || fnmatch(glob, cleaned, 0) == 0
        }
    }
}
