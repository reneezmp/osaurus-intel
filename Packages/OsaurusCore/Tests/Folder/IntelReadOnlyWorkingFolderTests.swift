//
//  IntelReadOnlyWorkingFolderTests.swift
//  OsaurusCoreTests
//
//  The per-agent "Read Only" working folder switch (upstream 1.0
//  `workingFolderReadOnly`, #3389): every path Intel holds to it, judged at
//  execution time. Temp storage root and temp folders only.
//

import CryptoKit
import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel read-only working folder", .serialized)
@MainActor
struct IntelReadOnlyWorkingFolderTests {

    // MARK: - Fixtures

    private static func addAgent(readOnly: Bool, name: String = "ro", configure: (inout Agent) -> Void = { _ in })
        -> Agent
    {
        var settings = AgentSettings.defaultDisabled
        settings.workingFolderReadOnly = readOnly
        var agent = Agent(
            name: "\(name)-\(UUID().uuidString.prefix(8))",
            agentAddress: "test-readonly-\(UUID().uuidString)",
            settings: settings
        )
        configure(&agent)
        AgentManager.shared.add(agent)
        return agent
    }

    private static func setReadOnly(_ readOnly: Bool, _ agentId: UUID) throws {
        var agent = try #require(AgentManager.shared.agent(for: agentId))
        agent.settings.workingFolderReadOnly = readOnly
        AgentManager.shared.update(agent)
    }

    private static func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-readonly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try "original\n".write(to: url.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        return url
    }

    /// Every file under `folder` with its bytes.
    private static func snapshot(_ folder: URL) -> [String: Data] {
        var files: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(atPath: folder.path)
        while let relative = enumerator?.nextObject() as? String {
            let url = folder.appendingPathComponent(relative)
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            files[relative] = isDirectory.boolValue ? Data() : ((try? Data(contentsOf: url)) ?? Data())
        }
        return files
    }

    /// An isolated storage root, the folder tools registered, one agent and one folder.
    private func withFolderAgent(
        readOnly: Bool = true,
        configure: @escaping @MainActor @Sendable (inout Agent) -> Void = { _ in },
        _ body: @escaping @MainActor @Sendable (Agent, URL) async throws -> Void
    ) async throws {
        try await ChatHistoryTestStorage.run {
            FolderToolManager.shared.ensureFolderToolsRegistered()
            let folder = try Self.makeFolder()
            let agent = Self.addAgent(readOnly: readOnly) { configure(&$0) }
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try await body(agent, folder)
            } catch {
                _ = await AgentManager.shared.delete(id: agent.id)
                throw error
            }
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    private func run<T: Sendable>(
        _ agentId: UUID, in folder: URL?, _ body: @Sendable () async throws -> T
    ) async throws -> T {
        try await ChatExecutionContext.$currentAgentId.withValue(agentId) {
            try await ChatExecutionContext.$currentFolderRoot.withValue(folder) {
                try await ChatExecutionContext.$currentSessionId.withValue("readonly-\(UUID().uuidString)") {
                    try await body()
                }
            }
        }
    }

    private func execute(_ name: String, _ arguments: String, as agentId: UUID, in folder: URL?) async throws
        -> String
    {
        try await run(agentId, in: folder) {
            try await ToolRegistry.shared.execute(name: name, argumentsJSON: arguments)
        }
    }

    private static func saysReadOnly(_ result: String) -> Bool {
        result.contains("working folder is read only") && ToolEnvelope.isError(result)
    }

    /// Calls that would each change the folder if they ran.
    private static let writeCalls: [(name: String, arguments: String)] = [
        ("file_write", #"{"path":"new.txt","content":"x"}"#),
        ("file_edit", #"{"path":"notes.txt","old_string":"original","new_string":"changed"}"#),
        ("file_copy", #"{"source":"notes.txt","destination":"copy.txt"}"#),
        ("shell_run", #"{"command":"echo x > shell.txt"}"#),
        ("git_commit", #"{"message":"x"}"#),
        ("file_undo", #"{}"#),
        ("redact_file", #"{"path":"notes.txt"}"#),
        ("db_export", #"{"sql":"SELECT 1 AS a","path":"export.csv"}"#),
    ]

    // MARK: - The setting

    @Test("Off by default; old agent files decode; only `true` is written")
    func settingPersistence() throws {
        #expect(!AgentSettings.defaultDisabled.workingFolderReadOnly)
        let old = try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"dbEnabled":true}"#.utf8))
        #expect(!old.workingFolderReadOnly)
        let off = try #require(String(data: try JSONEncoder().encode(old), encoding: .utf8))
        #expect(!off.contains("workingFolderReadOnly"))
        var settings = old
        settings.workingFolderReadOnly = true
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AgentSettings.self, from: data).workingFolderReadOnly)
    }

    @Test("The switch survives a save and reload, and turning it off sticks")
    func settingSurvivesTheStore() async throws {
        try await withFolderAgent { agent, _ in
            AgentManager.shared.refresh()
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.workingFolderReadOnly == true)
            try Self.setReadOnly(false, agent.id)
            AgentManager.shared.refresh()
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.workingFolderReadOnly == false)
        }
    }

    @Test("An editor save passes every directly written switch through")
    func editorSaveKeepsOtherSwitches() {
        var current = AgentSettings.defaultDisabled
        current.workingFolderReadOnly = true
        current.imageEnabled = true
        current.computerUseEnabled = true
        current.browserUseEnabled = true
        current.spawnDelegationEnabled = true
        let saved = AgentDetailView.editorSettings(preserving: current, dbEnabled: true, webSearchEnabled: true)
        #expect(saved.workingFolderReadOnly)
        #expect(saved.imageEnabled && saved.computerUseEnabled && saved.browserUseEnabled)
        #expect(saved.spawnDelegationEnabled)
        #expect(saved.dbEnabled && saved.webSearchEnabled)
    }

    @Test("The default agent is never read only")
    func defaultAgentIsNeverReadOnly() {
        #expect(!ToolRegistry.agentHasReadOnlyWorkingFolder(Agent.defaultId))
        #expect(!ToolRegistry.agentHasReadOnlyWorkingFolder(nil))
    }

    // MARK: - Registry refusal

    @Test("Every folder writer is refused at execute and leaves the folder untouched")
    func registryRefusesEveryWriter() async throws {
        try await withFolderAgent(configure: { $0.settings.dbEnabled = true }) { agent, folder in
            let before = Self.snapshot(folder)
            #expect(Set(Self.writeCalls.map(\.name)) == ToolRegistry.readOnlyFolderBlockedToolNames)
            for call in Self.writeCalls {
                let result = try await execute(call.name, call.arguments, as: agent.id, in: folder)
                #expect(Self.saysReadOnly(result), "\(call.name): \(result)")
                // No approval card either.
                let rejection = try await run(agent.id, in: folder) {
                    await ToolRegistry.shared.preflightRejection(name: call.name, argumentsJSON: call.arguments)
                }
                #expect(rejection.map(Self.saysReadOnly) == true, "\(call.name)")
            }
            #expect(Self.snapshot(folder) == before)
        }
    }

    @Test("The setting is read at execution: on takes effect at once, off allows again")
    func settingIsReadAtExecution() async throws {
        try await withFolderAgent(readOnly: false) { agent, folder in
            let write = #"{"path":"new.txt","content":"x"}"#
            let target = folder.appendingPathComponent("new.txt")
            let allowed = try await execute("file_write", write, as: agent.id, in: folder)
            #expect(!ToolEnvelope.isError(allowed), "\(allowed)")
            #expect(FileManager.default.fileExists(atPath: target.path))

            try Self.setReadOnly(true, agent.id)
            let refused = try await execute(
                "file_write", #"{"path":"new.txt","content":"y"}"#, as: agent.id, in: folder)
            #expect(Self.saysReadOnly(refused), "\(refused)")
            #expect(try String(contentsOf: target, encoding: .utf8).contains("x"))

            try Self.setReadOnly(false, agent.id)
            let again = try await execute("file_copy", #"{"source":"notes.txt","destination":"c.txt"}"#,
                as: agent.id, in: folder)
            #expect(!ToolEnvelope.isError(again), "\(again)")
        }
    }

    @Test("Reading and searching still work")
    func readingStillWorks() async throws {
        try await withFolderAgent { agent, folder in
            let read = try await execute("file_read", #"{"path":"notes.txt"}"#, as: agent.id, in: folder)
            #expect(!ToolEnvelope.isError(read) && read.contains("original"), "\(read)")
            let search = try await execute("file_search", #"{"pattern":"original"}"#, as: agent.id, in: folder)
            #expect(!ToolEnvelope.isError(search) && search.contains("notes.txt"), "\(search)")
        }
    }

    // MARK: - Messages to the model

    @Test("The scope gate says read only, not that no folder is attached")
    func scopeGateMessage() async throws {
        try await withFolderAgent { agent, folder in
            for name in ToolRegistry.readOnlyFolderBlockedToolNames {
                let envelope = try await run(agent.id, in: folder) {
                    IntelToolScopeGate.envelope(
                        forUnofferedCall: name, offeredNames: ["file_read"], agentId: agent.id, catalog: .empty)
                }
                #expect(Self.saysReadOnly(envelope), "\(name): \(envelope)")
                #expect(!envelope.contains("needs a working folder"))
            }
            try Self.setReadOnly(false, agent.id)
            let noFolder = try await run(agent.id, in: nil) {
                IntelToolScopeGate.envelope(
                    forUnofferedCall: "file_write", offeredNames: [], agentId: agent.id, catalog: .empty)
            }
            #expect(noFolder.contains("needs a working folder"))
        }
    }

    @Test("The announce-only nudge doesn't claim no workspace is attached")
    func announcedRecovery() async throws {
        try await withFolderAgent { agent, folder in
            let exposed: Set<String> = ["file_read", "file_search"]
            let readOnly = try await run(agent.id, in: folder) {
                IntelAnnouncedRecovery.make(exposed: exposed, catalog: .empty)
            }
            #expect(readOnly.workspaceBlocked.isEmpty, "\(readOnly.workspaceBlocked)")
            try Self.setReadOnly(false, agent.id)
            let writable = try await run(agent.id, in: folder) {
                IntelAnnouncedRecovery.make(exposed: exposed, catalog: .empty)
            }
            #expect(writable.workspaceBlocked.contains("file_write"))
        }
    }

    @Test("`capabilities` can't load a write tool of a read-only folder")
    func capabilitiesLoad() async throws {
        try await withFolderAgent { agent, folder in
            for id in ["tool/file_write", "shell_run"] {
                let result = try await run(agent.id, in: folder) {
                    try await CapabilitiesTool().execute(argumentsJSON: #"{"ids":["\#(id)"]}"#)
                }
                #expect(result.contains("cannot be loaded"), "\(result)")
                #expect(result.contains("read only"), "\(result)")
            }
        }
    }

    // MARK: - Schema and prompt

    @Test("The composed request offers no write tool and says the folder is read only")
    func composerStripsWriteTools() async throws {
        try await withFolderAgent { agent, folder in
            let context = FolderContext(
                rootPath: folder, projectType: .unknown, tree: "notes.txt", manifest: nil, gitStatus: nil,
                isGitRepo: true)
            func compose() async -> (Set<String>, String) {
                let composed = await SystemPromptComposer.composeChatContext(
                    agentId: agent.id, query: "hi", folderContext: context)
                return (Set(composed.tools.map(\.function.name)), composed.prompt)
            }
            let (names, prompt) = await compose()
            #expect(names.isSuperset(of: ["file_read", "file_search"]), "\(names.sorted())")
            #expect(names.isDisjoint(with: ToolRegistry.readOnlyFolderBlockedToolNames), "\(names.sorted())")
            #expect(names.isDisjoint(with: ToolRegistry.hostFolderHistoryToolNames))
            #expect(prompt.contains("This folder is read-only here"))
            #expect(prompt.contains("READ ONLY"))
            for absent in ["`file_write`", "`file_edit`", "`shell_run`", "Writes are confined"] {
                #expect(!prompt.contains(absent), "\(absent)")
            }

            try Self.setReadOnly(false, agent.id)
            let (writable, writablePrompt) = await compose()
            #expect(writable.isSuperset(of: ["file_write", "file_edit", "shell_run"]), "\(writable.sorted())")
            #expect(writablePrompt.contains("Writes are confined"))
        }
    }

    @Test("Toggling the switch resets the chat's frozen tool snapshot")
    func gateSignatureFollowsTheSwitch() async throws {
        try await withFolderAgent(readOnly: false) { agent, _ in
            let off = IntelAgentConfigSnapshot.capture(agentId: agent.id, projectId: nil).gateSignature
            try Self.setReadOnly(true, agent.id)
            let on = IntelAgentConfigSnapshot.capture(agentId: agent.id, projectId: nil).gateSignature
            #expect(off != on)
        }
    }

    // MARK: - Git reads

    @Test("git_status and git_diff run, but nothing in the repository changes")
    func gitReadsCannotWrite() async throws {
        try await withFolderAgent(readOnly: false) { agent, folder in
            // A clean filter is a command the repository makes git run.
            for arguments in [
                ["init", "-q"], ["config", "user.email", "t@example.invalid"], ["config", "user.name", "t"],
                ["add", "notes.txt"], ["commit", "-q", "-m", "one"],
                ["config", "filter.mark.clean", "touch filter-ran; cat"],
            ] {
                let (output, code) = try await FolderToolHelpers.runGitCommand(arguments: arguments, in: folder)
                #expect(code == 0, "\(arguments): \(output)")
            }
            try "*.txt filter=mark\n".write(
                to: folder.appendingPathComponent(".gitattributes"), atomically: true, encoding: .utf8)
            try "modified\n".write(
                to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

            try Self.setReadOnly(true, agent.id)
            let before = Self.snapshot(folder)
            for name in ["git_status", "git_diff"] {
                let result = try await execute(name, "{}", as: agent.id, in: folder)
                #expect(!ToolEnvelope.isError(result), "\(name): \(result)")
                #expect(result.contains("notes.txt"), "\(name): \(result)")
            }
            #expect(Self.snapshot(folder) == before)

            // Control: writable, the same command does run the filter.
            try Self.setReadOnly(false, agent.id)
            _ = try await execute("git_diff", "{}", as: agent.id, in: folder)
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("filter-ran").path))
        }
    }

    // MARK: - Paths

    @Test("Containment follows links and letter case")
    func containment() throws {
        let folder = try Self.makeFolder()
        let outside = try Self.makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: outside)
        }
        #expect(ReadOnlyWorkingFolder.isWithin(folder, folder))
        #expect(ReadOnlyWorkingFolder.isWithin(folder.appendingPathComponent("a/b.txt"), folder))
        #expect(!ReadOnlyWorkingFolder.isWithin(outside.appendingPathComponent("b.txt"), folder))
        let link = outside.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(ReadOnlyWorkingFolder.isWithin(link.appendingPathComponent("b.txt"), folder))
        let upper = URL(fileURLWithPath: folder.path.uppercased())
        if FileManager.default.fileExists(atPath: upper.path) {
            #expect(ReadOnlyWorkingFolder.isWithin(upper.appendingPathComponent("b.txt"), folder))
        }
    }

    @Test("Writes outside the registry's tool list are refused by location")
    func writesByLocation() async throws {
        try await withFolderAgent { agent, folder in
            let inside = folder.appendingPathComponent("shot.png")
            let outside = FileManager.default.temporaryDirectory.appendingPathComponent("elsewhere.png")
            let (refused, allowed) = try await run(agent.id, in: folder) {
                (
                    ReadOnlyWorkingFolder.refusal(writingTo: inside, tool: "browser_screenshot"),
                    ReadOnlyWorkingFolder.refusal(writingTo: outside, tool: "browser_screenshot")
                )
            }
            #expect(refused.map(Self.saysReadOnly) == true)
            #expect(allowed == nil)
            // Outside a run (the user's own actions) nothing is blocked.
            #expect(!ReadOnlyWorkingFolder.blocks(inside))
        }
    }

    @Test("Browser screenshots and skill edits ask before writing")
    func callSitesAreWired() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let browser = try source("Browser/Tool/BrowserToolExecutor.swift")
        let guardAt = try #require(browser.range(of: "ReadOnlyWorkingFolder.refusal("))
        let writeAt = try #require(browser.range(of: "try imageData.write(to: destination)"))
        #expect(guardAt.lowerBound < writeAt.lowerBound)
        let skill = try source("Tools/SkillUpdateTool.swift")
        let skillGuard = try #require(skill.range(of: "ReadOnlyWorkingFolder.refusal("))
        let skillWrite = try #require(skill.range(of: "SkillManager.shared.update(updated)"))
        #expect(skillGuard.lowerBound < skillWrite.lowerBound)
        // The worker's inherited switch is passed on and bound for its run.
        #expect(try source("Subagent/Kinds/TextSubagentKind.swift").contains("launcherAgentId: scope.agentId"))
        #expect(
            try source("Views/Chat/ChatView.swift")
                .contains("$inheritedFolderRestriction.withValue(inheritedFolderRestriction)"))
        // Turning the switch on ends a live harness process.
        #expect(
            try source("Models/Chat/IntelConformers/IntelManagerConformers.swift")
                .contains("HarnessSessionManager.shared.closeSessions(agentId: id)"))
    }

    // MARK: - Knowledge

    @Test("Knowledge writes into the read-only folder are refused")
    func knowledgeWrites() async throws {
        try await withFolderAgent { agent, folder in
            StorageKeyManager.shared._setKeyForTesting(SymmetricKey(data: Data(repeating: 0x5A, count: 32)))
            defer { KnowledgeWriteLogDatabase.shared.close() }
            // A collection that is the working folder itself (a notes vault).
            let collection = KnowledgeCollection(name: "vault", folderPath: folder.path)
            try "# Old\n".write(to: folder.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
            let before = Self.snapshot(folder)
            func refusedAsReadOnly(_ operation: @Sendable () async throws -> Void) async -> Bool {
                do {
                    try await operation()
                    return false
                } catch KnowledgeWriteError.readOnlyWorkingFolder {
                    return true
                } catch {
                    Issue.record("unexpected error: \(error)")
                    return false
                }
            }
            let wrote = await refusedAsReadOnly {
                _ = try await run(agent.id, in: folder) {
                    try await KnowledgeWriteService.shared.write(
                        collection: collection, relPath: "b.md", content: "# New\n", runId: "r",
                        createdBy: "a", rationale: "t")
                }
            }
            let deleted = await refusedAsReadOnly {
                _ = try await run(agent.id, in: folder) {
                    try await KnowledgeWriteService.shared.delete(
                        collection: collection, relPath: "a.md", runId: "r", createdBy: "a", rationale: "t")
                }
            }
            #expect(wrote && deleted)
            #expect(Self.snapshot(folder) == before)
        }
    }

    // MARK: - Sandbox

    @Test("Sandbox commands are refused when the sandbox can reach the read-only folder")
    func sandboxReach() async throws {
        try await withFolderAgent { agent, folder in
            // A folder that holds the sandbox workspace (a home folder, say).
            let reachable = OsaurusPaths.containerWorkspace().appendingPathComponent("agents/x", isDirectory: true)
            try FileManager.default.createDirectory(at: reachable, withIntermediateDirectories: true)
            let writers = ["sandbox_exec", "sandbox_write_file", "sandbox_process", "sandbox_plugin_register"]
            for name in writers {
                for root in [reachable, OsaurusPaths.containerWorkspace().deletingLastPathComponent()] {
                    let result = try await execute(name, "{}", as: agent.id, in: root)
                    #expect(Self.saysReadOnly(result), "\(name): \(result)")
                }
                // An unrelated folder: the sandbox can't write there anyway.
                let elsewhere = try await run(agent.id, in: folder) {
                    await ToolRegistry.shared.readOnlyFolderRefusal(for: name)
                }
                #expect(elsewhere == nil, "\(name)")
            }
            let read = try await run(agent.id, in: reachable) {
                await ToolRegistry.shared.readOnlyFolderRefusal(for: "sandbox_read_file")
            }
            #expect(read == nil)
        }
    }

    @Test("The sandbox profile grants no write outside its workspace and scratch")
    func sandboxProfileExcludesTheFolder() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!ReadOnlyWorkingFolder.sandboxCanReach(folder))
    }

    // MARK: - Delegated workers

    @Test("A folder handed to a worker keeps the requester's switch, live")
    func inheritedFolderStaysReadOnly() async throws {
        try await withFolderAgent { requester, folder in
            let worker = Self.addAgent(readOnly: false, name: "worker")
            let restriction = try #require(
                AgentDelegationDispatcher.inheritedRestriction(
                    folder: DelegatedWorkingFolder(bookmark: nil, path: folder.path), inherited: true,
                    launcherId: requester.id, launcherRestriction: nil))
            // The worker's own folder carries nothing.
            #expect(
                AgentDelegationDispatcher.inheritedRestriction(
                    folder: DelegatedWorkingFolder(bookmark: nil, path: folder.path), inherited: false,
                    launcherId: requester.id, launcherRestriction: nil) == nil)
            // Passed on again from a chat that was itself handed the folder.
            let onward = AgentDelegationDispatcher.inheritedRestriction(
                folder: DelegatedWorkingFolder(bookmark: nil, path: folder.path), inherited: true,
                launcherId: worker.id, launcherRestriction: restriction)
            #expect(onward?.ownerAgentIds == [worker.id, requester.id])

            let before = Self.snapshot(folder)
            let write = #"{"path":"w.txt","content":"x"}"#
            let refused = try await ChatExecutionContext.$inheritedFolderRestriction.withValue(restriction) {
                try await execute("file_write", write, as: worker.id, in: folder)
            }
            #expect(Self.saysReadOnly(refused), "\(refused)")
            #expect(Self.snapshot(folder) == before)

            // Another folder picked in that chat is not covered.
            let other = try Self.makeFolder()
            defer { try? FileManager.default.removeItem(at: other) }
            let elsewhere = try await ChatExecutionContext.$inheritedFolderRestriction.withValue(restriction) {
                try await execute("file_write", write, as: worker.id, in: other)
            }
            #expect(!ToolEnvelope.isError(elsewhere), "\(elsewhere)")

            try Self.setReadOnly(false, requester.id)
            let allowed = try await ChatExecutionContext.$inheritedFolderRestriction.withValue(restriction) {
                try await execute("file_write", write, as: worker.id, in: folder)
            }
            #expect(!ToolEnvelope.isError(allowed), "\(allowed)")
            _ = await AgentManager.shared.delete(id: worker.id)
        }
    }

    @Test("A dispatched worker's chat carries the restriction and saves it")
    func restrictionIsSavedWithTheChat() async throws {
        try await withFolderAgent { agent, folder in
            let restriction = InheritedFolderRestriction(path: folder.path, ownerAgentIds: [agent.id])
            let context = ExecutionContext(
                agentId: agent.id, folderPath: folder.path, source: .delegation,
                inheritedFolderRestriction: restriction)
            let data = context.chatSession.toSessionData()
            #expect(data.inheritedFolderRestriction == restriction)
            let decoded = try JSONDecoder().decode(ChatSessionData.self, from: try JSONEncoder().encode(data))
            #expect(decoded.inheritedFolderRestriction == restriction)
            // A follow-up from another requester states it afresh.
            let resumed = ExecutionContext(reattaching: decoded.withSource(.delegation), folderPath: folder.path)
            #expect(resumed.chatSession.inheritedFolderRestriction == nil)
            // Any other reattach keeps what was saved.
            let kept = ExecutionContext(reattaching: decoded.withSource(.chat), folderPath: folder.path)
            #expect(kept.chatSession.inheritedFolderRestriction == restriction)
            // A new chat drops it.
            kept.chatSession.reset()
            #expect(kept.chatSession.inheritedFolderRestriction == nil)
        }
    }

    // MARK: - Harness runtimes

    private func harnessContext(
        _ runtime: HarnessRuntime, readOnly: Bool, directory: URL, config: ClaudeCodeAgentConfig = .default
    ) -> HarnessLaunchContext {
        var context = HarnessFixtures.context(runtime: runtime, workingDirectory: directory, claudeCode: config)
        context.folderReadOnly = readOnly
        return context
    }

    @Test("Claude Code starts with no write, shell or hook in a read-only folder")
    func claudeCodeIsConfined() throws {
        let directory = try HarnessFixtures.temporaryDirectory("claude-readonly")
        defer { try? FileManager.default.removeItem(at: directory) }
        let runtime = HarnessRuntime.builtInClaudeCode
        let config = ClaudeCodeAgentConfig(allowWrites: true, allowShell: true)
        let context = harnessContext(runtime, readOnly: true, directory: directory, config: config)
        let plan = try ClaudeCodeHarnessAdapter(runtime: runtime).launchPlan(context: context, token: nil)
        defer { plan.temporaryFiles.forEach { try? FileManager.default.removeItem(at: $0) } }
        let args = plan.spec.arguments
        func value(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        #expect(value(after: "--tools") == "Read,Grep,Glob")
        #expect(value(after: "--allowedTools") == "Read,Grep,Glob")
        let hidden = Set((value(after: "--disallowedTools") ?? "").split(separator: ",").map(String.init))
        #expect(hidden.isSuperset(of: ["Edit", "Write", "NotebookEdit", "Bash", "Monitor"]))
        #expect(value(after: "--settings") == #"{"disableAllHooks":true}"#)
        #expect(value(after: "--permission-mode") == "dontAsk")

        // A relaunch is forced when the switch changes.
        var writable = context
        writable.folderReadOnly = false
        #expect(writable.fingerprint != context.fingerprint)
        let writablePlan = try ClaudeCodeHarnessAdapter(runtime: runtime).launchPlan(context: writable, token: nil)
        defer { writablePlan.temporaryFiles.forEach { try? FileManager.default.removeItem(at: $0) } }
        #expect(!writablePlan.spec.arguments.contains("--settings"))
    }

    @Test("A Claude Code runtime with extra arguments, and any Pi runtime, are not started")
    func unconfinableRuntimesAreRefused() throws {
        let directory = try HarnessFixtures.temporaryDirectory("harness-refused")
        defer { try? FileManager.default.removeItem(at: directory) }
        let extra = HarnessRuntime(
            name: "Wrapper", kind: .claudeCode, arguments: ["--dangerously-skip-permissions"])
        #expect(throws: HarnessError.readOnlyFolderExtraArguments(runtime: "Wrapper")) {
            _ = try ClaudeCodeHarnessAdapter(runtime: extra).launchPlan(
                context: harnessContext(extra, readOnly: true, directory: directory), token: nil)
        }
        let pi = HarnessRuntime(name: "Pi", kind: .piRPC)
        #expect(throws: HarnessError.readOnlyFolderUnsupported(runtime: "Pi")) {
            _ = try PiRPCAdapter(runtime: pi).launchPlan(
                context: harnessContext(pi, readOnly: true, directory: directory), token: nil)
        }
        _ = try PiRPCAdapter(runtime: pi).launchPlan(
            context: harnessContext(pi, readOnly: false, directory: directory), token: nil)
    }

    @Test("A harness turn learns the effective setting for the chat's folder")
    func harnessLaunchContext() async throws {
        try await withFolderAgent { agent, folder in
            let probe = HarnessTurnDriver.serverProbe
            HarnessTurnDriver.serverProbe = { _ in false }
            defer { HarnessTurnDriver.serverProbe = probe }
            let runtime = HarnessRuntime.builtInClaudeCode
            let withFolder = try await HarnessTurnDriver.launchContext(
                runtime: runtime, chatId: UUID(), agentId: agent.id, folderRoot: folder)
            #expect(withFolder.folderReadOnly)
            let scratch = try await HarnessTurnDriver.launchContext(
                runtime: runtime, chatId: UUID(), agentId: agent.id, folderRoot: nil)
            #expect(!scratch.folderReadOnly)
        }
    }

    // MARK: - Declarative configuration

    @Test("Declarative config exports, plans and applies the switch")
    func declarativeConfig() async throws {
        try await withFolderAgent { agent, _ in
            let exported = ConfigExporter.exportAgent(try #require(AgentManager.shared.agent(for: agent.id)))
            #expect(exported.workingFolderReadOnly == true)
            let yaml = """
                agents:
                  - name: \(agent.name)
                    working_folder_read_only: false
                """
            let document = try ConfigYAML.decode(yaml)
            #expect(document.agents?.first?.workingFolderReadOnly == false)
            let plan = try ConfigPlanner.plan(document: document, prune: false)
            #expect("\(plan)".contains("working_folder_read_only: true -> false"))
            _ = await ConfigApplier.apply(document: document, prune: false)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.workingFolderReadOnly == false)
            let off = ConfigExporter.exportAgent(try #require(AgentManager.shared.agent(for: agent.id)))
            #expect(off.workingFolderReadOnly == nil)
            // Absent preserves.
            try Self.setReadOnly(true, agent.id)
            _ = await ConfigApplier.apply(
                document: try ConfigYAML.decode("agents:\n  - name: \(agent.name)\n"), prune: false)
            #expect(AgentManager.shared.agent(for: agent.id)?.settings.workingFolderReadOnly == true)
        }
    }

    // MARK: - Agent database SQL

    @Test("Agent SQL can't create files with ATTACH or VACUUM INTO")
    func agentSQLCannotWriteFiles() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = AgentDatabase(agentId: UUID())
        try db.openInMemory()
        defer { db.close() }
        let target = folder.appendingPathComponent("escape.db").path
        // The comment trick hides the next statement from the text checks.
        let attach = "SELECT '--'; ATTACH'\(target)' AS x; CREATE TABLE x.t(a)"
        let vacuum = "COMMIT; VACUUM INTO '\(target)'"
        #expect(throws: (any Error).self) { _ = try db.execute(sql: attach, actor: .agent) }
        #expect(throws: (any Error).self) { _ = try db.execute(sql: vacuum, actor: .agent) }
        #expect(throws: (any Error).self) { _ = try db.query(sql: "ATTACH'\(target)' AS y") }
        #expect(throws: (any Error).self) {
            try db.runMigration(upSQL: vacuum, downSQL: "--", description: "x", actor: .agent)
        }
        #expect(throws: (any Error).self) {
            _ = try db.defineView(
                name: "v", sql: "SELECT 1; \(vacuum)", renderHint: "table", refresh: "manual",
                description: nil, actor: .agent)
        }
        #expect(!FileManager.default.fileExists(atPath: target))
        // The guard is lifted afterwards: normal statements and transactions work.
        _ = try db.execute(sql: "CREATE TABLE ok(a INTEGER); INSERT INTO ok VALUES (1)", actor: .agent)
        #expect(try db.query(sql: "SELECT a FROM ok").rows.count == 1)
    }
}

extension ChatSessionData {
    fileprivate func withSource(_ source: SessionSource) -> ChatSessionData {
        var copy = self
        copy.source = source
        return copy
    }
}
