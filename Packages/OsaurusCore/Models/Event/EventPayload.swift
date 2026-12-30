//
//  EventPayload.swift
//  osaurus
//
//  The normalized JSON every occurrence carries, and the `{{path}}` binding
//  language instructions use to read it.
//
//  Shape (one source block per occurrence):
//
//      event:    { id, name, source_kind }
//      fired_at: ISO-8601
//      text:     the occurrence's main text (message text, webhook body,
//                changed files) — the same binding works for every source
//      schedule: { scheduled_for }
//      folder:   { path, changed_paths }
//      feed:     { url, title, item: { id, title, link, published, author,
//                  summary, content, categories } }
//      failure:  { kind, run_id, error, automation: { id, name }, caller,
//                  started_at, finished_at }
//      app:      { reason, app_version, automation: { id, name } }
//      mac_app:  { event, name, bundle_id, pid }
//

import Foundation

public enum EventPayload {
    static func base(event: OsaurusEvent, firedAt: Date) -> [String: JSONValue] {
        [
            "event": .object([
                "id": .string(event.id.uuidString),
                "name": .string(event.name),
                "source_kind": .string(event.sourceKind.rawValue),
            ]),
            "fired_at": .string(iso8601(firedAt)),
        ]
    }

    public static func schedule(event: OsaurusEvent, firedAt: Date, scheduledFor: Date?) -> JSONValue {
        var payload = base(event: event, firedAt: firedAt)
        payload["text"] = .string("")
        payload["schedule"] = .object([
            "scheduled_for": scheduledFor.map { .string(iso8601($0)) } ?? .null
        ])
        return .object(payload)
    }

    public static func folder(
        event: OsaurusEvent, firedAt: Date, path: String?, changedPaths: [String]
    ) -> JSONValue {
        var payload = base(event: event, firedAt: firedAt)
        payload["text"] = .string(changedPaths.joined(separator: "\n"))
        payload["folder"] = .object([
            "path": path.map(JSONValue.string) ?? .null,
            "changed_paths": .array(changedPaths.map(JSONValue.string)),
        ])
        return .object(payload)
    }

    static func feed(
        event: OsaurusEvent, firedAt: Date, url: String, feedTitle: String, item: FeedItem
    ) -> JSONValue {
        var payload = base(event: event, firedAt: firedAt)
        payload["text"] = .string(item.summary.isEmpty ? item.title : item.title + "\n\n" + item.summary)
        payload["feed"] = .object([
            "url": .string(url),
            "title": .string(feedTitle),
            "item": .object([
                "id": .string(item.id),
                "title": .string(item.title),
                "link": item.link.map(JSONValue.string) ?? .null,
                "published": item.published.map { .string(iso8601($0)) } ?? .null,
                "author": item.author.map(JSONValue.string) ?? .null,
                "summary": .string(item.summary),
                "content": item.content.map(JSONValue.string) ?? .null,
                "categories": .array(item.categories.map(JSONValue.string)),
            ]),
        ])
        return .object(payload)
    }

    /// What failed, for a `run_failed` automation.
    struct Failure: Sendable {
        var runId: UUID
        var message: String
        var automation: (id: UUID, name: String)
        var startedAt: Date?
        var finishedAt: Date?
    }

    static func failure(event: OsaurusEvent, firedAt: Date, failure: Failure) -> JSONValue {
        var payload = base(event: event, firedAt: firedAt)
        payload["text"] = .string(failure.message)
        payload["failure"] = .object([
            "kind": .string("automation_run"),
            "run_id": .string(failure.runId.uuidString),
            "error": .string(failure.message),
            "automation": .object([
                "id": .string(failure.automation.id.uuidString), "name": .string(failure.automation.name),
            ]),
            "caller": .string("event"),
            "started_at": failure.startedAt.map { .string(iso8601($0)) } ?? .null,
            "finished_at": failure.finishedAt.map { .string(iso8601($0)) } ?? .null,
        ])
        return .object(payload)
    }

    static func app(event: OsaurusEvent, firedAt: Date, reason: AppEventReason, appVersion: String) -> JSONValue {
        var payload = base(event: event, firedAt: firedAt)
        payload["text"] = .string(reason.rawValue)
        payload["app"] = .object([
            "reason": .string(reason.rawValue),
            "app_version": .string(appVersion),
            "automation": .object(["id": .string(event.id.uuidString), "name": .string(event.name)]),
        ])
        return .object(payload)
    }

    static func macApp(
        event: OsaurusEvent, firedAt: Date, what: MacAppEvent, name: String, bundleID: String, pid: Int?
    ) -> JSONValue {
        var payload = base(event: event, firedAt: firedAt)
        payload["text"] = .string(what.sentence(name))
        payload["mac_app"] = .object([
            "event": .string(what.rawValue),
            "name": .string(name),
            "bundle_id": .string(bundleID),
            "pid": pid.map { .number(Double($0)) } ?? .null,
        ])
        return .object(payload)
    }

    /// `CFBundleShortVersionString`, or "dev" outside an app bundle.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

// MARK: - Bindings

public enum EventTemplate {
    // swiftlint:disable:next force_try
    private static let bindingPattern = try! NSRegularExpression(pattern: #"\{\{\s*([A-Za-z0-9_.\-]+)\s*\}\}"#)

    /// Every `{{path}}` in `template`.
    public static func references(in template: String) -> [String] {
        let range = NSRange(template.startIndex..., in: template)
        return bindingPattern.matches(in: template, range: range).compactMap {
            Range($0.range(at: 1), in: template).map { String(template[$0]) }
        }
    }

    /// The path when `template` is exactly one binding and nothing else.
    public static func singleBinding(_ template: String) -> String? {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = bindingPattern.firstMatch(in: trimmed, range: range),
            match.range == range,
            let path = Range(match.range(at: 1), in: trimmed)
        else { return nil }
        return String(trimmed[path])
    }

    /// The payload's top-level keys. A `{{…}}` whose first segment is not
    /// one of these is not a binding and is left as written, so instructions
    /// that predate events (or quote a template language) are untouched.
    public static let payloadRoots: Set<String> = EventSourceRegistry.payloadRoots

    static func isPayloadPath(_ path: String) -> Bool {
        let root = path.split(separator: ".", maxSplits: 1).first.map(String.init) ?? path
        return payloadRoots.contains(root)
    }

    /// `template` with every payload binding replaced by its value as text.
    /// Known roots with a missing value render as empty.
    public static func render(_ template: String, payload: JSONValue) -> String {
        render(template, payload: payload) { _, value in value }
    }

    /// `transform` gets each binding's path and text, and returns what goes in.
    static func render(
        _ template: String, payload: JSONValue, transform: (_ path: String, _ value: String) -> String
    ) -> String {
        let range = NSRange(template.startIndex..., in: template)
        let matches = bindingPattern.matches(in: template, range: range)
        guard !matches.isEmpty else { return template }
        var out = ""
        var cursor = template.startIndex
        for match in matches {
            guard let whole = Range(match.range, in: template), let path = Range(match.range(at: 1), in: template)
            else { continue }
            let binding = String(template[path])
            guard isPayloadPath(binding) else { continue }
            out += template[cursor..<whole.lowerBound]
            out += transform(binding, text(of: payload.value(atPath: binding)))
            cursor = whole.upperBound
        }
        out += template[cursor...]
        return out
    }

    /// The JSON value a template produces: the raw payload value for a
    /// single binding, the rendered text otherwise.
    public static func value(_ template: String, payload: JSONValue) -> JSONValue {
        if let path = singleBinding(template), isPayloadPath(path) {
            return payload.value(atPath: path) ?? .null
        }
        return .string(render(template, payload: payload))
    }

    static func text(of value: JSONValue?) -> String {
        switch value {
        case nil, .null?: return ""
        case .string(let s)?: return s
        case .bool(let b)?: return b ? "true" : "false"
        case .number(let n)?:
            if n.rounded() == n, abs(n) < 1e15 { return String(Int64(n)) }
            return String(n)
        case .array(let items)?:
            if items.allSatisfy({ $0.stringValue != nil }) {
                return items.compactMap(\.stringValue).joined(separator: "\n")
            }
            return JSONValue.array(items).compactJSONString
        case .object(let o)?:
            return JSONValue.object(o).compactJSONString
        }
    }
}
