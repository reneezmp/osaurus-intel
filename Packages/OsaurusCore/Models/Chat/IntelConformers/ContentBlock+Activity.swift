//
//  ContentBlock+Activity.swift
//  osaurus
//
//  Display-time shaping of activity rows (upstream #3962, ported from the
//  excluded `ContentBlock.swift`): a file write becomes one row, and the
//  grouped row's running title and file summary.
//

import Foundation

extension ContentBlock {
    private static let fileDiffIdPrefix = "filediff-"

    /// Call id a file-change block was built for.
    var fileDiffCallId: String? {
        guard case .fileDiff = kind, id.hasPrefix(Self.fileDiffIdPrefix) else { return nil }
        return String(id.dropFirst(Self.fileDiffIdPrefix.count))
    }

    /// Shows one file write as one row. The blocks for a write are a tool row
    /// (or the pending row) followed by its file row; the file row already
    /// names the file and shows its state, so the first one is dropped and its
    /// duration, approval note and result move to the file row.
    ///
    /// A failed write and a dry run keep both rows: the tool row is the only
    /// place their result can be read, and it shows the failure.
    ///
    /// Display-time only: the cached blocks keep both rows.
    static func foldFileWrites(_ blocks: [ContentBlock]) -> [ContentBlock] {
        var result: [ContentBlock] = []
        result.reserveCapacity(blocks.count)
        for block in blocks {
            guard case .fileDiff(var diff) = block.kind, diff.isStreamingPreview || !diff.isPreview,
                let previous = result.last
            else {
                result.append(block)
                continue
            }
            switch previous.kind {
            case .pendingToolCall where diff.isStreamingPreview && previous.turnId == block.turnId:
                result.removeLast()
                result.append(block)
            case let .toolCallGroup(calls):
                guard let call = calls.last, call.call.id == block.fileDiffCallId else {
                    result.append(block)
                    continue
                }
                result.removeLast()
                if calls.count > 1 {
                    result.append(
                        ContentBlock(
                            id: previous.id, turnId: previous.turnId,
                            kind: .toolCallGroup(calls: Array(calls.dropLast())), position: previous.position))
                }
                diff.duration = call.duration
                diff.approvalSkip = call.approvalSkip
                diff.toolResult = call.result
                result.append(
                    ContentBlock(
                        id: block.id, turnId: block.turnId, kind: .fileDiff(diff: diff), position: block.position))
            default:
                result.append(block)
            }
        }
        return result
    }

    /// Files a finished run changed, for the collapsed row's summary.
    struct ActivityFileSummary: Equatable {
        /// Set when exactly one file changed.
        var fileName: String?
        var fileCount: Int
        var added: Int
        var removed: Int
    }

    static func activityFileSummary(of children: [ContentBlock]) -> ActivityFileSummary? {
        var paths: Set<String> = []
        var summary = ActivityFileSummary(fileName: nil, fileCount: 0, added: 0, removed: 0)
        for child in children {
            guard case let .fileDiff(diff) = child.kind, !diff.isPreview, !diff.isStreamingPreview else { continue }
            paths.insert(diff.path)
            summary.fileName = diff.fileName
            summary.added += diff.addedCount
            summary.removed += diff.removedCount
        }
        guard !paths.isEmpty else { return nil }
        summary.fileCount = paths.count
        if paths.count > 1 || summary.fileName?.isEmpty == true { summary.fileName = nil }
        return summary
    }

    /// Sum of the known step durations.
    static func activityDuration(of children: [ContentBlock]) -> TimeInterval {
        children.reduce(0) { total, child in
            switch child.kind {
            case let .thinking(_, _, _, duration): return total + (duration ?? 0)
            case let .toolCallGroup(calls): return total + calls.reduce(0) { $0 + ($1.duration ?? 0) }
            case let .fileDiff(diff): return total + (diff.duration ?? 0)
            default: return total
            }
        }
    }

    /// What a run is doing now, or nil once it is done. Unresolved tool calls
    /// only count while the table streams, so a saved chat holding a call that
    /// never resolved stays still.
    static func liveActivityTitle(of children: [ContentBlock], isStreaming: Bool) -> String? {
        for child in children.reversed() {
            switch child.kind {
            case let .thinking(_, _, streaming, _):
                if streaming { return L("Thinking") }
            case let .pendingToolCall(toolName, _, argSize):
                return ToolDisplayName.friendly(for: toolName, running: true, pendingBytes: argSize)
            case let .fileDiff(diff):
                if diff.isStreamingPreview { return diff.liveTitle }
            case let .toolCallGroup(calls):
                guard isStreaming, let call = calls.last(where: { $0.result == nil }) else { continue }
                return ToolDisplayName.friendly(
                    for: call.call.function.name, running: true, arguments: call.call.function.arguments)
            default:
                continue
            }
        }
        return nil
    }
}
