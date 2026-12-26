//
//  ChatFolderState.swift
//  OsaurusCore
//
//  Session-scoped working-folder state for the Intel build. The app is not
//  App-Sandboxed, so a standardized path is the durable authority; bookmark
//  data is retained only for backup compatibility with upstream.
//

#if OSAURUS_INTEL

import AppKit
import Foundation

@MainActor
public final class ChatFolderState: ObservableObject {
    @Published public private(set) var context: FolderContext?
    public private(set) var bookmark: Data?
    public private(set) var lastKnownPath: String?
    /// True while a path restore is scanning the folder (upstream #3795, Intel-sized).
    /// The chip shows `lastKnownPath` with a spinner instead of looking empty.
    @Published public private(set) var isRestoring = false
    public var onFolderMutated: (() -> Void)?
    /// A sandbox-on clear asked for while a run was using the folder
    /// (upstream #3814, Intel-sized: no run lease). The session applies it
    /// when the run ends; a newer folder choice drops it.
    private(set) var hasPendingSandboxClear = false

    private var generation = 0
    public private(set) var pendingRestore: Task<FolderContext?, Never>?

    public init() {}

    public var hasActiveFolder: Bool { context != nil }
    public var rootPath: URL? { context?.rootPath }
    public var persistedBookmark: Data? { bookmark }
    public var persistedPath: String? {
        lastKnownPath ?? context?.rootPath.standardizedFileURL.path
    }

    /// `message` overrides the panel's explanatory line: `prompt_working_folder`
    /// passes the model's reason so the user sees why the agent is asking.
    @discardableResult
    public func selectFolder(from window: NSWindow? = nil, message: String? = nil) async -> FolderContext? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L("Select Working Directory")
        panel.message = message ?? L("Choose a folder for the AI to work with")
        panel.prompt = L("Select")

        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return nil }
        let built = await setFolder(url)
        if built != nil { RecentFoldersStore.shared.record(path: url.standardizedFileURL.path) }
        return built
    }

    @discardableResult
    public func setFolder(_ url: URL) async -> FolderContext? {
        generation += 1
        hasPendingSandboxClear = false
        isRestoring = false  // a newer explicit choice supersedes any restore
        let claimed = generation
        let standardized = url.standardizedFileURL
        let built = await FolderContextService.shared.buildContext(from: standardized)
        guard generation == claimed else { return nil }
        bookmark = nil
        lastKnownPath = standardized.path
        FolderToolManager.shared.ensureFolderToolsRegistered()
        context = built
        onFolderMutated?()
        return built
    }

    /// The "sandbox on ⇒ no host folder" rule. Folder tools read the folder
    /// per call, so a run in progress keeps it until it ends.
    func clearForSandbox(runInProgress: Bool) {
        if runInProgress {
            hasPendingSandboxClear = true
        } else {
            clearFolder()
        }
    }

    /// Run end: clear now if the deferred clear still applies.
    func applyPendingSandboxClear(sandboxEnabled: Bool) {
        guard hasPendingSandboxClear else { return }
        hasPendingSandboxClear = false
        if sandboxEnabled { clearFolder() }
    }

    public func clearFolder() {
        generation += 1
        hasPendingSandboxClear = false
        isRestoring = false
        pendingRestore?.cancel()
        pendingRestore = nil
        let hadFolder = context != nil || bookmark != nil || lastKnownPath != nil
        context = nil
        bookmark = nil
        lastKnownPath = nil
        if hadFolder { onFolderMutated?() }
    }

    public func refreshContext() async {
        guard let rootPath else { return }
        let claimed = generation
        let built = await FolderContextService.shared.buildContext(from: rootPath)
        guard generation == claimed else { return }
        context = built
    }

    public func restore(bookmark: Data?, path: String?) {
        generation += 1
        hasPendingSandboxClear = false
        let claimed = generation
        self.bookmark = bookmark
        lastKnownPath = path
        // #3795: restoring the folder that is already connected keeps its
        // context during the rescan, so the chip and folder tools don't vanish.
        let target = path.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path }
        if context?.rootPath.standardizedFileURL.path != target { context = nil }
        isRestoring = target != nil
        pendingRestore = Task {
            await self.performPathRestore(path: path, generation: claimed)
        }
    }

    @discardableResult
    public func restoreAndWait(bookmark: Data?, path: String?) async -> FolderContext? {
        restore(bookmark: bookmark, path: path)
        return await pendingRestore?.value
    }

    public func contextWaitingForRestore() async -> FolderContext? {
        if let context { return context }
        return await pendingRestore?.value
    }

    /// `contextWaitingForRestore()` with a deadline, for the send path (upstream
    /// #3590): a folder on an unreachable volume can block the tree scan for
    /// minutes. `timedOut` is true when the restore was still running at the
    /// deadline; it keeps running and applies when done, so only the waiting
    /// send goes without the folder.
    public func contextWaitingForRestore(timeout: Duration) async -> (context: FolderContext?, timedOut: Bool) {
        if let context { return (context, false) }
        guard let restore = pendingRestore else { return (nil, false) }
        return await Self.waitForRestore(restore, timeout: timeout)
    }

    static func waitForRestore(
        _ restore: Task<FolderContext?, Never>, timeout: Duration
    ) async -> (context: FolderContext?, timedOut: Bool) {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let timer = Task { @MainActor in
                try? await Task.sleep(for: timeout)
                if !Task.isCancelled { once.resume((nil, true)) }
            }
            Task { @MainActor in
                let restored = await restore.value
                timer.cancel()
                once.resume((restored, false))
            }
        }
    }

    private func performPathRestore(path: String?, generation claimed: Int) async -> FolderContext? {
        // Only the newest restore may clear the flag; a stale one must not.
        defer { if generation == claimed { isRestoring = false } }
        guard generation == claimed, let path, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            isDirectory.boolValue,
            FileManager.default.isReadableFile(atPath: url.path)
        else {
            bookmark = nil
            context = nil  // a kept same-root context is no longer valid
            return nil
        }
        let built = await FolderContextService.shared.buildContext(from: url)
        guard generation == claimed else { return nil }
        bookmark = nil
        lastKnownPath = url.path
        FolderToolManager.shared.ensureFolderToolsRegistered()
        context = built
        return built
    }
}

#endif

/// Resumes a continuation with whichever result arrives first.
@MainActor
private final class ResumeOnce<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
