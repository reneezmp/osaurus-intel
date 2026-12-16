//
//  AgentAdvancedSettingsLanding.swift
//  osaurus
//
//  Upstream #3697 (batch 1, routes only): which settings-search anchors belong
//  to an agent's Advanced tab. Not wired into the view yet; batch 2 uses it to
//  open that tab before scrolling/glowing the anchor.
//

enum AgentAdvancedSettingsLanding {
    static func matches(_ anchor: String?) -> Bool {
        guard let anchor else { return false }
        return anchor.hasPrefix("agents.generation.") || anchor == "agents.deleteData"
            || anchor == "agents.delete"
    }
}
