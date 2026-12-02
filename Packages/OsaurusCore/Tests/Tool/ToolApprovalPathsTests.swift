// Copyright © 2026 osaurus.

import Foundation
import Testing

@testable import OsaurusCore

/// Upstream #3409 (adapted): the approval card lists each path in full and
/// says where it lives. Every root is passed in, so nothing reads or writes
/// the real `~/.osaurus`.
@Suite("Tool approval paths (#3409)")
struct ToolApprovalPathsTests {
    private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
    private let osaurus = URL(fileURLWithPath: "/Users/tester/.osaurus", isDirectory: true)
    private let folder = URL(fileURLWithPath: "/Users/tester/Projects/demo", isDirectory: true)

    private func make(_ json: String) -> ToolApprovalPaths {
        ToolApprovalPaths.make(
            argumentsJSON: json, folderRoot: folder, osaurusRoot: osaurus, home: home)
    }

    @Test("a relative path resolves against the working folder and is tagged as inside it")
    func relativeInsideFolder() throws {
        let entry = try #require(make(#"{"path":"src/main.swift"}"#).entries.first)
        #expect(entry.url.path == "/Users/tester/Projects/demo/src/main.swift")
        #expect(entry.origin == .workingFolder)
        #expect(entry.displayPath == "~/Projects/demo/src/main.swift")
    }

    @Test("dot-dot cannot make an outside path look inside the folder")
    func traversalIsOutside() throws {
        let entry = try #require(make(#"{"path":"../../.ssh/id_rsa"}"#).entries.first)
        #expect(entry.url.path == "/Users/tester/.ssh/id_rsa")
        #expect(entry.origin == .outside)
        let abs = try #require(make(#"{"path":"/Users/tester/Projects/demo/../other/x"}"#).entries.first)
        #expect(abs.origin == .outside)
    }

    @Test("a sibling folder with the same prefix is outside")
    func prefixSibling() throws {
        let entry = try #require(make(#"{"path":"/Users/tester/Projects/demo-evil/x"}"#).entries.first)
        #expect(entry.origin == .outside)
    }

    @Test("the Osaurus data folder is tagged as Osaurus-managed")
    func osaurusData() throws {
        let entry = try #require(make(#"{"file_path":"~/.osaurus/config/agents.json"}"#).entries.first)
        #expect(entry.origin == .osaurusData)
        #expect(entry.origin.isOsaurusManaged)
        #expect(entry.displayPath == "~/.osaurus/config/agents.json")
    }

    @Test("a relative path with no working folder is dropped, not guessed")
    func relativeWithoutFolder() {
        let paths = ToolApprovalPaths.make(
            argumentsJSON: #"{"path":"notes.txt"}"#, folderRoot: nil, osaurusRoot: osaurus, home: home)
        #expect(paths.entries.isEmpty)
    }

    @Test("several arguments list each distinct path once, capped")
    func manyPaths() {
        let paths = make(#"{"source":"a.txt","destination":"b.txt","path":"a.txt"}"#)
        // `source` repeats `path`, so it is listed once under the first key.
        #expect(paths.entries.map(\.role) == ["path", "destination"])
        let keys = ToolApprovalPaths.pathKeys.map { "\"\($0)\":\"/tmp/\($0)\"" }.joined(separator: ",")
        #expect(make("{\(keys)}").entries.count == ToolApprovalPaths.maxEntries)
    }

    @Test("non-path, non-string and malformed arguments produce no entries")
    func ignoresOthers() {
        #expect(make(#"{"command":"ls /etc"}"#).entries.isEmpty)
        #expect(make(#"{"path":42}"#).entries.isEmpty)
        #expect(make("not json").entries.isEmpty)
        #expect(make(#"{"path":""}"#).entries.isEmpty)
    }

    @Test("a symlink out of the working folder is reported as outside")
    func symlinkEscape() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("approval-paths-\(UUID().uuidString)")
        let inside = base.appendingPathComponent("folder")
        let outside = base.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: inside, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try fm.createSymbolicLink(at: inside.appendingPathComponent("link"), withDestinationURL: outside)
        let entry = try #require(
            ToolApprovalPaths.make(
                argumentsJSON: #"{"path":"link/secret.txt"}"#, folderRoot: inside, osaurusRoot: osaurus,
                home: home
            ).entries.first)
        #expect(entry.origin == .outside)
    }
}
