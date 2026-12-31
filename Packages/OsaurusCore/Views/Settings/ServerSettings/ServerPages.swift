//
//  ServerPages.swift
//  osaurus
//
//  Pure rules behind the Server page's tabs (upstream #3846 on Intel,
//  docs/SERVER_SETTINGS_PORT_3846.md): where a search result goes, what the
//  Network & Access page saves and resets, and the Overview's wording.
//

import Foundation

/// The sub-tabs of Server → Network & Access. Raw values match
/// `ServerSettingsSection`, so search entries name either.
enum ServerNetworkTab: String, CaseIterable, AnimatedTabItem {
    case connection, accessKeys, requestLimits, globalProxy

    var title: String {
        switch self {
        case .connection: return L("Connection")
        case .accessKeys: return L("Access Keys")
        case .requestLimits: return L("Request Limits")
        case .globalProxy: return L("Proxy")
        }
    }

    var section: ServerSettingsSection {
        switch self {
        case .connection: return .connection
        case .accessKeys: return .accessKeys
        case .requestLimits: return .requestLimits
        case .globalProxy: return .globalProxy
        }
    }
}

/// Where a settings-search result's `subTab` string leads.
struct ServerRoute: Equatable {
    let tab: ServerTab
    var networkTab: ServerNetworkTab? = nil

    static func resolve(_ raw: String) -> ServerRoute? {
        if let networkTab = ServerNetworkTab(rawValue: raw) {
            return ServerRoute(tab: .network, networkTab: networkTab)
        }
        return ServerTab(rawValue: raw).map { ServerRoute(tab: $0) }
    }
}

/// The Network & Access draft. Only the six settings the page shows are ever
/// saved or reset; everything else in `ServerConfiguration` stays as it is.
enum ServerSettingsDraftRules {
    /// `saved` with the page's settings taken from `draft`.
    static func applying(_ draft: ServerConfiguration, to saved: ServerConfiguration) -> ServerConfiguration {
        var next = saved
        next.port = draft.port
        next.exposeToNetwork = draft.exposeToNetwork
        next.allowedOrigins = draft.allowedOrigins
        next.globalProxyURL = draft.globalProxyURL
        next.maxRequestBodyBytes = draft.maxRequestBodyBytes
        next.maxPairingBodyBytes = draft.maxPairingBodyBytes
        return next
    }

    static func hasUnsavedChanges(_ draft: ServerConfiguration, saved: ServerConfiguration) -> Bool {
        applying(draft, to: saved) != saved
    }

    static func unsavedTabs(_ draft: ServerConfiguration, saved: ServerConfiguration) -> Set<ServerNetworkTab> {
        var tabs: Set<ServerNetworkTab> = []
        if draft.port != saved.port || draft.exposeToNetwork != saved.exposeToNetwork
            || draft.allowedOrigins != saved.allowedOrigins
        {
            tabs.insert(.connection)
        }
        if draft.maxRequestBodyBytes != saved.maxRequestBodyBytes
            || draft.maxPairingBodyBytes != saved.maxPairingBodyBytes
        {
            tabs.insert(.requestLimits)
        }
        if draft.globalProxyURL != saved.globalProxyURL { tabs.insert(.globalProxy) }
        return tabs
    }

    /// Settings read once when the server starts.
    static func needsRestart(_ draft: ServerConfiguration, saved: ServerConfiguration) -> Bool {
        !unsavedTabs(draft, saved: saved).isDisjoint(with: [.connection, .requestLimits])
    }

    /// Keeps unsaved edits when the saved configuration changes underneath
    /// (an agent turning on network access, say): an untouched setting
    /// follows the new value, so Save can't put the old one back.
    static func rebased(
        _ draft: ServerConfiguration, from old: ServerConfiguration, to new: ServerConfiguration
    ) -> ServerConfiguration {
        var next = new
        if draft.port != old.port { next.port = draft.port }
        if draft.exposeToNetwork != old.exposeToNetwork { next.exposeToNetwork = draft.exposeToNetwork }
        if draft.allowedOrigins != old.allowedOrigins { next.allowedOrigins = draft.allowedOrigins }
        if draft.globalProxyURL != old.globalProxyURL { next.globalProxyURL = draft.globalProxyURL }
        if draft.maxRequestBodyBytes != old.maxRequestBodyBytes {
            next.maxRequestBodyBytes = draft.maxRequestBodyBytes
        }
        if draft.maxPairingBodyBytes != old.maxPairingBodyBytes {
            next.maxPairingBodyBytes = draft.maxPairingBodyBytes
        }
        return next
    }

    /// Reset on Network & Access: the page's own settings go back to their
    /// defaults. The local-key switch applies at once and is not part of it.
    static func resetToDefaults(_ draft: ServerConfiguration) -> ServerConfiguration {
        applying(.default, to: draft)
    }
}

/// Words and addresses for Server → Overview. They describe the saved
/// settings, not a test of what is reachable.
enum ServerOverviewCopy {
    /// Sentences for "Who Can Connect". `relayAgents` counts agents whose
    /// relay switch is on: with one, "only this Mac" would be false.
    static func whoCanConnect(exposed: Bool, relayAgents: Int) -> [String] {
        let first: String
        switch (exposed, relayAgents > 0) {
        case (false, false):
            first = L("Only this Mac. Other devices can't connect.")
        case (true, false):
            first = L("This Mac and other devices on your network.")
        case (false, true):
            first = L(
                "This Mac, and the internet through the relay. Other devices on your network can't connect directly.")
        case (true, true):
            first = L("This Mac, other devices on your network, and the internet through the relay.")
        }
        var lines = [first]
        if exposed {
            lines.append(
                L("Expose to Network is on, so chats, agents and tools need an access key, even from this Mac."))
        }
        if relayAgents > 0 {
            lines.append(
                String(
                    format: L(
                        "Agents with the relay on: %lld. Anyone with one of their public links can reach this Mac, and needs an access key for chats, agents and tools."
                    ),
                    relayAgents))
        }
        return lines
    }

    struct Address: Equatable, Identifiable {
        let title: String
        let url: String
        var id: String { url }
    }

    /// The server's addresses. The network one appears only while exposed and
    /// this Mac has an address on a network.
    static func addresses(exposed: Bool, port: Int, networkAddress: String) -> [Address] {
        var rows = [Address(title: L("This Mac"), url: "http://127.0.0.1:\(port)")]
        if exposed, networkAddress != "127.0.0.1" {
            rows.append(Address(title: L("Your Network"), url: "http://\(networkAddress):\(port)"))
        }
        return rows
    }
}

/// Is the `osaurus` command on this Mac this copy of the app's?
enum CLIInstallStatus {
    static var linkLocations: [URL] {
        [
            URL(fileURLWithPath: "/usr/local/bin/osaurus"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/osaurus"),
        ]
    }

    /// The first `osaurus` among `links`, if it is a link to `cli`. Another
    /// install's link or a plain file there counts as not installed.
    static func installedPath(cli: URL, links: [URL] = linkLocations) -> String? {
        let fm = FileManager.default
        for link in links {
            if let target = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                let same = URL(fileURLWithPath: target).standardizedFileURL.path == cli.standardizedFileURL.path
                return same ? link.path : nil
            }
            if fm.fileExists(atPath: link.path) { return nil }
        }
        return nil
    }
}
