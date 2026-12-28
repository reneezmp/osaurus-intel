//
//  ShellRunStopTests.swift
//  osaurus
//
//  Stopping the chat ends the running shell command and what it started.
//  Found on Rosy with build 108: the card read "Failed" while `sleep 45`
//  went on running.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct ShellRunStopTests {
    private func isAlive(_ pid: pid_t) -> Bool { Darwin.kill(pid, 0) == 0 }

    private func waitUntil(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    @Test func stoppingTheRunEndsTheCommandAndItsChildren() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-shell-stop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("pids")

        // The shell stays, waiting for a child it started.
        let tool = ShellRunTool(rootPath: root)
        let run = Task {
            try await tool.execute(
                argumentsJSON: #"{"command": "sleep 60 & echo \"$$ $!\" > pids; wait; echo done"}"#)
        }
        func pids() -> [pid_t] {
            ((try? String(contentsOf: pidFile, encoding: .utf8)) ?? "")
                .split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        }
        #expect(await waitUntil(20) { pids().count == 2 })
        let started = pids()
        try #require(started.count == 2)
        #expect(started.allSatisfy(isAlive))

        run.cancel()
        #expect(await waitUntil(10) { !started.contains(where: isAlive) })
        for pid in started where isAlive(pid) { Darwin.kill(pid, SIGKILL) }
        _ = try? await run.value
    }
}
