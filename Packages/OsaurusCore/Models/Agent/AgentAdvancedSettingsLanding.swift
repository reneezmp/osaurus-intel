//
//  AgentAdvancedSettingsLanding.swift
//  osaurus
//
//  Upstream #3697: which settings-search anchors belong to an agent's Advanced
//  tab. `AgentsView` uses it to open an agent and select that tab before the
//  page scrolls to and glows the anchor.
//

enum AgentAdvancedSettingsLanding {
    static func matches(_ anchor: String?) -> Bool {
        guard let anchor else { return false }
        return anchor.hasPrefix("agents.generation.") || anchor == "agents.deleteData"
            || anchor == "agents.delete"
    }
}
