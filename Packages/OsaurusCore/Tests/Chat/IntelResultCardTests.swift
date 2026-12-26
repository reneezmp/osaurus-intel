//
//  IntelResultCardTests.swift
//  osaurus
//
//  Rosy build 100, item DD: `share_artifact` succeeded but no file card
//  appeared. The builder that makes cards from tool results
//  (`ContentBlock.generateBlocks`) is excluded on Intel, and the live one
//  (`BlockMemoizer`) never did it. These go through the live builder.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct IntelResultCardTests {
    private func call(_ id: String, _ name: String) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: name, arguments: "{}"))
    }

    private func fileResult(tool: String, hostPath: String = "/tmp/a/hello.txt") -> String {
        let meta =
            #"{"filename":"hello.txt","mime_type":"text/plain","host_path":"\#(hostPath)","context_id":"c","context_type":"chat","file_size":6}"#
        return ToolEnvelope.success(
            tool: tool,
            text: "Artifact shared:\n\n\(SharedArtifact.startMarker)\(meta)\(SharedArtifact.endMarker)")
    }

    private func blocks(_ calls: [(ToolCall, String)], streaming: Bool = false) -> [ContentBlock] {
        let turn = ChatTurn(role: .assistant, content: "")
        turn.toolCalls = calls.map(\.0)
        turn.toolResults = Dictionary(uniqueKeysWithValues: calls.map { ($0.0.id, $0.1) })
        return BlockMemoizer().blocks(
            from: [ChatTurn(role: .user, content: "go"), turn], streamingTurnId: streaming ? turn.id : nil)
    }

    private func files(_ blocks: [ContentBlock]) -> [SharedArtifact] {
        blocks.compactMap { if case let .sharedArtifact(file) = $0.kind { return file } else { return nil } }
    }

    private func charts(_ blocks: [ContentBlock]) -> [ChartSpec] {
        blocks.compactMap { if case let .chart(spec) = $0.kind { return spec } else { return nil } }
    }

    private func toolRows(_ blocks: [ContentBlock]) -> [String] {
        blocks.flatMap { block -> [String] in
            if case let .toolCallGroup(calls) = block.kind { return calls.map(\.call.id) }
            if case let .activityGroup(children) = block.kind { return toolRows(children) }
            return []
        }
    }

    @Test(arguments: ["share_artifact", "image", "video"])
    func aFileResultShowsItsCard(tool: String) {
        for streaming in [true, false] {
            let built = blocks([(call("c1", tool), fileResult(tool: tool))], streaming: streaming)
            #expect(files(built).map(\.filename) == ["hello.txt"])
            #expect(files(built).first?.hostPath == "/tmp/a/hello.txt")
            #expect(toolRows(built).isEmpty)
        }
    }

    @Test func theCardIsTheSameOnEveryRebuild() {
        let turn = ChatTurn(role: .assistant, content: "")
        turn.toolCalls = [call("c1", "share_artifact")]
        turn.toolResults = ["c1": fileResult(tool: "share_artifact")]
        #expect(files(BlockMemoizer().blocks(from: [turn])) == files(BlockMemoizer().blocks(from: [turn])))
    }

    @Test func twoCardsForTheSameFileKeepTheirOwnIds() {
        let result = fileResult(tool: "share_artifact")
        let built = blocks([(call("c1", "share_artifact"), result), (call("c2", "share_artifact"), result)])
        #expect(files(built).map(\.id) == ["c1", "c2"])
        #expect(Set(built.map(\.id)).count == built.count)
    }

    @Test func aFailedOrUnfinishedShareKeepsItsRow() {
        let failed = ToolEnvelope.failure(kind: .executionError, message: "no", tool: "share_artifact")
        for result in [failed, fileResult(tool: "share_artifact", hostPath: "")] {
            let built = blocks([(call("c1", "share_artifact"), result)])
            #expect(files(built).isEmpty)
            #expect(toolRows(built) == ["c1"])
        }
    }

    @Test func otherToolsNeverMakeACard() {
        let built = blocks([(call("c1", "file_read"), fileResult(tool: "file_read"))])
        #expect(files(built).isEmpty)
        #expect(toolRows(built) == ["c1"])
    }

    @Test func cardsKeepTheCallOrder() {
        let ok = ToolEnvelope.success(tool: "file_read", text: "x")
        let built = blocks([
            (call("c1", "file_read"), ok), (call("c2", "share_artifact"), fileResult(tool: "share_artifact")),
            (call("c3", "file_read"), ok),
        ])
        let order = built.flatMap { block -> [String] in
            if case let .sharedArtifact(file) = block.kind { return [file.id] }
            return toolRows([block])
        }
        #expect(order == ["c1", "c2", "c3"])
    }

    @Test func theRealChartToolShowsAChart() async throws {
        let result = try await RenderChartTool().execute(
            argumentsJSON:
                #"{"chartType":"column","title":"T","data":"month,sales\nJan,3\nFeb,5","format":"csv"}"#)
        #expect(!ToolEnvelope.isError(result), "\(result)")
        let built = blocks([(call("c1", "render_chart"), result)])
        #expect(charts(built).count == 1)
        #expect(toolRows(built).isEmpty)
    }

    private let spec = #"{"chartType":"column","series":[{"name":"a","data":[1,2]}]}"#

    private func reply(_ text: String, streaming: Bool = false) -> [ContentBlock] {
        BlockMemoizer.replyBlocks(turnId: UUID(), text: text, isStreaming: streaming, firstIndex: 0)
    }

    @Test func aChartBlockInTheReplyIsDrawn() {
        let built = reply("Before\n```chart\n\(spec)\n```\nAfter")
        #expect(charts(built).count == 1)
        #expect(built.count == 3)
        #expect(Set(built.map(\.id)).count == 3)
    }

    @Test func anUnfinishedChartBlockStaysText() {
        let built = reply("Before\n```chart\n{\"chartType\":", streaming: true)
        #expect(charts(built).isEmpty)
        #expect(built.count == 1)
    }

    @Test func plainRepliesAreUnchanged() {
        let text = "  Hello\n\n```swift\nlet a = 1\n```\n"
        guard case let .paragraph(_, shown, _, _)? = reply(text).first?.kind else {
            Issue.record("no paragraph")
            return
        }
        #expect(shown == text)
    }
}
