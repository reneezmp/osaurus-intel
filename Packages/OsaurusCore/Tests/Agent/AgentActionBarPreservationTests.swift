//
//  AgentActionBarPreservationTests.swift
//  OsaurusCoreTests
//
//  Upstream #3695 / #3752 part 4 on Intel: an agent's own Action Bar entries
//  are never lost to hiding the bar, to adding more, or to a template or
//  bundle re-import. Pure data tests: nothing touches disk.
//

import Foundation
import Testing

@testable import OsaurusCore

private func actions(_ count: Int, prefix: String = "Action", source: String? = nil) -> [AgentQuickAction] {
    (1...count).map {
        AgentQuickAction(icon: "star", text: "\(prefix) \($0)", prompt: "Prompt \(prefix) \($0)", source: source)
    }
}

private func legacyAgentJSON(quickActions: String?) -> Data {
    var json = #"{"id":"\#(UUID().uuidString)","name":"Old","description":"","systemPrompt":"","#
    if let quickActions { json += #""chatQuickActions":\#(quickActions),"# }
    json += #""isBuiltIn":false,"createdAt":0,"updatedAt":0}"#
    return Data(json.utf8)
}

struct AgentActionBarPreservationTests {

    // MARK: Toggle

    @Test
    func hidingKeepsTheListAndShowingRestoresIt() throws {
        let own = actions(12)
        var agent = Agent(name: "MCP Helper", chatQuickActions: own)
        // What the Show Action Bar switch does: only the flag moves.
        agent.chatQuickActionsHidden = true
        #expect(agent.isActionBarHidden)
        #expect(agent.actionBarQuickActions(defaults: AgentQuickAction.defaultChatQuickActions).isEmpty)
        #expect(agent.chatQuickActions == own)

        let decoded0 = try JSONDecoder().decode(Agent.self, from: try JSONEncoder().encode(agent))
        #expect(decoded0.chatQuickActionsHidden == true)
        #expect(decoded0.chatQuickActions == own)

        var shown = decoded0
        shown.chatQuickActionsHidden = nil
        #expect(!shown.isActionBarHidden)
        #expect(shown.actionBarQuickActions(defaults: []) == own)
    }

    @Test
    func hidingTheDefaultsAndShowingThemAgain() {
        var agent = Agent(name: "A")
        #expect(agent.actionBarQuickActions(defaults: actions(2)).count == 2)
        agent.chatQuickActionsHidden = true
        #expect(agent.actionBarQuickActions(defaults: actions(2)).isEmpty)
        agent.chatQuickActionsHidden = nil
        #expect(agent.actionBarQuickActions(defaults: actions(2)).count == 2)
    }

    // MARK: Old files

    @Test
    func aListSavedEmptyByAnOlderBuildReadsAsHidden() throws {
        let agent = try JSONDecoder().decode(Agent.self, from: legacyAgentJSON(quickActions: "[]"))
        #expect(agent.chatQuickActionsHidden == nil)
        #expect(agent.isActionBarHidden)
        #expect(agent.ownQuickActions == nil)
        #expect(agent.actionBarQuickActions(defaults: AgentQuickAction.defaultChatQuickActions).isEmpty)
    }

    @Test
    func anAgentWithoutAListShowsTheDefaults() throws {
        let agent = try JSONDecoder().decode(Agent.self, from: legacyAgentJSON(quickActions: nil))
        #expect(agent.chatQuickActions == nil)
        #expect(!agent.isActionBarHidden)
        #expect(agent.actionBarQuickActions(defaults: actions(3)).count == 3)
    }

    @Test
    func legacyStartersDecodeAsUserOwned() throws {
        let json =
            #"[{"id":"\#(UUID().uuidString)","icon":"star","text":"Mine","prompt":"Do it"}]"#
        let agent = try JSONDecoder().decode(Agent.self, from: legacyAgentJSON(quickActions: json))
        #expect(agent.chatQuickActions?.count == 1)
        #expect(agent.chatQuickActions?.first?.source == nil)
        #expect(!agent.isActionBarHidden)
    }

    // MARK: Round trip and older builds

    @Test
    func roundTripKeepsFlagListAndSources() throws {
        var own = actions(2)
        own.append(contentsOf: actions(1, prefix: "Bundle", source: "bundle.x"))
        var agent = Agent(name: "A", chatQuickActions: own)
        agent.chatQuickActionsHidden = true
        let decoded = try JSONDecoder().decode(Agent.self, from: try JSONEncoder().encode(agent))
        #expect(decoded.chatQuickActions == own)
        #expect(decoded.chatQuickActions?.last?.source == "bundle.x")
        #expect(decoded.chatQuickActionsHidden == true)
    }

    @Test
    func nilFlagAndSourceAreNotWritten() throws {
        let agent = Agent(name: "A", chatQuickActions: actions(1))
        let object = try #require(
            (try JSONSerialization.jsonObject(with: JSONEncoder().encode(agent))) as? [String: Any])
        #expect(object["chatQuickActionsHidden"] == nil)
        let list = try #require(object["chatQuickActions"] as? [[String: Any]])
        #expect(list.first?["source"] == nil)
    }

    /// An older Intel build doesn't know the flag. What it sees is the same
    /// non-empty list it always read, so no starter is lost by reading (and it
    /// keeps the unknown key when it saves: `preservingUnknownFields`).
    @Test
    func newFileKeepsTheStartersWhereAnOlderBuildReadsThem() throws {
        var agent = Agent(name: "A", chatQuickActions: actions(3))
        agent.chatQuickActionsHidden = true
        let object = try #require(
            (try JSONSerialization.jsonObject(with: JSONEncoder().encode(agent))) as? [String: Any])
        #expect((object["chatQuickActions"] as? [[String: Any]])?.count == 3)
        #expect(object["chatQuickActionsHidden"] as? Bool == true)
    }

    @Test
    func showingTheBarAgainClearsTheKeyInTheFileEvenThoughTheOldFileHadIt() throws {
        var agent = Agent(name: "A", chatQuickActions: actions(2))
        agent.chatQuickActionsHidden = true
        let encoder = JSONEncoder()
        let existing = try encoder.encode(agent)
        agent.chatQuickActionsHidden = nil
        let merged = AgentManager.preservingUnknownFields(encoded: try encoder.encode(agent), existing: existing)
        let object = try #require((try JSONSerialization.jsonObject(with: merged)) as? [String: Any])
        #expect(object["chatQuickActionsHidden"] == nil)
        #expect((object["chatQuickActions"] as? [[String: Any]])?.count == 2)
    }

    // MARK: Append

    @Test
    func appendKeepsEveryExistingActionInOrderWithItsId() {
        let own = actions(12)
        var agent = Agent(name: "MCP Helper", chatQuickActions: own)
        let added = agent.appendQuickActions(actions(4, prefix: "New"))
        #expect(added == 4)
        #expect(Array(agent.chatQuickActions?.prefix(12) ?? []) == own)
        #expect(agent.chatQuickActions?.count == 16)
    }

    @Test
    func appendSkipsDuplicatesByLabelAndPrompt() {
        let own = actions(3)
        var agent = Agent(name: "A", chatQuickActions: own)
        let repeat0 = AgentQuickAction(icon: "bolt", text: "  ACTION 1 ", prompt: "prompt action 1")
        #expect(agent.appendQuickActions([repeat0, repeat0]) == 0)
        #expect(agent.chatQuickActions == own)
    }

    @Test
    func appendKeepsAHiddenBarHidden() {
        var agent = Agent(name: "A", chatQuickActions: [])
        #expect(agent.appendQuickActions(actions(2)) == 2)
        #expect(agent.chatQuickActions?.count == 2)
        #expect(agent.isActionBarHidden)
    }

    // MARK: Import merge

    @Test
    func importMergeKeepsUserStartersAndReplacesOnlyItsOwn() {
        let user = actions(2, prefix: "Mine")
        let oldFromTemplate = actions(2, prefix: "Old", source: "bundle.a")
        let fromOtherBundle = actions(1, prefix: "Other", source: "bundle.b")
        let existing = user + oldFromTemplate + fromOtherBundle
        let incoming =
            [
                AgentQuickAction(icon: "x", text: "mine 1", prompt: "PROMPT MINE 1"),  // duplicates a user starter
                AgentQuickAction(icon: "x", text: "Fresh", prompt: "Fresh prompt"),
            ]
        let merged = AgentQuickAction.mergingImported(incoming, from: "bundle.a", into: existing)
        #expect(Array(merged.prefix(2)) == user)
        #expect(!merged.contains { $0.text.hasPrefix("Old") })
        #expect(merged.contains(fromOtherBundle[0]))
        #expect(merged.filter { $0.source == "bundle.a" }.map(\.text) == ["Fresh"])
        #expect(merged.count == 4)
    }

    @Test
    func importIntoNothingStampsAndDeduplicates() {
        let twice = AgentQuickAction(icon: "x", text: "A", prompt: "B")
        let merged = AgentQuickAction.mergingImported([twice, twice], from: "t", into: nil)
        #expect(merged.count == 1)
        #expect(merged.first?.source == "t")
    }

    @Test
    func reimportOfAnAgentKeepsItsUserStartersAndItsHiddenBar() {
        var agent = Agent(name: "A", chatQuickActions: actions(3, prefix: "Mine"))
        agent.chatQuickActionsHidden = true
        let mine = agent.chatQuickActions
        agent.mergeImportedQuickActions(actions(2, prefix: "T"), from: "b1")
        #expect(Array(agent.chatQuickActions?.prefix(3) ?? []) == (mine ?? []))
        #expect(agent.chatQuickActions?.count == 5)
        #expect(agent.isActionBarHidden)
        // A second import replaces its own entries only.
        agent.mergeImportedQuickActions(actions(1, prefix: "T2"), from: "b1")
        #expect(agent.chatQuickActions?.count == 4)
        #expect(Array(agent.chatQuickActions?.prefix(3) ?? []) == (mine ?? []))
    }

    @Test
    func reimportOverALegacyEmptyListStaysHidden() {
        var agent = Agent(name: "A", chatQuickActions: [])
        agent.mergeImportedQuickActions(actions(2), from: "b1")
        #expect(agent.chatQuickActions?.count == 2)
        #expect(agent.isActionBarHidden)
        #expect(agent.actionBarQuickActions(defaults: actions(5)).isEmpty)
    }

    // MARK: Readers

    @Test @MainActor
    func duplicateRecordCarriesTheHiddenFlag() {
        var agent = Agent(name: "A", chatQuickActions: actions(2))
        agent.chatQuickActionsHidden = true
        let copy = AgentManager.duplicateRecord(from: agent, name: "A copy")
        #expect(copy.chatQuickActions == agent.chatQuickActions)
        #expect(copy.chatQuickActionsHidden == true)
    }

    @Test
    func phoneSyncAndPeersGetNothingForAHiddenBar() {
        var agent = Agent(name: "A", chatQuickActions: actions(2))
        #expect(HTTPHandler.clientQuickActions(for: agent)?.count == 2)
        agent.chatQuickActionsHidden = true
        #expect(HTTPHandler.clientQuickActions(for: agent)?.isEmpty == true)
        #expect(HTTPHandler.clientQuickActions(for: Agent(name: "Old", chatQuickActions: []))?.isEmpty == true)
        #expect(HTTPHandler.clientQuickActions(for: Agent(name: "Plain")) == nil)
    }

    /// Every reader of the Action Bar goes through the shared resolver: the
    /// chat empty state and the HTTP client list must not read the raw list.
    @Test
    func readersUseTheResolver() throws {
        let core = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let chatView = try String(contentsOf: core.appendingPathComponent("Views/Chat/ChatView.swift"), encoding: .utf8)
        #expect(chatView.contains("activeAgent.actionBarQuickActions("))
        #expect(!chatView.contains("activeAgent.chatQuickActions"))
        let http = try String(
            contentsOf: core.appendingPathComponent("Networking/IntelHTTPAgents.swift"), encoding: .utf8)
        #expect(http.contains("agent.isActionBarHidden"))
    }
}
