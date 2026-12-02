//
//  ReadOnlyWorkingFolder.swift
//  OsaurusCore
//
//  The per-agent "Read Only" working folder switch
//  (`AgentSettings.workingFolderReadOnly`, Osaurus 1.0 and #3389). One place
//  decides whether it applies to the current run; every write path asks here
//  at execution time, so turning the switch on takes effect on the next call.
//
//  Upstream refuses only the folder write tools, in its `ToolRegistry`. Intel
//  also holds `db_export`, knowledge writes, `update_skill`, Browser Use
//  screenshots, the sandbox, `git_status` / `git_diff`, folders handed to a
//  delegated worker, and harness runtimes to it.
//
//  Not held to it, here or upstream: native plugins, MCP servers, AppleScript,
//  Shortcuts and Computer Use. They act outside this process's control.
//

import Foundation

/// Intel: a delegated worker that was handed its requester's folder stays
/// under the requester's Read Only switch. Saved with the worker's chat.
public struct InheritedFolderRestriction: Codable, Sendable, Equatable {
    /// The folder that was handed over.
    public var path: String
    /// The agents it came from, whose switches are read live.
    public var ownerAgentIds: [UUID]

    public init(path: String, ownerAgentIds: [UUID]) {
        self.path = path
        self.ownerAgentIds = ownerAgentIds
    }
}

enum ReadOnlyWorkingFolder {
    /// Whether `folderRoot` is read only for a run of `agentId`: the agent's
    /// own switch, or the switch of an agent that handed this folder over.
    static func applies(folderRoot: URL?, agentId: UUID?, inherited: InheritedFolderRestriction?) -> Bool {
        guard let folderRoot else { return false }
        if ToolRegistry.agentHasReadOnlyWorkingFolder(agentId) { return true }
        guard let inherited,
            inherited.ownerAgentIds.contains(where: { ToolRegistry.agentHasReadOnlyWorkingFolder($0) })
        else { return false }
        return overlaps(folderRoot, URL(fileURLWithPath: inherited.path, isDirectory: true))
    }

    /// `applies` for the executing run (its task-local folder and agent).
    static var appliesToCurrentRun: Bool {
        applies(
            folderRoot: ChatExecutionContext.currentFolderRoot,
            agentId: ChatExecutionContext.currentAgentId,
            inherited: ChatExecutionContext.inheritedFolderRestriction)
    }

    /// Whether writing at `url` would change the current run's read-only folder.
    static func blocks(_ url: URL) -> Bool {
        guard appliesToCurrentRun, let root = ChatExecutionContext.currentFolderRoot else { return false }
        return isWithin(url, root)
    }

    /// The refusal for a tool whose write target is known, or nil when the
    /// current run may write there.
    static func refusal(writingTo url: URL, tool: String) -> String? {
        blocks(url) ? ToolRegistry.readOnlyFolderEnvelope(tool: tool) : nil
    }

    /// Where the sandbox may write (`SeatbeltSandbox.profile`).
    static var sandboxWritableRoots: [URL] {
        [OsaurusPaths.containerWorkspace(), URL(fileURLWithPath: SeatbeltSandbox.scratchDir, isDirectory: true)]
    }

    /// True when a sandboxed command could change files under `folderRoot`:
    /// the folder holds, or sits in, a directory the sandbox writes to.
    static func sandboxCanReach(_ folderRoot: URL) -> Bool {
        sandboxWritableRoots.contains { overlaps(folderRoot, $0) }
    }

    static func overlaps(_ a: URL, _ b: URL) -> Bool {
        isWithin(a, b) || isWithin(b, a)
    }

    /// Whether `url` is `root` or lies beneath it, judged on the real files:
    /// symbolic links are followed and existing ancestors are compared by file
    /// identity, so another letter case or alias of the folder still counts.
    /// An unresolvable path (a link loop) counts as inside.
    static func isWithin(_ url: URL, _ root: URL) -> Bool {
        guard let path = FolderToolHelpers.symlinkResolvedPath(url.path),
            let rootPath = FolderToolHelpers.symlinkResolvedPath(root.path)
        else { return true }
        if FolderToolHelpers.isPath(path, within: rootPath) { return true }
        var rootInfo = stat()
        guard stat(rootPath, &rootInfo) == 0 else {
            return FolderToolHelpers.isPath(path.lowercased(), within: rootPath.lowercased())
        }
        var current = path
        while true {
            var info = stat()
            if stat(current, &info) == 0, info.st_dev == rootInfo.st_dev, info.st_ino == rootInfo.st_ino {
                return true
            }
            if current == "/" { return false }
            current = (current as NSString).deletingLastPathComponent
        }
    }
}

// MARK: - Registry boundary (upstream names)

extension ToolRegistry {
    /// Folder tools that change the working folder or run a command in it.
    /// A read-only working folder strips them from the schema and refuses them
    /// at execute. Intel adds `db_export`, which writes its file there.
    nonisolated static let readOnlyFolderBlockedToolNames: Set<String> = [
        "file_write", "file_edit", "file_copy", "shell_run", "git_commit", "file_undo", "redact_file",
        "db_export",
    ]

    /// Left out of a read-only folder's schema besides the blocked tools: a
    /// folder nothing changes has no history (upstream).
    nonisolated static let hostFolderHistoryToolNames: Set<String> = [
        "file_undo", "file_operation_history",
    ]

    /// Sandbox tools that change no files. Every other sandbox tool (sandbox
    /// plugin tools included) is refused when the sandbox can reach the folder.
    nonisolated static let sandboxNonWritingToolNames: Set<String> = [
        "sandbox_read_file", "sandbox_search_files", "sandbox_secret_check", "sandbox_secret_set",
    ]

    /// The default agent never has a read-only working folder.
    nonisolated static func agentHasReadOnlyWorkingFolder(_ agentId: UUID?) -> Bool {
        guard let agentId, agentId != Agent.defaultId else { return false }
        return AgentManager.shared.agent(for: agentId)?.settings.workingFolderReadOnly == true
    }

    nonisolated static let readOnlyFolderMessageSuffix =
        "this agent's working folder is read only. "
        + "Read and search it instead, or ask the user to turn off Read Only in the agent's Working Folder settings."

    nonisolated static func readOnlyFolderEnvelope(tool: String) -> String {
        ToolEnvelope.failure(
            kind: .rejected,
            message: "'\(tool)' changes the working folder, and " + readOnlyFolderMessageSuffix,
            tool: tool, retryable: false)
    }

    /// Refuses a tool that could change the current run's working folder when
    /// that folder is read only. No grant or approval bypasses it.
    func readOnlyFolderRefusal(for name: String) -> String? {
        let writesFolder = Self.readOnlyFolderBlockedToolNames.contains(name)
        let runsInSandbox = isSandboxTool(name) && !Self.sandboxNonWritingToolNames.contains(name)
        guard writesFolder || runsInSandbox, ReadOnlyWorkingFolder.appliesToCurrentRun,
            let root = ChatExecutionContext.currentFolderRoot,
            writesFolder || ReadOnlyWorkingFolder.sandboxCanReach(root)
        else { return nil }
        NSLog("[ToolRegistry] refusing '\(name)': the working folder is read only for this run")
        return Self.readOnlyFolderEnvelope(tool: name)
    }
}
