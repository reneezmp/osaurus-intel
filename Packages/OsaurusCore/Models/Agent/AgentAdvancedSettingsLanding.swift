//
//  AgentAdvancedSettingsLanding.swift
//  osaurus
//
//  Upstream #3697: which settings-search anchors belong to an agent's Advanced
//  tab. `AgentsView` uses it to open an agent and select that tab before the
//  page scrolls to and glows the anchor.
//

import Foundation

enum AgentAdvancedSettingsLanding {
    static func matches(_ anchor: String?) -> Bool {
        guard let anchor else { return false }
        return anchor.hasPrefix("agents.generation.") || anchor == "agents.deleteData"
            || anchor == "agents.delete"
    }
}

extension AgentAdvancedSettingsLanding {
    /// The agent an Advanced-tab landing opens: the one that was open when the
    /// search began (when it is still a custom agent), else the first custom one.
    static func targetAgent(openAgentId: UUID?, customAgents: [Agent]) -> Agent? {
        if let openAgentId, let open = customAgents.first(where: { $0.id == openAgentId }) {
            return open
        }
        return customAgents.first
    }
}

/// The Advanced tab shows "Disable Tools" / "Disable Memory": a switch that is
/// ON when the feature is OFF. The stored/Abilities meaning is "enabled".
enum AgentFeatureSwitchMapping {
    static func disableIsOn(featureEnabled: Bool) -> Bool { !featureEnabled }
    static func featureEnabled(disableIsOn: Bool) -> Bool { !disableIsOn }
}

/// Settings-search anchors that live on an agent's Abilities tab (Memory Scope).
enum AgentAbilitiesSettingsLanding {
    static func matches(_ anchor: String?) -> Bool { anchor == "agents.memory.scope" }
}

/// Settings-search anchors on an agent's General tab (the Action Bar).
enum AgentGeneralSettingsLanding {
    static func matches(_ anchor: String?) -> Bool {
        anchor == "agents.actionBar" || anchor == "agents.actionBar.suggestPrompts"
    }
}
