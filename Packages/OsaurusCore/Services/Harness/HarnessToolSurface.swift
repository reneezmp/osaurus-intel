//
//  HarnessToolSurface.swift
//  osaurus
//
//  The Osaurus tools an agent's harness process gets over the MCP bridge
//  (upstream #3478, "Use Osaurus Tools"): what the agent's own tool settings
//  allow, less what only Osaurus's own loop can run or show.
//
//  This only decides which names the harness token lists. Every call still
//  arrives on `/mcp/call` as an external surface, so `.ask` tools are refused
//  there (the app's approval card can't be answered by the harness), the
//  external deny list applies, and the read-only working folder and per-tool
//  policy are checked by `ToolRegistry.execute` as for any other caller.
//
//  Intel differences: no Architect or `run_workflow` surface (Deferred);
//  Intel's delegation tools are never offered; the surface is built from the
//  live registry and the agent's tool list instead of upstream's
//  `SystemPromptComposer` / grant snapshot.
//

import Foundation

@MainActor
enum HarnessToolSurface {
    /// Tools a harness turn can call but never show: their result becomes a
    /// chat card only when Osaurus's own loop post-processes it.
    nonisolated static let chatRenderedToolNames: Set<String> = [
        "share_artifact", "image", "video", "render_chart",
    ]

    /// Capability search tools (Intel's `ToolRegistry` doesn't compile
    /// upstream's `capabilityToolNames`): meaningless outside Osaurus's loop.
    nonisolated static let capabilityToolNames: Set<String> = [
        "capabilities", "capabilities_discover", "capabilities_load",
    ]

    /// Intel's Orchestrator delegation tools run Osaurus's own sub-loop on a
    /// built-in model, which a harness agent does not have.
    nonisolated static let delegationToolNames: Set<String> = [
        IntelOrchestratorDelegationTool.toolName, IntelOrchestratorTargetsTool.toolName,
    ]

    /// Every name a harness token for `agentId` may call. Empty when the
    /// agent's tools are off.
    static func names(agentId: UUID, allowsConfigWrites: Bool) -> Set<String> {
        let manager = AgentManager.shared
        // Intel has no `effectiveCapabilities`: the Default agent always has
        // tools, a custom agent follows its own switch.
        if agentId != Agent.defaultId, manager.agent(for: agentId)?.disableTools == true { return [] }
        var names = Set(ToolRegistry.shared.listTools().filter(\.enabled).map(\.name))
        if let scope = manager.effectiveEnabledToolNames(for: agentId) {
            names.formIntersection(scope)
        }
        names.formUnion(ClaudeCodeConfiguration.osaurusReadOnlyTools)
        if allowsConfigWrites { names.insert(HarnessGrantStore.configWriteToolName) }
        return filtered(names, allowsConfigWrites: allowsConfigWrites)
    }

    /// What no harness token may list, whatever the agent's settings say.
    /// `osaurus_config` and `osaurus_import` need the config-writes switch.
    nonisolated static func filtered(_ names: Set<String>, allowsConfigWrites: Bool = false) -> Set<String> {
        var out: Set<String> = names
        let denied: [Set<String>] = [
            HarnessGrantStore.deniedToolNames,
            HarnessGrantStore.builtInLoopToolNames,
            ToolRegistry.externallyDeniedToolNames,
            capabilityToolNames,
            delegationToolNames,
            chatRenderedToolNames,
        ]
        for set in denied { out.subtract(set) }
        if !allowsConfigWrites {
            out.subtract([HarnessGrantStore.configWriteToolName, "osaurus_import"])
        }
        return out
    }
}
