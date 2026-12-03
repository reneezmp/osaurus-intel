//
//  OsaurusCLI.swift
//  osaurus
//
//  Main entry point for the Osaurus CLI. Parses command-line arguments and routes to appropriate command handlers.
//

import Foundation
import OsaurusCLICore

@main
struct OsaurusCLI {
    // The mapping from words to commands and arguments is `CLIDispatch` in
    // OsaurusCLICore, where unit tests cover it (2026-12-02; `osaurus mcp`
    // lost its arguments here once and no test could see it).
    static func main() async {
        let arguments = CommandLine.arguments.dropFirst()
        guard let cmd = CLIDispatch.parse(arguments) else {
            if let first = arguments.first { fputs("Unknown or invalid command: \(first)\n\n", stderr) }
            printUsage()
            exit(EXIT_FAILURE)
        }

        if await CLIDispatch.run(cmd) == false {
            printUsage()
            exit(EXIT_SUCCESS)
        }
    }

    private static func printUsage() {
        let usage = """
            osaurus - CLI for Osaurus

            Usage:
              osaurus serve [--port N] [--expose] [--yes|-y] [--supervise] [--interval N]
                                      Start the server (default: localhost only). If --expose
                                      is set, a warning prompt will appear unless --yes is provided.
                                      With --supervise, run a long-lived keep-alive loop that
                                      relaunches the server whenever it goes down (probe every
                                      --interval seconds, default 15) — intended to run under a
                                      launchd KeepAlive LaunchAgent so the server survives quit.
              osaurus stop            Stop the server
              osaurus mcp             Run MCP stdio server proxying to local HTTP
              osaurus mcp install --client cursor|claude-code|claude-desktop|codex
                                      Add `osaurus mcp` to an MCP client (see `osaurus mcp --help`)
              osaurus agent list      List your agents
              osaurus agent run <name|id|default> [-p PROMPT] [--session ID] [--json]
                                      Run an agent headless; pipe text in, answer on stdout
              osaurus version         Show version (also: --version or -v)
              osaurus status          Check if the Osaurus server is running
              osaurus doctor [--port N] [--json] [--redact] [--verify-signatures]
                                      Diagnose CLI/app version skew, duplicate app
                                      bundles, server startup, and model storage.
                                      Signature checks are explicit because they can
                                      be slow when many app bundles are installed.
              osaurus list            List available model IDs
              osaurus show <model_id> Show metadata for a model
              osaurus pull <model_id> Download a model from Hugging Face
              osaurus run <model_id>  Chat with a downloaded model (interactive)
              osaurus ui              Show the Osaurus menu popover in the menu bar
              osaurus tools list      List installed tools
              osaurus tools install <plugin_id|url-or-path>
                                      Install a tool from registry or local/URL
              osaurus tools search <query>
                                      Search for tools in the registry
              osaurus tools outdated  Check for outdated tools
              osaurus tools upgrade   Upgrade installed tools
              osaurus tools uninstall <tool_name>
                                      Uninstall a tool
              osaurus tools verify    Verify dylib integrity of installed tools
              osaurus tools create <name> [--language swift|rust]
                                      Scaffold a v2 plugin project
              osaurus tools package <plugin_id> <version> [dylib_path]
                                      Package plugin into a zip (includes web/, docs)
              osaurus tools reload    Ask the app to rescan tools
              osaurus tools rollback <plugin_id>
                                      Roll back a tool to its previous version
              osaurus tools dev <plugin_id> [--web-proxy <url>]
                                      Dev mode with hot reload and optional web proxy
              osaurus manifest extract <dylib>
                                      Extract manifest JSON from built plugin
              osaurus manifest validate <manifest.json>
                                      Validate a plugin manifest's structure (run before packaging)
              osaurus bundle load <path.mcpb> [--name "Display Name"]
                                      Load and run an MCP Bundle (.mcpb file)
              osaurus coord <subcommand>
                                      Local coordinator orchestration foundation
              osaurus import validate|install|update --from <bundle> [agent|skill|mcp] [name ...]
                                      Queue agents, skills and MCP servers from an Osaurus
                                      bundle folder; you review and apply them in Osaurus
                                      (see `osaurus import help`)
              osaurus import remove --bundle <id> [name ...] / osaurus import list
                                      Remove or list what a bundle installed
              osaurus help            Show this help

            """
        print(usage)
    }
}
