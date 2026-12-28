//
//  AutomationNeedsAgentTests.swift
//  osaurus
//
//  Schedules and watchers run only with an agent the user created. The
//  editors used to offer "Default", which never ran and said nothing
//  (found on Rosy with build 109).
//

import Foundation
import Testing

@testable import OsaurusCore

struct AutomationNeedsAgentTests {
    @Test func onlyAnAgentTheUserCreatedCanRunAutomations() {
        #expect(!Agent.canRunAutomations(nil))
        #expect(!Agent.canRunAutomations(Agent.defaultId))
        #expect(Agent.canRunAutomations(UUID()))
    }

    @Test func theEditorsDoNotOfferTheDefaultAgent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in ["Views/Schedule/SchedulesView.swift", "Views/Watcher/WatchersView.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            #expect(!source.contains("Uses the default system behavior"), "\(path)")
            #expect(source.contains("Agent.canRunAutomations"), "\(path)")
        }
    }
}
