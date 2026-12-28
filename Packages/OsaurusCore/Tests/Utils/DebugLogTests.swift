//
//  DebugLogTests.swift
//  OsaurusCore
//

import Foundation
import Testing

@testable import OsaurusCore

struct DebugLogTests {
    private func withTempFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-debuglog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    @Test func offUnlessAskedFor() {
        #expect(!DebugLogFile.isEnabled(environment: [:]))
        #expect(!DebugLogFile.isEnabled(environment: ["OSAURUS_DEBUG_LOG": "0"]))
        #expect(DebugLogFile.isEnabled(environment: ["OSAURUS_DEBUG_LOG": "1"]))
    }

    @Test func onlyTheOwnerCanReadIt() throws {
        try withTempFolder { folder in
            let log = folder.appendingPathComponent("debug.log")
            DebugLogFile.append(Data("one\n".utf8), to: log.path)
            #expect(try mode(log) == 0o600)

            // A file from an older version is narrowed.
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            DebugLogFile.append(Data("two\n".utf8), to: log.path)
            #expect(try mode(log) == 0o600)
            #expect(try String(contentsOf: log, encoding: .utf8) == "one\ntwo\n")
        }
    }

    @Test func linksAreNeitherFollowedNorDeleted() throws {
        try withTempFolder { folder in
            let target = folder.appendingPathComponent("target")
            try Data("keep".utf8).write(to: target)
            let link = folder.appendingPathComponent("debug.log")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            DebugLogFile.append(Data("x".utf8), to: link.path)
            DebugLogFile.removeLeftovers(paths: [link.path])
            #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil)
        }
    }

    @Test func leftoversAreDeleted() throws {
        try withTempFolder { folder in
            let log = folder.appendingPathComponent("debug.log")
            try Data("old".utf8).write(to: log)
            DebugLogFile.removeLeftovers(paths: [log.path, folder.appendingPathComponent("missing").path])
            #expect(!FileManager.default.fileExists(atPath: log.path))
        }
    }
}
