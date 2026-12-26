//
//  DeleteConfirmationPreferenceTests.swift
//  osaurusTests
//
//  "Don't ask me again" for chat deletes survives a relaunch (#3860).
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct DeleteConfirmationPreferenceTests {
    @Test func confirmsByDefaultAndRemembersTheOptOut() throws {
        let suite = "DeleteConfirmationPreferenceTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = DeleteConfirmationPreference(defaults: defaults)
        #expect(!first.skip)
        first.skip = true
        #expect(DeleteConfirmationPreference(defaults: defaults).skip)
        first.skip = false
        #expect(!DeleteConfirmationPreference(defaults: defaults).skip)
    }
}
