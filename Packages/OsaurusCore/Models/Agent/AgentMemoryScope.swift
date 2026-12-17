//
//  AgentMemoryScope.swift
//  osaurus
//
//  Intel addition (Renée, 2026-12-17): how far one agent's memory reaches.
//
//  Memory is user-wide by default, as upstream: `search_memory` searches every
//  agent's facts, episodes and transcripts unless the model passes an
//  `agent_id`. An agent set to `.thisAgentOnly` sees only the rows tagged with
//  its own id, and the model cannot widen that. Identity (Memory > Identity /
//  Your Overrides) is one user-level record and stays shared.
//

import Foundation

public enum AgentMemoryScope: String, Codable, Sendable, CaseIterable, Equatable {
    /// Today's behavior (nil on the agent means the same).
    case shared
    /// Recall and `search_memory` are limited to this agent's own rows.
    case thisAgentOnly
}

enum MemoryScopeResolver {
    /// The agent id string a memory read must be limited to, or nil when the
    /// agent shares memory (or is unknown, as for HTTP callers with no agent).
    static func restrictedAgentId(scope: AgentMemoryScope?, agentId: UUID?) -> String? {
        guard scope == .thisAgentOnly, let agentId else { return nil }
        return agentId.uuidString
    }

    /// Whether a stored row belongs to the restricted agent. nil `restricted`
    /// means a shared agent: everything passes, as before. For a scoped agent
    /// only a row tagged with exactly its id counts (UUID case ignored): rows
    /// with an empty or missing agent id, another agent's id, the Default
    /// agent's id or a `project-<uuid>` namespace are not its own. Queries
    /// already filter in SQL; this is the second, independent check applied
    /// to what a read returns.
    static func owns(rowAgentId: String?, restrictedTo restricted: String?) -> Bool {
        guard let restricted else { return true }
        guard let row = rowAgentId?.trimmingCharacters(in: .whitespacesAndNewlines), !row.isEmpty else {
            return false
        }
        return row.caseInsensitiveCompare(restricted) == .orderedSame
    }

    /// Reads the agent's saved scope. Only custom agents carry one: the
    /// built-in Default agent is never written to disk, so it stays shared.
    static func restrictedAgentId(for agentId: UUID?) -> String? {
        guard let agentId, let agent = AgentManager.shared.agent(for: agentId), !agent.isBuiltIn else { return nil }
        return restrictedAgentId(scope: agent.memoryScope, agentId: agentId)
    }

    /// Same, for an agent id that arrives as a string (the recall namespace).
    /// Namespaces such as `project-<uuid>` are not agents and return nil.
    static func restrictedAgentId(forNamespace agentId: String?) -> String? {
        guard let agentId, let uuid = UUID(uuidString: agentId) else { return nil }
        return restrictedAgentId(for: uuid)
    }
}
