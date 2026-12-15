//
//  IntelUntrustedContentGuidanceTests.swift
//  OsaurusCoreTests
//
//  Upstream #3710 (Stage 2): the "Content you read" guidance appears only when
//  a tool that returns text someone else wrote is in the schema, on the full
//  and the lean path, and is priced in the context budget. Isolated storage.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Untrusted content guidance (#3710)", .serialized)
struct IntelUntrustedContentGuidanceTests {

    @Test("Each file, mail, messages and shell tool turns it on; others do not")
    func gate() {
        for name in IntelPromptDiscipline.externalContentToolNames {
            let section = IntelPromptDiscipline.untrustedContentSection(toolNames: [name], toolsOff: false)
            #expect(section?.id == "untrustedContent", "\(name)")
            #expect(section?.text == SystemPromptTemplates.untrustedContentGuidance)
        }
        for names: Set<String> in [[], ["todo", "calculate"], ["web_search", "search_and_extract"], ["mail_send"]] {
            #expect(IntelPromptDiscipline.untrustedContentSection(toolNames: names, toolsOff: false) == nil)
        }
        #expect(IntelPromptDiscipline.untrustedContentSection(toolNames: ["file_read"], toolsOff: true) == nil)
    }

    @Test("On the full path it follows Risk-Aware Actions and precedes the agent loop guide")
    func fullPathOrder() {
        let tools: Set<String> = ["file_write", "shell_run", "todo"]
        let ids = IntelPromptDiscipline.sections(modelId: "gpt-5.5", toolNames: tools, toolsOff: false).map(\.id)
        let risk = ids.firstIndex(of: "riskAware")
        let untrusted = ids.firstIndex(of: "untrustedContent")
        let loop = ids.firstIndex(of: "agentLoopGuidance")
        #expect(risk != nil && untrusted != nil && loop != nil)
        if let risk, let untrusted, let loop {
            #expect(risk + 1 == untrusted && untrusted + 1 == loop)
        }
        let without = IntelPromptDiscipline.sections(
            modelId: "gpt-5.5", toolNames: ["todo", "calculate"], toolsOff: false
        ).map(\.id)
        #expect(!without.contains("untrustedContent"))
    }

    @MainActor
    private static func addAgent(apps: Set<AppleApp>) -> Agent {
        var agent = Agent(
            name: "untrusted-\(UUID().uuidString.prefix(6))", systemPrompt: "You are Pip.", agentAddress: nil)
        agent.settings.enabledAppleApps = apps
        agent.manualToolNames = ["todo"]
        AgentManager.shared.add(agent)
        return agent
    }

    @MainActor
    @Test("A custom agent gets it only when a mail tool is offered, and the budget prices it")
    func composerLeanPath() async throws {
        try await ChatHistoryTestStorage.run {
            let withMail = Self.addAgent(apps: [.mail])
            let without = Self.addAgent(apps: [])

            let on = await SystemPromptComposer.composeChatContext(agentId: withMail.id, query: "hi")
            #expect(on.prompt.contains(SystemPromptTemplates.untrustedContentGuidance))
            #expect(on.promptSections.contains { $0.id == "untrustedContent" })
            let rail = ContextBreakdown.from(context: on).context.first { $0.id == "untrustedContent" }
            #expect((rail?.tokens ?? 0) > 0)

            let off = await SystemPromptComposer.composeChatContext(agentId: without.id, query: "hi")
            #expect(!off.prompt.contains(SystemPromptTemplates.untrustedContentGuidance))
            #expect(!off.promptSections.contains { $0.id == "untrustedContent" })

            let toolsOff = await SystemPromptComposer.composeChatContext(
                agentId: withMail.id, query: "hi", toolsDisabled: true)
            #expect(!toolsOff.prompt.contains(SystemPromptTemplates.untrustedContentGuidance))

            _ = await AgentManager.shared.delete(id: withMail.id)
            _ = await AgentManager.shared.delete(id: without.id)
        }
    }
}
