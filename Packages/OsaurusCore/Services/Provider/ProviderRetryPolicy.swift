//
//  ProviderRetryPolicy.swift
//  osaurus
//
//  When a run that failed on its provider gets one more attempt (upstream
//  #3822): the provider dropped, refused for load, or answered 5xx before the
//  model did anything. Intel reads the thrown error, since it has no typed
//  run outcomes.
//

import Foundation

enum ProviderRetryPolicy {
    /// Another attempt can cure it without anything changing.
    @MainActor
    static func isPassing(_ error: Error) -> Bool {
        if let cloud = error as? CloudChatError, case .httpError(_, let status, _) = cloud {
            return status == 408 || (500 ... 599).contains(status)
        }
        // After a launch or wake the model can have no route yet.
        if let engine = error as? ChatEngine.EngineError { return engine.isUnknownModel }
        return RemoteProviderManager.isTransientConnectError(error)
    }

    /// Nothing written and no tool called since the last user message.
    @MainActor
    static func didNothing(_ turns: [ChatTurn]) -> Bool {
        let start = turns.lastIndex { $0.role == .user }.map { $0 + 1 } ?? 0
        return turns[start...].allSatisfy {
            $0.role == .assistant && $0.contentIsBlank && $0.thinkingLength == 0 && ($0.toolCalls ?? []).isEmpty
        }
    }
}
