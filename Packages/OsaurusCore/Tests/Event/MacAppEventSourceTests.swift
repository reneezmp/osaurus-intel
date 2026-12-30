//
//  MacAppEventSourceTests.swift
//  osaurusTests
//
//  The "Mac App" automation: its config and words, the descriptor and
//  payload, firing only the enabled automations watching that app for
//  that event, observing only while one needs it, and Run Now.
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct MacAppEventSourceTests {
    private static let xcode = "com.apple.dt.Xcode"

    private func watch(
        _ bundleID: String = xcode,
        name: String = "Xcode",
        _ events: [MacAppEvent] = [.launched],
        enabled: Bool = true
    ) -> OsaurusEvent {
        var event = OsaurusEvent(
            name: "Watch \(name)",
            source: .macApp(MacAppSourceConfig(bundleID: bundleID, name: name, events: events)),
            action: FakeSourceHost.agentAction()
        )
        event.isEnabled = enabled
        return event
    }

    /// The adapter with a private notification center, so real app
    /// switching on this Mac cannot fire anything.
    private func source(_ fake: FakeSourceHost, installed: Set<String> = [xcode]) -> MacAppEventSource {
        let source = MacAppEventSource(host: fake.host)
        source.center = NotificationCenter()
        source.appInstalled = { installed.contains($0) }
        source.ownBundleID = "com.example.osaurus-test"
        source.ownPID = 1
        return source
    }

    // MARK: Config

    @Test func configKeepsEventsInOrderAndDecodesOldShapes() throws {
        let config = MacAppSourceConfig(
            bundleID: " com.apple.dt.Xcode ",
            name: " Xcode ",
            events: [.quit, .launched, .quit]
        )
        #expect(config.bundleID == Self.xcode)
        #expect(config.name == "Xcode")
        #expect(config.events == [.launched, .quit])
        #expect(config.phrase == "Xcode opens or quits")
        #expect(
            MacAppSourceConfig(bundleID: Self.xcode, name: "Xcode", events: [.launched, .quit, .activated]).phrase
                == "Xcode opens, quits, or comes to the front"
        )
        #expect(config.pastPhrase == "Xcode opened or quit")
        #expect(MacAppSourceConfig(bundleID: Self.xcode, name: "Xcode").pastPhrase == "Xcode opened")
        #expect(MacAppSourceConfig(bundleID: Self.xcode, events: [.activated]).phrase.hasPrefix(Self.xcode))
        #expect(MacAppSourceConfig().phrase.contains("an app"))

        let source = EventSource.macApp(config)
        let decoded = try JSONDecoder().decode(EventSource.self, from: JSONEncoder().encode(source))
        #expect(decoded == source)
        #expect(decoded.kind == .macApp)

        let bare = try JSONDecoder().decode(MacAppSourceConfig.self, from: Data(#"{"bundleID":"a.b"}"#.utf8))
        #expect(bare.events == [.launched], "events default to opening")
    }

    @Test func firesMatchesBundleIDsCaseInsensitively() {
        let config = MacAppSourceConfig(bundleID: Self.xcode, events: [.activated])
        #expect(config.fires(on: .activated, bundleID: "COM.APPLE.DT.XCODE"))
        #expect(!config.fires(on: .launched, bundleID: Self.xcode))
        #expect(!config.fires(on: .activated, bundleID: "com.apple.Safari"))
        #expect(!config.fires(on: .activated, bundleID: nil))
        #expect(!MacAppSourceConfig().fires(on: .launched, bundleID: ""))
    }

    @Test func descriptorAndPayloadShareTheMacAppRoot() {
        let descriptor = EventSourceRegistry.descriptor(for: .macApp)
        #expect(descriptor.payloadRoot == "mac_app")
        #expect(EventSourceRegistry.payloadRoots.contains("mac_app"))
        #expect(EventSourceRegistry.pickerKinds.contains(.macApp))
        #expect(descriptor.defaultDelivery.maxQueued == 0)
        let event = watch()
        let payload = EventPayload.macApp(
            event: event,
            firedAt: Date(),
            what: .quit,
            name: "Xcode",
            bundleID: Self.xcode,
            pid: 7
        )
        #expect(payload.value(atPath: "text")?.stringValue == "Xcode quits")
        #expect(payload.value(atPath: "mac_app.event")?.stringValue == "quit")
        #expect(payload.value(atPath: "mac_app.bundle_id")?.stringValue == Self.xcode)
        #expect(payload.value(atPath: "mac_app.pid") == .number(7))
        #expect(EventTriggerValues.samplePayload(for: event, now: Date()).value(atPath: "mac_app.bundle_id") != nil)
    }

    // MARK: Adapter

    private func ids(_ fake: FakeSourceHost) -> [UUID] { fake.submitted.map(\.eventId) }

    @Test func appDidFiresOnlyEnabledAutomationsWatchingThatAppAndEvent() throws {
        let fake = FakeSourceHost()
        let source = source(fake)
        let opens = watch(Self.xcode, [.launched])
        fake.events = [
            opens, watch(Self.xcode, [.launched], enabled: false), watch(Self.xcode, [.quit]),
            watch("com.apple.Safari", name: "Safari", [.launched]),
        ]

        source.appDid(.launched, bundleID: "com.apple.dt.xcode", name: nil, pid: 42)
        #expect(ids(fake) == [opens.id])
        let fired = try #require(fake.submitted.first)
        #expect(fired.payload.value(atPath: "mac_app.event")?.stringValue == "launched")
        #expect(fired.payload.value(atPath: "mac_app.name")?.stringValue == "Xcode", "falls back to the chosen name")
        #expect(fired.payload.value(atPath: "mac_app.pid") == .number(42))
        #expect(fired.trigger != .manual)

        source.appDid(.launched, bundleID: nil, name: "Ghost", pid: nil)
        #expect(fake.submitted.count == 1, "an app with no bundle id fires nothing")
    }

    @Test func osaurusItselfFiresNothing() {
        let fake = FakeSourceHost()
        let source = source(fake)
        fake.events = [watch("com.example.osaurus-test", [.activated]), watch(Self.xcode, [.activated])]
        source.appDid(.activated, bundleID: "COM.Example.Osaurus-Test", name: "Osaurus", pid: 9)
        source.appDid(.activated, bundleID: Self.xcode, name: "Xcode", pid: 1)
        #expect(fake.submitted.isEmpty, "neither by bundle id nor by process")
    }

    @Test func comingToTheFrontWhileLaunchingWaitsForTheLaunchOnlyWhenOpensIsWatched() {
        let fake = FakeSourceHost()
        let source = source(fake)
        let both = watch(Self.xcode, [.launched, .activated])
        let frontOnly = watch(Self.xcode, [.activated])
        fake.events = [both, frontOnly]

        source.appDid(.activated, bundleID: Self.xcode, name: "Xcode", pid: 7, launching: true)
        #expect(ids(fake) == [frontOnly.id], "only the automation not watching Opens takes it")

        source.appDid(.launched, bundleID: Self.xcode, name: "Xcode", pid: 7)
        #expect(fake.submitted.last?.eventId == both.id)
        #expect(fake.submitted.last?.payload.value(atPath: "mac_app.event")?.stringValue == "launched")

        source.appDid(.activated, bundleID: Self.xcode, name: "Xcode", pid: 7)
        #expect(Set(ids(fake).suffix(2)) == [both.id, frontOnly.id], "a later switch fires both")
    }

    @Test func observesOnlyWhileAnEnabledAutomationNeedsIt() async {
        let source = source(FakeSourceHost())
        await source.reconcile([])
        #expect(!source.isObserving)

        let off = watch(enabled: false)
        let unchosen = watch("", name: "")
        await source.reconcile([off, unchosen])
        #expect(!source.isObserving, "nothing armed: an automation off, and one with no app")

        let on = watch()
        await source.reconcile([off, on])
        #expect(source.isObserving)
        await source.reconcile([on])
        #expect(source.isObserving, "reconciling again keeps one set of observers")

        await source.reconcile([off])
        #expect(!source.isObserving)
        await source.reconcile([on])
        source.stop()
        #expect(!source.isObserving)
    }

    @Test func aMissingAppGetsANoteThatClearsWhenItIsInstalled() async {
        let source = source(FakeSourceHost(), installed: [])
        let event = watch()

        await source.reconcile([event])
        #expect(source.status(event.id).note?.contains("not installed") == true)

        source.appInstalled = { $0 == Self.xcode }
        await source.reconcile([event])
        #expect(source.status(event.id).note == nil)

        source.appInstalled = { _ in false }
        await source.reconcile([event])
        source.forget(event.id)
        #expect(source.status(event.id).note == nil)
        source.stop()
    }

    @Test func workspaceNotificationsReachTheAdapter() async throws {
        let fake = FakeSourceHost()
        let source = source(fake)
        source.appFacts = { _ in .init(bundleID: "com.apple.dt.Xcode", name: "Xcode", pid: 7) }
        let event = watch(Self.xcode, [.activated])
        fake.events = [event]
        await source.reconcile([event])
        #expect(source.isObserving)

        source.center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for _ in 0 ..< 200 where fake.submitted.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(fake.submitted.first?.eventId == event.id)
        #expect(fake.submitted.first?.payload.value(atPath: "mac_app.event")?.stringValue == "activated")

        source.stop()
        source.center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(fake.submitted.count == 1)
    }

    @Test func runNowUsesASampleThatLooksLikeTheApp() async throws {
        let fake = FakeSourceHost()
        let source = source(fake)
        let event = watch(Self.xcode, [.quit, .activated])
        let result = await source.fireNow(event, sample: nil)
        #expect(result.accepted)
        let fired = try #require(fake.submitted.first)
        #expect(fired.trigger == .manual)
        #expect(fired.payload.value(atPath: "mac_app.bundle_id")?.stringValue == Self.xcode)
    }

    // MARK: Locator

    @Test func theListingReadsAppsInAFolderAndItsSubfolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func app(_ path: String, _ id: String, _ name: String) throws {
            let contents = root.appendingPathComponent(path).appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name], format: .xml, options: 0
            ).write(to: contents.appendingPathComponent("Info.plist"))
        }
        try app("Zed.app", "test.zed", "Zed")
        try app("Utilities/Ant.app", "test.ant", "Ant")
        let apps = MacAppLocator.installedApps(in: [root])
        #expect(apps.map(\.name) == ["Ant", "Zed"])
        #expect(MacAppLocator.search("ze", in: apps).map(\.bundleID) == ["test.zed"])
    }
}
