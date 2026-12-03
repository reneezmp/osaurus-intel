//
//  HarnessBridgeCalls.swift
//  osaurus
//
//  Tool calls a harness makes back into Osaurus over `/mcp/call` with its
//  agent token (upstream #3478): the in-flight calls per chat, so ending the
//  chat's turn (Stop, a failure, the process exiting) cancels them.
//
//  Intel keeps only this part of upstream's file. The tool-call id header,
//  the call records for the chat's tool cards and the "attended" run_workflow
//  scope are Deferred: Intel's chat shows a harness tool call as a pending
//  name only, and has no `run_workflow`.
//

import Foundation

/// In-flight bridge calls per chat. Claude Code's own interrupt cancels a call
/// by closing its request; this covers a harness that exits or never sends one.
actor HarnessBridgeCalls {
    static let shared = HarnessBridgeCalls()

    private var calls: [UUID: [UUID: Task<String, Error>]] = [:]

    /// Runs `body` as a tracked task. It inherits the caller's task-locals,
    /// and cancelling the caller cancels it. A call with no chat id (a token
    /// minted without one) is not tracked.
    func run(chatId: UUID?, _ body: @escaping @Sendable () async throws -> String) async throws -> String {
        let task = Task { try await body() }
        guard let chatId else { return try await Self.value(of: task) }
        let id = UUID()
        calls[chatId, default: [:]][id] = task
        defer {
            calls[chatId]?[id] = nil
            if calls[chatId]?.isEmpty == true { calls[chatId] = nil }
        }
        return try await Self.value(of: task)
    }

    private static func value(of task: Task<String, Error>) async throws -> String {
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func cancelAll(chatId: UUID) {
        guard let tasks = calls.removeValue(forKey: chatId) else { return }
        for task in tasks.values { task.cancel() }
    }

    func inFlightCount(chatId: UUID) -> Int { calls[chatId]?.count ?? 0 }
}
