//
//  FakeSourceHost.swift
//  osaurusTests
//
//  Stands in for `EventManager` behind an automation source adapter, so an
//  adapter's tests say what it hands over and not what the engine does.
//

import Foundation

@testable import OsaurusCore

@MainActor
final class FakeSourceHost {
    var events: [OsaurusEvent] = []
    var submitted: [EventOccurrence] = []
    var statuses: [UUID: EventSourceStatus] = [:]
    var cleared: [String] = []
    var registered: [String: [SourceRuntimeScope]] = [:]
    var isStarted = true

    var host: EventSourceHost {
        EventSourceHost(
            events: { self.events },
            submit: {
                self.submitted.append($0)
                return EventFireResult(runId: UUID(), status: .running)
            },
            isStarted: { self.isStarted },
            status: { self.statuses[$0] ?? EventSourceStatus() },
            setStatus: { id, mutate in
                var status = self.statuses[id] ?? EventSourceStatus()
                mutate(&status)
                self.statuses[id] = status
            },
            clearState: { self.cleared.append($0) },
            register: { self.registered[$1] = $0 })
    }

    static func agentAction(_ instructions: String = "Do it") -> EventAction {
        .agent(AgentEventAction(target: .local(UUID()), instructions: instructions))
    }
}
