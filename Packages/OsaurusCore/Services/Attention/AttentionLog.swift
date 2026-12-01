//
//  AttentionLog.swift
//  osaurus
//
//  Structured logging for attention items. Metadata only: item ids, kinds,
//  outcomes, surfaces and channel ids. Never titles, tool arguments or
//  message text (the string is `.public`).
//

import Foundation
import os

enum AttentionLog {
    private static let logger = Logger(subsystem: "ai.osaurus", category: "Attention")

    static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }
}
