//
//  RelayExposureHardeningTests.swift
//  OsaurusCoreTests
//
//  Upstream #3392 / #3551 (issue #3386): `config apply` and agent edits must
//  never turn Remote Access (the relay) on. Intel rule: network exposure
//  starts off and only the user's explicit action turns it on, so the pairing
//  service is driven here through a recording fake (`RelayTunnelControlling`)
//  and no test ever opens a real tunnel.
//

import Foundation
import Testing

@testable import OsaurusCore

// MARK: - RelayConfiguration

struct RelayConfigurationKeptOffTests {
    @Test func keptOffRoundTripsAndEnablingClearsIt() throws {
        var config = RelayConfiguration.default
        let id = UUID()
        config.setKeptOff(true, for: id)
        #expect(config.isKeptOff(id))
        #expect(!config.isEnabled(for: id))

        let decoded = try JSONDecoder().decode(RelayConfiguration.self, from: JSONEncoder().encode(config))
        #expect(decoded.isKeptOff(id))

        config.setEnabled(true, for: id)
        #expect(!config.isKeptOff(id))
        #expect(config.keptOffAgents == nil)
    }

    @Test func legacyFileWithoutKeptOffStillDecodes() throws {
        let legacy = Data(#"{"enabledAgents":{}}"#.utf8)
        let config = try JSONDecoder().decode(RelayConfiguration.self, from: legacy)
        #expect(config.keptOffAgents == nil)
        #expect(!config.isKeptOff(UUID()))
    }
}

// MARK: - Pairing service never turns the relay on for edits

@MainActor
private final class RecordingRelay: RelayTunnelControlling {
    var enabled: Set<UUID> = []
    var enableCalls: [UUID] = []
    func isTunnelEnabled(for agentId: UUID) -> Bool { enabled.contains(agentId) }
    /// Reads the real kept-off record (read-only) so config apply is exercised end to end.
    func isTunnelKeptOff(for agentId: UUID) -> Bool { RelayTunnelManager.shared.isTunnelKeptOff(for: agentId) }
    func setTunnelEnabled(_ on: Bool, for agentId: UUID) {
        if on {
            enableCalls.append(agentId)
            enabled.insert(agentId)
        } else {
            enabled.remove(agentId)
        }
    }
}

/// Serialized: every pairing service watches `AgentManager.shared`.
@Suite(.serialized)
@MainActor
struct RelayExposureHardeningTests {

    private func randomAddress() -> String {
        "0x\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())00000000"
    }

    private func addRemoteAgent(_ label: String) -> Agent {
        let agent = Agent(name: "\(label) \(UUID().uuidString.prefix(6))", agentAddress: randomAddress())
        AgentManager.shared.add(agent)
        return agent
    }

    private func pairedService(
        paired: Bool = true, reach: Bool = true, relay: RecordingRelay
    ) throws -> MobilePairingService {
        let defaults = UserDefaults(suiteName: "RelayExposureHardeningTests.\(UUID().uuidString)")!
        defaults.set(false, forKey: MobilePairingService.keepAwakeDefaultsKey)
        defaults.set(reach, forKey: MobilePairingService.reachAnywhereDefaultsKey)
        if paired {
            let device = PairedMobileDevice(
                deviceId: "iphone", name: "iPhone", keyId: UUID(), pairedAt: Date(), keyExpiresAt: nil)
            defaults.set(try JSONEncoder().encode(device), forKey: "mobileConnectPairedDevice")
        }
        return MobilePairingService(defaults: defaults, relay: relay)
    }

    private func drainMainActor() async {
        for _ in 0 ..< 5 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(80))
    }

    private func relayDisabledEntry(_ name: String) -> AgentEntry {
        var caps = AgentCapabilitiesEntry()
        caps.relayEnabled = false
        var entry = AgentEntry(name: name)
        entry.capabilities = caps
        return entry
    }

    private func cleanUp(_ agents: [Agent]) async {
        for agent in agents {
            if RelayTunnelManager.shared.isTunnelEnabled(for: agent.id) {
                RelayTunnelManager.shared.setTunnelEnabled(false, for: agent.id)
            }
            _ = await AgentManager.shared.delete(id: agent.id)
        }
    }

    // MARK: Agent edits

    @Test func editingAgentsNeverEnablesTheRelay() async throws {
        let first = addRemoteAgent("Relay Edit First")
        let second = addRemoteAgent("Relay Edit Second")
        let relay = RecordingRelay()
        // Paired and reach ON: the strongest setup for the old bug.
        let service = try pairedService(relay: relay)

        var edited = try #require(AgentManager.shared.agent(for: second.id))
        edited.description = "Edited while a phone is paired."
        AgentManager.shared.update(edited)
        var renamed = try #require(AgentManager.shared.agent(for: first.id))
        renamed.name = renamed.name + " (renamed)"
        AgentManager.shared.update(renamed)
        await drainMainActor()

        #expect(relay.enableCalls.isEmpty, "an edit must not enable the relay: \(relay.enableCalls)")
        for agent in [first, second] {
            #expect(!RelayTunnelManager.shared.isTunnelEnabled(for: agent.id))
            #expect(!RelayConfigurationStore.load().isEnabled(for: agent.id))
        }
        withExtendedLifetime(service) {}
        await cleanUp([first, second])
    }

    @Test func newlyAddressedAgentIsNeverEnabledWhileReachIsOffOrNobodyIsPaired() async throws {
        // Intel default: Reach From Anywhere is off, so nothing connects.
        let reachOff = RecordingRelay()
        let offService = try pairedService(reach: false, relay: reachOff)
        let unpaired = RecordingRelay()
        let unpairedService = try pairedService(paired: false, relay: unpaired)

        let agent = Agent(name: "Relay New Off \(UUID().uuidString.prefix(6))")
        AgentManager.shared.add(agent)
        var addressed = try #require(AgentManager.shared.agent(for: agent.id))
        addressed.agentAddress = randomAddress()
        AgentManager.shared.update(addressed)
        await drainMainActor()

        #expect(reachOff.enableCalls.isEmpty)
        #expect(unpaired.enableCalls.isEmpty)
        #expect(!RelayTunnelManager.shared.isTunnelEnabled(for: agent.id))
        withExtendedLifetime((offService, unpairedService)) {}
        await cleanUp([agent])
    }

    @Test func keptOffAgentStaysOffWhenItsAddressArrives() async throws {
        let agent = Agent(name: "Relay Kept Off \(UUID().uuidString.prefix(6))")
        AgentManager.shared.add(agent)
        RelayTunnelManager.shared.keepTunnelOff(for: agent.id)
        let relay = RecordingRelay()
        let service = try pairedService(relay: relay)

        var addressed = try #require(AgentManager.shared.agent(for: agent.id))
        addressed.agentAddress = randomAddress()
        AgentManager.shared.update(addressed)
        await drainMainActor()

        #expect(relay.enableCalls.isEmpty)
        #expect(RelayTunnelManager.shared.isTunnelKeptOff(for: agent.id))
        #expect(!RelayTunnelManager.shared.isTunnelEnabled(for: agent.id))
        withExtendedLifetime(service) {}
        await cleanUp([agent])
    }

    /// Upstream behaviour kept (Renée 2026-12-02): with a phone paired and
    /// Reach From Anywhere on, a brand-new agent joins, and a toast says so.
    @Test func newlyAddressedAgentJoinsAndIsAnnounced() async throws {
        let relay = RecordingRelay()
        let service = try pairedService(relay: relay)
        var announced: [[String]] = []
        service.announceReachable = { announced.append($0) }

        let agent = Agent(name: "Relay New On \(UUID().uuidString.prefix(6))")
        AgentManager.shared.add(agent)
        var addressed = try #require(AgentManager.shared.agent(for: agent.id))
        addressed.agentAddress = randomAddress()
        AgentManager.shared.update(addressed)
        await drainMainActor()

        #expect(relay.enableCalls == [agent.id])
        #expect(announced.flatMap { $0 } == [agent.name])
        withExtendedLifetime(service) {}
        await cleanUp([agent])
    }

    @Test func keptOffOrUnreachableAgentsAreNeverAnnounced() async throws {
        let relay = RecordingRelay()
        let service = try pairedService(reach: false, relay: relay)
        var announced: [String] = []
        service.announceReachable = { announced += $0 }
        let kept = Agent(name: "Relay Quiet Kept \(UUID().uuidString.prefix(6))")
        AgentManager.shared.add(kept)
        RelayTunnelManager.shared.keepTunnelOff(for: kept.id)
        let keptRelay = RecordingRelay()
        let keptService = try pairedService(relay: keptRelay)
        keptService.announceReachable = { announced += $0 }

        var addressed = try #require(AgentManager.shared.agent(for: kept.id))
        addressed.agentAddress = randomAddress()
        AgentManager.shared.update(addressed)
        await drainMainActor()

        #expect(relay.enableCalls.isEmpty && keptRelay.enableCalls.isEmpty)
        #expect(announced.isEmpty)
        withExtendedLifetime((service, keptService)) {}
        await cleanUp([kept])
    }

    @Test func syncRelaySkipsKeptOffAgents() async throws {
        let kept = addRemoteAgent("Relay Sync Kept")
        RelayTunnelManager.shared.keepTunnelOff(for: kept.id)
        let relay = RecordingRelay()
        let service = try pairedService(relay: relay)

        // The explicit toggle path.
        service.syncRelay()

        #expect(!relay.enableCalls.contains(kept.id))
        await cleanUp([kept])
        // Whatever else syncRelay enabled was on the fake only; undo it.
        let others = relay.enabled
        for id in others { relay.setTunnelEnabled(false, for: id) }
        service.syncRelay()
        withExtendedLifetime(service) {}
    }

    // MARK: Config apply

    @Test func applyWithRelayDisabledLeavesEveryAgentOff() async throws {
        let named = addRemoteAgent("Relay Apply Named")
        let unnamed = addRemoteAgent("Relay Apply Unnamed")
        let relay = RecordingRelay()
        let service = try pairedService(relay: relay)

        var document = OsaurusConfigDocument()
        document.agents = [relayDisabledEntry(named.name)]
        let results = await ConfigApplier.apply(document: document, prune: false)
        #expect(results.allSatisfy { $0.status != .failed }, "\(results)")
        await drainMainActor()

        #expect(relay.enableCalls.isEmpty)
        let stored = RelayConfigurationStore.load()
        for agent in [named, unnamed] {
            #expect(!RelayTunnelManager.shared.isTunnelEnabled(for: agent.id), "\(agent.name)")
            #expect(!stored.isEnabled(for: agent.id), "\(agent.name)")
        }
        #expect(RelayTunnelManager.shared.isTunnelKeptOff(for: named.id))

        withExtendedLifetime(service) {}
        await cleanUp([named, unnamed])
    }

    @Test func applyWithoutRelayFieldNeverTouchesTheRelay() async throws {
        let existing = addRemoteAgent("Relay Apply Silent")
        let relay = RecordingRelay()
        let service = try pairedService(relay: relay)

        var document = OsaurusConfigDocument()
        var entry = AgentEntry(name: existing.name)
        entry.description = "Changed by config apply."
        document.agents = [entry]
        let results = await ConfigApplier.apply(document: document, prune: false)
        #expect(results.allSatisfy { $0.status != .failed }, "\(results)")
        await drainMainActor()

        #expect(relay.enableCalls.isEmpty)
        #expect(!RelayTunnelManager.shared.isTunnelEnabled(for: existing.id))
        #expect(!RelayConfigurationStore.load().isEnabled(for: existing.id))

        withExtendedLifetime(service) {}
        await cleanUp([existing])
    }

    @Test func agentCreatedWithRelayDisabledStaysOffOnceAddressed() async throws {
        let relay = RecordingRelay()
        let service = try pairedService(relay: relay)
        let name = "Relay Apply Created \(UUID().uuidString.prefix(6))"

        var document = OsaurusConfigDocument()
        document.agents = [relayDisabledEntry(name)]
        let results = await ConfigApplier.apply(document: document, prune: false)
        #expect(results.allSatisfy { $0.status != .failed }, "\(results)")

        var created = try #require(AgentManager.shared.agents.first { $0.name == name })
        created.agentAddress = randomAddress()
        AgentManager.shared.update(created)
        await drainMainActor()

        #expect(relay.enableCalls.isEmpty)
        #expect(!RelayTunnelManager.shared.isTunnelEnabled(for: created.id))
        #expect(!RelayConfigurationStore.load().isEnabled(for: created.id))
        #expect(RelayTunnelManager.shared.isTunnelKeptOff(for: created.id))

        withExtendedLifetime(service) {}
        await cleanUp([created])
    }

    @Test func keptOffRecordIsPersistedToDiskAfterFlush() async throws {
        let name = "Relay Apply Persisted \(UUID().uuidString.prefix(6))"

        var document = OsaurusConfigDocument()
        document.agents = [relayDisabledEntry(name)]
        let results = await ConfigApplier.apply(document: document, prune: false)
        #expect(results.allSatisfy { $0.status != .failed }, "\(results)")
        let created = try #require(AgentManager.shared.agents.first { $0.name == name })

        RelayConfigurationStore.flush()
        let onDisk = try JSONDecoder().decode(
            RelayConfiguration.self,
            from: Data(contentsOf: OsaurusPaths.relayConfigFile())
        )
        #expect(onDisk.isKeptOff(created.id))
        #expect(onDisk == RelayConfigurationStore.load())

        await cleanUp([created])
    }
}
