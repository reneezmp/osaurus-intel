//
//  ServerSettingsPagesTests.swift
//  OsaurusCoreTests
//
//  The Server tabs (upstream #3846 on Intel): search routing, what Network &
//  Access saves and resets, unsaved dots and the Overview's wording.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Server settings pages (Intel)")
struct ServerSettingsPagesTests {
    private var edited: ServerConfiguration {
        var config = ServerConfiguration.default
        config.port = 4242
        config.exposeToNetwork = true
        config.allowedOrigins = ["https://example.test"]
        config.globalProxyURL = "http://proxy.example.test:8080"
        config.maxRequestBodyBytes = 1024 * 1024
        config.maxPairingBodyBytes = 1024
        config.hideDockIcon = true
        return config
    }

    @Test func everySectionHasATab() {
        #expect(Set(ServerNetworkTab.allCases.map(\.section)) == Set(ServerSettingsSection.allCases))
        for tab in ServerNetworkTab.allCases {
            #expect(tab.rawValue == tab.section.rawValue)
        }
        // A sub-tab name never doubles as a page name.
        for tab in ServerTab.allCases {
            #expect(ServerNetworkTab(rawValue: tab.rawValue) == nil)
        }
    }

    @Test func everyServerSearchResultOpensItsTab() throws {
        let expected: [String: ServerRoute] = [
            "server.url": .init(tab: .overview),
            "server.whoCanConnect": .init(tab: .overview),
            "server.relays": .init(tab: .overview),
            "server.accessKeys": .init(tab: .network, networkTab: .accessKeys),
            "server.connection.port": .init(tab: .network, networkTab: .connection),
            "server.connection.expose": .init(tab: .network, networkTab: .connection),
            "server.cors": .init(tab: .network, networkTab: .connection),
            "server.localAccessKey": .init(tab: .network, networkTab: .connection),
            "server.requestLimits": .init(tab: .network, networkTab: .requestLimits),
            "server.proxy": .init(tab: .network, networkTab: .globalProxy),
            "server.cli": .init(tab: .connectApps),
            "server.codexCLI": .init(tab: .connectApps),
            "server.endpoints": .init(tab: .apiReference),
        ]
        let entries = SettingsSearchIndex.entries.filter { $0.tab == .server }
        #expect(Set(entries.map(\.id)) == Set(expected.keys))
        for entry in entries {
            let raw = try #require(entry.subTab, "\(entry.id) has no tab")
            #expect(ServerRoute.resolve(raw) == expected[entry.id], "\(entry.id)")
        }
    }

    @Test func savingCopiesOnlyThePagesSettings() {
        let saved = ServerConfiguration.default
        let next = ServerSettingsDraftRules.applying(edited, to: saved)
        #expect(next.port == 4242)
        #expect(next.exposeToNetwork)
        #expect(next.globalProxyURL == "http://proxy.example.test:8080")
        #expect(next.hideDockIcon == saved.hideDockIcon)
    }

    @Test func resetLeavesSettingsThePageDoesNotShow() {
        let reset = ServerSettingsDraftRules.resetToDefaults(edited)
        #expect(reset.port == ServerConfiguration.default.port)
        #expect(!reset.exposeToNetwork)
        #expect(reset.globalProxyURL == nil)
        #expect(reset.maxRequestBodyBytes == ServerConfiguration.default.maxRequestBodyBytes)
        #expect(reset.hideDockIcon)
    }

    @Test func dotsNameOnlyTheEditedTabs() {
        let saved = ServerConfiguration.default
        #expect(ServerSettingsDraftRules.unsavedTabs(saved, saved: saved).isEmpty)
        var draft = saved
        draft.globalProxyURL = "http://proxy.example.test:8080"
        #expect(ServerSettingsDraftRules.unsavedTabs(draft, saved: saved) == [.globalProxy])
        #expect(!ServerSettingsDraftRules.needsRestart(draft, saved: saved))
        draft.exposeToNetwork = true
        draft.maxPairingBodyBytes = 1024
        #expect(
            ServerSettingsDraftRules.unsavedTabs(draft, saved: saved) == [.connection, .requestLimits, .globalProxy])
        #expect(ServerSettingsDraftRules.needsRestart(draft, saved: saved))
    }

    @Test func outsideChangesDoNotGetOverwritten() {
        let old = ServerConfiguration.default
        var draft = old
        draft.port = 4242
        var new = old
        new.exposeToNetwork = true
        let next = ServerSettingsDraftRules.rebased(draft, from: old, to: new)
        #expect(next.port == 4242)
        #expect(next.exposeToNetwork)
        #expect(ServerSettingsDraftRules.unsavedTabs(next, saved: new) == [.connection])
    }

    @Test func whoCanConnectCoversNetworkAndRelay() {
        let local = ServerOverviewCopy.whoCanConnect(exposed: false, relayAgents: 0)
        #expect(local == [L("Only this Mac. Other devices can't connect.")])

        let network = ServerOverviewCopy.whoCanConnect(exposed: true, relayAgents: 0)
        #expect(network.count == 2)
        #expect(network[0] == L("This Mac and other devices on your network."))

        let relay = ServerOverviewCopy.whoCanConnect(exposed: false, relayAgents: 2)
        #expect(relay.count == 2)
        #expect(relay[0] != local[0])
        #expect(relay[1].contains("2"))

        #expect(ServerOverviewCopy.whoCanConnect(exposed: true, relayAgents: 1).count == 3)
    }

    @Test func addressesShowTheNetworkOnlyWhileExposed() {
        let hidden = ServerOverviewCopy.addresses(exposed: false, port: 1337, networkAddress: "192.168.1.20")
        #expect(hidden.map(\.url) == ["http://127.0.0.1:1337"])
        let exposed = ServerOverviewCopy.addresses(exposed: true, port: 1337, networkAddress: "192.168.1.20")
        #expect(exposed.map(\.url) == ["http://127.0.0.1:1337", "http://192.168.1.20:1337"])
        let offline = ServerOverviewCopy.addresses(exposed: true, port: 1337, networkAddress: "127.0.0.1")
        #expect(offline.count == 1)
    }

    @Test func commandLineCountsOnlyThisAppsLink() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cli-status-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let mine = dir.appendingPathComponent("mine")
        let other = dir.appendingPathComponent("other")
        let first = dir.appendingPathComponent("first")
        let second = dir.appendingPathComponent("second")
        #expect(CLIInstallStatus.installedPath(cli: mine, links: [first, second]) == nil)
        try fm.createSymbolicLink(at: second, withDestinationURL: mine)
        #expect(CLIInstallStatus.installedPath(cli: mine, links: [first, second]) == second.path)
        // An earlier link to another install wins on PATH.
        try fm.createSymbolicLink(at: first, withDestinationURL: other)
        #expect(CLIInstallStatus.installedPath(cli: mine, links: [first, second]) == nil)
    }
}
