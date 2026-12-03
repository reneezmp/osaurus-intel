//
//  CLIDispatchTests.swift
//  OsaurusCLITests
//
//  The command line to command mapping (`CLIDispatch`). `osaurus mcp` once
//  dropped its arguments in the executable's own switch (build 76 and 77), so
//  `--help`, `--tools` and `--access-key` never reached the command. These
//  tests pin that every command that takes arguments forwards them, through
//  the same `run` the executable calls. No command is really executed: `run`
//  gets recording executors, and nothing here starts a server.
//

import Foundation
import Testing

@testable import OsaurusCLICore

@Suite("CLI dispatch")
struct CLIDispatchTests {

    private func parse(_ words: String...) -> CLICommand? {
        CLIDispatch.parse(ArraySlice(words))
    }

    /// Records what `run` hands each command.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [(CLICommandName, [String])] = []

        func record(_ name: CLICommandName, _ args: [String]) {
            lock.withLock { calls.append((name, args)) }
        }

        var all: [(CLICommandName, [String])] { lock.withLock { calls } }

        var executors: [CLICommandName: CLIDispatch.Executor] {
            Dictionary(
                uniqueKeysWithValues: CLICommandName.allCases.map { name in
                    (name, { @Sendable args in self.record(name, args) } as CLIDispatch.Executor)
                })
        }
    }

    // MARK: - Commands that forward their arguments

    @Test func commandsThatTakeArgumentsForwardThemUnchanged() {
        let cases: [(String, CLICommandName, [String])] = [
            ("serve", .serve, ["--port", "1337", "--expose", "--yes", "--supervise", "--interval", "5"]),
            ("doctor", .doctor, ["--port", "1337", "--json", "--redact", "--verify-signatures"]),
            ("mcp", .mcp, ["--help"]),
            ("mcp", .mcp, ["--tools", "a,b", "--access-key", "osk-v1.example"]),
            ("mcp", .mcp, ["install", "--client", "cursor", "--print"]),
            ("agent", .agent, ["run", "default", "-p", "hello", "--json"]),
            ("tools", .tools, ["install", "ai.osaurus.example", "--yes"]),
            ("manifest", .manifest, ["validate", "manifest.json"]),
            ("bundle", .bundle, ["load", "thing.mcpb", "--name", "Display Name"]),
            ("coord", .coord, ["status", "--json"]),
            ("import", .importCmd, ["validate", "--from", "bundle-dir", "agent", "Writer"]),
        ]
        for (word, name, args) in cases {
            #expect(
                CLIDispatch.parse(ArraySlice([word] + args)) == .invoke(name, args),
                "`osaurus \(word)` must forward \(args)")
        }
    }

    @Test func commandsThatTakeArgumentsAcceptNone() {
        let pairs: [(String, CLICommandName)] = [
            ("serve", .serve), ("doctor", .doctor), ("mcp", .mcp), ("agent", .agent), ("tools", .tools),
            ("manifest", .manifest), ("bundle", .bundle), ("coord", .coord), ("import", .importCmd),
        ]
        for (word, name) in pairs {
            #expect(parse(word) == .invoke(name, []))
        }
    }

    @Test func modelIdIsForwardedForShowRunAndPull() {
        for (word, name) in [("show", CLICommandName.show), ("run", .run), ("pull", .pull)] {
            #expect(parse(word, "mlx-community/Some-Model-4bit") == .invoke(name, ["mlx-community/Some-Model-4bit"]))
            // As before the move: only the first word after the command is the id.
            #expect(parse(word, "model", "extra") == .invoke(name, ["model"]))
            #expect(parse(word) == nil, "`osaurus \(word)` without a model id is invalid")
            #expect(parse(word, "") == nil, "`osaurus \(word) \"\"` is invalid")
        }
    }

    // MARK: - Commands without arguments

    @Test func argumentlessCommandsMapToThemselves() {
        for (word, name) in [
            ("status", CLICommandName.status), ("stop", .stop), ("list", .list), ("ui", .ui),
        ] {
            #expect(parse(word) == .invoke(name, []))
            // Extra words are ignored, as before.
            #expect(parse(word, "--whatever") == .invoke(name, []))
        }
    }

    @Test func versionAndHelpSpellings() {
        for word in ["version", "--version", "-v"] {
            #expect(parse(word) == .invoke(.version, []), "\(word)")
        }
        for word in ["help", "-h", "--help"] {
            #expect(parse(word) == .help, "\(word)")
        }
    }

    @Test func unknownOrEmptyCommandLineIsInvalid() {
        #expect(CLIDispatch.parse([]) == nil)
        #expect(parse("frobnicate") == nil)
        #expect(parse("--port", "1337") == nil)
        #expect(parse("MCP") == nil, "command words are case sensitive")
    }

    // MARK: - Through run, as the executable calls it

    @Test func runHandsEachCommandItsParsedArguments() async throws {
        let lines: [[String]] = [
            ["serve", "--port", "1", "--yes"], ["doctor", "--json"], ["mcp", "--help"],
            ["mcp", "--tools", "x", "--access-key", "k"], ["tools", "list"], ["manifest", "extract", "a.dylib"],
            ["bundle", "load", "x.mcpb"], ["agent", "list"], ["coord", "status"], ["import", "list"], ["show", "m"], ["run", "m"],
            ["pull", "m"], ["status"], ["stop"], ["list"], ["ui"], ["version"],
        ]
        for line in lines {
            let recorder = Recorder()
            let command = try #require(CLIDispatch.parse(ArraySlice(line)), "\(line)")
            let ran = await CLIDispatch.run(command, executors: recorder.executors)
            #expect(ran)
            let expectedArgs: [String]
            switch line[0] {
            case "show", "run", "pull": expectedArgs = [line[1]]
            case "status", "stop", "list", "ui", "version": expectedArgs = []
            default: expectedArgs = Array(line.dropFirst())
            }
            #expect(recorder.all.count == 1, "\(line)")
            #expect(recorder.all.first?.1 == expectedArgs, "\(line) reached its command with \(expectedArgs)")
        }
    }

    @Test func helpRunsNoCommand() async throws {
        let recorder = Recorder()
        let command = try #require(parse("--help"))
        let ran = await CLIDispatch.run(command, executors: recorder.executors)
        #expect(ran == false, "run returns false so the caller prints usage")
        #expect(recorder.all.isEmpty)
    }

    // MARK: - The real table

    @Test func everyCommandHasALiveExecutor() {
        #expect(Set(CLIDispatch.live.keys) == Set(CLICommandName.allCases))
    }

    @Test func commandWordsMatchTheCommandTypes() {
        // The word a user types is the command type's own `name`, so a
        // renamed command cannot keep an old spelling in the dispatcher.
        let types: [(CLICommandName, String)] = [
            (.status, StatusCommand.name), (.doctor, DoctorCommand.name), (.serve, ServeCommand.name),
            (.stop, StopCommand.name), (.list, ListCommand.name), (.show, ShowCommand.name),
            (.run, RunCommand.name), (.pull, PullCommand.name), (.mcp, MCPCommand.name),
            (.agent, AgentCommand.name),
            (.ui, UICommand.name), (.tools, ToolsCommand.name), (.manifest, ManifestCommand.name),
            (.bundle, BundleCommand.name), (.coord, CoordCommand.name), (.importCmd, ImportCommand.name),
            (.version, VersionCommand.name),
        ]
        for (name, typeName) in types {
            #expect(name.rawValue == typeName, "\(name) vs \(typeName)")
        }
        #expect(types.count == CLICommandName.allCases.count)
    }
}
