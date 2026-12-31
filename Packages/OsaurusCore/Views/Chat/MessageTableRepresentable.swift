//
//  MessageTableRepresentable.swift
//  osaurus
//
//  NSViewRepresentable wrapping an NSTableView for the chat message thread.
//
//  Key design decisions:
//  - NSDiffableDataSource with block IDs for efficient structural updates.
//  - `usesAutomaticRowHeights` so Auto Layout derives row heights from
//    the hosting view's intrinsic content size (no manual estimation).
//  - Three update paths in `applyBlocks`:
//      1. No-change early return (skip if blocks are identical).
//      2. In-place update (IDs unchanged, reconfigure changed cells directly).
//      3. Full snapshot (apply diff, handle scroll anchoring).
//  - Streaming row heights are debounced via `noteHeightOfRows` so the
//    table re-measures at most once per `streamingHeightInterval`.
//

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

// MARK: - Supporting Types

/// Single-section identifier for the diffable data source.
enum MessageSection: Hashable {
    case main
}

// MARK: - CenteredMessageScrollView

/// NSScrollView subclass that centers message content at up to `maxContentWidth`
/// while keeping the scrollbar pinned to the view's right edge.
final class CenteredMessageScrollView: NSScrollView {
    var maxContentWidth: CGFloat = ChatShellLayout.readableColumnWidth

    /// On macOS 13 (Ventura), SwiftUI's NSViewRepresentable hosting sizes this scroll
    /// view from the document view's CONTENT height instead of honoring the explicit
    /// `.frame(height:)` slot we set in SwiftUI (our `sizeThatFits` is bypassed in this
    /// context). `.frame(height:)` then CENTERS the oversized view in its slot, so in
    /// long chats the content spills symmetrically — UP behind the header and DOWN
    /// behind the composer (harmless in short chats where content < slot, which is why
    /// the bug only appears once the thread outgrows the visible area).
    ///
    /// Fix at the AppKit source: report NO intrinsic/fitting height so SwiftUI can't
    /// derive a height from our content, and clamp any frame it still hands us to the
    /// SwiftUI-managed container (`superview`, whose bounds == the threadHeight slot),
    /// snapping the origin back to the slot top so a previously-centered view stops
    /// overflowing upward. Content-independent, no plumbing, a strict no-op when we're
    /// already sized correctly (short chats / macOS 15). (Renée, 2026-06-13.)
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    /// Auto Layout fitting fallback — return zero so a tall document view can't
    /// balloon our fitting height if SwiftUI consults it instead of `sizeThatFits`.
    override var fittingSize: NSSize { .zero }

    /// Clamp a proposed frame's height to the slot and pin its origin to the slot top.
    private func clampedToSlot(_ proposed: NSRect) -> NSRect {
        guard let superH = superview?.bounds.height, superH > 1,
            proposed.height > superH + 0.5
        else { return proposed }
        NSLog(
            "[MsgScroll] CLAMP h=%.0f -> %.0f (slot=%.0f docH=%.0f)",
            proposed.height, superH, superH, documentView?.frame.height ?? -1
        )
        // Superview is non-flipped: slot top is at origin.y = 0 within it.
        return NSRect(x: proposed.origin.x, y: 0, width: proposed.width, height: superH)
    }

    // SwiftUI's ObjC hosting assigns the whole rect via `setFrame:`, which maps to
    // this property setter — the hook that FIX-6's `setFrameSize` override missed.
    override var frame: NSRect {
        get { super.frame }
        set { super.frame = clampedToSlot(newValue) }
    }

    // Backup path: clamp the height if AppKit ever sets size alone.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(
            clampedToSlot(NSRect(origin: frame.origin, size: newSize)).size)
    }

    /// Reliable diagnostic — fires on every layout pass regardless of how SwiftUI
    /// sized us. Throttled to height changes so it doesn't spam during scroll.
    private var lastLoggedFrameH: CGFloat = -1
    override func layout() {
        super.layout()
        if abs(frame.height - lastLoggedFrameH) > 0.5 {
            lastLoggedFrameH = frame.height
            NSLog(
                "[MsgScroll] LAYOUT frame h=%.0f (slot=%.0f docH=%.0f)",
                frame.height, superview?.bounds.height ?? -1,
                documentView?.frame.height ?? -1
            )
        }
    }

    /// Content width the last `sizeLastColumnToFit()` ran at. `tile()` fires
    /// on every scroll/layout pass, and `sizeLastColumnToFit()` makes
    /// NSTableView re-derive its frame via `_totalHeightOfTableView` — a
    /// `heightOfRow` delegate walk over every row. On long conversations
    /// that walk per tile pass adds up to visible main-thread hangs, so the
    /// column fit only reruns when the effective width actually changes.
    /// (Upstream; arrived on Intel with #2960.)
    private var lastFittedContentWidth: CGFloat = -1

    /// True while `tile()` is running. Setting `contentInsets`, and the
    /// table frame changes `sizeLastColumnToFit()` causes, make AppKit call
    /// `tile()` again from inside the running pass. Those nested passes
    /// pile up NSScrollView/NSClipView re-layout on the main thread and
    /// showed up as multi-second app hangs, so a nested call is deferred.
    /// (Upstream #3448.)
    private var isTiling = false
    /// A `tile()` arrived while one was running; replay it once afterwards
    /// so a genuine layout change (e.g. a scroller appearing) isn't lost.
    private var needsRetileAfterCurrentPass = false

    override func tile() {
        guard !isTiling else {
            needsRetileAfterCurrentPass = true
            ChatPerfTrace.shared.count("tile.reentrantDeferred")
            return
        }
        isTiling = true
        defer {
            isTiling = false
            needsRetileAfterCurrentPass = false
        }
        performTile()
        // Replay at most once: the replay itself can't recurse (isTiling is
        // still set), and a request it raises is a no-op on settled insets.
        if needsRetileAfterCurrentPass {
            needsRetileAfterCurrentPass = false
            performTile()
        }
    }

    private func performTile() {
        let hInset = max(0, (bounds.width - maxContentWidth) / 2)
        if contentInsets.left != hInset || contentInsets.right != hInset {
            contentInsets = NSEdgeInsets(
                top: contentInsets.top,
                left: hInset,
                bottom: contentInsets.bottom,
                right: hInset
            )
        }
        super.tile()
        // overlay scrollers sit at the clip view's right edge (inside the inset).
        // move them back to the scroll view's true right edge.
        if hInset > 0, let vs = verticalScroller {
            var f = vs.frame
            f.origin.x = bounds.width - f.width
            vs.frame = f
        }
        let contentWidth = contentSize.width
        if contentWidth != lastFittedContentWidth {
            lastFittedContentWidth = contentWidth
            let tableView = documentView as? NSTableView
            tableView?.sizeLastColumnToFit()
            // Report the fitted column width, not `contentSize`: the latter
            // ignores the centering insets and would overshoot the column.
            if let columnWidth = tableView?.tableColumns.first?.width {
                onContentWidthChanged?(columnWidth)
            }
        }
    }

    /// Fired from `tile()` with the column width after it is refitted. This
    /// is the width cells actually get, which is narrower than SwiftUI's
    /// width whenever a legacy (always-visible) scroller takes up room.
    var onContentWidthChanged: ((CGFloat) -> Void)?

    /// Fired before a wheel / trackpad scroll is applied, so programmatic
    /// position holds (restore, bottom re-pin) can stand down for the user.
    var onUserScroll: (() -> Void)?

    /// Fired after `onUserScroll` when the scroll goes toward older content.
    var onUserScrolledUp: (() -> Void)?

    override func scrollWheel(with event: NSEvent) {
        onUserScroll?()
        // Judge by direction, not by the origin: a mouse-wheel notch scrolls
        // with an animation, so the origin hasn't moved when super returns.
        if event.scrollingDeltaY > abs(event.scrollingDeltaX) { onUserScrolledUp?() }
        super.scrollWheel(with: event)
    }

    /// Home and End (Command-Up and Command-Down too): true goes to the top.
    var onJumpToEdge: ((Bool) -> Void)?

    override func keyDown(with event: NSEvent) {
        if handleScrollKey(event) { return }
        super.keyDown(with: event)
    }

    /// Called first by whatever has the keys in the thread: the table, a text
    /// block or this view. Returns true when nothing is left to do.
    ///
    /// Home and End are ours, not AppKit's: rows not drawn yet have guessed
    /// heights, and the table correcting them mid-way cancelled its own
    /// scroll and put the reader back where they started.
    func handleScrollKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // With Shift these extend a text selection.
        guard modifiers.subtracting(.command).isEmpty || Int(event.keyCode) == kVK_Space else { return false }
        let command = modifiers == .command
        switch Int(event.keyCode) {
        case kVK_Home, kVK_UpArrow where command:
            onJumpToEdge?(true)
            return onJumpToEdge != nil
        case kVK_End, kVK_DownArrow where command:
            onJumpToEdge?(false)
            return onJumpToEdge != nil
        case kVK_PageUp, kVK_UpArrow:
            onUserScroll?()
            onUserScrolledUp?()
        case kVK_PageDown, kVK_DownArrow:
            onUserScroll?()
        case kVK_Space:
            onUserScroll?()
            if modifiers.contains(.shift) { onUserScrolledUp?() }
        default:
            break
        }
        return false
    }
}

extension NSView {
    /// The chat thread this view is in. Skips a code block's own scroller,
    /// which `enclosingScrollView` would stop at.
    var enclosingMessageScrollView: CenteredMessageScrollView? {
        var view: NSView? = self
        while let current = view {
            if let thread = current as? CenteredMessageScrollView { return thread }
            view = current.superview
        }
        return nil
    }
}

// MARK: - MessageTableRepresentable

struct MessageTableRepresentable: NSViewRepresentable {

    // Content
    let blocks: [ContentBlock]
    let groupHeaderMap: [UUID: UUID]
    let width: CGFloat
    let agentName: String
    let agentAvatar: String?
    let agentCustomAvatarPath: String?
    let isStreaming: Bool
    let lastAssistantTurnId: UUID?
    let autoScrollEnabled: Bool
    let theme: ThemeProtocol
    let expandedBlocksStore: ExpandedBlocksStore
    let scrollPositionStore: ThreadScrollPositionStore

    // Scroll
    let scrollToBottomTrigger: Int
    let onScrolledToBottom: () -> Void
    let onScrolledAwayFromBottom: () -> Void

    // Message action callbacks
    let onCopy: ((UUID) -> Void)?
    let onRegenerate: ((UUID) -> Void)?
    let onEdit: ((UUID) -> Void)?
    let onDelete: ((UUID) -> Void)?
    let onSpeak: ((UUID) -> Void)?
    let onDeleteMessage: ((UUID) -> Void)?
    var onFollowUpTap: ((String) -> Void)? = nil

    // Inline editing state
    let editingTurnId: UUID?
    let editText: Binding<String>?
    let onConfirmEdit: (() -> Void)?
    let onCancelEdit: (() -> Void)?
    var onUserImagePreview: ((String) -> Void)? = nil
    var onImagePreviewImage: ((NSImage) -> Void)? = nil

    // Minimap support
    var onVisibleTopUserTurnChanged: ((UUID?) -> Void)? = nil
    /// Turn ID to scroll to. Paired with `scrollToTurnTrigger` for one-shot delivery.
    var scrollToTurnId: UUID? = nil
    var scrollToTurnTrigger: Int = 0

    /// Active in-conversation find query (Cmd+F); empty when the find bar is
    /// closed. Threaded into every cell so match occurrences are highlighted.
    var searchHighlightQuery: String = ""
    /// Turn owning the find bar's current match, nil when none is current
    /// (upstream #1969).
    var searchCurrentTurnId: UUID? = nil
    /// Occurrence index of the current match within its turn's content.
    var searchCurrentOccurrence: Int = 0
    /// Occurrence (within `scrollToTurnId`'s content) the pending scroll
    /// request targets. Nil for turn-level scrolls (minimap). When set, the
    /// coordinator scrolls to the block that renders that occurrence instead
    /// of the top of the turn.
    var scrollToFindOccurrence: Int? = nil
    /// Privacy Filter pairs (original -> placeholder) approved in this chat;
    /// threaded into every cell for inline highlights (`W-privacy-filter` stage 3).
    var sessionRedactions: [String: String] = [:]
    /// Per-chat filesystem context used when resolving clicked file links (#3741).
    var linkContext: ChatLinkContext = ChatLinkContext()

    // MARK: - NSViewRepresentable Lifecycle

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let tableView = Self.makeTableView()
        let scrollView = Self.makeScrollView(documentView: tableView)

        coordinator.tableView = tableView
        coordinator.scrollView = scrollView
        coordinator.setupDataSource(for: tableView)
        coordinator.setupScrollAnchor(
            scrollView: scrollView,
            tableView: tableView,
            onScrolledToBottom: onScrolledToBottom,
            onScrolledAwayFromBottom: onScrolledAwayFromBottom
        )
        coordinator.setupHoverTracking(on: tableView)
        scrollView.onUserScroll = { [weak coordinator] in coordinator?.userDidScroll() }
        scrollView.onUserScrolledUp = { [weak coordinator] in coordinator?.userDidScrollUp() }
        scrollView.onJumpToEdge = { [weak coordinator] in coordinator?.jumpToEdge(top: $0) }
        scrollView.onContentWidthChanged = { [weak coordinator] width in
            coordinator?.tiledContentWidthDidChange(width)
        }

        // sync session store into coordinator's expand cache for the initial load
        coordinator.expandedIds = expandedBlocksStore.expandedIds
        coordinator.sessionExpandedStore = expandedBlocksStore
        coordinator.lastSwiftUIWidth = max(100, width)

        coordinator.onVisibleTopUserTurnChanged = onVisibleTopUserTurnChanged
        coordinator.lastScrollToTurnTrigger = scrollToTurnTrigger
        coordinator.scrollPositionStore = scrollPositionStore
        coordinator.pendingScrollRestore = scrollPositionStore.position
        coordinator.linkContext = linkContext

        coordinator.applyBlocks(
            blocks,
            groupHeaderMap: groupHeaderMap,
            context: renderingContext(for: coordinator),
            isStreaming: isStreaming,
            lastAssistantTurnId: lastAssistantTurnId,
            autoScrollEnabled: autoScrollEnabled
        )
        coordinator.scheduleVisibleUserTurnUpdate()
        return scrollView
    }

    /// Report the PROPOSED size, not the document view's full content height.
    /// By default an NSScrollView-backed NSViewRepresentable claims its content
    /// height as its ideal size — so in a long chat it inflates every SwiftUI
    /// ancestor (the chat VStack) far past the window, pushing the composer and
    /// scroll-to-bottom button off the bottom edge. Returning the proposed size
    /// (ideal height 0, fills whatever the layout offers) keeps the scroll view
    /// bounded to the available space and scrolling internally — which is the
    /// whole point of a scroll view. (Renée, 2026-06-13.)
    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: NSScrollView, context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: width, height: 0))
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        ChatPerfTrace.shared.count("table.updateNSView")
        let coordinator = context.coordinator
        coordinator.scrollAnchor.onScrolledToBottom = onScrolledToBottom
        coordinator.scrollAnchor.onScrolledAwayFromBottom = onScrolledAwayFromBottom
        coordinator.sessionExpandedStore = expandedBlocksStore

        coordinator.onVisibleTopUserTurnChanged = onVisibleTopUserTurnChanged
        coordinator.linkContext = linkContext

        // Detect scroll-to-bottom button tap.
        if scrollToBottomTrigger != coordinator.lastScrollToBottomTrigger {
            coordinator.lastScrollToBottomTrigger = scrollToBottomTrigger
            coordinator.scrollAnchor.scrollToBottom(animated: true)
        }

        // Sync any external expand-state changes (e.g. session load resets the store)
        if expandedBlocksStore.expandedIds != coordinator.expandedIds {
            coordinator.expandedIds = expandedBlocksStore.expandedIds
        }

        let rctx = renderingContext(for: coordinator)
        coordinator.lastSwiftUIWidth = max(100, width)
        coordinator.applyBlocks(
            blocks,
            groupHeaderMap: groupHeaderMap,
            context: rctx,
            isStreaming: isStreaming,
            lastAssistantTurnId: lastAssistantTurnId,
            autoScrollEnabled: autoScrollEnabled
        )

        // Detect minimap / find-bar scroll-to-turn request. Runs after
        // applyBlocks so the coordinator maps the request against the
        // current query and block list — a find jump often arrives in the
        // same update as the query change that produced it. The find bar's
        // requests carry an occurrence so long turns scroll to the block
        // containing the current match, not just the turn header (upstream
        // #1969).
        if scrollToTurnTrigger != coordinator.lastScrollToTurnTrigger {
            coordinator.lastScrollToTurnTrigger = scrollToTurnTrigger
            if let turnId = scrollToTurnId {
                if let occurrence = scrollToFindOccurrence {
                    coordinator.scrollToFindMatch(turnId: turnId, occurrence: occurrence)
                } else {
                    coordinator.scrollToTurn(turnId)
                }
            }
        }
        coordinator.scheduleVisibleUserTurnUpdate()

        // Ensure the table column fills the (now-inset) clip view width.
        // Only when the clip width actually changed: `sizeLastColumnToFit`
        // walks the table's layout direction machinery and runs on every
        // updateNSView otherwise (per streaming token), which has shown up
        // in app-hang reports.
        if let tableView = coordinator.tableView {
            let clipWidth = scrollView.contentView.bounds.width
            if coordinator.lastFitColumnClipWidth != clipWidth {
                coordinator.lastFitColumnClipWidth = clipWidth
                tableView.sizeLastColumnToFit()
            }
        }
    }

    /// Break the hover closures (which capture the coordinator) and stop any
    /// further `mouseMoved`/`mouseExited` dispatch when SwiftUI tears down
    /// the representable. Belt-and-suspenders against the launch SIGABRT: a
    /// detached table must not keep firing tracking events into a
    /// tearing-down coordinator (issue #1632).
    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.saveScrollPosition()
        if let table = scrollView.documentView as? HoverTrackingTableView {
            table.onMouseMoved = nil
            table.onMouseExited = nil
        }
    }

    // MARK: - View Factory Helpers

    private func renderingContext(for coordinator: Coordinator) -> CellRenderingContext {
        CellRenderingContext(
            width: coordinator.resolvedContentWidth(swiftUIWidth: max(100, width)),
            agentName: agentName,
            agentAvatar: agentAvatar,
            agentCustomAvatarPath: agentCustomAvatarPath,
            isStreaming: isStreaming,
            lastAssistantTurnId: lastAssistantTurnId,
            theme: theme,
            expandedIds: coordinator.expandedIds,
            onToggleExpand: { [weak coordinator] id in
                coordinator?.toggleExpand(id: id, sessionStore: expandedBlocksStore)
            },
            onHeightMeasured: { [weak coordinator] height, blockId in
                guard let coordinator else { return }
                coordinator.reportMeasuredHeight(height, forBlockId: blockId)
            },
            editingTurnId: editingTurnId,
            editText: editText.map { b in ({ b.wrappedValue }, { b.wrappedValue = $0 }) },
            onConfirmEdit: onConfirmEdit,
            onCancelEdit: onCancelEdit,
            onCopy: onCopy,
            onRegenerate: onRegenerate,
            onEdit: onEdit,
            onDelete: onDelete,
            onSpeak: onSpeak,
            onDeleteMessage: onDeleteMessage,
            onFollowUpTap: onFollowUpTap,
            hasFollowUpsShown: { [weak coordinator] id in
                coordinator?.shownFollowUpBlockIds.contains(id) ?? false
            },
            markFollowUpsShown: { [weak coordinator] id in
                coordinator?.shownFollowUpBlockIds.insert(id)
            },
            hasChartBeenDrawn: { [weak coordinator] id in
                coordinator?.drawnChartBlockIds.contains(id) ?? false
            },
            markChartDrawn: { [weak coordinator] id in
                coordinator?.drawnChartBlockIds.insert(id)
            },
            cachedChartView: { [weak coordinator] id in
                coordinator?.chartViewCache[id]
            },
            cacheChartView: { [weak coordinator] id, view in
                coordinator?.chartViewCache[id] = view
            },
            cachedToolGroupView: { [weak coordinator] id in
                coordinator?.toolGroupViewCache[id]
            },
            cacheToolGroupView: { [weak coordinator] id, view in
                coordinator?.toolGroupViewCache[id] = view
            },
            onUserImagePreview: onUserImagePreview,
            onImagePreviewImage: onImagePreviewImage,
            searchHighlightQuery: searchHighlightQuery,
            sessionRedactions: sessionRedactions,
            searchCurrentTurnId: searchCurrentTurnId,
            searchCurrentOccurrence: searchCurrentOccurrence,
            searchOccurrenceOffset: { [weak coordinator] blockId in
                coordinator?.findOccurrenceOffsets[blockId] ?? 0
            },
            linkContextProvider: { [weak coordinator] in
                coordinator?.linkContext ?? ChatLinkContext()
            }
        )
    }

    // keep a convenience var for compatibility with init path which doesn't have a coordinator ref
    private var renderingContext: CellRenderingContext {
        CellRenderingContext(
            width: max(100, width),
            agentName: agentName,
            agentAvatar: agentAvatar,
            agentCustomAvatarPath: agentCustomAvatarPath,
            isStreaming: isStreaming,
            lastAssistantTurnId: lastAssistantTurnId,
            theme: theme,
            expandedIds: expandedBlocksStore.expandedIds,
            onToggleExpand: { _ in },
            editingTurnId: editingTurnId,
            editText: editText.map { b in ({ b.wrappedValue }, { b.wrappedValue = $0 }) },
            onConfirmEdit: onConfirmEdit,
            onCancelEdit: onCancelEdit,
            onCopy: onCopy,
            onRegenerate: onRegenerate,
            onEdit: onEdit,
            onDelete: onDelete,
            onSpeak: onSpeak,
            onDeleteMessage: onDeleteMessage,
            onUserImagePreview: onUserImagePreview,
            onImagePreviewImage: onImagePreviewImage,
            searchHighlightQuery: searchHighlightQuery,
            sessionRedactions: sessionRedactions,
            searchCurrentTurnId: searchCurrentTurnId,
            searchCurrentOccurrence: searchCurrentOccurrence
        )
    }

    static func makeTableView() -> HoverTrackingTableView {
        let tv = HoverTrackingTableView()
        tv.style = .plain
        tv.headerView = nil
        tv.rowSizeStyle = .custom
        tv.selectionHighlightStyle = .none
        tv.backgroundColor = .clear
        tv.intercellSpacing = .zero
        tv.usesAlternatingRowBackgroundColors = false
        tv.allowsMultipleSelection = false
        tv.allowsEmptySelection = true
        tv.gridStyleMask = []
        // Use the height delegate (tableView(_:heightOfRow:)) instead of
        // usesAutomaticRowHeights to avoid layout cascade on every scroll event.
        tv.usesAutomaticRowHeights = false
        tv.rowHeight = 44  // default fallback; overridden per-row by delegate

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MessageColumn"))
        column.resizingMask = .autoresizingMask
        tv.addTableColumn(column)
        tv.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tv.sizeLastColumnToFit()
        return tv
    }

    static func makeScrollView(documentView: NSView) -> CenteredMessageScrollView {
        let sv = CenteredMessageScrollView()
        sv.documentView = documentView
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.drawsBackground = false
        sv.contentView.drawsBackground = false
        sv.contentInsets = NSEdgeInsets(top: 8, left: 0, bottom: 24, right: 0)
        return sv
    }
}

// MARK: - Coordinator

extension MessageTableRepresentable {

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate {

        // MARK: AppKit References

        weak var tableView: NSTableView?
        weak var scrollView: NSScrollView?
        private(set) var dataSource: NSTableViewDiffableDataSource<MessageSection, String>?
        /// Live per-chat link resolution context (working folder, sandbox mount, artifacts root).
        var linkContext: ChatLinkContext = ChatLinkContext()

        // MARK: Scroll State

        let scrollAnchor = ScrollAnchorManager()
        /// Tracks the last observed trigger value so we only scroll once per tap.
        var lastScrollToBottomTrigger: Int = 0

        /// Last known scroll view width. Used to detect actual frame changes from AppKit layout
        private var lastKnownFrameWidth: CGFloat = 0
        private var frameObserver: NSObjectProtocol?
        private var frameDebounceWork: DispatchWorkItem?

        /// Width last provided by SwiftUI (effectiveContentWidth, already clamped to maxContentWidth).
        /// Used by the frame-change debounce to avoid reading the clip view before tile() has run.
        var lastSwiftUIWidth: CGFloat = 100
        /// Metrics per assistant turn for the Inspect response menu (#2959).
        private var responseStatsByTurn: [UUID: String] = [:]
        /// Content width from the scroll view's last `tile()`, 0 until the
        /// first real layout. Cells must render at this width, not SwiftUI's:
        /// a legacy scroller makes the column narrower than SwiftUI's width,
        /// and any later SwiftUI update would otherwise re-render every cell
        /// wider than its column (upstream #2960).
        private var tiledContentWidth: CGFloat = 0

        func resolvedContentWidth(swiftUIWidth: CGFloat) -> CGFloat {
            tiledContentWidth > 100 ? tiledContentWidth : swiftUIWidth
        }
        /// Clip-view width the table column was last fitted to; gates
        /// `sizeLastColumnToFit` in `updateNSView` to real width changes.
        var lastFitColumnClipWidth: CGFloat = -1

        // MARK: Block State

        /// Ordered block IDs matching the current snapshot.
        private(set) var blockIds: [String] = [] {
            didSet { rebuildRowIndex() }
        }
        /// Row index per block id. Height reports arrive once per nested
        /// child view (every tool-call row, every thinking segment) and each
        /// used to resolve its row with a linear `firstIndex(of:)` over the
        /// whole thread (upstream #3080).
        private var rowIndexByBlockId: [String: Int] = [:]

        private func rebuildRowIndex() {
            var index: [String: Int] = [:]
            index.reserveCapacity(blockIds.count)
            for (row, id) in blockIds.enumerated() where index[id] == nil {
                index[id] = row
            }
            rowIndexByBlockId = index
        }
        /// Block lookup keyed by block ID.
        private(set) var blockLookup: [String: ContentBlock] = [:]

        /// The rows and texts of the reply `blockId` belongs to, when that
        /// reply was cut into several rows.
        func cutReply(containing blockId: String) -> (rows: Set<String>, texts: [String], theme: any ThemeProtocol)? {
            guard let turnId = blockLookup[blockId]?.turnId else { return nil }
            var rows: Set<String> = []
            var texts: [String] = []
            var isCut = false
            for id in blockIds {
                guard let block = blockLookup[id], block.turnId == turnId,
                    case let .paragraph(_, text, _, role) = block.kind, role == .assistant
                else { continue }
                rows.insert(id)
                texts.append(text)
                if block.seamBefore != nil { isCut = true }
            }
            guard isCut, rows.contains(blockId) else { return nil }
            return (rows, texts, ctx.theme)
        }
        /// The block ID currently streaming (for fast-path updates).
        private var streamingBlockId: String?
        /// The assistant turn ID we already scrolled to (fire-once guard).
        private var lastScrolledToTurnId: UUID?

        /// Per-session saved position, written on unmount.
        var scrollPositionStore: ThreadScrollPositionStore?
        /// Position to restore on the first snapshot that has rows.
        var pendingScrollRestore: ThreadScrollPosition?

        /// Restored position held while the remounted table settles. Rows
        /// just above the viewport measure after the restore (shifting the
        /// content under it) and the top inset lands with the first tile, so
        /// the position is re-applied on every change until the hold ends.
        private var heldScrollRestore: ThreadScrollPosition?
        private var restoreHoldDeadline: Date = .distantPast
        private var isReapplyingRestore = false
        private static let restoreHoldDuration: TimeInterval = 1.0

        private func beginRestoreHold(_ position: ThreadScrollPosition) {
            heldScrollRestore = position
            restoreHoldDeadline = Date() + Self.restoreHoldDuration
            scrollAnchor.holdUnpinned = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreHoldDuration) { [weak self] in
                guard let self, Date() >= self.restoreHoldDeadline else { return }
                self.endRestoreHold()
            }
        }

        private func endRestoreHold() {
            guard heldScrollRestore != nil else { return }
            heldScrollRestore = nil
            // Re-evaluates pinned against the settled layout.
            scrollAnchor.holdUnpinned = false
        }

        private func reapplyHeldRestore() {
            // Re-entrancy guard: setting the origin posts a bounds change
            // synchronously, and when the target is past what the clip view
            // allows (content still measuring) its clamp posts another one.
            // Without this, that feedback recursed until the stack overflowed.
            guard let held = heldScrollRestore, !isReapplyingRestore else { return }
            guard Date() < restoreHoldDeadline else {
                endRestoreHold()
                return
            }
            isReapplyingRestore = true
            defer { isReapplyingRestore = false }
            _ = scrollAnchor.restorePosition(held, rowForBlockId: { rowIndexByBlockId[$0] })
        }

        /// The user took over scrolling: stop holding or re-pinning.
        func userDidScroll() {
            scrollAnchor.userWillScroll()
            if heldScrollRestore != nil {
                restoreHoldDeadline = .distantPast
                endRestoreHold()
            }
        }

        /// The user scrolled toward older content: stop following the bottom
        /// until they return to it.
        func userDidScrollUp() {
            scrollAnchor.userScrolledUp()
        }

        /// Home and End.
        func jumpToEdge(top: Bool) {
            userDidScroll()
            guard top else {
                scrollAnchor.scrollToBottom(animated: true)
                return
            }
            scrollAnchor.unpinFromBottom()
            lastScrolledToTurnId = ctx.lastAssistantTurnId
            scrollAnchor.scrollTo(animated: true) { [weak self] in -(self?.scrollView?.contentInsets.top ?? 0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.scheduleVisibleUserTurnUpdate()
            }
        }

        // MARK: Rendering Context

        private var ctx = CellRenderingContext(
            width: 400,
            agentName: "",
            agentAvatar: nil,
            agentCustomAvatarPath: nil,
            isStreaming: false,
            lastAssistantTurnId: nil,
            theme: LightTheme(),
            expandedIds: [],
            onToggleExpand: { _ in },
            editingTurnId: nil,
            editText: nil,
            onConfirmEdit: nil,
            onCancelEdit: nil,
            onCopy: nil,
            onRegenerate: nil,
            onEdit: nil,
            onDelete: nil,
            onSpeak: nil,
            onDeleteMessage: nil,
            onUserImagePreview: nil
        )

        // groupHeaderMap is still needed for hover group resolution
        var groupHeaderMap: [UUID: UUID] = [:]

        // MARK: Hover

        private var hoveredGroupId: UUID?

        // MARK: Expand/Collapse State

        /// Coordinator-owned snapshot of expanded IDs.
        /// Synced from the session store on each updateNSView and updated
        /// immediately when a cell proxy fires onToggle.
        var expandedIds: Set<String> = []
        /// Follow-up rows that already played their entrance animation in
        /// this chat (upstream), so recycled cells don't replay it.
        var shownFollowUpBlockIds: Set<String> = []

        /// Chart block ids that already played their entry animation, and
        /// the chart / tool-group views kept across cell recycles (upstream
        /// #1283). Pruned to the current block ids on each `applyBlocks`.
        var drawnChartBlockIds: Set<String> = []
        var chartViewCache: [String: NativeChartView] = [:]
        var toolGroupViewCache: [String: NativeToolCallGroupView] = [:]

        /// Weak reference to the session-level store for forwarding toggles.
        weak var sessionExpandedStore: ExpandedBlocksStore?

        // (no AnyCancellable subscription needed — expand events flow through the proxy callback)

        // MARK: Row Height Cache

        /// Caches measured row heights to avoid calling fittingSize on every scroll.
        private var heightCache: [String: CGFloat] = [:]
        /// Last height we actually told AppKit about per block, so a scheduled
        /// streaming height update can skip when the row's measured height
        /// hasn't changed since the previous `noteHeightOfRows` call for it.
        private var lastNotedHeight: [String: CGFloat] = [:]

        // MARK: Streaming Height Debounce

        private var streamingHeightWorkItem: DispatchWorkItem?
        private let streamingHeightInterval: TimeInterval = 0.016

        // MARK: Height Note Batching (upstream #3080)

        /// Depth of the enclosing `withHeightNoteBatch` scopes. While > 0,
        /// measured-height reports and `noteRowHeightsChanged` calls only
        /// record which blocks changed; the outermost scope then issues a
        /// single `noteHeightOfRows` for all of them.
        ///
        /// Every nested child view reports its height through
        /// `onHeightChanged` while its parent is still being configured: a
        /// thinking segment on `configure`, each tool-call row on
        /// `configure`, the markdown view again from `layout()`. Each report
        /// used to call `noteHeightOfRows` synchronously, and AppKit answers
        /// that with a row-span recompute from the row to the end of the
        /// table, a table `setFrameSize`, and a scroll-view `tile()` — so
        /// one cell with N children cost N full table relayouts, and
        /// `applyBlocks` repeated that for every reconfigured cell on every
        /// streamed token (upstream Sentry APPLE-MACOS-4M / 1JW / 1JV / 2AS /
        /// 2FM / 1KZ / 1D0 / 1M1). The batch keeps the same end state in the
        /// same run-loop turn, before anything is drawn.
        private var heightNoteBatchDepth = 0
        /// Blocks whose measured height changed inside the current batch.
        /// Keyed by id (not row) so a snapshot applied inside the batch
        /// cannot leave the pending set pointing at the wrong rows.
        private var pendingHeightNoteIds: Set<String> = []

        /// Coalesce every height note issued inside `body` into one
        /// `noteHeightOfRows` when the outermost scope exits.
        @discardableResult
        func withHeightNoteBatch<T>(_ body: () -> T) -> T {
            heightNoteBatchDepth += 1
            let result = body()
            heightNoteBatchDepth -= 1
            if heightNoteBatchDepth == 0 {
                flushPendingHeightNotes()
            }
            return result
        }

        /// Apply the pending height notes now. Called at the end of the
        /// outermost batch, and explicitly before any step that reads the
        /// table's geometry (anchor capture, document tiling, scroll
        /// restore) so those see exactly what the synchronous notes used to
        /// give them.
        private func flushPendingHeightNotes() {
            guard !pendingHeightNoteIds.isEmpty else { return }
            guard let tv = tableView else {
                pendingHeightNoteIds.removeAll()
                return
            }
            var rows = IndexSet()
            for id in pendingHeightNoteIds {
                guard let row = rowIndexByBlockId[id], row < tv.numberOfRows else { continue }
                // A cell can report a transient height mid-configure and its
                // settled one at the end; if that settles back on what AppKit
                // already has, re-noting the row only costs a table relayout.
                // (Upstream #3417.)
                if let h = heightCache[id], let shown = lastNotedHeight[id], abs(h - shown) <= 0.5 { continue }
                rows.insert(row)
            }
            let flushedIds = pendingHeightNoteIds
            pendingHeightNoteIds.removeAll()
            guard !rows.isEmpty else { return }
            ChatPerfTrace.shared.count("heightNotes.flush")
            noteRowHeightsChanged(rows, bypassBatch: true)
            reapplyHeldRestore()
        }

        // MARK: Minimap Tracking

        /// Callback fired when the user-message turn nearest the current
        /// scroll anchor changes. Nil means no user message is near the
        /// anchor (e.g. empty thread).
        var onVisibleTopUserTurnChanged: ((UUID?) -> Void)?
        /// Last value delivered to `onVisibleTopUserTurnChanged` — used to
        /// avoid redundant callbacks during scroll.
        private var lastEmittedUserTurnId: UUID?
        /// Tracks the last observed scroll-to-turn trigger from the view.
        var lastScrollToTurnTrigger: Int = 0
        /// Per-block occurrence offset within the current match's turn
        /// (see `recomputeFindOccurrenceOffsets`).
        private(set) var findOccurrenceOffsets: [String: Int] = [:]
        private var minimapUpdateWork: DispatchWorkItem?
        private let minimapUpdateInterval: TimeInterval = 0.05
        nonisolated(unsafe) private var minimapBoundsObserver: NSObjectProtocol?

        deinit {
            if let observer = minimapBoundsObserver {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        // MARK: - Setup

        func setupDataSource(for tableView: NSTableView) {
            dataSource = NSTableViewDiffableDataSource<MessageSection, String>(
                tableView: tableView
            ) { [weak self] tableView, _, row, itemId in
                self?.dequeueAndConfigure(tableView: tableView, row: row, blockId: itemId)
                    ?? NSView()
            }
            // Snapshots are applied with `animatingDifferences: true` so AppKit
            // diffs rows (insert/remove/move, cell reuse). On AppKit `false`
            // means `reloadData`, which rebuilds every visible cell and hung the
            // main thread on long conversations. An empty animation set keeps
            // the incremental path without any visible row animation (upstream
            // #2922).
            dataSource?.defaultRowAnimation = []
            tableView.delegate = self
        }

        func setupScrollAnchor(
            scrollView: NSScrollView,
            tableView: NSTableView,
            onScrolledToBottom: @escaping () -> Void,
            onScrolledAwayFromBottom: @escaping () -> Void
        ) {
            scrollAnchor.onScrolledToBottom = onScrolledToBottom
            scrollAnchor.onScrolledAwayFromBottom = onScrolledAwayFromBottom
            scrollAnchor.blockIdForRow = { [weak self] row in
                guard let self, row >= 0, row < self.blockIds.count else { return nil }
                return self.blockIds[row]
            }
            scrollAnchor.rowForBlockId = { [weak self] id in
                self?.rowIndexByBlockId[id]
            }
            scrollAnchor.attach(to: scrollView, tableView: tableView)

            // observe actual frame changes from AppKit layout (fires after
            // SwiftUI has resized the hosting scroll view like sidebar toggle)
            scrollView.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScrollViewFrameChange()
                }
            }

            // Separate bounds observer for the minimap: fires on every scroll
            // and updates which user-message marker is "active". Independent
            // from ScrollAnchorManager's observer so we can throttle without
            // affecting pinned-state detection latency.
            let clipView = scrollView.contentView
            clipView.postsBoundsChangedNotifications = true
            minimapBoundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reapplyHeldRestore()
                    self?.scheduleVisibleUserTurnUpdate()
                }
            }
        }

        private func handleScrollViewFrameChange() {
            guard let scrollView else { return }
            // NOTE: this notification fires before AppKit calls tile(), so the
            // clip view width here is the pre-inset raw value — used only for
            // change detection, not for ctx.width assignment.
            let rawWidth = scrollView.contentView.bounds.width
            guard abs(rawWidth - lastKnownFrameWidth) > 1.0 else {
                return
            }
            // The first real frame after mount is not a resize: cells are
            // already configured for SwiftUI's width and `tile()` sizes the
            // column. Reconfiguring here re-wrapped every visible message on
            // each tab switch (the column snapped from the tiled content width
            // to `lastSwiftUIWidth` ~150 ms later). Record it and stop.
            let isFirstFrame = lastKnownFrameWidth == 0
            lastKnownFrameWidth = rawWidth
            if isFirstFrame {
                return
            }

            scheduleWidthReconfigure()
        }

        /// `tile()` laid the column out at a new width (window resize, or a
        /// legacy scroller appearing/disappearing). Reconfigure the cells
        /// only if they were rendered for a different width, so overlay
        /// scrollers (where the two always agree) keep the no-rewrap mount.
        func tiledContentWidthDidChange(_ width: CGFloat) {
            guard width > 100 else { return }
            tiledContentWidth = width
            guard abs(ctx.width - width) > 1.0 else { return }
            scheduleWidthReconfigure()
        }

        /// Reconfigure every cell for the current content width once the
        /// width stops changing, to avoid expensive per-frame work.
        private func scheduleWidthReconfigure() {
            frameDebounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, let tableView else { return }
                // By now tile() has run, so prefer its content width (which
                // accounts for a legacy scroller) over SwiftUI's.
                let contentWidth = self.resolvedContentWidth(swiftUIWidth: self.lastSwiftUIWidth)
                self.ctx.width = contentWidth
                self.heightCache.removeAll()
                if let col = tableView.tableColumns.first {
                    col.width = contentWidth
                }
                self.reconfigureAllCellsFromLookup(self.blockLookup)
                self.reapplyHeldRestore()
            }
            frameDebounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }

        func setupHoverTracking(on tableView: HoverTrackingTableView) {
            tableView.onMouseMoved = { [weak self] event in
                self?.handleMouseMoved(with: event)
            }
            tableView.onMouseExited = { [weak self] in
                self?.setHoveredGroup(nil)
            }
        }

        /// Called by a cell proxy when the user toggles an expand/collapse item.
        /// Forwards the toggle to the session store and invalidates the row height.
        func toggleExpand(id: String, sessionStore: ExpandedBlocksStore) {
            sessionStore.toggle(id)
            expandedIds = sessionStore.expandedIds

            // find row: the block itself, a tool call inside its group, or
            // either nested in an activity roll-up (upstream rendersToggleId)
            let row = blockIds.firstIndex(where: { bid in
                blockLookup[bid]?.rendersToggleId(id) ?? false
            })

            if let row {
                let blockId = blockIds[row]
                // The clicked header stays where it is while the row opens or
                // closes, instead of being carried along with the bottom.
                scrollAnchor.beginHoldingPosition()
                let expanding = expandedIds.contains(id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.scrollAnchor.endHoldingPosition(resumeFollowing: !expanding)
                }
                heightCache.removeValue(forKey: blockId)
                if let cell = tableView?.view(atColumn: 0, row: row, makeIfNecessary: false) as? NativeMessageCellView,
                    let block = blockLookup[blockId]
                {
                    configureCell(cell, with: block)
                }
                // let the hosting view settle before re-measuring
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.noteRowHeightsChanged(IndexSet(integer: row))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.noteRowHeightsChanged(IndexSet(integer: row))
                }
            }
        }

        /// Tell the table to re-measure all currently visible rows.
        private func noteVisibleRowHeightsChanged() {
            guard let tableView else { return }
            let visible = tableView.rows(in: tableView.visibleRect)
            guard visible.length > 0 else { return }
            let rows = IndexSet(integersIn: visible.location ..< visible.location + visible.length)
            for row in rows {
                if row < blockIds.count {
                    heightCache.removeValue(forKey: blockIds[row])
                }
            }
            noteRowHeightsChanged(rows)
        }

        /// Re-measure specific rows without animation.
        private func noteRowHeightsChanged(_ rows: IndexSet, bypassBatch: Bool = false) {
            guard let tableView else { return }
            // Inside a batch, a note joins the pending set and lands with the
            // batch's single `noteHeightOfRows` (upstream #3080; Intel has no
            // animated notes, which upstream lets through).
            if heightNoteBatchDepth > 0, !bypassBatch {
                for row in rows where row < blockIds.count {
                    pendingHeightNoteIds.insert(blockIds[row])
                }
                return
            }
            ChatPerfTrace.shared.count("noteHeightOfRows")
            ChatPerfTrace.shared.count("noteHeightOfRows.rows", rows.count)
            for row in rows where row < blockIds.count {
                let bid = blockIds[row]
                if let h = heightCache[bid] { lastNotedHeight[bid] = h }
            }
            scrollAnchor.keepingVisibleContent(whileChanging: rows) {
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0
                tableView.noteHeightOfRows(withIndexesChanged: rows)
                NSAnimationContext.endGrouping()
            }
        }

        // MARK: - Apply Blocks (Main Entry Point)

        /// Called from both `makeNSView` and `updateNSView`. Determines which
        /// update path to take:
        ///   1. No-change early return
        ///   2. In-place update (reconfigure changed cells directly)
        ///   3. Full snapshot (diffable data source apply + scroll anchoring)
        func applyBlocks(
            _ blocks: [ContentBlock],
            groupHeaderMap: [UUID: UUID],
            context: CellRenderingContext,
            isStreaming: Bool,
            lastAssistantTurnId: UUID?,
            autoScrollEnabled: Bool
        ) {
            ChatPerfTrace.shared.time("applyBlocks") {
                // One batch for the whole update: every cell configured and
                // every child height reported in here is noted to the table
                // once, when this scope exits (or at the explicit flushes in
                // `applyFullSnapshot` before geometry is read).
                withHeightNoteBatch {
                    applyBlocksImpl(
                        blocks,
                        groupHeaderMap: groupHeaderMap,
                        context: context,
                        isStreaming: isStreaming,
                        lastAssistantTurnId: lastAssistantTurnId,
                        autoScrollEnabled: autoScrollEnabled
                    )
                }
            }
        }

        private func applyBlocksImpl(
            _ blocks: [ContentBlock],
            groupHeaderMap: [UUID: UUID],
            context: CellRenderingContext,
            isStreaming: Bool,
            lastAssistantTurnId: UUID?,
            autoScrollEnabled: Bool
        ) {
            // Keep the measured values for Inspect response (upstream #2959),
            // including restored chats whose request log has expired. Refresh
            // before the no-change path: final statistics can arrive without
            // another text delta.
            responseStatsByTurn.removeAll(keepingCapacity: true)
            for block in blocks {
                if case let .generationStats(ttft, rate, count, unclosed, total) = block.kind {
                    responseStatsByTurn[block.turnId] = NativeStatsView.statsText(
                        ttft: ttft, tokensPerSecond: rate, tokenCount: count,
                        unclosedReasoning: unclosed, totalDuration: total
                    )
                }
            }
            // Only an incomplete-response warning needs a visible footer row.
            // The original blocks and persisted generation measurements remain
            // unchanged; this filters the table's presentation only.
            let blocks = blocks.filter { block in
                if case let .generationStats(_, _, _, unclosed, _) = block.kind { return unclosed }
                return true
            }
            let widthChanged = abs(ctx.width - context.width) > 1.0
            let expandedIdsChanged = context.expandedIds != ctx.expandedIds
            let previousEditingTurnId = ctx.editingTurnId
            let previousSearchHighlightQuery = ctx.searchHighlightQuery
            let previousSessionRedactions = ctx.sessionRedactions
            let previousSearchCurrentTurnId = ctx.searchCurrentTurnId
            let previousSearchCurrentOccurrence = ctx.searchCurrentOccurrence
            let previousStreaming = ctx.isStreaming
            // The update that ends a reply adds its footer, which eases in too.
            scrollAnchor.easesFollowing = isStreaming || previousStreaming
            let previousLastAssistantTurnId = ctx.lastAssistantTurnId
            // NSView backed cells snapshot the theme
            // imperatively in configure(...). wen the user edits the theme
            // mid-conversation, blocks/IDs don't change and Path 1 would
            // early return thus leaving on-screen cells with stale avatar size /
            // fonts. capture the previous theme so we can force a reconfigure
            // (and height-cache flush) like the width change path does
            let previousThemeConfig = ctx.theme.customThemeConfig
            // The global font zoom lives on the theme instance, not in the
            // config, so compare it separately or zoom-only changes are
            // missed. Upstream 1b955c2b.
            let previousFontScale = (ctx.theme as? CustomizableTheme)?.fontScale

            // if width changed, invalidate the entire height cache
            if widthChanged { heightCache.removeAll() }

            ctx = context
            self.groupHeaderMap = groupHeaderMap

            let themeChanged =
                previousThemeConfig != context.theme.customThemeConfig
                || previousFontScale != (context.theme as? CustomizableTheme)?.fontScale
            if themeChanged { heightCache.removeAll() }

            // Editing state lives in the context, not in the blocks themselves.
            // Reconfigure affected cells immediately so the UI responds without
            // waiting for a block-level change.
            if context.editingTurnId != previousEditingTurnId {
                reconfigureCellsForTurn(previousEditingTurnId)
                reconfigureCellsForTurn(context.editingTurnId)
            }

            // Find-highlight query also lives in the context, not the blocks.
            // Keep per-block occurrence offsets fresh before any repaint so
            // the current-match translation in the cells never reads stale
            // offsets (block texts grow on every streaming delta).
            recomputeFindOccurrenceOffsets(blocks: blocks)
            // Repaint every materialized cell when the query changes so
            // matches highlight (and un-highlight on close) immediately.
            if context.searchHighlightQuery != previousSearchHighlightQuery
                || context.sessionRedactions != previousSessionRedactions
            {
                // Privacy Filter highlights live in the context too: a send
                // that redacted something repaints the bubbles.
                reconfigureAllCellsFromLookup(blockLookup)
            } else if context.searchCurrentTurnId != previousSearchCurrentTurnId
                || context.searchCurrentOccurrence != previousSearchCurrentOccurrence
            {
                // Same query, different current match — only the two affected
                // turns need repainting.
                reconfigureCellsForTurn(previousSearchCurrentTurnId)
                if context.searchCurrentTurnId != previousSearchCurrentTurnId {
                    reconfigureCellsForTurn(context.searchCurrentTurnId)
                }
            }

            let newIds = blocks.map(\.id)
            // Drop chart-animation marks and cached views for blocks that
            // left the thread (chat switch / session reload).
            if newIds != blockIds {
                if !drawnChartBlockIds.isEmpty {
                    drawnChartBlockIds.formIntersection(newIds)
                }
                if !chartViewCache.isEmpty || !toolGroupViewCache.isEmpty {
                    let newIdSet = Set(newIds)
                    for key in chartViewCache.keys where !newIdSet.contains(key) {
                        chartViewCache[key]?.removeFromSuperview()
                        chartViewCache.removeValue(forKey: key)
                    }
                    for key in toolGroupViewCache.keys where !newIdSet.contains(key) {
                        toolGroupViewCache[key]?.removeFromSuperview()
                        toolGroupViewCache.removeValue(forKey: key)
                    }
                }
                // Drop measured heights for blocks that left the thread
                // (upstream #1901) — without this, chat switches / session
                // reloads accumulate stale entries until a width or theme
                // change wipes the cache.
                if !heightCache.isEmpty || !lastNotedHeight.isEmpty {
                    let newIdSet = Set(newIds)
                    for key in heightCache.keys where !newIdSet.contains(key) {
                        heightCache.removeValue(forKey: key)
                    }
                    for key in lastNotedHeight.keys where !newIdSet.contains(key) {
                        lastNotedHeight.removeValue(forKey: key)
                    }
                }
            }
            // Use uniquingKeysWith instead of uniqueKeysWithValues to avoid a
            // precondition crash if block IDs collide (e.g. stale memoizer cache
            // during session restore). Last-write-wins preserves correct behavior.
            let newLookup = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            let newStreamingBlockId = Self.detectStreamingBlockId(in: blocks, isStreaming: isStreaming)

            // Detect streaming-ended transition before any state mutations.
            let streamingJustEnded = streamingBlockId != nil && newStreamingBlockId == nil
            let previousStreamingBlockId = streamingBlockId

            // If the streaming block changed, flush the pending height update
            // so the old row settles. If streaming ended entirely, just cancel
            // the pending work — the post-streaming fix will do a single
            // authoritative measurement with final content, avoiding a
            // double-snap from stale-then-final heights.
            if streamingBlockId != nil, newStreamingBlockId != streamingBlockId {
                if streamingJustEnded {
                    streamingHeightWorkItem?.cancel()
                    streamingHeightWorkItem = nil
                } else {
                    flushPendingHeightUpdate()
                }
            }

            // --- Path 1: No-change early return ---
            if !widthChanged, newIds == blockIds, !hasContentChanges(newLookup: newLookup) {
                ChatPerfTrace.shared.count("applyBlocks.path1.noChange")
                let contextAffectsCells =
                    previousStreaming != context.isStreaming
                    || previousLastAssistantTurnId != context.lastAssistantTurnId
                    || expandedIdsChanged
                    || themeChanged
                if contextAffectsCells {
                    reconfigureAllCellsFromLookup(newLookup)
                    if themeChanged {
                        // theme changes can alter cell intrinsic size (avatar
                        // diameter, name font size) so re-measure rows too
                        let allRows = IndexSet(integersIn: 0 ..< blockIds.count)
                        if !allRows.isEmpty { noteRowHeightsChanged(allRows) }
                    }
                }
                streamingBlockId = newStreamingBlockId
                return
            }

            // --- Path 1b: width-only (same IDs, same block data) ---
            // Path 3 applies a snapshot but only reconfigures rows whose ContentBlock
            // changed; when only SwiftUI's layout width changes (e.g. sidebar toggle),
            // stableChangedIds is empty so cells would keep stale layout width until
            // some later content update — visible as a gap on the first resize.
            if widthChanged, newIds == blockIds, !hasContentChanges(newLookup: newLookup) {
                ChatPerfTrace.shared.count("applyBlocks.path1b.widthOnly")
                blockLookup = newLookup
                streamingBlockId = newStreamingBlockId
                reconfigureAllCellsFromLookup(newLookup)
                return
            }

            // --- Path 2: In-place update (IDs unchanged, content changed) ---
            if !widthChanged, newIds == blockIds {
                ChatPerfTrace.shared.count("applyBlocks.path2.inPlace")
                if themeChanged {
                    // theme edits affect every cell, not just content-changed
                    // ones. reconfigure all and re-measure heights
                    reconfigureAllCellsFromLookup(newLookup)
                    let allRows = IndexSet(integersIn: 0 ..< blockIds.count)
                    if !allRows.isEmpty { noteRowHeightsChanged(allRows) }
                } else {
                    reconfigureChangedCells(newLookup: newLookup, streamId: newStreamingBlockId)
                }
                blockLookup = newLookup
                streamingBlockId = newStreamingBlockId
                return
            }

            // --- Path 3: Full snapshot ---
            ChatPerfTrace.shared.count("applyBlocks.path3.fullSnapshot")
            applyFullSnapshot(
                newIds: newIds,
                newLookup: newLookup,
                newStreamingBlockId: newStreamingBlockId,
                lastAssistantTurnId: lastAssistantTurnId,
                autoScrollEnabled: autoScrollEnabled,
                isStreaming: isStreaming,
                streamingJustEnded: streamingJustEnded,
                previousStreamingBlockId: previousStreamingBlockId
            )
            // Snapshot only reconfigures cells whose ContentBlock changed.
            // cells reused for unchanged blocks would keep stale theme
            if themeChanged {
                reconfigureAllCellsFromLookup(newLookup)
                let allRows = IndexSet(integersIn: 0 ..< blockIds.count)
                if !allRows.isEmpty { noteRowHeightsChanged(allRows) }
            }
        }

        // MARK: - Update Paths (Private)

        private func hasContentChanges(newLookup: [String: ContentBlock]) -> Bool {
            for id in blockIds {
                if newLookup[id] != blockLookup[id] { return true }
            }
            return false
        }

        /// Path 2: Reconfigure all cells whose content changed without a snapshot reapply.
        /// Streaming cells get debounced height updates; others update height immediately.
        private func reconfigureChangedCells(newLookup: [String: ContentBlock], streamId: String?) {
            guard let tableView else { return }
            var nonStreamingRows = IndexSet()
            var reconfigured = 0

            for (index, id) in blockIds.enumerated() {
                guard newLookup[id] != blockLookup[id],
                    let block = newLookup[id],
                    let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? NativeMessageCellView
                else { continue }

                // Invalidate height cache for changed block. The streaming row
                // is the exception: its cell reports its real measured height
                // via `reportMeasuredHeight`, and the dedup check in
                // `scheduleStreamingHeightUpdate` compares `heightCache[bid]`
                // against `lastNotedHeight[bid]` — wiping the cache breaks that
                // comparison and causes a `noteHeightOfRows` per token
                // (upstream #1272).
                if id != streamId {
                    heightCache.removeValue(forKey: id)
                }
                configureCell(cell, with: block)
                reconfigured += 1

                if id == streamId {
                    scheduleStreamingHeightUpdate(row: index)
                } else {
                    nonStreamingRows.insert(index)
                }
            }

            ChatPerfTrace.shared.count("reconfigureChangedCells.rows", reconfigured)
            if !nonStreamingRows.isEmpty {
                noteRowHeightsChanged(nonStreamingRows)
            }
        }

        /// Path 3: Apply a new diffable snapshot and handle scroll anchoring.
        /// After the snapshot is applied, existing cells whose content changed
        /// (but whose ID survived the diff) are reconfigured in place so
        /// tool-call rows update without cell destruction/recreation.
        private func applyFullSnapshot(
            newIds: [String],
            newLookup: [String: ContentBlock],
            newStreamingBlockId: String?,
            lastAssistantTurnId: UUID?,
            autoScrollEnabled: Bool,
            isStreaming: Bool,
            streamingJustEnded: Bool = false,
            previousStreamingBlockId: String? = nil
        ) {
            let oldLookup = blockLookup
            let oldIdSet = Set(blockIds)

            // Deduplicate IDs to prevent NSDiffableDataSource assertion failure.
            // Duplicates can arise from stale BlockMemoizer cache during session restore.
            // Keep the *last* occurrence of each ID so row position aligns with
            // newLookup's last-write-wins dictionary semantics.
            var seenIds = Set<String>()
            seenIds.reserveCapacity(newIds.count)
            let uniqueIds = Array(
                newIds.reversed().filter { seenIds.insert($0).inserted }.reversed()
            )

            // Save the anchor while `blockIds` still matches the table's
            // rows, so it records the block the reader is actually on
            // (upstream #2909). Heights noted earlier in this update must be
            // in the table first: the anchor is read from row rects.
            flushPendingHeightNotes()
            let wasPinnedToBottom = scrollAnchor.isPinnedToBottom
            scrollAnchor.saveAnchor()

            blockLookup = newLookup
            blockIds = uniqueIds
            streamingBlockId = newStreamingBlockId

            let stableChangedIds = uniqueIds.filter { id in
                oldIdSet.contains(id) && newLookup[id] != oldLookup[id]
            }

            var snapshot = NSDiffableDataSourceSnapshot<MessageSection, String>()
            snapshot.appendSections([.main])
            snapshot.appendItems(uniqueIds, toSection: .main)

            // `animatingDifferences: true` + `defaultRowAnimation = []` (see
            // setupDataSource): incremental insert/remove/move with cell reuse
            // and no visible animation. AppKit applies the diff synchronously,
            // so the follow-up work runs straight after the call returns.
            //
            // Deliberately NOT in the apply completion handler: AppKit invokes
            // that handler from inside its own `endUpdates`, and any
            // `noteHeightOfRows` issued from there (the reconfigure and the
            // post-streaming height fix both do) opens a nested
            // begin/endUpdates that re-runs the same completion — unbounded
            // recursion and a stack overflow. Running here, outside AppKit's
            // update transaction, the row updates are already committed and
            // `noteHeightOfRows` is an ordinary call.
            dataSource?.apply(snapshot, animatingDifferences: true)

            if !stableChangedIds.isEmpty {
                var reconfiguredRows = IndexSet()
                for id in stableChangedIds {
                    if let row = rowIndexByBlockId[id],
                        let block = blockLookup[id],
                        let cell = tableView?.view(
                            atColumn: 0,
                            row: row,
                            makeIfNecessary: false
                        ) as? NativeMessageCellView
                    {
                        heightCache.removeValue(forKey: id)
                        configureCell(cell, with: block)
                        reconfiguredRows.insert(row)
                    }
                }
                if !reconfiguredRows.isEmpty {
                    noteRowHeightsChanged(reconfiguredRows)
                }
            }

            // Every cell AppKit built or we reconfigured during the apply
            // reported its measured height into the pending set; note them
            // all in one call before the document frame is read.
            flushPendingHeightNotes()

            // Unlike `reloadData`, the incremental apply defers the
            // document-frame recalculation; the scroll handlers below read
            // `documentView.frame.height`, so tile now.
            tableView?.tile()

            handlePostSnapshotScroll(
                lastAssistantTurnId: lastAssistantTurnId,
                autoScrollEnabled: autoScrollEnabled,
                wasPinnedToBottom: wasPinnedToBottom,
                isStreaming: isStreaming
            )

            // When streaming ends, the last throttled height measurement
            // may not reflect the final content. Reconfigure the cell and
            // schedule a deferred re-measurement after the hosting view's
            // layout has settled, then re-pin scroll position.
            if streamingJustEnded, let streamId = previousStreamingBlockId,
                let row = rowIndexByBlockId[streamId]
            {
                schedulePostStreamingHeightFix(
                    streamId: streamId,
                    row: row,
                    wasPinnedToBottom: wasPinnedToBottom
                )
            }
        }

        /// Post-snapshot scroll: a new exchange (its assistant header just
        /// appeared) glides to the bottom and follows it; following stays at
        /// the bottom; otherwise the anchor is restored.
        /// `wasPinnedToBottom` must be captured before `apply()` since the
        /// snapshot may shift bounds first.
        ///
        /// The new-exchange scroll is gated on `isStreaming`: at completion,
        /// `completeRunCleanup` trims a trailing empty assistant turn, which
        /// shifts `lastAssistantTurnId` back to an earlier turn whose header
        /// still exists. Without the gate that re-fires the scroll and yanks
        /// a reader who has scrolled away.
        private func handlePostSnapshotScroll(
            lastAssistantTurnId: UUID?,
            autoScrollEnabled: Bool,
            wasPinnedToBottom: Bool,
            isStreaming: Bool
        ) {
            // First snapshot after a remount (tab switch): put the reader back
            // where they left this session. A pinned reader takes the normal
            // bottom path below; a restore whose block is gone falls through
            // (upstream #2911).
            if let restore = pendingScrollRestore, !blockIds.isEmpty {
                pendingScrollRestore = nil
                if !restore.isPinnedToBottom,
                    scrollAnchor.restorePosition(restore, rowForBlockId: { rowIndexByBlockId[$0] })
                {
                    // Keep the next streaming snapshot from homing to the
                    // current turn's header and undoing the restore.
                    lastScrolledToTurnId = lastAssistantTurnId
                    beginRestoreHold(restore)
                    return
                }
            }

            if autoScrollEnabled, isStreaming, let turnId = lastAssistantTurnId,
                turnId != lastScrolledToTurnId
            {
                lastScrolledToTurnId = turnId
                if rowIndexByBlockId["header-\(turnId.uuidString)"] != nil {
                    scrollAnchor.scrollToBottom(animated: true)
                    return
                }
            }
            if wasPinnedToBottom {
                if scrollAnchor.easesFollowing {
                    scrollAnchor.followAppendedRows()
                } else {
                    scrollAnchor.scrollToBottom()
                }
            } else {
                scrollAnchor.restoreAnchor()
            }
        }

        /// Record the reading position on the session so the next mount
        /// (after a tab switch) can restore it. Called on unmount.
        func saveScrollPosition() {
            // A mount that never showed rows has nothing new to say; keep the
            // earlier saved position instead of wiping it.
            guard !blockIds.isEmpty else { return }
            let position = scrollAnchor.capturePosition { row in
                row >= 0 && row < blockIds.count ? blockIds[row] : nil
            }
            scrollPositionStore?.position = position
        }

        // MARK: - Cell Factory

        private func dequeueAndConfigure(tableView: NSTableView, row: Int, blockId: String) -> NSView {
            let cell: NativeMessageCellView
            if let reused = tableView.makeView(
                withIdentifier: NativeMessageCellView.reuseId,
                owner: nil
            ) as? NativeMessageCellView {
                cell = reused
            } else {
                cell = NativeMessageCellView(frame: .zero)
                cell.identifier = NativeMessageCellView.reuseId
            }

            if let block = blockLookup[blockId] {
                configureCell(cell, with: block)
            }
            return cell
        }

        private func configureCell(_ cell: NativeMessageCellView, with block: ContentBlock) {
            ChatPerfTrace.shared.time("configureCell") {
                // A cell's nested children each report a height while it is
                // configured (one per tool-call row, per thinking segment);
                // note the row once for the whole configure.
                withHeightNoteBatch {
                    let groupId = groupHeaderMap[block.turnId] ?? block.turnId
                    var context = ctx
                    context.expandedIds = expandedIds
                    context.isTurnHovered = hoveredGroupId == groupId
                    context.responseStatsForTurn = { [weak self] in self?.responseStatsByTurn[$0] }
                    cell.configure(block: block, context: context)
                }
            }
        }

        // MARK: - Context-Driven Reconfiguration

        private func reconfigureCellsForTurn(_ turnId: UUID?) {
            guard let turnId, let tableView else { return }
            withHeightNoteBatch {
                var affectedRows = IndexSet()
                for (index, blockId) in blockIds.enumerated() {
                    guard let block = blockLookup[blockId], block.turnId == turnId else { continue }
                    if let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false)
                        as? NativeMessageCellView
                    {
                        heightCache.removeValue(forKey: blockId)
                        configureCell(cell, with: block)
                    }
                    affectedRows.insert(index)
                }
                guard !affectedRows.isEmpty else { return }
                noteRowHeightsChanged(affectedRows)
            }
        }

        /// Reconfigure every visible row when block data is unchanged but `CellRenderingContext` changed
        /// (e.g. `isStreaming`, `lastAssistantTurnId`).
        private func reconfigureAllCellsFromLookup(_ newLookup: [String: ContentBlock]) {
            guard let tableView else { return }
            withHeightNoteBatch {
                var affectedRows = IndexSet()
                for (index, id) in blockIds.enumerated() {
                    guard let block = newLookup[id],
                        let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false)
                            as? NativeMessageCellView
                    else { continue }
                    heightCache.removeValue(forKey: id)
                    configureCell(cell, with: block)
                    affectedRows.insert(index)
                }
                guard !affectedRows.isEmpty else { return }
                ChatPerfTrace.shared.count("reconfigureAllCells.rows", affectedRows.count)
                noteRowHeightsChanged(affectedRows)
            }
        }

        // MARK: - Streaming Height Updates

        private func scheduleStreamingHeightUpdate(row: Int) {
            // Leading-edge throttle (upstream #1272): if a work item is already
            // pending, let it fire on its scheduled tick instead of
            // cancel-and-reschedule. Tokens arriving faster than
            // `streamingHeightInterval` would otherwise starve the work item
            // indefinitely — the user sees text growing below the viewport
            // because scrollToBottom never runs until streaming pauses.
            if streamingHeightWorkItem != nil { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.streamingHeightWorkItem = nil
                guard let tv = self.tableView, row < tv.numberOfRows else { return }
                ChatPerfTrace.shared.count("streamingHeightUpdate.fire")

                // skip when the measured height didn't actually change since the
                // last noteHeightOfRows for this row. Happens constantly when
                // tokens land within the current last line — height is identical
                // yet we'd otherwise cascade-repaint every row below it and
                // damage the full clip view via scrollToBottom
                if row < self.blockIds.count {
                    let bid = self.blockIds[row]
                    if let h = self.heightCache[bid], let noted = self.lastNotedHeight[bid],
                        abs(h - noted) < 0.5
                    {
                        ChatPerfTrace.shared.count("streamingHeightUpdate.skipped")
                        return
                    }
                }

                self.noteRowHeightsChanged(IndexSet(integer: row))
            }
            streamingHeightWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + streamingHeightInterval, execute: work)
        }

        private func flushPendingHeightUpdate() {
            guard let work = streamingHeightWorkItem else { return }
            work.cancel()
            streamingHeightWorkItem = nil

            guard let tv = tableView, let streamId = streamingBlockId,
                let row = rowIndexByBlockId[streamId],
                row < tv.numberOfRows
            else { return }

            noteRowHeightsChanged(IndexSet(integer: row))
        }

        /// After streaming ends, reconfigure the previously streaming cell
        /// with its final content and re-measure its height in one shot.
        /// Called from the snapshot-apply completion handler so it runs
        /// *after* the diffable data source has finished updating.
        private func schedulePostStreamingHeightFix(streamId: String, row: Int, wasPinnedToBottom: Bool) {
            guard let block = blockLookup[streamId],
                let tv = tableView, row < tv.numberOfRows
            else { return }

            // Reconfigure the cell with final content (isStreaming: false).
            // Path 3's snapshot apply doesn't reconfigure cells whose IDs
            // haven't changed, so the cell may still show stale state.
            withHeightNoteBatch {
                if let cell = tv.view(atColumn: 0, row: row, makeIfNecessary: false) as? NativeMessageCellView {
                    heightCache.removeValue(forKey: streamId)
                    configureCell(cell, with: block)
                }
                noteRowHeightsChanged(IndexSet(integer: row))
            }

            if wasPinnedToBottom {
                scrollAnchor.scrollToBottom()
            }
        }

        // MARK: - Hover Tracking

        private func handleMouseMoved(with event: NSEvent) {
            ChatPerfTrace.shared.count("hover.mouseMoved")
            guard let tableView else { return setHoveredGroup(nil) }
            let point = tableView.convert(event.locationInWindow, from: nil)
            let row = tableView.row(at: point)

            guard row >= 0, row < blockIds.count,
                let block = blockLookup[blockIds[row]]
            else {
                return setHoveredGroup(nil)
            }
            // Assistant turns expose their actions via a pinned footer row
            // (see ContentBlockKind.assistantActions)
            // hovering them must not
            // trigger per-row reconfigures.
            // Clearing hover also tears down any
            // lingering user-turn hover if the cursor just moved off one
            if block.role == .assistant {
                return setHoveredGroup(nil)
            }
            setHoveredGroup(groupHeaderMap[block.turnId] ?? block.turnId)
        }

        private func setHoveredGroup(_ newGroupId: UUID?) {
            guard hoveredGroupId != newGroupId else { return }
            ChatPerfTrace.shared.count("hover.groupChanged")
            let oldGroupId = hoveredGroupId
            hoveredGroupId = newGroupId

            guard let tableView else { return }
            let range = tableView.rows(in: tableView.visibleRect)
            var reconfiguredRows = 0
            var fastPathRows = 0
            withHeightNoteBatch {
                for row in range.location ..< (range.location + range.length) {
                    guard row < blockIds.count,
                        let block = blockLookup[blockIds[row]]
                    else { continue }
                    let groupId = groupHeaderMap[block.turnId] ?? block.turnId
                    guard groupId == oldGroupId || groupId == newGroupId else { continue }
                    guard
                        let cell = tableView.view(
                            atColumn: 0,
                            row: row,
                            makeIfNecessary: false
                        ) as? NativeMessageCellView
                    else { continue }

                    // for header rows, use the fast hover path
                    if case .header = block.kind {
                        cell.setTurnHovered(groupId == newGroupId)
                        fastPathRows += 1
                    } else {
                        configureCell(cell, with: block)
                        reconfiguredRows += 1
                    }
                }
            }
            ChatPerfTrace.shared.count("hover.fastPathRows", fastPathRows)
            ChatPerfTrace.shared.count("hover.reconfigureRows", reconfiguredRows)
        }

        // MARK: - NSTableViewDelegate

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        /// Height delegate — avoids Auto Layout cascade on every scroll event.
        /// Returns cached heights where available, otherwise uses the estimator.
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard row < blockIds.count,
                let block = blockLookup[blockIds[row]]
            else { return 44 }

            // return cached height if we have it
            if let cached = heightCache[block.id] {
                lastNotedHeight[block.id] = cached  // #3417: AppKit now has this height
                return cached
            }

            // `expandedIds` is the sole source of truth and the thinking blocks
            // start collapsed by default and open only when the user taps
            let isExpanded = expandedIds.contains(block.id)
            let h = NativeCellHeightEstimator.estimatedHeight(
                for: block,
                width: ctx.width,
                theme: ctx.theme,
                isExpanded: isExpanded
            )
            heightCache[block.id] = h
            lastNotedHeight[block.id] = h  // #3417
            return h
        }

        /// Called by a cell after it has laid out, to update the height cache
        /// and invalidate the row's height in AppKit when needed.
        ///
        /// Delta is computed against `lastNotedHeight` (what AppKit currently
        /// has laid out) rather than `heightCache`. Cache entries get wiped
        /// by frame-width changes (line ~468) and `toggleExpand` even when
        /// AppKit's laid-out height is still correct; using the cache as the
        /// baseline produced spurious `noteHeightOfRows` calls — each one
        /// shifts visible content. Routing through `noteRowHeightsChanged`
        /// picks up the anchor preservation so the visible top doesn't jump.
        ///
        /// 0.5pt threshold (was 2pt): short rows like the user bubble corner
        /// stroke clipped before the next scroll at the coarser threshold.
        func reportMeasuredHeight(_ height: CGFloat, forBlockId blockId: String, row: Int) {
            guard let tv = tableView else { return }
            // Inside a batch (any `applyBlocks` / cell configure): record
            // the height and let the batch note the row once. Rows AppKit
            // is still inserting (row >= numberOfRows during a snapshot
            // apply) are resolved again at flush time, after the apply
            // (upstream #3080). Same baseline as below: what AppKit laid out.
            if heightNoteBatchDepth > 0 {
                let laidOut = lastNotedHeight[blockId] ?? heightCache[blockId] ?? 0
                heightCache[blockId] = height
                if abs(laidOut - height) > 0.5 {
                    pendingHeightNoteIds.insert(blockId)
                }
                return
            }
            guard row < tv.numberOfRows else { return }
            let laidOut = lastNotedHeight[blockId] ?? heightCache[blockId] ?? 0
            heightCache[blockId] = height
            if abs(laidOut - height) > 0.5 {
                noteRowHeightsChanged(IndexSet(integer: row))
                reapplyHeldRestore()
            }
        }

        /// Overload called from native cells that only know their blockId.
        /// Looks up the row from the coordinator's blockIds array.
        func reportMeasuredHeight(_ height: CGFloat, forBlockId blockId: String) {
            guard let row = rowIndexByBlockId[blockId] else { return }
            reportMeasuredHeight(height, forBlockId: blockId, row: row)
        }

        // MARK: - Helpers

        // MARK: - Minimap: active-turn tracking

        /// Throttled update — coalesces rapid scroll events.
        func scheduleVisibleUserTurnUpdate() {
            minimapUpdateWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.updateVisibleUserTurn() }
            minimapUpdateWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + minimapUpdateInterval, execute: work)
        }

        /// Pick the user-message turn whose row is closest to (but not below)
        /// an anchor point ~20% down the visible rect. Falls back to the
        /// first user message below the anchor if none above.
        private func updateVisibleUserTurn() {
            guard let tableView, let scrollView else { return }
            guard let callback = onVisibleTopUserTurnChanged else { return }

            var newTurnId: UUID? = nil

            if !blockIds.isEmpty {
                let clip = scrollView.contentView
                // Anchor ~20% below the top of the visible area so the active
                // marker feels tied to "what you're reading" rather than the
                // very top edge (which often shows previous context).
                let anchorY = clip.bounds.origin.y + clip.bounds.height * 0.2
                var anchorRow = tableView.row(at: NSPoint(x: 0, y: anchorY))
                if anchorRow < 0 {
                    // Point fell in empty area (past content end); clamp to last row.
                    anchorRow = blockIds.count - 1
                }
                anchorRow = min(anchorRow, blockIds.count - 1)

                // Walk backwards from the anchor to find the nearest user message.
                var row = anchorRow
                while row >= 0 {
                    if let block = blockLookup[blockIds[row]], case .userMessage = block.kind {
                        newTurnId = block.turnId
                        break
                    }
                    row -= 1
                }

                // No user message at or above the anchor → look below instead.
                if newTurnId == nil {
                    var forward = anchorRow + 1
                    while forward < blockIds.count {
                        if let block = blockLookup[blockIds[forward]],
                            case .userMessage = block.kind
                        {
                            newTurnId = block.turnId
                            break
                        }
                        forward += 1
                    }
                }
            }

            guard newTurnId != lastEmittedUserTurnId else { return }
            lastEmittedUserTurnId = newTurnId
            callback(newTurnId)
        }

        // MARK: - Minimap: scroll to turn

        /// Scroll the thread so the given user-message turn is near the top
        /// of the visible area. Used by the minimap row-click handler.
        ///
        /// Two auto-scroll behaviors fight this if left alone:
        ///   1. `wasPinnedToBottom` → `scrollToBottom()` inside
        ///      `handlePostSnapshotScroll` snaps back to bottom on the next
        ///      streaming delta.
        ///   2. New turn auto scroll (different `lastAssistantTurnId`) jumps
        ///      to the new assistant header while the model is still streaming.
        /// we neutralize both before kicking off our animation.
        func scrollToTurn(_ turnId: UUID) {
            guard let tableView else { return }

            // Prefer the user-message block, then the turn's header, then the
            // turn's first row. Intel's user blocks are `user-<id>` (upstream's
            // are `usermsg-<id>`), and an assistant turn inside a run has no
            // header of its own.
            let userBlockId = "user-\(turnId.uuidString)"
            let headerBlockId = "header-\(turnId.uuidString)"
            let row =
                rowIndexByBlockId[userBlockId]
                ?? rowIndexByBlockId[headerBlockId]
                ?? blockIds.firstIndex(where: { blockLookup[$0]?.turnId == turnId })
            guard let targetRow = row, targetRow < tableView.numberOfRows else { return }
            scrollToRow(targetRow)
        }

        /// Jump to a place in a row. The row is looked up again on every
        /// step: rows measured on the way move it.
        private func jump(toRow targetRow: Int, offset: @escaping (Int) -> CGFloat) {
            let targetId = targetRow < blockIds.count ? blockIds[targetRow] : nil
            scrollAnchor.scrollTo(animated: true) { [weak self] in
                guard let self, let tableView = self.tableView else { return 0 }
                let row = targetId.flatMap { self.rowIndexByBlockId[$0] } ?? targetRow
                guard row < tableView.numberOfRows else { return 0 }
                let y = tableView.rect(ofRow: row).origin.y + offset(row)
                return max(0, min(y, self.scrollAnchor.bottomOriginY))
            }
        }

        private func scrollToRow(_ targetRow: Int) {
            guard let tableView, targetRow < tableView.numberOfRows else { return }

            // drop pinned to bottom so subsequent applyBlocks restore our
            // anchor instead of snapping back to bottom
            scrollAnchor.unpinFromBottom()

            // mark the current assistant turn as already handled so the
            // new turn auto-scroll path doesn't fire mid-animation
            lastScrolledToTurnId = ctx.lastAssistantTurnId

            // Leave a little breathing room above the target.
            jump(toRow: targetRow) { _ in -12 }

            // Schedule an active-marker refresh after the animation settles so
            // the minimap highlights the newly visible turn.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.scheduleVisibleUserTurnUpdate()
            }
        }

        /// Rebuild `findOccurrenceOffsets` for the active query. Walks the
        /// blocks in display order accumulating a per-turn occurrence count,
        /// mirroring how `ChatFindMatcher` indexes occurrences over the
        /// turn's full content (upstream #1969).
        ///
        /// Scoped to the *current match's* turn: offsets are only ever read
        /// by `CellRenderingContext.searchCurrentIndex`, which returns early
        /// for every other turn. This runs from `applyBlocks` — i.e. on
        /// every streaming delta while the find bar is open — so scanning
        /// one turn instead of the whole conversation keeps it cheap.
        func recomputeFindOccurrenceOffsets(blocks: [ContentBlock]) {
            let query = ctx.searchHighlightQuery
            guard !query.isEmpty, let currentTurnId = ctx.searchCurrentTurnId else {
                if !findOccurrenceOffsets.isEmpty { findOccurrenceOffsets = [:] }
                return
            }
            var offsets: [String: Int] = [:]
            var running = 0
            for block in blocks where block.turnId == currentTurnId {
                guard let text = block.searchableText else { continue }
                offsets[block.id] = running
                running += ChatFindMatcher.occurrenceCount(of: query, in: text)
            }
            findOccurrenceOffsets = offsets
        }

        // MARK: - Find bar: scroll to match occurrence

        /// Scroll so the block rendering the given occurrence (within the
        /// turn's content) is near the top of the visible area. Falls back
        /// to the turn when the occurrence can't be located (e.g. the query
        /// straddles a block boundary).
        func scrollToFindMatch(turnId: UUID, occurrence: Int) {
            let query = ctx.searchHighlightQuery
            guard !query.isEmpty else {
                scrollToTurn(turnId)
                return
            }
            var running = 0
            for blockId in blockIds {
                guard let block = blockLookup[blockId], block.turnId == turnId,
                    let text = block.searchableText
                else { continue }
                let count = ChatFindMatcher.occurrenceCount(of: query, in: text)
                if occurrence < running + count {
                    if let row = rowIndexByBlockId[blockId] {
                        scrollToOccurrence(row: row, localOccurrence: occurrence - running)
                        return
                    }
                    break
                }
                running += count
            }
            scrollToTurn(turnId)
        }

        /// Scroll so the given occurrence *within* the row's text is
        /// comfortably visible. Rows can be far taller than the viewport, so
        /// scrolling to the row's top never reaches occurrences in the lower
        /// part of the cell. Reads the occurrence's line rect from the
        /// materialized cell; when the cell isn't materialized yet (match far
        /// offscreen), scrolls to the row first and retries once it exists.
        private func scrollToOccurrence(row: Int, localOccurrence: Int, attempt: Int = 0) {
            guard let tableView, let scrollView else { return }
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false)
                as? NativeMessageCellView,
                let rect = cell.searchOccurrenceRect(localOccurrence)
            {
                let rectInTable = cell.convert(rect, to: tableView)
                let clipBounds = scrollView.contentView.bounds
                // Already comfortably visible? Don't move.
                let comfortZone = clipBounds.insetBy(dx: 0, dy: 48)
                if comfortZone.contains(rectInTable) {
                    return
                }
                scrollAnchor.unpinFromBottom()
                lastScrolledToTurnId = ctx.lastAssistantTurnId
                // Land the match around the upper third of the viewport. Its
                // line is read again on every step: a cell just drawn is
                // still finding its height, and its lines move with it.
                var lineInRow = rectInTable.midY - tableView.rect(ofRow: row).origin.y
                jump(toRow: row) { [weak tableView] row in
                    if let tableView,
                        let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false)
                            as? NativeMessageCellView,
                        let current = cell.searchOccurrenceRect(localOccurrence)
                    {
                        lineInRow = cell.convert(current, to: tableView).midY - tableView.rect(ofRow: row).origin.y
                    }
                    return lineInRow - clipBounds.height * 0.35
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.scheduleVisibleUserTurnUpdate()
                }
                return
            }

            scrollToRow(row)
            guard attempt < 2 else { return }
            // Row-top scroll materializes the cell (and its highlight pass);
            // retry the precise scroll once layout has settled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.scrollToOccurrence(
                    row: row, localOccurrence: localOccurrence, attempt: attempt + 1)
            }
        }

        /// Auto-expand newly inserted thinking blocks by recording their id in
        /// `expandedIds` (and the session store). A block counts as "new" if
        /// its id isn't in `oldLookup`. We only seed during the owning turn's
        /// streaming phase so restored session thinking blocks stay collapsed
        private func seedExpandedIdsForNewThinkingBlocks(
            newLookup: [String: ContentBlock],
            oldLookup: [String: ContentBlock],
            isStreaming: Bool,
            streamingTurnId: UUID?
        ) {
            guard isStreaming, let streamingTurnId else { return }
            for (id, block) in newLookup {
                guard case .thinking = block.kind,
                    block.turnId == streamingTurnId,
                    oldLookup[id] == nil,
                    !expandedIds.contains(id)
                else { continue }
                expandedIds.insert(id)
                sessionExpandedStore?.expand(id)
            }
        }

        private static func detectStreamingBlockId(in blocks: [ContentBlock], isStreaming: Bool) -> String? {
            guard isStreaming else { return nil }
            return blocks.last(where: {
                if case .paragraph(_, _, true, _) = $0.kind { return true }
                if case .thinking(_, _, true, _) = $0.kind { return true }
                if case .typingIndicator = $0.kind { return true }
                if case let .activityGroup(children) = $0.kind {
                    return children.contains {
                        if case .thinking(_, _, true, _) = $0.kind { return true }
                        return false
                    }
                }
                return false
            })?.id
        }
    }
}
