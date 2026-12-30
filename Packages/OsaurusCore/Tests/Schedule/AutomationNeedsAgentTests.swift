//
//  AutomationNeedsAgentTests.swift
//  osaurus
//
//  Automations (schedules and watchers included) run only with an agent the user created. The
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
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        for path in ["Views/Event/AutomationEditorSheet.swift", "Views/Event/AutomationFormComponents.swift"] {
            #expect(!(try source(path)).contains("Uses the default system behavior"), "\(path)")
        }
        for path in ["Views/Event/AutomationEditorSheet.swift", "Views/Event/AutomationDraft.swift"] {
            #expect(try source(path).contains("Agent.canRunAutomations"), "\(path)")
        }
    }
}
