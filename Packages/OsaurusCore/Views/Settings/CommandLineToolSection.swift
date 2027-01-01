//
//  CommandLineToolSection.swift
//  osaurus
//
//  "Command Line Tool" card on Developer Tools → Server → Connect Apps. Installs
//  the `osaurus` CLI into the user's PATH via a symlink to the embedded
//  binary. Lived on the General tab until the settings cleanup moved every
//  developer-facing control under Developer Tools.
//
//  Intel: upstream #2950 file; only the icon differs (`terminal`, since
//  `apple.terminal` is blank on Ventura). It also carries upstream #2137
//  (never write into Homebrew's /opt/homebrew/bin), which Intel's old
//  General-tab copy still did.
//

import AppKit
import SwiftUI

struct CommandLineToolSection: View {
    @Environment(\.theme) private var theme

    @State private var installMessage: String? = nil
    @State private var installSucceeded: Bool = false
    /// Where this app's `osaurus` command is linked, if it is.
    @State private var installedPath: String? = nil

    var body: some View {
        SettingsTitledCard(theme: theme, title: L("Command Line Tool")) {
            Text(
                "Install the `osaurus` CLI into your PATH for terminal access. If installed to ~/.local/bin, make sure that folder is in your PATH.",
                bundle: .module
            )
            .font(.system(size: 12))
            .foregroundColor(theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button(action: {
                    installCLI()
                    refreshInstalledPath()
                }) {
                    Text(verbatim: installedPath == nil ? L("Install CLI") : L("Reinstall"))
                }
                .buttonStyle(SettingsButtonStyle())
                .localizedHelp("Create a symlink to the embedded CLI")

                if let message = installMessage {
                    HStack(spacing: 6) {
                        Image(
                            systemName: installSucceeded
                                ? "checkmark.circle.fill"
                                : "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 12))
                        Text(message)
                            .font(.system(size: 11))
                            .lineLimit(2)
                    }
                    .foregroundColor(installSucceeded ? theme.successColor : theme.warningColor)
                } else if let installedPath {
                    Text(verbatim: String(format: L("Installed at %@"), installedPath))
                        .font(.system(size: 11))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(2)
                }
            }

            Divider()

            CLIAccessRow()
        }
        // Intel: nothing inside this card stretches, so without this it hugs
        // its text and is narrower than the Overview cards around it.
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsLandingAnchor("server.cli")
        .onAppear { refreshInstalledPath() }
    }
}

// MARK: - Command-Line Tool Access

/// Approvals the owner gave the `osaurus` CLI from the Allow prompt
/// (`CLIAccessStore`, upstream #3517). Revoke makes every command ask again.
/// Intel: upstream shows this as its own card; here it sits in the Command Line
/// Tool card it belongs to.
private struct CLIAccessRow: View {
    @Environment(\.theme) private var theme
    @State private var approvals: [CLIAccessStore.Approval] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Command-Line Tool Access", bundle: .module)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Text(statusDescription)
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !approvals.isEmpty {
                Button(action: { CLIAccessStore.shared.revokeAll() }) {
                    Text("Revoke", bundle: .module)
                }
                .buttonStyle(SettingsButtonStyle())
                .localizedHelp("Make every osaurus command ask for approval again")
            }
        }
        .onAppear { approvals = CLIAccessStore.shared.list() }
        .onReceive(NotificationCenter.default.publisher(for: .cliAccessChanged)) { _ in
            approvals = CLIAccessStore.shared.list()
        }
    }

    private var statusDescription: String {
        guard let latest = approvals.map(\.createdAt).max() else {
            return L(
                "Not approved. When Osaurus asks for an access key, the osaurus command asks you to allow it here first. Approving lets it call this server without a key."
            )
        }
        return String(
            format: L("Allowed %@. Revoke to make the osaurus command ask again."),
            DateFormatter.localizedString(from: latest, dateStyle: .medium, timeStyle: .short)
        )
    }
}

// MARK: - Install Helper

extension CommandLineToolSection {
    private func refreshInstalledPath() {
        installedPath = resolveCLIExecutableURL().flatMap { CLIInstallStatus.installedPath(cli: $0) }
    }

    private func installCLI() {
        let fm = FileManager.default

        guard let cliURL = resolveCLIExecutableURL() else {
            installSucceeded = false
            installMessage = L("CLI not found. Build the app with 'make app' or install via release DMG.")
            return
        }

        // Candidate target directories. /opt/homebrew/bin is intentionally
        // NOT a candidate: it's a directory Homebrew owns and manages, and
        // Osaurus isn't distributed via a Homebrew formula — its presence
        // on a user's machine for unrelated packages isn't a reason for
        // this app to write into it. See osaurus-ai/osaurus#2137.
        let usrLocalBin = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
        let userLocalBin = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)

        if tryInstall(cliURL: cliURL, into: usrLocalBin) {
            installSucceeded = true
            installMessage = L("Installed to \(usrLocalBin.appendingPathComponent("osaurus").path)")
            return
        }

        // Fallback to user-local bin
        do {
            try fm.createDirectory(at: userLocalBin, withIntermediateDirectories: true)
        } catch {
            installSucceeded = false
            installMessage = L("Failed to prepare ~/.local/bin (\(error.localizedDescription))")
            return
        }

        if tryInstall(cliURL: cliURL, into: userLocalBin) {
            let linkPath = userLocalBin.appendingPathComponent("osaurus").path
            let inPath = isDirInPATH(userLocalBin.path)
            installSucceeded = true
            installMessage =
                inPath
                ? L("Installed to \(linkPath)")
                : L("Installed to \(linkPath). Add to PATH.")
            return
        }

        installSucceeded = false
        installMessage = L("Installation failed. Try: scripts/install_cli_symlink.sh")
    }

    private func resolveCLIExecutableURL() -> URL? {
        let fm = FileManager.default
        let appURL = Bundle.main.bundleURL

        // 1. Prefer embedded CLI in Helpers (production build via 'make app')
        let helpers = appURL.appendingPathComponent("Contents/Helpers/osaurus", isDirectory: false)
        if fm.fileExists(atPath: helpers.path), fm.isExecutableFile(atPath: helpers.path) {
            return helpers
        }

        // 2. Try MacOS folder (legacy or alternative embedding)
        let macOS = appURL.appendingPathComponent("Contents/MacOS/osaurus", isDirectory: false)
        if fm.fileExists(atPath: macOS.path), fm.isExecutableFile(atPath: macOS.path) {
            return macOS
        }

        // 3. Development: try the build Products directory
        let productsDir = appURL.deletingLastPathComponent()

        let debugCLI = productsDir.appendingPathComponent("osaurus-cli", isDirectory: false)
        if fm.fileExists(atPath: debugCLI.path), fm.isExecutableFile(atPath: debugCLI.path) {
            return debugCLI
        }

        let debugOsaurus = productsDir.appendingPathComponent("osaurus", isDirectory: false)
        if fm.fileExists(atPath: debugOsaurus.path), fm.isExecutableFile(atPath: debugOsaurus.path) {
            return debugOsaurus
        }

        // Check Release folder
        let releaseDir = productsDir.deletingLastPathComponent().appendingPathComponent("Release")
        let releaseCLI = releaseDir.appendingPathComponent("osaurus-cli", isDirectory: false)
        if fm.fileExists(atPath: releaseCLI.path), fm.isExecutableFile(atPath: releaseCLI.path) {
            return releaseCLI
        }

        let releaseOsaurus = releaseDir.appendingPathComponent("osaurus", isDirectory: false)
        if fm.fileExists(atPath: releaseOsaurus.path), fm.isExecutableFile(atPath: releaseOsaurus.path) {
            return releaseOsaurus
        }

        // 4. Check inside Release app bundle's Helpers folder
        let releaseAppHelpers =
            releaseDir
            .appendingPathComponent("osaurus.app/Contents/Helpers/osaurus", isDirectory: false)
        if fm.fileExists(atPath: releaseAppHelpers.path), fm.isExecutableFile(atPath: releaseAppHelpers.path) {
            return releaseAppHelpers
        }

        // 5. Check inside Release app bundle's MacOS folder
        let releaseAppMacOS =
            releaseDir
            .appendingPathComponent("osaurus.app/Contents/MacOS/osaurus", isDirectory: false)
        if fm.fileExists(atPath: releaseAppMacOS.path), fm.isExecutableFile(atPath: releaseAppMacOS.path) {
            return releaseAppMacOS
        }

        return nil
    }

    private func tryInstall(cliURL: URL, into dir: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }

        let linkURL = dir.appendingPathComponent("osaurus")

        // Replace an existing entry only if it is a symlink. `fileExists`
        // follows links, so a link to a moved or deleted app reads as absent;
        // `destinationOfSymbolicLink` sees the link itself (upstream #3517).
        if (try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) != nil {
            try? fm.removeItem(at: linkURL)
        } else if fm.fileExists(atPath: linkURL.path) {
            return false
        }

        do {
            try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: cliURL.path)
            return true
        } catch {
            return false
        }
    }

    private func isDirInPATH(_ dir: String) -> Bool {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").map(String.init).contains { $0 == dir }
    }
}
