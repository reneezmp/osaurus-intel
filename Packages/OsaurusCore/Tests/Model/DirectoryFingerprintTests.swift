//
//  DirectoryFingerprintTests.swift
//  OsaurusCoreTests
//
//  A watched folder reached through a symlink (`/tmp` is one) fingerprints
//  with relative paths, and its excluded subfolders stay excluded (#3366).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("DirectoryFingerprint through a symlink")
struct DirectoryFingerprintTests {
    @Test func symlinkedRootKeepsPathsRelativeAndExclusionsApplied() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("fingerprint-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let real = base.appendingPathComponent("real")
        let excluded = real.appendingPathComponent("excluded")
        try fm.createDirectory(at: excluded, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: real.appendingPathComponent("kept.txt"))
        try Data("b".utf8).write(to: excluded.appendingPathComponent("skipped.txt"))
        let link = base.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)

        let fingerprint = try DirectoryFingerprint.capture(
            link, excludedSubpaths: [link.appendingPathComponent("excluded")])

        #expect(fingerprint.entries.map(\.relativePath) == ["kept.txt"])
        let direct = try DirectoryFingerprint.capture(real, excludedSubpaths: [excluded])
        #expect(direct.hash == fingerprint.hash)
    }
}
