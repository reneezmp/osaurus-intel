import Foundation
import Testing

@testable import OsaurusCore

/// 2026-11-28: with Web Search on, agents that had a saved tool list got no
/// web tools and were refused if they called one.
@Suite("Intel switch-granted tools", .serialized)
struct IntelSwitchGrantedToolsTests {
    private static let web: Set<String> = ["web_search", "search_and_extract"]

    private static func addAgent(
        mode: ToolSelectionMode, saved: [String]?, switchesOn: Bool
    ) -> Agent {
        var settings = AgentSettings.defaultDisabled
        settings.webSearchEnabled = switchesOn
        settings.renderChartEnabled = switchesOn
        settings.searchMemoryEnabled = switchesOn
        settings.speakEnabled = switchesOn
        settings.imageEnabled = switchesOn
        settings.videoEnabled = switchesOn
        settings.appleScriptEnabled = switchesOn
        settings.browserUseEnabled = switchesOn
        let agent = Agent(
            name: "Switch grant \(UUID().uuidString)",
            toolSelectionMode: mode,
            manualToolNames: saved,
            settings: settings
        )
        AgentManager.shared.add(agent)
        return agent
    }

    private static func offered(_ agent: Agent) async -> Set<String> {
        let context = await SystemPromptComposer.composeChatContext(agentId: agent.id, query: "hi")
        return Set(context.tools.map(\.function.name))
    }

    @MainActor
    @Test("A saved tool list never hides a built-in the agent's switches grant", arguments: [
        ToolSelectionMode.auto, ToolSelectionMode.manual,
    ])
    func savedListKeepsSwitchedOnBuiltIns(mode: ToolSelectionMode) async throws {
        try await ChatHistoryTestStorage.run {
            let unsaved = Self.addAgent(mode: mode, saved: nil, switchesOn: true)
            let saved = Self.addAgent(mode: mode, saved: [], switchesOn: true)
            let isBuiltIn: (String) -> Bool = { ToolRegistry.shared.isBuiltInTool($0) }
            let before = await Self.offered(unsaved).filter(isBuiltIn)
            let after = await Self.offered(saved).filter(isBuiltIn)
            #expect(after.isSuperset(of: Self.web))
            #expect(before.subtracting(after).isEmpty, "hidden by a saved list: \(before.subtracting(after).sorted())")
            _ = await AgentManager.shared.delete(id: unsaved.id)
            _ = await AgentManager.shared.delete(id: saved.id)
        }
    }

    @MainActor
    @Test("Web tools stay out when Web Search is off")
    func switchOffStillHidesWebTools() async throws {
        try await ChatHistoryTestStorage.run {
            let agent = Self.addAgent(mode: .auto, saved: [], switchesOn: false)
            #expect(await Self.offered(agent).isDisjoint(with: Self.web))
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    @Test("A saved list doesn't get web tools refused at run time; the switch still does")
    func dispatchFollowsTheSwitch() async throws {
        for on in [true, false] {
            let agent = Self.addAgent(mode: .auto, saved: [], switchesOn: on)
            for name in Self.web.sorted() {
                // Empty arguments fail validation before any network use.
                let result = try await ChatExecutionContext.$currentAgentId.withValue(agent.id) {
                    try await ToolRegistry.shared.execute(name: name, argumentsJSON: "{}")
                }
                #expect(result.contains("not assigned to the active agent") == !on)
            }
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }
}
