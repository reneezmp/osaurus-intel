//
//  IntelToolScopeGate.swift
//  osaurus
//
//  Upstream's tool scope gate (`ToolRegistry.execute` with a
//  `toolExecutionScope`: #2018, #2145, #2279, #2309) for Intel's engine. A
//  call to a tool the request didn't offer is never run. Upstream answers it
//  with a `tool_not_found` envelope and the loop goes on, so the model gets
//  one correction (an identical repeat is replayed by the harness). Intel's
//  engine used to end the turn with "The provider requested a tool that was
//  not offered". The envelope says what the model can do next, without naming
//  tools the agent was not given:
//  - a write tool while the folder is read only: say so;
//  - a folder tool with no folder attached: attach one;
//  - an Apple app tool: where its switch is;
//  - an enabled capability one load away: `capabilities` with its id;
//  - a plugin group id called as a function (#2309): load the group;
//  - anything else: the opaque refusal.
//

import Foundation

enum IntelToolScopeGate {
    /// Upstream `ToolRegistry.coreWorkspaceToolNames`.
    static let coreWorkspaceToolNames: Set<String> = [
        "file_read", "file_search", "file_write", "file_edit", "shell_run",
    ]

    /// Upstream `ToolRegistry.hallucinatedFetchToolNames` (#2625). Lowercase.
    static let hallucinatedFetchToolNames: Set<String> = [
        "web_fetch", "webfetch", "fetch", "fetch_url", "fetch_page",
        "fetch_webpage", "http_get", "get_url", "get_webpage", "read_url",
        "read_webpage", "visit_page", "load_url", "url_fetch",
    ]

    @MainActor
    static func envelope(forUnofferedCall name: String, offered: [Tool]?, agentId: UUID?) -> String {
        let offeredNames = Set((offered ?? []).map(\.function.name))
        let catalog: CapabilityCatalog =
            (offeredNames.contains(CapabilitiesTool.toolName) && agentId != nil)
            ? CapabilityCatalog.build(agentId: agentId!) : .empty
        return envelope(
            forUnofferedCall: name, offeredNames: offeredNames, agentId: agentId, catalog: catalog,
            isRegistered: ToolRegistry.shared.isRegistered(name))
    }

    /// Pure form (tests pass their own catalog).
    static func envelope(
        forUnofferedCall name: String,
        offeredNames: Set<String>,
        agentId: UUID?,
        catalog: CapabilityCatalog,
        isRegistered: Bool = false
    ) -> String {
        // A read-only working folder strips its write tools from the schema,
        // so they land here. Must precede the "no folder" answer: the folder
        // is attached, just read only (upstream #3389).
        if ReadOnlyWorkingFolder.appliesToCurrentRun,
            ToolRegistry.readOnlyFolderBlockedToolNames.contains(name)
        {
            return ToolRegistry.readOnlyFolderEnvelope(tool: name)
        }
        // Folder tools first: their only next step is user-facing (attach a
        // folder), never a loader round-trip (upstream). Intel has no
        // Autonomous execution, so that alternative is not named.
        if coreWorkspaceToolNames.contains(name) {
            return ToolErrorEnvelope(
                kind: .toolNotFound,
                reason:
                    "\(name) needs a working folder attached to THIS chat and there is none "
                    + "(this chat has no folder, or its folder was cleared). "
                    + PromptWorkingFolderTool.attachFolderSteer
                    + " An attached folder also becomes the agent's Working Folder for "
                    + "future chats and background runs. Until then, deliver file content with "
                    + "share_artifact and say why.",
                toolName: name,
                retryable: false
            ).toJSONString()
        }
        if let app = AppleApp.app(forTool: name) {
            return appleAppOffEnvelope(tool: name, app: app, agentId: agentId)
        }
        let canLoad = offeredNames.contains(CapabilitiesTool.toolName)
        if canLoad, catalog.tools.contains(where: { $0.name == name }) {
            return ToolErrorEnvelope(
                kind: .toolNotFound,
                reason:
                    "\(name) exists but is not loaded in this conversation. "
                    + "Call capabilities with ids: [\"tool/\(name)\"] to load it, "
                    + "then retry this call.",
                toolName: name,
                retryable: true
            ).toJSONString()
        }
        if canLoad, let group = groupCalledAsFunction(name, catalog: catalog) {
            return ToolErrorEnvelope(
                kind: .toolNotFound,
                reason:
                    "'\(name)' is a capability id for a plugin group, not a callable "
                    + "function. Call capabilities with {\"ids\":[\"plugin/\(group.id)\"]} to "
                    + "load it, then call one of the loaded tool names to continue.",
                toolName: name,
                retryable: true
            ).toJSONString()
        }
        // Upstream #2625: fetch-tool names imported from other harnesses
        // (`web_fetch`, `fetch_url`, ...) are steered to `search_and_extract`,
        // but only when this request already offers it (nothing withheld is
        // leaked; a nil/empty offer keeps the opaque refusal), the name has no
        // real registration (a plugin/MCP tool claiming it wins; the caller
        // passes `isRegistered`), and no plugin group shares the name (the
        // group rescue above keeps precedence). Browser- and shell-intent
        // names are deliberately not steered.
        if !isRegistered, hallucinatedFetchToolNames.contains(name.lowercased()),
            offeredNames.contains("search_and_extract")
        {
            return ToolErrorEnvelope(
                kind: .toolNotFound,
                reason:
                    "There is no '\(name)' tool. To fetch a web page, call search_and_extract "
                    + "with {\"urls\": [\"<url>\"]} — it fetches the pages and returns their "
                    + "readable content. To find sources first, call web_search.",
                toolName: name,
                retryable: true
            ).toJSONString()
        }
        return ToolErrorEnvelope(
            kind: .toolNotFound,
            reason: "\(name) is not available in this conversation.",
            toolName: name,
            retryable: false
        ).toJSONString()
    }

    /// Upstream `groupIdCallRescueEnvelope`: `plugin/<id>` or a bare group id
    /// copied into the function name. Only a group this agent may load (the
    /// catalog is already filtered to enabled, allowed tools) is named.
    static func groupCalledAsFunction(_ guessedName: String, catalog: CapabilityCatalog) -> CapabilityCatalog.Group? {
        let bare: String
        if guessedName.hasPrefix("plugin/") {
            bare = String(guessedName.dropFirst("plugin/".count))
        } else {
            guard !guessedName.contains("/") else { return nil }
            bare = guessedName
        }
        guard !bare.isEmpty else { return nil }
        let slug = CapabilityCatalog.slug(bare)
        return catalog.groups.first { ($0.id == bare || $0.id == slug) && !$0.tools.isEmpty }
    }

    /// Upstream `ToolRegistry.appleAppOffRefusal` (#3445), with Intel's location
    /// of the switch (Agents › Abilities › Apple Apps). The Default agent has no
    /// Apple Apps switch of its own, so its refusal is a correctable
    /// `tool_not_found` steer toward the path it does have (delegate to a custom
    /// agent, or do the task without it). A custom agent's switch is real and
    /// only the person can flip it, so that refusal stays terminal.
    static func appleAppOffRefusal(
        tool: String, app: AppleApp, agentId: UUID?
    ) -> (kind: ToolEnvelope.Kind, message: String) {
        guard let agentId else {
            return (
                .rejected,
                "'\(tool)' belongs to the built-in \(app.displayName) app and only runs inside an Osaurus agent that has \(app.displayName) enabled."
            )
        }
        if agentId == Agent.defaultId {
            return (
                .toolNotFound,
                "'\(tool)' belongs to the built-in \(app.displayName) app. The Default agent never uses Apple app tools itself. "
                    + "Delegate the \(app.displayName) part with spawn_agent to a custom agent that has \(app.displayName) enabled, "
                    + "or do the task without it and say which step needs \(app.displayName)."
            )
        }
        return (
            .rejected,
            "'\(tool)' belongs to the built-in \(app.displayName) app, which is off for this agent. It cannot be loaded with capabilities. Ask the user to turn on \(app.displayName) under this agent's Abilities → Apple Apps, then retry."
        )
    }

    /// Upstream `ToolRegistry.appleAppOffEnvelope`.
    static func appleAppOffEnvelope(tool: String, app: AppleApp, agentId: UUID?) -> String {
        let refusal = appleAppOffRefusal(tool: tool, app: app, agentId: agentId)
        return ToolEnvelope.failure(
            kind: refusal.kind, message: refusal.message, tool: tool, retryable: false,
            metadata: ["apple_app": app.rawValue]
        )
    }
}
