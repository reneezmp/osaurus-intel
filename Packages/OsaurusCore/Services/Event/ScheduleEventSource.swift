//
//  ScheduleEventSource.swift
//  osaurus
//
//  Calendar source: one timer armed for the soonest due schedule, plus a
//  launch pass for slots missed while the app was closed. A slot is consumed
//  when it comes due, whether or not the automation was free to run, so a
//  busy one skips that slot instead of re-firing in a loop.
//

import Foundation

@MainActor
final class ScheduleEventSource: EventSourceAdapter {
    let kind: EventSourceKind = .schedule
    private unowned let manager: EventManager
    private var timerTask: Task<Void, Never>?
    private var timezoneObserver: NSObjectProtocol?
    private var stopped = false
    /// Set by `start()`: before the missed-slot pass, the timer must not be
    /// able to fire an overdue slot and so bypass the missed-slot policy.
    private var launched = false
    /// Slots that came due while the automation had no usable agent. The slot
    /// is not stamped on the automation, so it can still run once an agent is
    /// chosen and the app relaunches; this only stops the timer re-arming for it.
    private var refusedSlots: [UUID: (slot: Date, updatedAt: Date)] = [:]

    init(manager: EventManager) {
        self.manager = manager
        timezoneObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSSystemTimeZoneDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.reconcile(self.manager.events)
            }
        }
    }

    deinit {
        timerTask?.cancel()
    }

    /// Launch: fire (or skip) the slots missed while the app was closed.
    func start() async {
        launched = true
        fireMissed()
    }

    static func manualOccurrence(for event: OsaurusEvent, now: Date = Date()) -> EventOccurrence {
        EventOccurrence(
            eventId: event.id, firedAt: now,
            payload: EventPayload.schedule(event: event, firedAt: now, scheduledFor: nil), trigger: .manual)
    }

    func fireNow(_ event: OsaurusEvent, sample: JSONValue?) async -> EventFireResult {
        manager.submit(Self.manualOccurrence(for: event))
    }

    func status(_ eventId: UUID) -> EventSourceStatus {
        var status = manager.sourceStatus[eventId] ?? EventSourceStatus()
        status.nextTickAt = manager.event(for: eventId)?.nextFireDate()
        return status
    }

    func stop() {
        stopped = true
        timerTask?.cancel()
        timerTask = nil
        if let timezoneObserver {
            NotificationCenter.default.removeObserver(timezoneObserver)
            self.timezoneObserver = nil
        }
    }

    /// The soonest slot the timer should wake for.
    func nextWake(for event: OsaurusEvent, asOf now: Date) -> Date? {
        guard event.isEnabled, event.sourceKind == .schedule, let next = event.nextFireDate(asOf: now) else {
            return nil
        }
        guard let refused = refusedSlots[event.id], refused.updatedAt == event.updatedAt,
            next.timeIntervalSince(refused.slot) < 1
        else { return next }
        return event.source.schedule?.frequency.nextRunDate(after: max(now, refused.slot))
    }

    /// Re-arms the timer for the soonest next slot.
    func reconcile(_ events: [OsaurusEvent]) {
        timerTask?.cancel()
        timerTask = nil
        guard launched, !stopped, manager.isStarted else { return }
        let now = Date()
        guard let soonest = events.compactMap({ nextWake(for: $0, asOf: now) }).min() else { return }
        let delay = max(0, soonest.timeIntervalSince(now))
        timerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.timerFired()
        }
    }

    func timerFired(now: Date = Date()) {
        for event in manager.events where event.sourceKind == .schedule && event.isEnabled {
            guard let timing = event.scheduleTiming, timing.shouldRunNow(asOf: now) else { continue }
            // Stamp each automation with its own slot: the shared wake time is
            // not the identity of every due one. An early wake must not stamp a
            // second before the slot (that re-armed it and replayed it).
            let slot = timing.scheduledFireTime(asOf: now) ?? now
            if let refused = refusedSlots[event.id], refused.updatedAt == event.updatedAt,
                slot.timeIntervalSince(refused.slot) < 1
            {
                continue
            }
            fire(event, slot: slot, now: now)
        }
        reconcile(manager.events)
    }

    /// Fires (or, per the automation's policy, skips) the latest slot each
    /// one missed while the app was closed.
    func fireMissed(now: Date = Date()) {
        for event in manager.events where event.sourceKind == .schedule && event.isEnabled {
            guard let timing = event.scheduleTiming else { continue }
            let slot: Date?
            if case .once(let date) = timing.frequency {
                slot = (date <= now && timing.executionAnchor == nil) ? date : nil
            } else if timing.executionAnchor != nil {
                // Catch up once, stamped with the latest due slot, so a long
                // absence does not replay one skipped slot per launch.
                slot = timing.latestDueSlot(asOf: now)
            } else {
                slot = nil
            }
            guard let slot else { continue }
            switch event.delivery.missedFirePolicy {
            case .skip:
                manager.updateState(event.id) { $0.lastFiredAt = slot }
                manager.record(
                    EventRun(
                        eventId: event.id, eventName: event.name, sourceKind: .schedule,
                        actionKind: event.action.kind, firedAt: now, status: .suppressed, reason: "missed_skipped",
                        dedupeKey: EventPayload.iso8601(slot), finishedAt: now))
            case .runCatchup:
                for missed in Self.missedSlots(timing, through: slot) {
                    fire(event, slot: missed, now: now)
                }
            case .runOnce:
                fire(event, slot: slot, now: now)
            }
        }
        reconcile(manager.events)
    }

    /// Every slot after the consumed anchor up to `latest`, oldest first,
    /// capped at the newest `catchUpLimit`.
    static func missedSlots(_ timing: ScheduleTiming, through latest: Date) -> [Date] {
        if case .once = timing.frequency { return [latest] }
        guard let anchor = timing.consumedExecutionAnchor else { return [latest] }
        var slots: [Date] = []
        var cursor = anchor
        for _ in 0 ..< 100_000 {
            guard let next = timing.frequency.nextRunDate(after: cursor), next <= latest else { break }
            slots.append(next)
            if slots.count > EventMissedFirePolicy.catchUpLimit { slots.removeFirst() }
            cursor = next
        }
        return slots.isEmpty ? [latest] : slots
    }

    private func fire(_ event: OsaurusEvent, slot: Date, now: Date) {
        let result = manager.submit(
            EventOccurrence(
                eventId: event.id, firedAt: now,
                payload: EventPayload.schedule(event: event, firedAt: now, scheduledFor: slot),
                dedupeKey: EventPayload.iso8601(slot),
                summary: ["scheduled_for": EventPayload.iso8601(slot)]))
        if let reason = result.reason, EventManager.isTargetProblem(reason) {
            refusedSlots[event.id] = (slot, event.updatedAt)
            return
        }
        refusedSlots[event.id] = nil
        // After submit, so a refused slot is never stamped.
        manager.updateState(event.id) { $0.lastFiredAt = slot }
    }
}
