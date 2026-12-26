//
//  IntelBrowserUseSamplingTests.swift
//  osaurusTests
//
//  #3836: Browser Use runs on the agent's temperature and Max Tokens.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel Browser Use sampling (#3836)", .serialized)
struct IntelBrowserUseSamplingTests {
    @Test @MainActor func theAgentsTemperatureAndMaxTokensAreUsed() async throws {
        var agent = Agent(name: "Browser sampling \(UUID().uuidString.prefix(8))")
        agent.temperature = 0.25
        agent.maxTokens = 1234
        AgentManager.shared.add(agent)
        let sampling = BrowserUseKind.sampling(for: agent.id)
        _ = await AgentManager.shared.delete(id: agent.id)
        #expect(sampling.temperature == 0.25)
        #expect(sampling.maxTokens == 1234)
    }
}
