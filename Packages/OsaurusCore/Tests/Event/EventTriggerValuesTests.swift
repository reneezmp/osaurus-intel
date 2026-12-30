//
//  EventTriggerValuesTests.swift
//  osaurusTests
//
//  The values each trigger exposes, and their examples from a sample.
//  (Upstream's cases are for webhooks and workflow inputs, not on Intel.)
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite
struct EventTriggerValuesTests {
    @Test func eachTriggerListsItsOwnValuesPlusTheCommonOnes() {
        let schedule = EventTriggerValues.catalog(for: .schedule).map(\.path)
        #expect(schedule == ["schedule.scheduled_for", "text", "fired_at", "event.name"])
        let folder = EventTriggerValues.catalog(for: .folder).map(\.path)
        #expect(folder.prefix(2) == ["folder.changed_paths", "folder.path"])
        #expect(EventTriggerValues.catalog(for: .rss).first?.template == "{{feed.item.title}}")
    }

    @Test func aSampleGivesExamples() {
        let event = OsaurusEvent(
            name: "News", source: .rss(RSSSourceConfig()), action: .prompt(PromptEventAction(instructions: "x")))
        let values = EventTriggerValues.catalog(for: .rss, sample: EventTriggerValues.samplePayload(for: event))
        #expect(values.first { $0.path == "event.name" }?.example == "News")
        #expect(values.first { $0.path == "feed.url" }?.example == "https://example.com/feed.xml")
    }
}
