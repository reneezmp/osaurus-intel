//
//  EventTriggerValues.swift
//  osaurus
//
//  The values a trigger hands to what it runs: each one a `{{path}}` into
//  the occurrence payload, with a label a person can pick from and an
//  example. The workflow input editor, the instructions hint, the detail
//  view and the `osaurus_config` schema text all read this one list.
//

import Foundation

public struct EventTriggerValue: Equatable, Sendable, Identifiable {
    /// Payload path, e.g. `webhook.body.issue.title`.
    public let path: String
    public let label: String
    /// The value rendered from a sample payload, when there is one.
    public var example: String?

    public var id: String { path }
    public var template: String { "{{\(path)}}" }
}

public enum EventTriggerValues {
    /// The values `kind` exposes. With a `sample` payload, each value gets
    /// an example.
    public static func catalog(for kind: EventSourceKind, sample: JSONValue? = nil) -> [EventTriggerValue] {
        var values = kind.descriptor.triggerValues(sample: sample)
        values.append(.init(path: "text", label: textLabel(kind)))
        values.append(.init(path: "fired_at", label: L("Time it fired")))
        values.append(.init(path: "event.name", label: L("Automation name")))

        guard let sample else { return values }
        return values.map { value in
            var copy = value
            let rendered = EventTemplate.text(of: sample.value(atPath: value.path))
            copy.example = rendered.isEmpty ? nil : rendered
            return copy
        }
    }

    static func textLabel(_ kind: EventSourceKind) -> String {
        kind.descriptor.textLabel
    }

    // MARK: - Sample payloads

    /// What one occurrence of `event` would look like, for examples and the
    /// input preview.
    public static func samplePayload(for event: OsaurusEvent, now: Date = Date()) -> JSONValue {
        switch event.source {
        case .schedule:
            return EventPayload.schedule(event: event, firedAt: now, scheduledFor: now)
        case .folder(let folder):
            let root = folder.path ?? "~/Folder"
            return EventPayload.folder(
                event: event, firedAt: now, path: root,
                changedPaths: [(root as NSString).appendingPathComponent("example.txt")])
        case .rss(let rss):
            return EventPayload.feed(
                event: event, firedAt: now, url: rss.url.isEmpty ? "https://example.com/feed.xml" : rss.url,
                feedTitle: L("Example feed"), item: .example(now: now))
        case .runFailed:
            return EventPayload.failure(
                event: event, firedAt: now,
                failure: EventPayload.Failure(
                    runId: UUID(), message: L("The model provider could not be reached."),
                    automation: (UUID(), L("Daily report")), startedAt: now.addingTimeInterval(-30), finishedAt: now))
        case .app(let app):
            return EventPayload.app(
                event: event, firedAt: now, reason: app.reasons.first ?? .appLaunched,
                appVersion: EventPayload.appVersion)
        case .macApp(let mac):
            return EventPayload.macApp(
                event: event, firedAt: now, what: mac.events.first ?? .launched,
                name: mac.bundleID.isEmpty ? L("Xcode") : mac.displayName,
                bundleID: mac.bundleID.isEmpty ? "com.apple.dt.Xcode" : mac.bundleID, pid: 4242)
        }
    }
}
