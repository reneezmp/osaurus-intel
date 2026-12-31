//
//  ActivityGridTests.swift
//  osaurusTests
//
//  The shared activity row (upstream #3962): a file write is one row, failures
//  stay visible on the collapsed group, rows share one grid and their heights
//  match the table's estimate.
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

@Suite("Activity grid", .serialized)
@MainActor
struct ActivityGridTests {

    private func call(_ id: String, _ name: String, _ args: String = #"{"path":"a.txt","content":"x"}"#) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: name, arguments: args))
    }

    private func written(_ path: String, dryRun: Bool = false) -> String {
        ToolEnvelope.success(
            tool: "file_write",
            result: ["path": path, "diff": "--- a/\(path)\n+++ b/\(path)\n-a\n+x\n+y", "dry_run": dryRun]
                as [String: Any],
            warnings: ["This will overwrite an existing file."])
    }

    private func blocks(_ calls: [(ToolCall, String?)], streaming: Bool = false) -> [ContentBlock] {
        let turn = ChatTurn(role: .assistant, content: "")
        turn.toolCalls = calls.map(\.0)
        for (call, result) in calls {
            turn.toolResults[call.id] = result
            turn.toolCallDurations[call.id] = 2
        }
        let raw = BlockMemoizer().unrolledBlocks(from: [turn], streamingTurnId: streaming ? turn.id : nil)
        return ContentBlock.rollupActivityBlocks(ContentBlock.foldFileWrites(raw)).filter {
            switch $0.kind {
            case .toolCallGroup, .fileDiff, .activityGroup: return true
            default: return false
            }
        }
    }

    @Test func aSuccessfulWriteIsOneRowThatKeepsWhatItsToolRowSaid() throws {
        let built = blocks([(call("c1", "file_write"), written("a.txt"))])
        #expect(built.map(\.id) == ["filediff-c1"])
        guard case let .fileDiff(diff) = try #require(built.first).kind else {
            Issue.record("not a file row")
            return
        }
        #expect(diff.duration == 2)
        #expect(diff.resultWarnings == ["This will overwrite an existing file."])
    }

    @Test func aWriteInARunJoinsTheGroupAndItsSummary() {
        let built = blocks([
            (call("c1", "file_read"), ToolEnvelope.success(tool: "file_read", text: "a")),
            (call("c2", "file_write"), written("dir/a.txt")),
        ])
        #expect(built.count == 1)
        guard case let .activityGroup(children) = built.first?.kind else {
            Issue.record("not grouped")
            return
        }
        #expect(children.map { $0.id.hasPrefix("toolgroup-") } == [true, false])
        #expect(ContentBlock.activityStepCount(of: children) == 2)
        #expect(
            ContentBlock.activityFileSummary(of: children)
                == .init(fileName: "a.txt", fileCount: 1, added: 2, removed: 1))
        #expect(ContentBlock.activityDuration(of: children) == 4)
        #expect(ContentBlock.liveActivityTitle(of: children, isStreaming: false) == nil)
    }

    @Test func aFailedWriteOrDryRunKeepsBothRows() {
        let failed = ToolEnvelope.failure(kind: .executionError, message: "disk full", tool: "file_write")
        for result in [failed, written("a.txt", dryRun: true)] {
            let built = blocks([(call("c1", "file_write"), result)])
            #expect(built.map { $0.id.hasPrefix("toolgroup-") } == [true, false])
            #expect(ContentBlock.activityStepCount(of: built) == 1)
            #expect(ContentBlock.activityFileSummary(of: built) == nil)
        }
    }

    @Test func anUnresolvedCallIsOnlyLiveWhileStreaming() {
        let calls = [ToolCallItem(call: call("c1", "file_read"), result: nil)]
        let children = [
            ContentBlock(id: "g", turnId: UUID(), kind: .toolCallGroup(calls: calls))
        ]
        #expect(ContentBlock.liveActivityTitle(of: children, isStreaming: true) != nil)
        #expect(ContentBlock.liveActivityTitle(of: children, isStreaming: false) == nil)
    }

    @Test(arguments: ["sparkles", "doc.text", "brain.head.profile", "terminal.fill", "xmark.circle.fill"])
    func rowGlyphsFillTheIconColumn(symbol: String) throws {
        let side = ActivityRowMetrics.iconColumn
        let image = try #require(
            SymbolImageCache.centered(symbol, side: side, pointSize: ActivityRowMetrics.glyphSize, weight: .medium))
        #expect(image.size == NSSize(width: side, height: side))
    }

    /// The collapsed group says what failed, and every row has the estimate's height.
    @Test func collapsedRowsMatchTheEstimateAndNameFailures() throws {
        let theme = LightTheme()
        let width: CGFloat = 600
        let failed = ToolEnvelope.failure(kind: .executionError, message: "nope", tool: "file_read")
        let built = blocks([
            (call("c1", "file_read"), failed),
            (call("c2", "file_write"), written("a.txt")),
        ])
        let group = try #require(built.first)
        guard case let .activityGroup(children) = group.kind else {
            Issue.record("not grouped")
            return
        }
        let view = NativeActivityGroupView()
        view.configure(
            children: children, expandedIds: [], width: width, theme: theme, isStreaming: false,
            blockId: group.id, onToggleChild: { _ in }, onToggle: {}, onHeightChanged: {})
        let row = ActivityRowMetrics(theme).height
        #expect(view.measuredHeight() == row)
        #expect(
            NativeCellHeightEstimator.estimatedHeight(for: group, width: width, theme: theme, isExpanded: false)
                == row + 2 * ActivityRowMetrics.cellInset)
        let header = try #require(view.subviews.compactMap { $0 as? ActivityHeaderView }.first)
        #expect(header.detailLabel.stringValue.contains(L("\(1) failed")))
        #expect(header.detailLabel.stringValue.contains("a.txt"))

        for child in children {
            let estimate = NativeCellHeightEstimator.estimatedHeight(
                for: child, width: width, theme: theme, isExpanded: false)
            #expect(estimate == row + 2 * ActivityRowMetrics.cellInset)
        }
    }

    /// The hover actions stay in the accessibility tree while invisible.
    @Test func fileRowActionsAreButtonsNotOnlyHoverTargets() throws {
        let built = blocks([(call("c1", "file_write"), written("a.txt"))])
        guard case let .fileDiff(diff) = try #require(built.first).kind else {
            Issue.record("not a file row")
            return
        }
        let view = NativeFileDiffView()
        view.configure(diff: diff, collapsed: true, width: 600, theme: LightTheme())
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.flatMap { sub in ((sub as? NSButton).map { [$0] } ?? []) + buttons(sub) }
        }
        let copy = try #require(buttons(view).first { $0.toolTip == L("Copy") })
        #expect(!copy.isHidden)
        #expect(view.measuredCardHeight(cardWidth: 600) == ActivityRowMetrics(LightTheme()).height)
    }
}
