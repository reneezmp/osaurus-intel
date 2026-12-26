//
//  TurnWatch.swift
//  osaurus
//
//  Decides when an automation's agent turn has gone wrong without ending:
//  no progress for a while, too long running, or a question nobody
//  answered. Time waiting on a person or for a slot is not run time, and a
//  gap longer than a few polls (the Mac slept) counts as nothing.
//  (Upstream #3822, without the workflow failure types and model loading.)
//

import Foundation

struct TurnWatch {
    static let pollSeconds: TimeInterval = 5
    /// Running with no new output, activity or tokens and no tool running.
    static let stallLimit: TimeInterval = 15 * 60
    /// Total running time, waits excluded.
    static let activeLimit: TimeInterval = 2 * 60 * 60
    static let personWaitLimit: TimeInterval = 60 * 60

    enum Verdict: Equatable {
        case fine, stalled, timedOut, unanswered

        var message: String {
            switch self {
            case .fine: return ""
            case .stalled:
                return L("The agent made no progress for \(Int(TurnWatch.stallLimit / 60)) minutes, so the run was stopped.")
            case .timedOut:
                return L("The agent ran for \(Int(TurnWatch.activeLimit / 3600)) hours without finishing, so the run was stopped.")
            case .unanswered:
                return L("Nobody answered the agent's question within \(Int(TurnWatch.personWaitLimit / 60)) minutes, so the run was stopped.")
            }
        }
    }

    /// Anything that changes while the run is doing work.
    struct Progress: Equatable {
        var turns = 0
        var lastTurnLength = 0
        var activityAt: Date?
        var tokensOut = 0
    }

    struct Snapshot: Equatable {
        var status: BackgroundTaskStatus
        var progress = Progress()
        var toolRunning = false
    }

    private var lastProgress: Progress?
    private var lastProgressAt: Date
    private var lastTick: Date
    private var active: TimeInterval = 0
    private var waitingSince: Date?

    init(now: Date) {
        lastProgressAt = now
        lastTick = now
    }

    mutating func observe(_ snapshot: Snapshot, at now: Date) -> Verdict {
        let gap = now.timeIntervalSince(lastTick)
        lastTick = now
        let slept = gap > Self.pollSeconds * 4
        let elapsed = slept ? 0 : max(0, gap)
        if slept {
            lastProgressAt = now
            waitingSince = waitingSince.map { $0.addingTimeInterval(gap) }
        }
        switch snapshot.status {
        case .waitingForInput:
            let since = waitingSince ?? now
            waitingSince = since
            lastProgressAt = now
            return now.timeIntervalSince(since) >= Self.personWaitLimit ? .unanswered : .fine
        case .running:
            waitingSince = nil
            active += elapsed
            if snapshot.progress != lastProgress || snapshot.toolRunning {
                lastProgress = snapshot.progress
                lastProgressAt = now
            }
            if active >= Self.activeLimit { return .timedOut }
            return now.timeIntervalSince(lastProgressAt) >= Self.stallLimit ? .stalled : .fine
        default:
            waitingSince = nil
            lastProgressAt = now
            return .fine
        }
    }
}

extension TurnWatch.Snapshot {
    @MainActor
    init(_ state: BackgroundTaskState) {
        let turns = state.chatSession?.turns ?? []
        let lastAssistant = turns.last { $0.role == .assistant }
        self.init(
            status: state.status,
            progress: TurnWatch.Progress(
                turns: turns.count,
                lastTurnLength: turns.last.map { $0.contentLength + $0.thinkingLength } ?? 0,
                activityAt: state.lastActivityAt, tokensOut: state.tokensOut),
            toolRunning: lastAssistant.map { turn in
                (turn.toolCalls ?? []).contains { turn.toolResults[$0.id] == nil }
            } ?? false)
    }
}
