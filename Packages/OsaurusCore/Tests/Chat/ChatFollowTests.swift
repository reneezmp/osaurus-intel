//
//  ChatFollowTests.swift
//  osaurusTests
//
//  Whether the thread follows its bottom (upstream #3411 / #3962): a following
//  reader stays there as rows measure and a reply streams, and a reader who
//  scrolls up is left alone. From upstream's `ChatThreadReliabilityTests`,
//  plus the reopened long chat found in the Intel look check.
//

import AppKit
import Carbon.HIToolbox
import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct ChatFollowTests {

    // MARK: - Scrolling

    @MainActor
    private final class Thread {
        let window: NSWindow
        let tableView: HoverTrackingTableView
        let scrollView: CenteredMessageScrollView
        let coordinator = MessageTableRepresentable.Coordinator()
        let memoizer = BlockMemoizer()
        var turns: [ChatTurn] = []
        /// What the find bar is looking for, and the match it is on.
        var find: (query: String, turn: UUID, occurrence: Int)?

        init(viewportHeight: CGFloat) {
            tableView = MessageTableRepresentable.makeTableView()
            scrollView = MessageTableRepresentable.makeScrollView(documentView: tableView)
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: viewportHeight), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            scrollView.frame = window.contentView!.bounds
            scrollView.autoresizingMask = [.width, .height]
            window.contentView?.addSubview(scrollView)
            coordinator.tableView = tableView
            coordinator.scrollView = scrollView
            coordinator.setupDataSource(for: tableView)
            coordinator.setupScrollAnchor(
                scrollView: scrollView, tableView: tableView, onScrolledToBottom: {}, onScrolledAwayFromBottom: {})
            scrollView.onUserScroll = { [weak coordinator] in coordinator?.userDidScroll() }
            scrollView.onUserScrolledUp = { [weak coordinator] in coordinator?.userDidScrollUp() }
            scrollView.onJumpToEdge = { [weak coordinator] in coordinator?.jumpToEdge(top: $0) }
            scrollView.onContentWidthChanged = { [weak coordinator] in coordinator?.tiledContentWidthDidChange($0) }
            coordinator.lastSwiftUIWidth = 700
        }

        func apply(streaming: ChatTurn? = nil) {
            let context = CellRenderingContext(
                width: coordinator.resolvedContentWidth(swiftUIWidth: 700),
                agentName: "Osaurus", agentAvatar: nil, agentCustomAvatarPath: nil, isStreaming: streaming != nil,
                lastAssistantTurnId: turns.last?.id, theme: ThemeManager.shared.currentTheme,
                expandedIds: coordinator.expandedIds, onToggleExpand: { _ in },
                onHeightMeasured: { [weak coordinator] height, id in
                    coordinator?.reportMeasuredHeight(height, forBlockId: id)
                },
                searchHighlightQuery: find?.query ?? "", searchCurrentTurnId: find?.turn,
                searchCurrentOccurrence: find?.occurrence ?? 0)
            coordinator.applyBlocks(
                memoizer.blocks(from: turns, streamingTurnId: streaming?.id, agentName: "Osaurus"),
                groupHeaderMap: memoizer.groupHeaderMap, context: context, isStreaming: streaming != nil,
                lastAssistantTurnId: turns.last?.id, autoScrollEnabled: true)
        }

        /// Suspends rather than spinning the run loop: the test itself runs
        /// on the main queue, which a nested run loop can't drain, and the
        /// follow-the-stream work is queued there.
        func settle(_ seconds: TimeInterval = 0.2) async {
            window.contentView?.layoutSubtreeIfNeeded()
            tableView.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            window.contentView?.layoutSubtreeIfNeeded()
            tableView.layoutSubtreeIfNeeded()
        }

        var originY: CGFloat { scrollView.contentView.bounds.origin.y }

        /// The reader moving the thread (a scroller drag or keyboard scroll).
        func scroll(toY y: CGFloat) {
            coordinator.userDidScroll()
            scrollView.contentView.setBoundsOrigin(NSPoint(x: scrollView.contentView.bounds.origin.x, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        /// A scroll toward older content, through the scroll view's own event
        /// handling: `.pixel` is a trackpad, `.line` a mouse-wheel notch.
        func wheelUp(by amount: Int32, units: CGScrollEventUnit = .pixel) {
            guard
                let cgEvent = CGEvent(
                    scrollWheelEvent2Source: nil, units: units, wheelCount: 1, wheel1: amount, wheel2: 0,
                    wheel3: 0),
                let event = NSEvent(cgEvent: cgEvent)
            else { return }
            scrollView.scrollWheel(with: event)
        }

        static let paragraph =
            "The failed run received an order record, not a GitHub repository URL. I'll make the workflow "
            + "handle pasted mixed input gracefully and explain what it needs when nothing usable is present."
    }

    /// Six finished exchanges and a streaming reply, read from the bottom.
    private func streamingThread() async -> (Thread, ChatTurn) {
        let t = Thread(viewportHeight: 400)
        for i in 1 ... 6 {
            t.turns.append(ChatTurn(role: .user, content: "Question \(i)"))
            t.turns.append(ChatTurn(role: .assistant, content: "\(Thread.paragraph)\n\n\(Thread.paragraph)"))
        }
        t.turns.append(ChatTurn(role: .user, content: "Keep going"))
        let streaming = ChatTurn(role: .assistant, content: "Starting the answer. ")
        t.turns.append(streaming)
        t.apply(streaming: streaming)
        await t.settle()
        t.coordinator.scrollAnchor.scrollToBottom()
        await t.settle()
        return (t, streaming)
    }

    /// Token-sized deltas: the thread grows a line at a time, as it does live.
    private func stream(_ words: Int, into turn: ChatTurn, _ t: Thread) async {
        for n in 0 ..< words {
            turn.appendContent("word\(n) and more ")
            t.apply(streaming: turn)
            await t.settle(0.03)
        }
        await t.settle()
    }

    private func distanceFromBottom(_ t: Thread) -> CGFloat {
        t.coordinator.scrollAnchor.distanceFromBottom
    }

    @Test func pinnedReaderFollowsTheStream() async {
        let (t, streaming) = await streamingThread()
        defer { t.window.close() }
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom)
        let documentBefore = t.tableView.frame.height

        await stream(60, into: streaming, t)

        #expect(t.tableView.frame.height > documentBefore + 40, "the stream should have grown the thread")
        #expect(distanceFromBottom(t) <= 1, "the pinned reader fell \(distanceFromBottom(t))pt behind")
    }

    @Test func scrollingUpNearTheBottomStopsFollowingTheStream() async {
        let (t, streaming) = await streamingThread()
        defer { t.window.close() }
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom)

        // Stay close to the bottom: a small scroll up must stop following too.
        let bottom = t.originY
        t.wheelUp(by: 8)
        if t.originY >= bottom - 0.5 {
            // Synthetic wheel events don't scroll in this environment; move the
            // clip view and report the upward scroll the way the event would.
            t.scroll(toY: bottom - 16)
            t.coordinator.userDidScrollUp()
        }
        await t.settle()
        let readingAt = t.originY
        #expect(readingAt < bottom - 0.5)
        #expect(distanceFromBottom(t) < 50, "scrolled too far: \(distanceFromBottom(t))pt")
        #expect(!t.coordinator.scrollAnchor.isPinnedToBottom, "a reader who scrolled up must not stay pinned")
        let documentBefore = t.tableView.frame.height

        await stream(60, into: streaming, t)

        #expect(t.tableView.frame.height > documentBefore + 40, "the stream should have grown the thread")
        #expect(abs(t.originY - readingAt) <= 0.5, "streaming pulled the reader from \(readingAt) to \(t.originY)")

        t.coordinator.scrollAnchor.scrollToBottom()
        await t.settle()
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom, "returning to the bottom resumes following")
        let documentAtBottom = t.tableView.frame.height
        await stream(30, into: streaming, t)
        #expect(t.tableView.frame.height > documentAtBottom)
        #expect(distanceFromBottom(t) <= 1, "following did not resume")
    }

    @Test func aWheelNotchStopsFollowingBeforeTheViewMoves() async {
        let (t, streaming) = await streamingThread()
        defer { t.window.close() }
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom)

        // A notch animates its scroll, so the stream's next tick lands while
        // the view still sits at the bottom. The notch alone must unpin.
        t.wheelUp(by: 1, units: .line)
        #expect(!t.coordinator.scrollAnchor.isPinnedToBottom, "a wheel notch up must stop following")
        // Let the notch's own animation finish; how far it gets varies under load.
        var readingAt = t.originY
        for _ in 0 ..< 20 {
            await t.settle(0.1)
            if abs(t.originY - readingAt) <= 0.5 { break }
            readingAt = t.originY
        }

        await stream(60, into: streaming, t)
        #expect(abs(t.originY - readingAt) <= 0.5, "streaming pulled the reader from \(readingAt) to \(t.originY)")

        t.scroll(toY: t.coordinator.scrollAnchor.bottomOriginY)
        await t.settle()
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom, "scrolling back to the bottom resumes following")
        await stream(30, into: streaming, t)
        #expect(distanceFromBottom(t) <= 1, "following did not resume")
    }

    @Test func rowGrowingAboveTheViewportKeepsVisibleContentStill() async throws {
        let t = Thread(viewportHeight: 400)
        defer { t.window.close() }
        for i in 1 ... 12 {
            t.turns.append(ChatTurn(role: .user, content: "Question \(i)"))
            t.turns.append(ChatTurn(role: .assistant, content: "\(Thread.paragraph)\n\n\(Thread.paragraph)"))
        }
        t.apply()
        await t.settle()
        let documentHeight = t.tableView.frame.height
        #expect(documentHeight > 1200)
        t.scroll(toY: documentHeight / 2)
        t.coordinator.userDidScrollUp()
        await t.settle()
        #expect(!t.coordinator.scrollAnchor.isPinnedToBottom)

        let topRow = t.tableView.row(at: NSPoint(x: 0, y: t.originY))
        try #require(topRow >= 2)
        let offsetBefore = t.originY - t.tableView.rect(ofRow: topRow).origin.y
        // A row with a live cell re-measures itself when the table re-tiles
        // and would undo the injected height, so grow one that has none. The
        // anchor shift can still bring it on screen and replace the injected
        // height with the cell's real one; either way the row changed height.
        let rowAbove = try #require((0 ..< topRow - 1).last {
            t.tableView.view(atColumn: 0, row: $0, makeIfNecessary: false) == nil
        })
        let heightBefore = t.tableView.rect(ofRow: rowAbove).height
        t.coordinator.reportMeasuredHeight(heightBefore + 150, forBlockId: t.coordinator.blockIds[rowAbove])

        #expect(abs(t.tableView.rect(ofRow: rowAbove).height - heightBefore) > 0.5, "the row above never changed height")
        let offsetAfter = t.originY - t.tableView.rect(ofRow: topRow).origin.y
        #expect(abs(offsetAfter - offsetBefore) <= 0.5, "visible content moved by \(offsetBefore - offsetAfter)pt")
    }

    // MARK: - Reopened long chat (Intel look check, 2026-12-31)

    /// Many rows that have never been drawn, so most heights are guesses.
    private func longThread() async -> Thread {
        let t = Thread(viewportHeight: 400)
        let sections = (0 ..< 60).map {
            "## Section \($0)\n\nSome **bold** text and a list:\n\n- one\n- two\n- three\n\n"
                + "```swift\nfunc f\($0)(_ x: Int) -> Int { x }\n```\n\n| a | b |\n|---|---|\n| \($0) | x |"
        }
        for i in 0 ..< 2 {
            t.turns.append(ChatTurn(role: .user, content: "Question \(i)"))
            t.turns.append(ChatTurn(role: .assistant, content: sections.joined(separator: "\n\n")))
        }
        t.apply()
        await t.settle(0.5)
        return t
    }

    private func lastRowIsVisible(_ t: Thread) -> Bool {
        let rows = t.tableView.rows(in: t.scrollView.contentView.bounds)
        return NSMaxRange(rows) == t.tableView.numberOfRows
    }

    @Test func aReopenedLongChatOpensAtItsEnd() async {
        let t = await longThread()
        defer { t.window.close() }
        #expect(t.tableView.numberOfRows > 8, "the replies should be cut into rows: \(t.tableView.numberOfRows)")
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom)
        #expect(distanceFromBottom(t) <= 1)
        #expect(lastRowIsVisible(t))
    }

    @Test func goToBottomArrivesFromTheTopOfALongChat() async {
        let t = await longThread()
        defer { t.window.close() }
        t.scroll(toY: 0)
        t.coordinator.userDidScrollUp()
        await t.settle()
        #expect(!t.coordinator.scrollAnchor.isPinnedToBottom)

        t.coordinator.scrollAnchor.scrollToBottom(animated: true)
        await t.settle(1)
        #expect(distanceFromBottom(t) <= 1)
        #expect(lastRowIsVisible(t))
    }

    /// VoiceOver sets the scroller's value: the origin moves with no event.
    @Test func aScrollWithoutAnEventIsTheReaders() async {
        let t = await longThread()
        defer { t.window.close() }
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom)
        t.scrollView.contentView.setBoundsOrigin(NSPoint(x: t.scrollView.contentView.bounds.origin.x, y: 0))
        #expect(!t.coordinator.scrollAnchor.isPinnedToBottom)
        await t.settle()
        #expect(abs(t.originY) <= 40, "pulled back to \(t.originY)")
    }

    /// Home, End and the page keys, through the table's own key handling.
    private func press(_ key: Int, _ characters: Int, in t: Thread) {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .function, timestamp: 0,
                windowNumber: t.window.windowNumber, context: nil,
                characters: String(UnicodeScalar(characters)!),
                charactersIgnoringModifiers: String(UnicodeScalar(characters)!), isARepeat: false,
                keyCode: UInt16(key))
        else { return }
        t.tableView.keyDown(with: event)
    }

    @Test(arguments: [0.25, 0.5, 0.75, 1.0])
    func homeGoesToTheTopAndStays(from fraction: Double) async {
        let t = await longThread()
        defer { t.window.close() }
        if fraction < 1 {
            t.scroll(toY: t.coordinator.scrollAnchor.bottomOriginY * fraction)
            await t.settle(0.6)
        }
        press(kVK_Home, NSHomeFunctionKey, in: t)
        await t.settle(0.5)
        #expect(t.originY <= 1, "from \(fraction): at \(t.originY)")
        await t.settle(0.8)
        #expect(t.originY <= 1, "from \(fraction): went back to \(t.originY)")
        press(kVK_End, NSEndFunctionKey, in: t)
        await t.settle(1)
        #expect(distanceFromBottom(t) <= 1, "End from the top: \(distanceFromBottom(t)) short")
    }

    /// In the app, the top rows get their real height once Home has arrived,
    /// and the table moves the origin by the difference.
    @Test func homeStaysWhileTheTopRowsMeasure() async {
        let t = await longThread()
        defer { t.window.close() }
        // Frames only tick in a window on screen.
        t.window.orderFront(nil)
        guard t.window.isVisible else { return }
        press(kVK_Home, NSHomeFunctionKey, in: t)
        await t.settle(0.4)
        t.scrollView.contentView.setBoundsOrigin(NSPoint(x: t.scrollView.contentView.bounds.origin.x, y: 1955))
        await t.settle(0.2)
        #expect(t.originY <= 1, "moved to \(t.originY)")
        // The reader takes over at once.
        t.scroll(toY: 900)
        await t.settle(0.8)
        #expect(t.originY > 800, "pulled back to \(t.originY)")
    }

    /// The headings in the viewport, top to bottom.
    private func visibleText(_ t: Thread) -> String {
        var found: [String] = []
        func visit(_ view: NSView) {
            if let text = view as? NSTextView, !text.visibleRect.isEmpty {
                let ns = text.string as NSString
                for match in ns.ranges(of: "Section ") {
                    let line = ns.lineRange(for: match)
                    let onScreen = text.firstRect(forCharacterRange: match, actualRange: nil)
                    guard let window = text.window else { continue }
                    let rect = t.tableView.convert(window.convertFromScreen(onScreen), from: nil)
                    if t.scrollView.contentView.bounds.intersects(rect) {
                        found.append(ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
            view.subviews.forEach(visit)
        }
        visit(t.tableView)
        return found.joined(separator: ", ")
    }

    @Test(arguments: [(23, 0), (4, 0), (4, 1), (4, 7), (59, 0)])
    func findShowsTheMatch(section: Int, occurrence: Int) async {
        let t = await longThread()
        defer { t.window.close() }
        t.window.orderFront(nil)
        let reply = t.turns[1]
        t.find = ("Section \(section)", reply.id, occurrence)
        t.apply()
        t.coordinator.scrollToFindMatch(turnId: reply.id, occurrence: occurrence)
        await t.settle(2)
        // "Section 4" is also in 40, 41, ...
        let wanted = occurrence == 0 ? section : section * 10 + occurrence - 1
        let visible = visibleText(t)
        #expect(visible.components(separatedBy: ", ").contains("Section \(wanted)"), "shows \(visible)")
    }

    /// A click in the minimap.
    @Test(arguments: [0, 2])
    func minimapGoesToTheMessage(turn: Int) async {
        let t = await longThread()
        defer { t.window.close() }
        t.window.orderFront(nil)
        t.coordinator.scrollToTurn(t.turns[turn].id)
        await t.settle(1.5)
        let first = t.tableView.rows(in: t.scrollView.contentView.bounds).location
        let shown = t.coordinator.blockIds[first ..< min(first + 3, t.coordinator.blockIds.count)]
        #expect(shown.contains { $0.contains(t.turns[turn].id.uuidString) }, "shows \(shown)")
        #expect(!t.coordinator.scrollAnchor.isPinnedToBottom)
    }

    /// Opening a step at the bottom of the thread: its header stays put and
    /// the rows below move with every frame, never over it.
    @Test func openingAStepKeepsItsHeaderStill() async throws {
        ChatFrameAnimator.reduceMotionOverride = false
        defer { ChatFrameAnimator.reduceMotionOverride = nil }
        let t = Thread(viewportHeight: 400)
        defer { t.window.close() }
        for i in 1 ... 6 {
            t.turns.append(ChatTurn(role: .user, content: "Question \(i)"))
            let reply = ChatTurn(role: .assistant, content: Thread.paragraph)
            reply.appendThinking(Array(repeating: "A line of reasoning.", count: 10).joined(separator: "\n\n"))
            t.turns.append(reply)
        }
        t.window.orderFront(nil)
        t.apply()
        await t.settle()
        t.coordinator.scrollAnchor.scrollToBottom()
        await t.settle()
        let row = try #require(t.coordinator.blockIds.lastIndex { $0.contains("thinking") })
        let id = t.coordinator.blockIds[row]
        let before = t.tableView.rect(ofRow: row)
        let top = before.minY - t.originY
        t.coordinator.toggleExpand(id: id, sessionStore: ExpandedBlocksStore())
        var heights: [CGFloat] = []
        for _ in 0 ..< 20 {
            await t.settle(0.025)
            heights.append(t.tableView.rect(ofRow: row).height)
            #expect(abs(t.tableView.rect(ofRow: row).minY - t.originY - top) < 1)
        }
        #expect(heights == heights.sorted())
        #expect(Set(heights.map { Int($0) }).count > 3, "\(heights)")
        #expect(try #require(heights.last) > before.height + 100)
    }

    @Test func sendingFromFurtherUpGoesToTheNewMessage() async {
        let t = await longThread()
        defer { t.window.close() }
        t.scroll(toY: 0)
        await t.settle()
        t.turns.append(ChatTurn(role: .user, content: "One more"))
        let reply = ChatTurn(role: .assistant, content: "Sure. ")
        t.turns.append(reply)
        t.apply(streaming: reply)
        await t.settle(1)
        #expect(t.coordinator.scrollAnchor.isPinnedToBottom)
        #expect(distanceFromBottom(t) <= 1)
        #expect(lastRowIsVisible(t))
    }
}

private extension NSString {
    func ranges(of needle: String) -> [NSRange] {
        var result: [NSRange] = []
        var from = 0
        while from < length {
            let found = range(of: needle, range: NSRange(location: from, length: length - from))
            guard found.location != NSNotFound else { break }
            result.append(found)
            from = NSMaxRange(found)
        }
        return result
    }
}
