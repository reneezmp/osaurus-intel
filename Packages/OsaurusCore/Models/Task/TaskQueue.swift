//
//  TaskQueue.swift
//  osaurus
//
//  A queue is a resource lane with a policy. Intel port of upstream 1.x
//  `Models/Task/TaskQueue.swift`: one system queue, Default, exists from
//  first launch. User-made queues, ordering modes, overflow policies other
//  than "refuse", retries and timers are not ported (they serve upstream's
//  Automations, which Intel does not have).
//

import Foundation

public struct TaskQueue: Codable, Sendable, Identifiable, Equatable, Hashable {
    public let id: UUID
    public var slug: String
    public var name: String
    public var isSystem: Bool
    public var policy: TaskQueuePolicy
    public var createdAt: Date

    public static let defaultID = UUID(uuidString: "00000000-0000-0000-0000-00000000D0FA")!
    public static let defaultSlug = "default"

    public init(
        id: UUID = UUID(), slug: String, name: String, isSystem: Bool = false,
        policy: TaskQueuePolicy = TaskQueuePolicy(), createdAt: Date = Date()
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.isSystem = isSystem
        self.policy = policy
        self.createdAt = createdAt
    }

    public static func makeDefault(maxConcurrent: Int = TaskQueuePolicy.defaultMaxConcurrent) -> TaskQueue {
        TaskQueue(
            id: defaultID, slug: defaultSlug, name: L("Default"), isSystem: true,
            policy: TaskQueuePolicy(maxConcurrent: maxConcurrent))
    }

    public var isDefault: Bool { id == Self.defaultID }
}

public struct TaskQueuePolicy: Codable, Sendable, Equatable, Hashable {
    public static let defaultMaxConcurrent = 20
    public static let maxConcurrentCeiling = 64
    public static let maxPendingCeiling = 1000

    /// Mirror of the running-task limit. On Intel the one source of truth is
    /// `ToastConfiguration.maxConcurrentTasks` (the existing "Max Concurrent
    /// Tasks" setting); this field only records what the limit was.
    public var maxConcurrent: Int
    /// Waiting tasks held; nil is unlimited. A task past it is refused
    /// (upstream's `reject` overflow policy, the only one Intel has).
    public var maxPending: Int?
    /// Nothing new is admitted while paused; waiting tasks stay waiting and
    /// running ones finish.
    public var paused: Bool

    public init(
        maxConcurrent: Int = TaskQueuePolicy.defaultMaxConcurrent, maxPending: Int? = nil, paused: Bool = false
    ) {
        self.maxConcurrent = Self.clampConcurrent(maxConcurrent)
        self.maxPending = maxPending.map { min(max(0, $0), Self.maxPendingCeiling) }
        self.paused = paused
    }

    public static func clampConcurrent(_ value: Int) -> Int {
        min(max(0, value), maxConcurrentCeiling)
    }

    private enum CodingKeys: String, CodingKey { case maxConcurrent, maxPending, paused }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maxConcurrent: try c.decodeIfPresent(Int.self, forKey: .maxConcurrent) ?? Self.defaultMaxConcurrent,
            maxPending: try c.decodeIfPresent(Int.self, forKey: .maxPending),
            paused: try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        )
    }
}
