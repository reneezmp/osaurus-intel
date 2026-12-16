//
//  AttentionCenter.swift
//  osaurus
//
//  The hub for every "a person is needed" moment (`W-attention-center`).
//  Producers (the tool-permission, config, Computer Use, privacy-review,
//  MCP-elicitation, secret and clarify queues, and the agent `notify` tool)
//  `raise` an item; the center lists it, fans it out to the notification
//  channels the user's preferences allow, and whichever surface answers
//  first (the producer's own card, the Approvals tab, a notification
//  action) settles it once. Intel port of upstream 1.x
//  `Services/Attention/AttentionCenter.swift`, `ObservableObject`, no
//  event log or phone feed.
//
//  The center never owns a continuation: the producer keeps its own wait and
//  learns an answer given elsewhere only through the resolver it passed to
//  `raise`. Nothing is answered unless a person acts, or the item times out
//  or is abandoned (both mean "no").
//
//  In-memory by design: a pending item belongs to a live run.
//

import Combine
import Foundation

@MainActor
final class AttentionCenter: ObservableObject {
    static let shared = AttentionCenter()

    typealias Resolver = @MainActor (AttentionResolution) -> Void

    /// Pending items, oldest first.
    @Published private(set) var pending: [AttentionItem] = []
    /// Recently settled items, newest first (bounded).
    @Published private(set) var recent: [AttentionItem] = []

    private var resolvers: [UUID: Resolver] = [:]
    private var expiryTasks: [UUID: Task<Void, Never>] = [:]
    private(set) var channels: [any NotificationChannel] = []

    static let recentLimit = 50
    /// Pending items kept; past this the oldest notices are withdrawn.
    static let pendingLimit = 200
    /// How long an agent notice stays listed when nothing withdraws it.
    static let noticeLifetime: TimeInterval = 24 * 60 * 60

    /// Reads the routing preferences. Injectable for tests.
    var preferences: () -> NotificationPreferences = { NotificationPreferencesStore.snapshot() }

    /// Open blocking items per background task (`W-task-queue`): the task is
    /// marked waiting while any is open. Item ids only; nothing else is kept.
    private var openByTask: [UUID: Set<UUID>] = [:]
    /// Tells the task queue a run is (no longer) waiting on a person. The
    /// default frees / retakes the run's slot; tests inject a recorder.
    var taskWaiter: @MainActor (UUID, Bool, String) -> Void = { id, waiting, step in
        BackgroundTaskManager.shared.setAwaitingApproval(id, waiting: waiting, step: step)
    }

    init(channels: [any NotificationChannel] = []) {
        self.channels = channels
    }

    private func beginWaiting(_ item: AttentionItem) {
        guard item.kind.isBlocking, let backgroundId = item.backgroundId else { return }
        openByTask[backgroundId, default: []].insert(item.id)
        taskWaiter(backgroundId, true, "Waiting for your approval")
    }

    /// Item `id` was answered or withdrawn: the task runs again once none of
    /// its cards is open.
    private func endWaiting(_ item: AttentionItem) {
        guard let backgroundId = item.backgroundId, var open = openByTask[backgroundId],
            open.remove(item.id) != nil
        else { return }
        if open.isEmpty {
            openByTask.removeValue(forKey: backgroundId)
            taskWaiter(backgroundId, false, "Running...")
        } else {
            openByTask[backgroundId] = open
        }
    }

    // MARK: - Channels

    func register(_ channel: any NotificationChannel) {
        channels.removeAll { $0.id == channel.id }
        channels.append(channel)
    }

    /// Installs the shipped channels once at launch.
    func installDefaultChannels() {
        register(InAppAttentionChannel.shared)
        register(DesktopNotificationChannel.shared)
    }

    /// Blocking items waiting on a person: the sidebar badge.
    var blockingCount: Int { pending.filter { $0.kind.isBlocking }.count }

    // MARK: - Producers

    /// Raise an item. `resolver` runs at most once, when another surface
    /// answers it (not when the producer settles it itself).
    @discardableResult
    func raise(_ item: AttentionItem, resolver: Resolver? = nil) -> UUID {
        var item = item
        if item.expiresAt == nil, !item.kind.isBlocking {
            item.expiresAt = Date().addingTimeInterval(Self.noticeLifetime)
        }
        if let resolver { resolvers[item.id] = resolver }
        let prefs = preferences()
        for channel in channels where channel.supports(item.kind) {
            guard prefs.allows(item.kind, on: channel.id), channel.shouldDeliver(item) else { continue }
            channel.deliver(item)
            item.deliveredTo.append(channel.id.rawValue)
        }
        pending.append(item)
        beginWaiting(item)
        AttentionLog.info(
            "raised id=\(item.id) kind=\(item.kind.rawValue) channels=\(item.deliveredTo.joined(separator: ","))")
        if let expiresAt = item.expiresAt {
            let id = item.id
            let blocking = item.kind.isBlocking
            let delay = max(0, expiresAt.timeIntervalSinceNow)
            expiryTasks[id] = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if blocking {
                    self?.resolve(id: id, with: AttentionResolution(outcome: .timedOut, surface: .system))
                } else {
                    self?.retract(id: id)
                }
            }
        }
        trimPending()
        return item.id
    }

    /// Whether `resolution` is an answer `item` may take from that surface.
    /// Fail closed. The producer's own card and the system (timeout, run
    /// ended) are unrestricted. The Approvals tab and the menu bar (both
    /// `.center`) may take what the item offers. A notification may only deny, or approve an ordinary tool
    /// call (`notificationCanApprove`); never a lease, never anything else.
    static func accepts(_ resolution: AttentionResolution, for item: AttentionItem) -> Bool {
        switch resolution.surface {
        case .inline, .system: return true
        case .center, .desktop: break
        }
        switch resolution.outcome {
        case .approved:
            guard item.actions.contains(.approve) else { return false }
            return resolution.surface == .center || item.notificationCanApprove
        case .denied:
            return item.actions.contains(.deny)
        case .allowedForConversation:
            return resolution.surface == .center && item.actions.contains(.allowForConversation)
        case .replied:
            // A typed answer to a question, from a Mac surface only, never a
            // notification, and only within the reply limit (#3583).
            return resolution.surface == .center && item.actions.contains(.reply)
                && item.kind == .clarification && AttentionLimits.acceptedReply(resolution.replyText) != nil
        case .dismissed:
            return !item.kind.isBlocking
        case .timedOut, .abandoned:
            return false
        }
    }

    /// Answer an item from the Approvals tab or a notification. False when it
    /// is unknown, already settled, or the answer is not one the surface may
    /// give (nothing is approved then).
    @discardableResult
    func resolve(id: UUID, with resolution: AttentionResolution) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return false }
        guard Self.accepts(resolution, for: pending[index]) else {
            AttentionLog.error(
                "refused id=\(id) outcome=\(resolution.outcome.rawValue) surface=\(resolution.surface.rawValue)")
            return false
        }
        let resolver = resolvers[id]
        settle(index: index, with: resolution)
        resolver?(resolution)
        return true
    }

    /// The producer settled its own item (its card was answered, the run
    /// ended). Does not run the resolver. False when unknown or already
    /// settled.
    @discardableResult
    func settle(id: UUID, with resolution: AttentionResolution) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return false }
        settle(index: index, with: resolution)
        return true
    }

    /// Approve exactly the items in `plan`, once each, if they are still
    /// pending and still covered. Returns how many were approved. Items that
    /// arrived after the plan was shown are not in `plan` and stay pending.
    @discardableResult
    func approve(plan: AttentionBatchPlan) -> Int {
        var approved = 0
        for planned in plan.covered {
            guard let current = pending.first(where: { $0.id == planned.id }),
                AttentionBatch.keptReason(for: current) == nil
            else { continue }
            if resolve(id: current.id, with: AttentionResolution(outcome: .approved, surface: .center)) {
                approved += 1
            }
        }
        return approved
    }

    /// Withdraw an item without an answer.
    func retract(id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        var item = pending.remove(at: index)
        item.state = .retracted
        item.settledAt = Date()
        expiryTasks.removeValue(forKey: id)?.cancel()
        resolvers.removeValue(forKey: id)
        for channel in channels where item.deliveredTo.contains(channel.id.rawValue) { channel.retract(item) }
        remember(item)
        endWaiting(item)
    }

    func item(id: UUID) -> AttentionItem? {
        pending.first { $0.id == id } ?? recent.first { $0.id == id }
    }

    /// Switch only the desktop surface when the approval panel hides or
    /// returns. Re-raising the item would duplicate the phone feed and
    /// replace its resolver; retracting the whole item would lose the wait
    /// (#3792).
    func refreshToolApprovalDesktop() {
        guard let desktop = channels.first(where: { $0.id == .desktop }) else { return }
        let enabled = preferences().allows(.toolApproval, on: .desktop) && desktop.supports(.toolApproval)
        let channel = desktop.id.rawValue
        for (index, item) in pending.enumerated() where item.kind == .toolApproval {
            let wanted = enabled && desktop.shouldDeliver(item)
            guard wanted != item.deliveredTo.contains(channel) else { continue }
            if wanted {
                desktop.deliver(item)
                pending[index].deliveredTo.append(channel)
            } else {
                desktop.retract(item)
                pending[index].deliveredTo.removeAll { $0 == channel }
            }
        }
    }

    // MARK: - Private

    private func settle(index: Int, with resolution: AttentionResolution) {
        let id = pending[index].id
        var item = pending.remove(at: index)
        item.state = .resolved(resolution)
        item.settledAt = Date()
        expiryTasks.removeValue(forKey: id)?.cancel()
        resolvers.removeValue(forKey: id)
        for channel in channels where item.deliveredTo.contains(channel.id.rawValue) { channel.retract(item) }
        remember(item)
        endWaiting(item)
        AttentionLog.info(
            "resolved id=\(id) kind=\(item.kind.rawValue) outcome=\(resolution.outcome.rawValue) "
                + "surface=\(resolution.surface.rawValue)")
    }

    /// Keeps `pending` bounded: the oldest notices go first. Blocking items
    /// are never dropped here; each has its own timeout or run teardown.
    private func trimPending() {
        var excess = pending.count - Self.pendingLimit
        guard excess > 0 else { return }
        for item in pending where !item.kind.isBlocking {
            guard excess > 0 else { break }
            retract(id: item.id)
            excess -= 1
        }
    }

    private func remember(_ item: AttentionItem) {
        recent.insert(item, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
    }

    // MARK: - Tests

    func resetForTesting() {
        for task in expiryTasks.values { task.cancel() }
        expiryTasks.removeAll()
        resolvers.removeAll()
        openByTask.removeAll()
        pending.removeAll()
        recent.removeAll()
    }
}
