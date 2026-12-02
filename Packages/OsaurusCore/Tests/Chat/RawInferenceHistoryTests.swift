//
//  RawInferenceHistoryTests.swift
//  osaurusTests
//
//  Upstream #3480: raw inference calls (HTTP `/chat/completions`, plugin
//  `complete` / `complete_stream`) belong in Insights, not chat history. Rows
//  earlier builds wrote for them stay out of every chat list (on disk, not
//  deleted); dispatched API and plugin runs remain ordinary chats. On Intel
//  the HTTP path never wrote a row and `IntelPluginInference` no longer does.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct RawInferenceHistoryTests {

    @Test(arguments: [
        (SessionSource.http, false, true),
        (.plugin, false, true),
        (.http, true, false),
        (.plugin, true, false),
        (.chat, false, false),
        (.schedule, false, false),
    ] as [(SessionSource, Bool, Bool)])
    func rawInferenceRecordIsUndispatchedHTTPOrPlugin(source: SessionSource, dispatched: Bool, expected: Bool) {
        let session = ChatSessionData(source: source, dispatchTaskId: dispatched ? UUID() : nil)
        #expect(session.isRawInferenceRecord == expected)
    }

    /// Intel keeps session-scoped plugin chats (a `session_id` was passed).
    @Test func sessionScopedPluginChatIsNotARawRecord() {
        let session = ChatSessionData(
            source: .plugin, sourcePluginId: "p", externalSessionKey: "thread-1")
        #expect(!session.isRawInferenceRecord)
    }

    @MainActor
    @Test func sessionListOmitsLegacyRawRowsButKeepsThemOnDisk() async throws {
        try await ChatHistoryTestStorage.run {
            let manager = ChatSessionsManager.shared
            let turns = [
                ChatTurnData(from: ChatTurn(role: .user, content: "### Task: title")),
                ChatTurnData(from: ChatTurn(role: .assistant, content: "ok")),
            ]
            let legacyAPI = ChatSessionData(title: "Legacy API", turns: turns, source: .http)
            let legacyPlugin = ChatSessionData(
                title: "Legacy plugin", turns: turns, source: .plugin, sourcePluginId: "legacy.plugin")
            let dispatchedId = UUID()
            let dispatched = ChatSessionData(
                id: dispatchedId, title: "Dispatched API", turns: turns, source: .http, dispatchTaskId: dispatchedId)
            let chat = ChatSessionData(title: "Typed chat", turns: turns)
            let all = [legacyAPI, legacyPlugin, dispatched, chat]
            for s in all { manager.save(s) }
            ChatSessionsManager.flushPendingWrites()
            manager.refresh()

            #expect(manager.sessions[legacyAPI.id] == nil)
            #expect(manager.sessions[legacyPlugin.id] == nil)
            #expect(manager.sessions[dispatched.id] != nil)
            #expect(manager.sessions[chat.id] != nil)
            // Hidden from lists, not deleted.
            #expect(FileManager.default.fileExists(atPath: OsaurusPaths.sessionFile(for: legacyAPI.id).path))
            #expect(FileManager.default.fileExists(atPath: OsaurusPaths.sessionFile(for: legacyPlugin.id).path))
            for s in all { manager.delete(id: s.id) }
        }
    }
}
