//
//  CLIDispatch.swift
//  osaurus
//
//  Maps the command line onto a command and the exact arguments it receives,
//  and runs it. Lives in the library, not the executable target, so unit tests
//  can see it: `osaurus mcp` once lost its arguments in the executable's own
//  switch (found 2026-12-01, build 78) and no test could notice, because the
//  executable target has no tests. `OsaurusCLI.swift` only calls `parse` and
//  `run`.
//

import Foundation

/// Every command word that runs a command (help is `CLICommand.help`).
public enum CLICommandName: String, CaseIterable, Sendable {
    case status
    case doctor
    case serve
    case stop
    case list
    case show
    case run
    case pull
    case mcp
    case agent
    case ui
    case tools
    case manifest
    case bundle
    case coord
    case importCmd = "import"
    case version
}

/// A parsed command line.
public enum CLICommand: Equatable, Sendable {
    /// Run `name` with exactly `args` as its `execute(args:)` argument.
    case invoke(CLICommandName, [String])
    case help
}

public enum CLIDispatch {
    public typealias Executor = @Sendable ([String]) async -> Void

    /// Parses the arguments after the program name. Nil for no command, an
    /// unknown one, or `show` / `run` / `pull` without a model id.
    public static func parse(_ args: ArraySlice<String>) -> CLICommand? {
        guard let command = args.first else { return nil }
        let rest = Array(args.dropFirst())
        switch command {
        case "status": return .invoke(.status, [])
        case "doctor": return .invoke(.doctor, rest)
        case "serve": return .invoke(.serve, rest)
        case "stop": return .invoke(.stop, [])
        case "list": return .invoke(.list, [])
        case "show": return modelCommand(.show, rest)
        case "run": return modelCommand(.run, rest)
        case "pull": return modelCommand(.pull, rest)
        case "mcp": return .invoke(.mcp, rest)
        case "agent": return .invoke(.agent, rest)
        case "ui": return .invoke(.ui, [])
        case "tools": return .invoke(.tools, rest)
        case "manifest": return .invoke(.manifest, rest)
        case "bundle": return .invoke(.bundle, rest)
        case "coord": return .invoke(.coord, rest)
        case "import": return .invoke(.importCmd, rest)
        case "version", "--version", "-v": return .invoke(.version, [])
        case "help", "-h", "--help": return .help
        default: return nil
        }
    }

    /// `show`, `run` and `pull` take one model id; later words are dropped.
    private static func modelCommand(_ name: CLICommandName, _ rest: [String]) -> CLICommand? {
        guard let modelId = rest.first, !modelId.isEmpty else { return nil }
        return .invoke(name, [modelId])
    }

    /// The real commands.
    public static let live: [CLICommandName: Executor] = [
        .status: { await StatusCommand.execute(args: $0) },
        .doctor: { await DoctorCommand.execute(args: $0) },
        .serve: { await ServeCommand.execute(args: $0) },
        .stop: { await StopCommand.execute(args: $0) },
        .list: { await ListCommand.execute(args: $0) },
        .show: { await ShowCommand.execute(args: $0) },
        .run: { await RunCommand.execute(args: $0) },
        .pull: { await PullCommand.execute(args: $0) },
        .mcp: { await MCPCommand.execute(args: $0) },
        .agent: { await AgentCommand.execute(args: $0) },
        .ui: { await UICommand.execute(args: $0) },
        .tools: { await ToolsCommand.execute(args: $0) },
        .manifest: { await ManifestCommand.execute(args: $0) },
        .bundle: { await BundleCommand.execute(args: $0) },
        .coord: { await CoordCommand.execute(args: $0) },
        .importCmd: { await ImportCommand.execute(args: $0) },
        .version: { await VersionCommand.execute(args: $0) },
    ]

    /// Runs `command` through `executors` (tests pass recorders). Returns
    /// false for `.help`, which the caller prints; true once a command ran.
    @discardableResult
    public static func run(
        _ command: CLICommand,
        executors: [CLICommandName: Executor] = CLIDispatch.live
    ) async -> Bool {
        switch command {
        case .help:
            return false
        case .invoke(let name, let args):
            await executors[name]?(args)
            return true
        }
    }
}
