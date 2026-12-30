//
//  AutomationOutcome.swift
//  osaurus
//
//  How an automation's action ended, whether it ran an agent or asked a model.
//

import Foundation

struct AutomationOutcome: Sendable, Equatable {
    var status: EventRunStatus
    /// The chat the run wrote to.
    var sessionId: UUID?
    var error: String?
    /// Machine reason for a status that is not a success.
    var reason: String?
    /// Ledger metadata, never bodies.
    var summary: [String: String]

    init(
        status: EventRunStatus, sessionId: UUID? = nil, error: String? = nil, reason: String? = nil,
        summary: [String: String] = [:]
    ) {
        self.status = status
        self.sessionId = sessionId
        self.error = error
        self.reason = reason
        self.summary = summary
    }
}
