//
//  TaskModels.swift
//  osaurus
//
//  The task ledger: every background run (a dispatched agent turn from a
//  schedule, watcher, plugin, API call or self-wake, and a spawned helper) is
//  an `OsaurusTask` with an append-only journal of `TaskEvent`s.
//
//  Intel port of upstream 1.x `Models/Task/TaskModels.swift`, trimmed to what
//  Intel runs: no workflow work, no resource claim, no automation
//  subscription, no priority classes or idempotency keys, and no
//  `Participant` actors (the Osaurus ID / sync world is not on Intel).
//  Persisted JSON stays upstream's shape for the fields it keeps.
//

import Foundation

// MARK: - State

/// One status vocabulary for every kind of run.
public enum TaskState: String, Codable, Sendable, CaseIterable {
    case received
    case filtered
    case duplicate
    case queued
    case admitted
    case running
    case waitingUser = "waiting_user"
    case succeeded
    case failed
    case cancelled
    case suppressed
    case interrupted

    public var isTerminal: Bool {
        switch self {
        case .received, .queued, .admitted, .running, .waitingUser: false
        case .filtered, .duplicate, .succeeded, .failed, .cancelled, .suppressed, .interrupted: true
        }
    }

    /// The task actually started work.
    public var didRun: Bool {
        switch self {
        case .succeeded, .failed, .cancelled, .interrupted: true
        default: false
        }
    }

    /// Terminal states of tasks that ran: the "finished" history lists.
    public static let finishedStates: [TaskState] = allCases.filter(\.didRun)

    /// Admitted and holding (or about to hold) a slot.
    public var isActive: Bool {
        self == .admitted || self == .running || self == .waitingUser
    }

    public var displayName: String {
        switch self {
        case .received: L("Received")
        case .filtered: L("Filtered")
        case .duplicate: L("Duplicate")
        case .queued: L("Waiting")
        case .admitted: L("Starting")
        case .running: L("Running")
        case .waitingUser: L("Waiting on You")
        case .succeeded: L("Succeeded")
        case .failed: L("Failed")
        case .cancelled: L("Stopped")
        case .suppressed: L("Skipped")
        case .interrupted: L("Interrupted")
        }
    }
}

extension TaskState {
    /// The ledger state of a live background run.
    public init(_ status: BackgroundTaskStatus) {
        switch status {
        case .queued: self = .queued
        case .running: self = .running
        case .waitingForInput: self = .waitingUser
        case .completed: self = .succeeded
        case .failed: self = .failed
        case .cancelled: self = .cancelled
        }
    }
}

// MARK: - Attribution

/// Which door a task came through.
public enum TaskOrigin: String, Codable, Sendable, CaseIterable {
    case automation
    case selfSchedule = "self_schedule"
    case channel
    case spawn
    case workflowStep = "workflow_step"
    case apiDispatch = "api_dispatch"
    case plugin
    case manual
    case system

    public var displayName: String {
        switch self {
        case .automation: L("Automation")
        case .selfSchedule: L("Agent-scheduled")
        case .channel: L("Channel")
        case .spawn: L("Helper")
        case .workflowStep: L("Workflow")
        case .apiDispatch: L("API")
        case .plugin: L("Plugin")
        case .manual: L("Manual")
        case .system: L("System")
        }
    }

    /// The origin of a dispatched agent run, from its session source.
    public init(source: SessionSource) {
        switch source {
        case .schedule, .watcher, .automation: self = .automation
        case .selfSchedule: self = .selfSchedule
        case .delegation: self = .spawn
        case .http: self = .apiDispatch
        case .plugin: self = .plugin
        case .chat, .imported: self = .manual
        }
    }
}

/// Who created a task or wrote a journal event.
public struct TaskActor: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case user, agent, workflow, system
    }

    public var kind: Kind
    /// Agent or workflow id, or the system service's name.
    public var id: String?

    public init(kind: Kind, id: String? = nil) {
        self.kind = kind
        self.id = id
    }

    public static let user = TaskActor(kind: .user)
    public static func agent(_ id: UUID) -> TaskActor { TaskActor(kind: .agent, id: id.uuidString) }
    public static func system(_ name: String) -> TaskActor { TaskActor(kind: .system, id: name) }
}

// MARK: - Work

/// The durable description of what a task runs. The live payload (the
/// `DispatchRequest`, with its prompt) is never stored: it stays in memory
/// with the run, so a queued task cannot be re-fired from the ledger.
public enum TaskWork: Codable, Sendable, Equatable {
    case agentTurn(AgentTurnWork)
    case subagent(SubagentWork)

    public var kind: TaskWorkKind {
        switch self {
        case .agentTurn: .agentTurn
        case .subagent: .subagent
        }
    }

    public var agentId: UUID? {
        switch self {
        case .agentTurn(let work): work.agentId
        case .subagent(let work): work.agentId
        }
    }
}

public enum TaskWorkKind: String, Codable, Sendable, CaseIterable {
    case agentTurn = "agent_turn"
    case subagent

    public var displayName: String {
        switch self {
        case .agentTurn: L("Agent run")
        case .subagent: L("Helper")
        }
    }
}

public struct AgentTurnWork: Codable, Sendable, Equatable {
    public var agentId: UUID?
    public var source: SessionSource
    public var externalSessionKey: String?

    public init(agentId: UUID?, source: SessionSource, externalSessionKey: String? = nil) {
        self.agentId = agentId
        self.source = source
        self.externalSessionKey = externalSessionKey
    }
}

public struct SubagentWork: Codable, Sendable, Equatable {
    public var agentId: UUID?
    public var parentSessionId: String?
    public var toolCallId: String?
    public var model: String?

    public init(agentId: UUID?, parentSessionId: String?, toolCallId: String?, model: String?) {
        self.agentId = agentId
        self.parentSessionId = parentSessionId
        self.toolCallId = toolCallId
        self.model = model
    }
}

// MARK: - Execution

/// A running task's liveness. Workers are in-process, so a missed
/// heartbeat means a hung run, not a crash.
public struct TaskLease: Codable, Sendable, Equatable {
    public var owner: String
    public var lastHeartbeatAt: Date
    public var leaseExpiresAt: Date

    public static let heartbeatInterval: TimeInterval = 15
    public static let staleAfter: TimeInterval = 60

    public init(owner: String, at now: Date = Date()) {
        self.owner = owner
        self.lastHeartbeatAt = now
        self.leaseExpiresAt = now.addingTimeInterval(Self.staleAfter)
    }

    public func isStale(at now: Date = Date()) -> Bool { now > leaseExpiresAt }

    public mutating func renew(at now: Date = Date()) {
        lastHeartbeatAt = now
        leaseExpiresAt = now.addingTimeInterval(Self.staleAfter)
    }
}

/// A finished task's small structured outcome.
public struct TaskResult: Codable, Sendable, Equatable {
    public var summary: String?
    /// Ids of what the task produced (the chat session).
    public var producedIds: [String]
    public var tokensIn: Int?
    public var tokensOut: Int?
    public var costUSD: Double?

    public init(
        summary: String? = nil, producedIds: [String] = [], tokensIn: Int? = nil, tokensOut: Int? = nil,
        costUSD: Double? = nil
    ) {
        self.summary = summary
        self.producedIds = producedIds
        self.tokensIn = tokensIn
        self.tokensOut = tokensOut
        self.costUSD = costUSD
    }
}

// MARK: - Task

public struct OsaurusTask: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public var title: String
    public var rootId: UUID
    public var parentId: UUID?
    public var depth: Int
    public var queueId: UUID
    public var origin: TaskOrigin
    public var createdBy: TaskActor
    public var work: TaskWork

    public var state: TaskState
    public var attemptCount: Int
    public var lastError: String?
    public var reason: String?
    public var lease: TaskLease?
    public var progressNote: String?
    /// Why a queued task is not admitted yet (`paused`, `agent_limit`, `slots_full`).
    public var waitReason: String?
    /// Bumped on every write; stale writers are refused.
    public var version: Int

    /// The chat session the run lives in.
    public var sessionId: UUID?
    public var result: TaskResult?
    /// Metadata only, never bodies.
    public var summary: [String: String]

    public var createdAt: Date
    public var queuedAt: Date?
    public var admittedAt: Date?
    public var startedAt: Date?
    public var finishedAt: Date?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        rootId: UUID? = nil,
        parentId: UUID? = nil,
        depth: Int = 0,
        queueId: UUID = TaskQueue.defaultID,
        origin: TaskOrigin,
        createdBy: TaskActor,
        work: TaskWork,
        state: TaskState = .received,
        summary: [String: String] = [:],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.rootId = rootId ?? id
        self.parentId = parentId
        self.depth = depth
        self.queueId = queueId
        self.origin = origin
        self.createdBy = createdBy
        self.work = work
        self.state = state
        self.attemptCount = 0
        self.version = 0
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    public var agentId: UUID? { work.agentId }

    /// A running task whose heartbeat stopped.
    public func isStale(at now: Date = Date()) -> Bool {
        state == .running && (lease?.isStale(at: now) ?? false)
    }

    /// Waiting on a person, or failed: counted as needing attention.
    public var needsAttention: Bool {
        state == .waitingUser || state == .failed
    }

    /// Moves to `state`, stamping the matching timestamp.
    public mutating func transition(to next: TaskState, at now: Date = Date()) {
        state = next
        updatedAt = now
        switch next {
        case .queued: queuedAt = queuedAt ?? now
        case .admitted: admittedAt = admittedAt ?? now
        case .running:
            admittedAt = admittedAt ?? now
            startedAt = startedAt ?? now
            waitReason = nil
        default:
            if next.isTerminal {
                finishedAt = finishedAt ?? now
                lease = nil
                waitReason = nil
            }
        }
    }
}

// MARK: - Journal

public enum TaskEventKind: String, Codable, Sendable, CaseIterable {
    case enqueued, admitted, leased, started, progress
    case toolCall = "tool_call"
    case resourceWait = "resource_wait"
    case waitingUser = "waiting_user"
    case resumed
    case childSpawned = "child_spawned"
    case finished, cancelled, error
    case suppressed
    /// The owner stopped renewing a running task's lease (slice 3).
    case leaseExpired = "lease_expired"

    public var displayName: String {
        switch self {
        case .enqueued: L("Queued")
        case .admitted: L("Admitted")
        case .leased: L("Picked up")
        case .started: L("Started")
        case .progress: L("Progress")
        case .toolCall: L("Tool call")
        case .resourceWait: L("Waiting")
        case .waitingUser: L("Waiting for you")
        case .resumed: L("Resumed")
        case .childSpawned: L("Helper started")
        case .finished: L("Finished")
        case .cancelled: L("Stopped")
        case .error: L("Error")
        case .suppressed: L("Skipped")
        case .leaseExpired: L("No heartbeat")
        }
    }
}

public struct TaskEvent: Codable, Sendable, Identifiable, Equatable {
    public var taskId: UUID
    /// Per task, monotonic from 1.
    public var seq: Int
    public var at: Date
    public var kind: TaskEventKind
    public var actor: TaskActor?
    public var reason: String?
    public var data: [String: String]

    public var id: String { "\(taskId.uuidString)#\(seq)" }

    public init(
        taskId: UUID, seq: Int = 0, at: Date = Date(), kind: TaskEventKind, actor: TaskActor? = nil,
        reason: String? = nil, data: [String: String] = [:]
    ) {
        self.taskId = taskId
        self.seq = seq
        self.at = at
        self.kind = kind
        self.actor = actor
        self.reason = reason
        self.data = data
    }
}
