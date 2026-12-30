//
//  EventModelIntelTests.swift
//  osaurus
//
//  The automation file format (docs/AUTOMATIONS_INTEL.md): what Intel writes
//  reads back the same, and a file of a kind Intel lacks does not decode.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Automation file format (Intel)")
struct EventModelIntelTests {
    private func roundTrip(_ event: OsaurusEvent) throws -> OsaurusEvent {
        try EventStore.decoder.decode(OsaurusEvent.self, from: EventStore.encoder.encode(event))
    }

    private static let stamp = Date(timeIntervalSince1970: 1_790_000_000)

    private func event(_ source: EventSource, _ action: EventAction) -> OsaurusEvent {
        OsaurusEvent(name: "Test", source: source, action: action, createdAt: Self.stamp, updatedAt: Self.stamp)
    }

    @Test func everyKindRoundTrips() throws {
        let sources: [EventSource] = [
            .schedule(.init(frequency: .daily(hour: 9, minute: 30))),
            .folder(.init(path: "/tmp/x", recursive: true)),
            .rss(.init(url: "https://example.com/feed.xml", pollIntervalSeconds: 600)),
            .runFailed(.init()),
            .app(.init(reasons: [.appLaunched, .automationEnabled])),
            .macApp(.init(bundleID: "com.apple.dt.Xcode", name: "Xcode", events: [.launched, .quit])),
        ]
        #expect(Set(sources.map(\.kind)) == Set(EventSourceKind.allCases))
        for source in sources {
            let agent = event(source, .agent(.init(target: .local(UUID()), instructions: "Go {{text}}")))
            #expect(try roundTrip(agent) == agent)
            let prompt = event(source, .prompt(.init(instructions: "Sum up", model: "m")))
            #expect(try roundTrip(prompt) == prompt)
        }
    }

    @Test(arguments: ["webhook", "sse", "email", "channel_message", "from_the_future"])
    func aKindIntelLacksDoesNotDecode(kind: String) throws {
        let base = event(.app(.init()), .prompt(.init(instructions: "x")))
        var json = try #require(
            JSONSerialization.jsonObject(with: EventStore.encoder.encode(base)) as? [String: Any])
        json["source"] = ["kind": kind]
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: (any Error).self) { try EventStore.decoder.decode(OsaurusEvent.self, from: data) }
    }

    @Test func aWorkflowActionDoesNotDecode() throws {
        let base = event(.app(.init()), .prompt(.init(instructions: "x")))
        var json = try #require(
            JSONSerialization.jsonObject(with: EventStore.encoder.encode(base)) as? [String: Any])
        json["action"] = ["kind": "workflow", "workflow": ["workflowID": UUID().uuidString]]
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: (any Error).self) { try EventStore.decoder.decode(OsaurusEvent.self, from: data) }
    }

    @Test func busySchedulesAndFoldersSkipInsteadOfPilingUp() {
        for kind in [EventSourceKind.schedule, .folder, .app, .macApp] {
            #expect(EventDeliveryPolicy.defaults(for: kind).maxQueued == 0)
            #expect(EventDeliveryPolicy.defaults(for: kind).mode == .serial)
        }
        #expect(EventDeliveryPolicy.defaults(for: .rss).dedupe == .durable)
    }

    @Test func templatesFillKnownValuesAndLeaveOtherBracesAlone() {
        let e = event(.folder(.init(path: "/tmp/x")), .agent(.init()))
        let payload = EventPayload.folder(
            event: e, firedAt: Self.stamp, path: "/tmp/x", changedPaths: ["/tmp/x/a.txt", "/tmp/x/b.txt"])
        #expect(
            EventTemplate.render("{{folder.path}}: {{ text }} {{jinja.name}}", payload: payload)
                == "/tmp/x: /tmp/x/a.txt\n/tmp/x/b.txt {{jinja.name}}")
    }

    @Test func pathFilterMatchesNamesAndIgnoresRunsWithoutAList() {
        let e = event(.folder(.init(path: "/tmp/x")), .agent(.init()))
        func payload(_ paths: [String]) -> JSONValue {
            EventPayload.folder(event: e, firedAt: Self.stamp, path: "/tmp/x", changedPaths: paths)
        }
        let filter = EventFilter(pathGlobs: ["*.pdf"])
        #expect(EventMatcher.filterRejection(filter, payload: payload(["/tmp/x/a.pdf"])) == nil)
        #expect(EventMatcher.filterRejection(filter, payload: payload(["/tmp/x/a.pdf (removed)"])) == nil)
        #expect(EventMatcher.filterRejection(filter, payload: payload(["/tmp/x/a.txt"])) == "filtered:path_globs")
        #expect(EventMatcher.filterRejection(filter, payload: payload([])) == nil)
    }

    @Test func everyKindHasASampleForItsTriggerValues() {
        for kind in EventSourceKind.allCases {
            let source: EventSource =
                switch kind {
                case .schedule: .schedule(.init(frequency: .hourly(minute: 0)))
                case .folder: .folder(.init(path: "/tmp/x"))
                case .rss: .rss(.init())
                case .runFailed: .runFailed(.init())
                case .app: .app(.init())
                case .macApp: .macApp(.init())
                }
            let sample = EventTriggerValues.samplePayload(for: event(source, .agent(.init())), now: Self.stamp)
            for value in EventTriggerValues.catalog(for: kind, sample: sample) {
                #expect(sample.value(atPath: value.path) != nil, "\(kind) lacks \(value.path)")
            }
        }
    }
}
