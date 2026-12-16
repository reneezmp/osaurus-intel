//
//  SkillAddTool.swift
//  OsaurusCore — Skills
//
//  `add_skill` (upstream #3761): add a catalog skill an agent found through
//  `capabilities` search, after the person approves, and return it loaded so
//  the agent can use it in the same turn.
//
//  Intel's consent and safety rules for it:
//  - `PerCallApprovalTool`: every call shows its own card. No Always Allow,
//    no "Allow for This Task", no Never Ask, no global Auto-Allow can cover it
//    (`ToolApprovalSafety` excludes per-call tools, `effectivePolicy` forces
//    `.ask`).
//  - Refused, not asked, when nobody can answer: external/HTTP/MCP callers
//    (`externallyDeniedHostToolNames`), unattended schedules, background
//    tasks, subagents. `execute` re-checks this itself, so no caller can run
//    it without a card by skipping the engine.
//  - Adds only what the signed catalog lists, at the pinned commit, when the
//    downloaded `SKILL.md` matches the signed SHA-256 (`SkillCatalogService`).
//

import Foundation

final class SkillAddTool: OsaurusTool, PermissionedTool, PerCallApprovalTool, ApprovalFactsTool,
    @unchecked Sendable
{
    static let toolName = "add_skill"
    let name = SkillAddTool.toolName

    let description =
        "Add a skill from the Osaurus catalog that a `capabilities` search marked \"not installed\", "
        + "then get its instructions in the result. The user approves every add; if they decline, "
        + "continue without it and do not ask again for the same skill. Use only an id from those "
        + "search results."

    var requirements: [String] { [] }
    var defaultPermissionPolicy: ToolPermissionPolicy { .ask }

    let parameters: JSONValue? = .object([
        "type": .string("object"),
        "additionalProperties": .bool(false),
        "properties": .object([
            "skill": .object([
                "type": .string("string"),
                "description": .string("The catalog id from a \"not installed\" search result."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "description": .string("One line on how this skill helps with the user's request."),
            ]),
        ]),
        "required": .array([.string("skill")]),
    ])

    init() {}

    /// Whether this run may see catalog suggestions and `add_skill`: the
    /// switch is on and the catalog is set up, a person is present to answer
    /// the card, and the agent is a custom one (not the Orchestrator).
    @MainActor
    static func suggestionsAllowed(agentId: UUID?) -> Bool {
        guard SkillCatalogService.shared.agentSuggestionsEnabled, SkillCatalogService.shared.isConfigured,
            let agentId, agentId != Agent.defaultId
        else { return false }
        return ChatExecutionContext.hasPersonPresent
    }

    /// The catalog skill `id` names, from the on-device verified cache.
    @MainActor
    static func catalogSkill(id: String) -> SkillCatalogEntry? {
        let catalog = SkillCatalogService.shared
        catalog.loadCachedIndexes()
        return catalog.entry(id: id)
    }

    /// What the approval card shows: the catalog's own facts for the id the
    /// model named (publisher, where it is pinned, the checked digest), not
    /// the model's words. Side-effect free.
    func approvalFacts(argumentsJSON: String) async -> String? {
        guard let id = Self.skillId(from: argumentsJSON) else { return nil }
        return await MainActor.run { () -> String? in
            guard let entry = Self.catalogSkill(id: id) else { return nil }
            var facts: [String: Any] = [
                "skill": entry.name,
                "publisher": entry.publisher,
                "description": entry.summary,
                "source": "\(entry.repo) at \(entry.commit.prefix(10)), \(entry.path)",
                "checked": "SKILL.md must match SHA-256 \(entry.sha256.prefix(12))…",
            ]
            if let license = entry.license { facts["license"] = license }
            if let reason = Self.reason(from: argumentsJSON) { facts["reason"] = reason }
            guard let data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        }
    }

    func execute(argumentsJSON: String) async throws -> String {
        let argsReq = requireArgumentsDictionary(argumentsJSON, tool: name)
        guard case .value(let args) = argsReq else { return argsReq.failureEnvelope ?? "" }
        let idReq = requireString(args, "skill", expected: "catalog skill id", tool: name)
        guard case .value(let rawId) = idReq else { return idReq.failureEnvelope ?? "" }
        let id = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        let agentId = ChatExecutionContext.currentAgentId

        enum Lookup { case found(SkillCatalogEntry), unavailable, missing }
        let lookup: Lookup = await MainActor.run {
            guard Self.suggestionsAllowed(agentId: agentId) else { return .unavailable }
            guard let entry = Self.catalogSkill(id: id) else { return .missing }
            return .found(entry)
        }
        let entry: SkillCatalogEntry
        switch lookup {
        case .found(let found):
            entry = found
        case .unavailable:
            return ToolEnvelope.failure(
                kind: .rejected,
                message: "Adding skills is not available in this conversation. Continue without it.",
                tool: name,
                retryable: false
            )
        case .missing:
            return ToolEnvelope.failure(
                kind: .notFound,
                message: "No catalog skill '\(id)'. Use an id from a \"not installed\" search result.",
                field: "skill",
                tool: name,
                retryable: false
            )
        }

        let skill: Skill
        do {
            guard let added = try await SkillCatalogService.shared.add(entry).first else {
                throw SkillCatalogError.notAddable(entry.name)
            }
            skill = added
        } catch let error as SkillCatalogError {
            return ToolEnvelope.failure(
                kind: .executionError,
                message: "Could not add '\(entry.name)': \(error.localizedDescription)",
                tool: name,
                retryable: false
            )
        } catch {
            return ToolEnvelope.failure(
                kind: .executionError,
                message: "Could not add '\(entry.name)': \(error.localizedDescription)",
                tool: name,
                retryable: true
            )
        }

        let body = await SkillManager.shared.buildFullInstructions(for: skill)
        return ToolEnvelope.success(
            tool: name,
            text: "Added skill \"\(skill.name)\" from \(entry.publisher). It is installed as "
                + "`skill/\(skill.name)` and loaded below; follow it now.\n\n## Skill: \(skill.name)\n\(body)"
        )
    }

    private static func arguments(_ json: String) -> [String: Any]? {
        json.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func skillId(from json: String) -> String? {
        (arguments(json)?["skill"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func reason(from json: String) -> String? {
        guard let reason = (arguments(json)?["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !reason.isEmpty
        else { return nil }
        return String(reason.prefix(300))
    }
}

extension ChatExecutionContext {
    /// A person is chatting in the app right now and can answer a card: not an
    /// external, unattended, background, headless, or delegated run. Intel's
    /// in-app chat binds no `currentSessionSource`, so nil counts as chat.
    static var hasPersonPresent: Bool {
        guard !isExternalSurface, !isUnattendedDispatch, !approvalCardUnanswerable,
            currentBackgroundId == nil, !SubagentSession.isActive
        else { return false }
        return currentSessionSource == nil || currentSessionSource == .chat
    }
}
