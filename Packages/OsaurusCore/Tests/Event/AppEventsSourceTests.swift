//
//  AppEventsSourceTests.swift
//  osaurusTests
//
//  The "App event" automation: Osaurus starting, the automation created
//  on or turned on, and saved with a change — and a save that changes
//  nothing firing nothing.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct AppEventsSourceTests {
    private func appEvent(_ reasons: [AppEventReason], enabled: Bool = true) -> OsaurusEvent {
        var event = OsaurusEvent(
            name: "On app event", source: .app(AppEventsSourceConfig(reasons: reasons)),
            action: FakeSourceHost.agentAction())
        event.isEnabled = enabled
        return event
    }

    private func reasons(_ fake: FakeSourceHost) -> [String?] {
        fake.submitted.map { $0.payload.value(atPath: "app.reason")?.stringValue }
    }

    @Test func createdOnAndTurnedOnFireEnabled() {
        let fake = FakeSourceHost()
        let source = AppEventsSource(host: fake.host)
        let on = appEvent([.automationEnabled])
        source.eventDidChange(on, previous: nil)
        #expect(reasons(fake) == ["automation_enabled"])
        #expect(fake.submitted.first?.eventId == on.id)
        #expect(fake.submitted.first?.payload.value(atPath: "app.automation.id")?.stringValue == on.id.uuidString)

        var off = appEvent([.automationEnabled], enabled: false)
        source.eventDidChange(off, previous: nil)
        #expect(fake.submitted.count == 1, "created off fires nothing")
        let before = off
        off.isEnabled = true
        source.eventDidChange(off, previous: before)
        #expect(fake.submitted.last?.eventId == off.id)
        var again = off
        again.isEnabled = false
        source.eventDidChange(again, previous: off)
        #expect(fake.submitted.count == 2, "turning it off fires nothing")
    }

    @Test func changesFireUpdatedButANoOpSaveDoesNot() {
        let fake = FakeSourceHost()
        let source = AppEventsSource(host: fake.host)
        var event = appEvent([.automationUpdated])
        source.eventDidChange(event, previous: nil)
        #expect(fake.submitted.isEmpty, "automation_enabled is not selected")

        source.eventDidChange(event, previous: event)
        #expect(fake.submitted.isEmpty, "saving it unchanged fires nothing")

        let before = event
        event.action = .agent(AgentEventAction(target: event.action.agent?.target, instructions: "Something else"))
        source.eventDidChange(event, previous: before)
        #expect(reasons(fake) == ["automation_updated"])
    }

    @Test func runBookkeepingIsNotAnEdit() {
        let before = appEvent([.automationUpdated])
        var after = before
        after.updatedAt = Date().addingTimeInterval(60)
        after.lastFiredAt = Date()
        after.lastStatus = .succeeded
        #expect(!AppEventsSource.isEdit(from: before, to: after))
        after.name = "Renamed"
        #expect(AppEventsSource.isEdit(from: before, to: after))
    }

    @Test func launchFiresOnceForEventsThatSelectIt() async {
        let fake = FakeSourceHost()
        let source = AppEventsSource(host: fake.host)
        let launch = appEvent([.appLaunched])
        fake.events = [launch, appEvent([.appLaunched], enabled: false), appEvent([.automationUpdated])]
        await source.start()
        await source.start()
        #expect(fake.submitted.map(\.eventId) == [launch.id])
        #expect(reasons(fake) == ["app_launched"])
        #expect(fake.submitted.first?.payload.value(atPath: "app.app_version")?.stringValue?.isEmpty == false)
    }

    @Test func runNowUsesTheFirstSelectedReason() async {
        let fake = FakeSourceHost()
        let source = AppEventsSource(host: fake.host)
        let result = await source.fireNow(appEvent([.automationUpdated, .appLaunched]), sample: nil)
        #expect(result.accepted)
        #expect(reasons(fake) == ["app_launched"], "reasons are kept in a fixed order")
        #expect(fake.submitted.first?.trigger == .manual)
    }
}
