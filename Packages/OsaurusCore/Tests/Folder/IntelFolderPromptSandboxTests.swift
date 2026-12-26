//
//  IntelFolderPromptSandboxTests.swift
//  osaurusTests
//
//  A folder picked through `prompt_working_folder` turns the sandbox off, as
//  the Folder chip does (upstream; missed on Intel until Rosy build 103).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Folder prompt and sandbox", .serialized)
@MainActor
struct IntelFolderPromptSandboxTests {
    @Test func pickingAFolderTurnsTheSandboxOffAndCancellingKeepsIt() async throws {
        try await ChatHistoryTestStorage.run {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("folder-prompt-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }

            var agent = Agent(name: "Folder prompt \(UUID().uuidString.prefix(8))")
            var exec = AutonomousExecConfig.default
            exec.enabled = true
            agent.autonomousExec = exec
            AgentManager.shared.add(agent)
            let session = ChatSession()
            session.agentId = agent.id

            _ = await session.promptWorkingFolderFromTool(reason: "r", testPicker: { _ in nil })
            let afterCancel = AgentManager.shared.effectiveAutonomousExec(for: agent.id)?.enabled

            _ = await session.promptWorkingFolderFromTool(reason: "r", testPicker: { _ in dir })
            let afterPick = AgentManager.shared.effectiveAutonomousExec(for: agent.id)?.enabled
            let hasFolder = session.folderState.hasActiveFolder

            _ = await AgentManager.shared.delete(id: agent.id)
            #expect(afterCancel == true)
            #expect(afterPick == false)
            #expect(hasFolder)
        }
    }
}
