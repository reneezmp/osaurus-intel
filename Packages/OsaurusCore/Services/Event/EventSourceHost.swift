//
//  EventSourceHost.swift
//  osaurus
//
//  What an adapter needs from `EventManager`, as closures (Intel): the
//  adapters call the manager through these, and their tests stand in for it.
//

import Foundation

@MainActor
struct EventSourceHost {
    var events: () -> [OsaurusEvent]
    var submit: (EventOccurrence) -> EventFireResult
    var isStarted: () -> Bool
    var status: (UUID) -> EventSourceStatus
    var setStatus: (UUID, (inout EventSourceStatus) -> Void) -> Void
    var clearState: (_ scope: String) -> Void
    /// Makes these the running poll scopes under the prefix `owner`.
    var register: ([SourceRuntimeScope], _ owner: String) async -> Void

    static func manager(_ manager: EventManager) -> EventSourceHost {
        EventSourceHost(
            events: { [unowned manager] in manager.events },
            submit: { [unowned manager] in manager.submit($0) },
            isStarted: { [unowned manager] in manager.isStarted },
            status: { [unowned manager] in manager.publishedStatus(of: $0) },
            setStatus: { [unowned manager] id, mutate in manager.setSourceStatus(id, mutate) },
            clearState: { [unowned manager] in manager.setSourceState(nil, scope: $0) },
            register: { [unowned manager] scopes, owner in await manager.runtime.register(scopes, owner: owner) })
    }
}
