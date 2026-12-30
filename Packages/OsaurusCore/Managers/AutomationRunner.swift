//
//  AutomationRunner.swift
//  osaurus
//
//  Runs one schedule, watcher or self-scheduled turn to its end. Intel's
//  counterpart of upstream's `AgentTurnWorker` (#3822), which needs the Events
//  engine Intel doesn't have: wait for a provider that is still connecting,
//  try once more when the provider failed before the model did anything, and
//  stop a turn `TurnWatch` says went wrong.
//

import Foundation

@MainActor
enum AutomationRunner {
    /// How long before the one retry: enough for a connection to come back
    /// after a wake (upstream `ProviderRetryPolicy.backoffSeconds`).
    static let backoffSeconds: TimeInterval = 20

    /// The turn's result, or nil when the dispatch was refused. `onStarted`
    /// gets each attempt's task id, so the caller can stop the turn.
    static func run(
        _ request: DispatchRequest, onStarted: (@MainActor (UUID) -> Void)? = nil
    ) async -> DispatchResult? {
        let model = AgentManager.shared.effectiveModel(for: request.agentId ?? Agent.defaultId)
        return await run(
            request,
            waitForProvider: {
                if let model { await RemoteProviderManager.shared.awaitRoute(forModel: model) }
            },
            backoff: { try? await Task.sleep(for: .seconds(backoffSeconds)) },
            attempt: { await attempt($0, onStarted: onStarted) })
    }

    /// The policy, apart from the app's managers.
    static func run(
        _ request: DispatchRequest,
        waitForProvider: () async -> Void,
        backoff: () async -> Void,
        attempt: (DispatchRequest) async -> BackgroundTaskManager.CompletionWithToolFailure?
    ) async -> DispatchResult? {
        await waitForProvider()
        // Stopped while the provider was still connecting: start nothing.
        guard !Task.isCancelled else { return .cancelled }
        guard let first = await attempt(request) else { return nil }
        guard case .failed = first.result, first.providerFailedBeforeOutput, !Task.isCancelled else {
            return first.result
        }
        await backoff()
        await waitForProvider()
        guard !Task.isCancelled, let second = await attempt(request.retryCopy()) else { return first.result }
        return second.result
    }

    private static func attempt(_ request: DispatchRequest, onStarted: (@MainActor (UUID) -> Void)?) async
        -> BackgroundTaskManager.CompletionWithToolFailure?
    {
        let manager = BackgroundTaskManager.shared
        guard let handle = await manager.dispatchChat(request) else { return nil }
        onStarted?(handle.id)
        let watcher = watch(handle.id, manager: manager)
        defer { watcher.cancel() }
        while true {
            let completion = await manager.awaitCompletionWithToolFailure(handle.id)
            // `awaitCompletion` gives up after 30 minutes while the turn goes
            // on, or still waits for a slot. The watch decides when to stop it.
            if case .failed = completion.result, manager.taskState(for: handle.id)?.status.isActive == true {
                continue
            }
            return completion
        }
    }

    private static func watch(_ id: UUID, manager: BackgroundTaskManager) -> Task<Void, Never> {
        Task { @MainActor in
            var watch = TurnWatch(now: Date())
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(TurnWatch.pollSeconds))
                guard !Task.isCancelled, let state = manager.taskState(for: id), state.status.isActive else { return }
                let verdict = watch.observe(TurnWatch.Snapshot(state), at: Date())
                if verdict != .fine {
                    manager.failTask(id, message: verdict.message)
                    return
                }
            }
        }
    }
}

extension DispatchRequest {
    /// The same work under a new id, so the retry gets a chat of its own and
    /// the failed attempt stays readable.
    func retryCopy() -> DispatchRequest {
        DispatchRequest(
            prompt: prompt, agentId: agentId, title: title, parameters: parameters, folderPath: folderPath,
            folderBookmark: folderBookmark, showToast: showToast, sourcePluginId: sourcePluginId, source: source,
            externalSessionKey: externalSessionKey, reattachSession: reattachSession,
            requestedToolNames: requestedToolNames, allowsBuiltInAgent: allowsBuiltInAgent,
            externalSurface: externalSurface, inheritedFolderRestriction: inheritedFolderRestriction)
    }
}
