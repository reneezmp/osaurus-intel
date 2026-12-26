//
//  MemoryConsoleAgentMenuTests.swift
//  osaurusTests
//
//  The Memory console's agent menus list the default agent once (#3870).
//

import Testing

@testable import OsaurusCore

struct MemoryConsoleAgentMenuTests {
    @Test @MainActor func agentMenusListTheDefaultAgentOnce() {
        let custom = Agent(name: "Researcher")
        let others = MemoryManagementConsoleView.otherAgents(Agent.builtInAgents + [custom])

        #expect(!others.contains { $0.id == Agent.defaultId })
        #expect(others.last?.id == custom.id)
    }
}
