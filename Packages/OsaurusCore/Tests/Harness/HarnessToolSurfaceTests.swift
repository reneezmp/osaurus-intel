//
//  HarnessToolSurfaceTests.swift
//  osaurusTests
//
//  Upstream #3478: the Osaurus tools a Claude Code harness gets over the MCP
//  bridge, and the bridge-call tracker that Stop cancels. No subprocess.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Harness tool surface")
@MainActor
struct HarnessToolSurfaceTests {

    @Test func neverOffersWhatOnlyOsaurusOwnLoopCanRun() {
        let candidates: Set<String> = [
            "plugin_tool", "mcp_tool",
            SubagentCapabilityRegistry.spawnAgentToolName, "todo", "complete", "clarify", "speak",
            PromptWorkingFolderTool.toolName,
            "computer_use", "browser_use", "applescript", "mac_query",
            "shell_run", "file_write", "sandbox_exec", "git_commit",
            "capabilities_discover", "capabilities_load",
            "share_artifact", "image", "video", "render_chart",
            IntelOrchestratorDelegationTool.toolName, IntelOrchestratorTargetsTool.toolName,
            "osaurus_inspect", "osaurus_help",
        ]
        let kept = HarnessToolSurface.filtered(candidates)
        #expect(kept == ["plugin_tool", "mcp_tool", "osaurus_inspect", "osaurus_help"])
    }

    @Test func configToolsNeedTheConfigWritesSwitch() {
        let candidates: Set<String> = ["plugin_tool", HarnessGrantStore.configWriteToolName, "osaurus_import"]
        #expect(HarnessToolSurface.filtered(candidates) == ["plugin_tool"])
        #expect(
            HarnessToolSurface.filtered(candidates, allowsConfigWrites: true).contains(
                HarnessGrantStore.configWriteToolName))
    }

    @Test func surfaceAlwaysCarriesTheReadOnlyOsaurusTools() {
        let names = HarnessToolSurface.names(agentId: UUID(), allowsConfigWrites: false)
        #expect(names.isSuperset(of: ClaudeCodeConfiguration.osaurusReadOnlyTools))
        #expect(!names.contains(HarnessGrantStore.configWriteToolName))
        #expect(names.isDisjoint(with: HarnessGrantStore.deniedToolNames))
        #expect(names.isDisjoint(with: HarnessGrantStore.builtInLoopToolNames))
        #expect(names.isDisjoint(with: ToolRegistry.externallyDeniedToolNames))
    }

    @Test func configWriteToolOnlyWithTheSwitch() {
        let names = HarnessToolSurface.names(agentId: Agent.defaultId, allowsConfigWrites: true)
        #expect(names.contains(HarnessGrantStore.configWriteToolName))
        #expect(!HarnessToolSurface.names(agentId: Agent.defaultId, allowsConfigWrites: false)
            .contains(HarnessGrantStore.configWriteToolName))
    }

    @Test func aTokenScopedToTheSurfaceRefusesEverythingElse() {
        let surface: Set<String> = ["plugin_tool", "osaurus_inspect"]
        let token = HarnessGrantStore.shared.mint(
            agentId: UUID(), allowsConfigWrites: false, allowedToolNames: surface)
        defer { HarnessGrantStore.shared.revoke(token) }
        let grant = HarnessGrantStore.shared.resolve(token)
        #expect(grant?.permitsTool("plugin_tool") == true)
        #expect(grant?.permitsTool("other_plugin_tool") == false)
        #expect(grant?.permitsTool(HarnessGrantStore.configWriteToolName) == false)
        #expect(grant?.permitsTool("shell_run") == false)
    }

    @Test func aGrantRemembersItsChat() {
        let chat = UUID()
        let token = HarnessGrantStore.shared.mint(agentId: UUID(), chatId: chat, allowsConfigWrites: false)
        defer { HarnessGrantStore.shared.revoke(token) }
        #expect(HarnessGrantStore.shared.resolve(token)?.chatId == chat)
    }
}

@Suite("Harness bridge calls")
struct HarnessBridgeCallsTests {

    @Test func endingTheTurnCancelsAnInFlightCall() async throws {
        let calls = HarnessBridgeCalls()
        let chat = UUID()
        let call = Task {
            try await calls.run(chatId: chat) {
                try await Task.sleep(nanoseconds: 30_000_000_000)
                return "late"
            }
        }
        for _ in 0 ..< 100 where await calls.inFlightCount(chatId: chat) == 0 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(await calls.inFlightCount(chatId: chat) == 1)

        await calls.cancelAll(chatId: chat)
        await #expect(throws: (any Error).self) { try await call.value }
        #expect(await calls.inFlightCount(chatId: chat) == 0)
    }

    @Test func aFinishedCallLeavesNothingTracked() async throws {
        let calls = HarnessBridgeCalls()
        let chat = UUID()
        let result = try await calls.run(chatId: chat) { "done" }
        #expect(result == "done")
        #expect(await calls.inFlightCount(chatId: chat) == 0)
        // No chat id: runs, tracks nothing.
        #expect(try await calls.run(chatId: nil) { "free" } == "free")
    }

    @Test func cancellingOneChatLeavesAnotherRunning() async throws {
        let calls = HarnessBridgeCalls()
        let other = UUID()
        let call = Task {
            try await calls.run(chatId: other) {
                try await Task.sleep(nanoseconds: 200_000_000)
                return "kept"
            }
        }
        for _ in 0 ..< 100 where await calls.inFlightCount(chatId: other) == 0 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        await calls.cancelAll(chatId: UUID())
        #expect(try await call.value == "kept")
    }
}
