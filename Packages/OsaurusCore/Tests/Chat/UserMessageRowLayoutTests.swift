//
//  UserMessageRowLayoutTests.swift
//  osaurus
//
//  The person's message as 1.x lays it out: bubble, then its actions in a row
//  underneath. The row's reported height must hold both, or the buttons are
//  clipped by (or drawn over) the reply below.
//

import AppKit
import Testing

@testable import OsaurusCore

@MainActor
@Suite("User message row layout")
struct UserMessageRowLayoutTests {
    private static let width: CGFloat = 680

    /// Lays a message out in a cell as tall as the height it reported.
    private func layOut(
        _ text: String, hovered: Bool = false
    ) throws -> (bubble: NSRect, actions: NSRect, height: CGFloat, estimate: CGFloat) {
        let theme = DarkTheme()
        let block = ContentBlock(
            id: "u-\(UUID().uuidString)", turnId: UUID(),
            kind: .userMessage(text: text, attachments: [], timestamp: Date(), responseTurnId: nil))
        var reported: CGFloat = 0
        var context = CellRenderingContext(
            width: Self.width, agentName: "Osaurus", agentAvatar: nil, agentCustomAvatarPath: nil,
            isStreaming: true, lastAssistantTurnId: nil, theme: theme, expandedIds: [], onToggleExpand: { _ in })
        context.isTurnHovered = hovered
        context.onHeightMeasured = { height, _ in reported = height }

        let cell = NativeMessageCellView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400))
        cell.configure(block: block, context: context)
        cell.layoutSubtreeIfNeeded()
        cell.configure(block: block, context: context)
        cell.setFrameSize(NSSize(width: Self.width, height: reported))
        cell.layoutSubtreeIfNeeded()

        let actions = try #require(cell.subviews.first { $0 is NativeHeaderView })
        let bubble = try #require(
            cell.subviews.first { $0.subviews.contains { $0 is NativeMarkdownView } })
        let estimate = NativeCellHeightEstimator.estimatedHeight(
            for: block, width: Self.width, theme: theme, isExpanded: false)
        return (bubble.frame, actions.frame, reported, estimate)
    }

    @Test(
        "Actions sit under the bubble, inside the row, at its trailing edge",
        arguments: ["Hi", String(repeating: "A longer message that wraps. ", count: 14), "one\ntwo\nthree"])
    func actionsUnderTheBubble(text: String) throws {
        let row = try layOut(text)
        // Unflipped cell: y grows upwards.
        #expect(row.actions.maxY == row.bubble.minY - NativeCellHeightEstimator.userActionsTopGap)
        #expect(row.actions.minY >= 0)
        #expect(row.actions.minY <= 4)
        #expect(row.actions.maxX == row.bubble.maxX)
        #expect(row.bubble.maxY == row.height - 8)
    }

    @Test("Hovering never changes the row's height")
    func hoverKeepsTheHeight() throws {
        #expect(try layOut("Hi").height == layOut("Hi", hovered: true).height)
    }

    @Test("A short message's estimate is close to its measured height")
    func estimateMatches() throws {
        let row = try layOut("Hi")
        #expect(abs(row.estimate - row.height) <= 8)
    }
}
