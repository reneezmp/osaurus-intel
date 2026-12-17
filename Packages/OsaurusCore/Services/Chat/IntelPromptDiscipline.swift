//
//  IntelPromptDiscipline.swift
//  osaurus
//
//  Upstream's static discipline sections for Intel's chat composer
//  (`SystemPromptComposer.composeChatContext` in IntelDataConformers).
//  Upstream's composer (`SystemPromptComposer.swift`, not compiled on Intel)
//  appends them in this order and with these gates (#1317, #1430; texts at
//  `bce907045`):
//  - Model family guidance: any chat with tools on, picked by the model id.
//  - Grounding: any non-empty tool schema. The discovery-aware variant names
//    `capabilities_discover`; Intel offers the `capabilities` gateway, so it
//    gets the base variant, as upstream's gateway schemas do.
//  - Code style: a file-authoring tool is offered.
//  - Risk-aware actions: a tool that edits files or runs commands is offered.
//  - Content you read (#3710): a file, mail, messages or shell tool is offered.
//  - Agent loop: `todo`, `complete`, `clarify` or `share_artifact` is offered.
//
//  Lean path (#2250): none of these render for a custom agent or a folder
//  chat; see `usesLeanPath`.
//
//  Not here: Secret handling, Self-improvement and the sandbox discovery
//  ladder are sandbox-only (no containers on Intel). Bulk edits (upstream
//  `bulkEditGuidance`) is not rendered: upstream's final Classic appends it
//  only in a branch no chat reaches (a folder chat takes the lean path), and
//  its redaction steering is `SystemPromptTemplates.folderRedactionLine`,
//  shown when `redact_file` is callable (W-privacy-filter stage 5). Intel
//  doesn't size models by context class, so the compact variants (upstream:
//  small local windows) are never chosen.
//

import Foundation

enum IntelPromptDiscipline {
    struct Section: Equatable {
        let id: String
        let label: String
        let text: String
    }

    /// Upstream `SystemPromptComposer.mutationToolNames` (Intel has no
    /// sandbox tools; the names stay so the sets read the same).
    static let mutationToolNames: Set<String> = [
        "sandbox_write_file", "sandbox_exec", "sandbox_install",
        "file_write", "file_edit", "shell_run",
    ]

    /// Upstream `SystemPromptComposer.codeEditToolNames`.
    static let codeEditToolNames: Set<String> = [
        "sandbox_write_file", "file_write", "file_edit",
    ]

    /// Upstream `SystemPromptComposer.externalContentToolNames` (#3710):
    /// tools whose results carry text someone other than the user wrote.
    /// `web_search` / `search_and_extract` are left out, as upstream does:
    /// they mark their own results untrusted.
    static let externalContentToolNames: Set<String> = [
        "file_read", "file_search", "shell_run",
        "sandbox_read_file", "sandbox_exec",
        "mail_list", "mail_read", "mail_search", "mail_thread",
        "messages_conversations", "messages_read", "messages_search", "messages_unread",
    ]

    /// Upstream `appendUntrustedContentSection` (#3710). Applies on the lean
    /// path too, where `sections` returns nothing; the composer appends it
    /// there after the sandbox sections.
    static func untrustedContentSection(toolNames: Set<String>, toolsOff: Bool) -> Section? {
        guard !toolsOff, !toolNames.isDisjoint(with: externalContentToolNames) else { return nil }
        return Section(
            id: "untrustedContent", label: L("Content You Read"),
            text: SystemPromptTemplates.untrustedContentGuidance)
    }

    /// Tools a model can improvise a "notes" write with when it cannot save
    /// to memory: the folder picker, the file tools and the shell.
    static let noteImprovisationToolNames: Set<String> = [
        "prompt_working_folder", "file_write", "file_edit", "shell_run",
    ]

    /// Intel adaptation (Rosy build 92, "Recall off"): without `remember` in
    /// the schema (Memory Recall off, or Memory off) a model asked to
    /// "remember that ..." reached for `prompt_working_folder` to write a
    /// notes file. Upstream has no such section; `remember` is simply absent
    /// there too. Only rendered when something could be misused for it.
    static func memorySaveOffSection(
        toolNames: Set<String>, toolsOff: Bool, memoryOff: Bool
    ) -> Section? {
        guard !toolsOff, !toolNames.contains("remember"),
            !toolNames.isDisjoint(with: noteImprovisationToolNames)
        else { return nil }
        let why =
            memoryOff
            ? "Memory is turned off"
            : "Memory Recall is turned off for this agent"
        let text = """


            ## Saving to memory
            You cannot save anything to long-term memory in this chat (\(why)). If the user asks you             to remember something, say briefly that memory is off and they can turn it on (Settings,             Memory; or this agent's Memory Recall switch). Do not save it in a file, a notes document             or a folder, and do not ask for a folder, unless the user asks for a file. Use what they             said in this conversation.
            """
        return Section(id: "memorySaveOff", label: "Saving to Memory", text: text)
    }

    /// Upstream `SystemPromptComposer.agentLoopToolNames` (Intel's
    /// `ToolRegistry.agentLoopToolNames` also holds time and calculate).
    static let agentLoopToolNames: Set<String> = [
        "todo", "complete", "clarify", "share_artifact",
    ]

    /// Upstream #2250 (`appendGatedSections`): any custom agent, and any chat
    /// with a working folder, takes the lean prompt and skips these sections
    /// (and the registry guidance, Apple apps, knowledge and agent DB
    /// onboarding blocks). Only the built-in Default agent without a folder
    /// keeps the full set. Upstream also takes the lean path for sandbox
    /// chats; Intel has no sandbox.
    static func usesLeanPath(agentId: UUID, hasFolder: Bool) -> Bool {
        agentId != Agent.defaultId || hasFolder
    }

    /// The sections for one request, in upstream's order. `toolsOff` is the
    /// global or per-agent Disable Tools switch; `toolNames` is the final
    /// schema the request offers.
    static func sections(
        modelId: String?, toolNames: Set<String>, toolsOff: Bool, lean: Bool = false
    ) -> [Section] {
        guard !toolsOff, !lean else { return [] }
        var out: [Section] = []
        if let family = ModelFamilyGuidance.guidance(forModelId: modelId) {
            out.append(Section(id: "modelFamilyGuidance", label: "Model Family Guidance", text: family))
        }
        guard !toolNames.isEmpty else { return out }
        out.append(
            Section(
                id: "grounding",
                label: "Grounding",
                text: SystemPromptTemplates.groundingDirective(
                    discoveryAvailable: toolNames.contains("capabilities_discover"))
            ))
        if !toolNames.isDisjoint(with: codeEditToolNames) {
            out.append(Section(id: "codeStyle", label: "Code Style", text: SystemPromptTemplates.codeStyleGuidance))
        }
        if !toolNames.isDisjoint(with: mutationToolNames) {
            out.append(
                Section(id: "riskAware", label: "Risk-Aware Actions", text: SystemPromptTemplates.riskAwareGuidance))
        }
        // Upstream places it right after Risk-Aware Actions (#3710).
        if let untrusted = untrustedContentSection(toolNames: toolNames, toolsOff: toolsOff) {
            out.append(untrusted)
        }
        if !toolNames.isDisjoint(with: agentLoopToolNames) {
            out.append(
                Section(
                    id: "agentLoopGuidance",
                    label: "Agent Loop",
                    text: SystemPromptTemplates.agentLoopGuidance(
                        compact: false,
                        includeShareArtifact: toolNames.contains("share_artifact"))
                ))
        }
        return out
    }
}
