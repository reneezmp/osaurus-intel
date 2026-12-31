//
//  NativeToolCallGroupView.swift
//  osaurus
//
//  Pure AppKit replacement for GroupedToolCallsContainerView + InlineToolCallView.
//  Zero NSHostingView overhead; uses CALayer for backgrounds/borders, NSStackView
//  for rows, and NativeMarkdownView for expanded content.
//
//  Expand state is passed externally (coordinator-owned), so toggling one row
//  only invalidates the single row's height — not the entire cell.
//

import AppKit
import Combine
import SwiftUI

// MARK: - JSON Formatting Utility

enum JSONFormatter {
    /// Single `JSONSerialization` parse; returns pretty text, or `nil` if `raw` is not JSON.
    static func prettyPrintedJSONIfValid(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data)
        else { return nil }

        if let dict = obj as? [String: Any], dict.isEmpty {
            return "{}"
        }

        guard let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
            let s = String(data: pretty, encoding: .utf8)
        else { return nil }
        return s
    }

    /// Pretty-print when valid JSON; otherwise returns `raw` unchanged.
    static func prettyJSON(_ raw: String) -> String {
        prettyPrintedJSONIfValid(raw) ?? raw
    }
}

// MARK: - Tool Category

/// Tool categories for icon selection
enum ToolCategory {
    case file
    case search
    case terminal
    case network
    case database
    case code
    case general

    var icon: String {
        switch self {
        case .file: return "folder.fill"
        case .search: return "magnifyingglass"
        case .terminal: return "terminal.fill"
        case .network: return "globe"
        case .database: return "cylinder.split.1x2.fill"
        case .code: return "curlybraces"
        case .general: return "gearshape.fill"
        }
    }

    var gradient: [Color] {
        switch self {
        case .file: return [Color(hex: "f59e0b"), Color(hex: "d97706")]
        case .search: return [Color(hex: "8b5cf6"), Color(hex: "7c3aed")]
        case .terminal: return [Color(hex: "10b981"), Color(hex: "059669")]
        case .network: return [Color(hex: "3b82f6"), Color(hex: "2563eb")]
        case .database: return [Color(hex: "ec4899"), Color(hex: "db2777")]
        case .code: return [Color(hex: "06b6d4"), Color(hex: "0891b2")]
        case .general: return [Color(hex: "6b7280"), Color(hex: "4b5563")]
        }
    }

    static func from(toolName: String) -> ToolCategory {
        let name = toolName.lowercased()

        // File operations
        if name.contains("file") || name.contains("read") || name.contains("write")
            || name.contains("path") || name.contains("directory") || name.contains("folder")
        {
            return .file
        }

        // Search operations
        if name.contains("search") || name.contains("find") || name.contains("query")
            || name.contains("grep") || name.contains("lookup")
        {
            return .search
        }

        // Terminal/command operations
        if name.contains("terminal") || name.contains("command") || name.contains("exec")
            || name.contains("shell") || name.contains("run") || name.contains("bash")
        {
            return .terminal
        }

        // Network operations (includes mail/thread APIs)
        if name.contains("http") || name.contains("api") || name.contains("fetch")
            || name.contains("request") || name.contains("url") || name.contains("web")
            || name.contains("thread") || name.contains("mailbox") || name.contains("mail")
            || name.contains("messages")
        {
            return .network
        }

        // Database operations
        if name.contains("database") || name.contains("sql") || name.contains("db")
            || name.contains("query") || name.contains("table")
        {
            return .database
        }

        // Code operations
        if name.contains("code") || name.contains("edit") || name.contains("replace")
            || name.contains("refactor") || name.contains("lint")
        {
            return .code
        }

        return .general
    }
}

// MARK: - Preview Generator

/// Generates human-readable previews for JSON and text content
enum PreviewGenerator {
    /// Generate a preview for JSON arguments (object)
    static func jsonPreview(_ jsonString: String, maxLength: Int = 60) -> String? {
        guard let data = jsonString.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            !json.isEmpty
        else { return nil }

        var parts: [String] = []
        var totalLength = 0

        // Priority keys for preview
        let priorityKeys = ["path", "file", "file_path", "query", "url", "name", "command", "pattern", "content"]

        // Build preview string
        for key in priorityKeys {
            if let value = json[key] {
                let valueStr = formatValue(value)
                let part = "\(key): \(valueStr)"
                if totalLength + part.count > maxLength && !parts.isEmpty {
                    break
                }
                parts.append(part)
                totalLength += part.count + 2
            }
        }

        // If no priority keys found, use first few keys (sorted for stable ordering)
        if parts.isEmpty {
            for key in json.keys.sorted().prefix(3) {
                guard let value = json[key] else { continue }
                let valueStr = formatValue(value)
                let part = "\(key): \(valueStr)"
                if totalLength + part.count > maxLength && !parts.isEmpty {
                    break
                }
                parts.append(part)
                totalLength += part.count + 2
            }
        }

        // Add count if more parameters exist
        let remaining = json.count - parts.count
        if remaining > 0 {
            parts.append("+\(remaining) more")
        }

        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Generate a preview for result content (handles JSON arrays, objects, and plain text)
    static func resultPreview(_ text: String, maxLength: Int = 80) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Try to parse as JSON first
        if let data = trimmed.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data)
        {

            // Handle JSON array
            if let array = json as? [Any] {
                if array.isEmpty {
                    return "Empty array []"
                }
                // Describe array contents
                let itemDescriptions = array.prefix(3).map { formatValue($0) }
                let preview = itemDescriptions.joined(separator: ", ")
                let suffix = array.count > 3 ? " +\(array.count - 3) more" : ""
                let countLabel = array.count == 1 ? "1 item" : "\(array.count) items"
                let result = "[\(countLabel)] \(preview)\(suffix)"
                if result.count > maxLength {
                    return String(result.prefix(maxLength - 3)) + "..."
                }
                return result
            }

            // Handle JSON object
            if let dict = json as? [String: Any] {
                if dict.isEmpty {
                    return "Empty object {}"
                }
                // Use jsonPreview for objects
                if let preview = jsonPreview(trimmed, maxLength: maxLength) {
                    return preview
                }
                return dict.count == 1 ? "{1 key}" : "{\(dict.count) keys}"
            }
        }

        // Plain text - get first meaningful line
        let lines = trimmed.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard let firstLine = lines.first else {
            return trimmed.isEmpty ? "Empty response" : trimmed
        }

        if firstLine.count <= maxLength {
            if lines.count > 1 {
                let remaining = lines.count - 1
                return remaining == 1
                    ? "\(firstLine) (+1 line)"
                    : "\(firstLine) (+\(remaining) lines)"
            }
            return firstLine
        }

        return String(firstLine.prefix(maxLength - 3)) + "..."
    }

    /// Format size for display
    static func formatSize(_ bytes: Int) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }

    /// Count lines in text
    static func lineCount(_ text: String) -> Int {
        text.components(separatedBy: "\n").count
    }

    private static func formatValue(_ value: Any) -> String {
        switch value {
        case let str as String:
            let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            if clean.count > 30 {
                return String(clean.prefix(27)) + "..."
            }
            return clean
        case let num as NSNumber:
            return num.stringValue
        case let bool as Bool:
            return bool ? "true" : "false"
        case let arr as [Any]:
            return arr.count == 1 ? "[1 item]" : "[\(arr.count) items]"
        case let dict as [String: Any]:
            // Try to get a meaningful preview from the dict
            if let name = dict["title"] as? String ?? dict["name"] as? String {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.count > 25 {
                    return String(clean.prefix(22)) + "..."
                }
                return clean
            }
            return dict.count == 1 ? "{1 key}" : "{\(dict.count) keys}"
        default:
            return String(describing: value)
        }
    }
}

// MARK: - ToolCategory + AppKit
extension ToolCategory {
    /// First color of the SwiftUI gradient, translated to NSColor.
    var primaryNSColor: NSColor {
        switch self {
        case .file: return NSColor(red: 0.96, green: 0.62, blue: 0.27, alpha: 1)
        case .search: return NSColor(red: 0.55, green: 0.36, blue: 0.96, alpha: 1)
        case .terminal: return NSColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1)
        case .network: return NSColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 1)
        case .database: return NSColor(red: 0.93, green: 0.29, blue: 0.60, alpha: 1)
        case .code: return NSColor(red: 0.02, green: 0.71, blue: 0.83, alpha: 1)
        case .general: return NSColor(red: 0.42, green: 0.45, blue: 0.50, alpha: 1)
        }
    }
}

// MARK: - NativeToolCallGroupView

final class NativeToolCallGroupView: NSView {

    // MARK: Subviews

    private let rowStack = NSStackView()
    private var rowViews: [NativeToolCallRowView] = []

    var linkContextProvider: (() -> ChatLinkContext)? {
        didSet {
            for row in rowViews {
                row.linkContextProvider = linkContextProvider
            }
        }
    }

    /// pins group height — intrinsic alone is not always honored when only top is pinned to the cell.
    private var groupHeightConstraint: NSLayoutConstraint?

    // MARK: State

    private var lastCallCount = 0

    // MARK: Callbacks

    var onToggle: ((String) -> Void)?
    var onHeightChanged: (() -> Void)?

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Configure

    /// `isStreaming` lets an unresolved call shimmer; a saved chat stays still.
    func configure(
        calls: [ToolCallItem],
        expandedIds: Set<String>,
        width: CGFloat,
        theme: any ThemeProtocol,
        isStreaming: Bool = false,
        onToggle: @escaping (String) -> Void,
        onHeightChanged: @escaping () -> Void
    ) {
        self.onToggle = onToggle
        self.onHeightChanged = onHeightChanged

        while rowViews.count < calls.count {
            let row = NativeToolCallRowView()
            row.translatesAutoresizingMaskIntoConstraints = false
            row.linkContextProvider = linkContextProvider
            rowStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
            rowViews.append(row)
        }
        while rowViews.count > calls.count {
            let removed = rowViews.removeLast()
            rowStack.removeArrangedSubview(removed)
            removed.removeFromSuperview()
        }

        let innerWidth = max(0, width)
        for (index, item) in calls.enumerated() {
            let row = rowViews[index]
            let isExpanded = expandedIds.contains(item.call.id)
            row.configure(
                item: item,
                isExpanded: isExpanded,
                isStreaming: isStreaming,
                width: innerWidth,
                theme: theme
            ) { [weak self] in
                self?.onToggle?(item.call.id)
            } onHeightChanged: { [weak self] in
                self?.syncGroupHeight()
                self?.onHeightChanged?()
            }
        }

        syncGroupHeight()
    }

    /// The group's height is required, so it must follow every row change,
    /// not only a reconfigure, or a row resizing on its own is squeezed.
    private func syncGroupHeight() {
        let totalH = max(measuredHeight(), 1)
        if let c = groupHeightConstraint {
            c.constant = totalH
        } else {
            let c = heightAnchor.constraint(equalToConstant: totalH)
            c.priority = .required
            c.isActive = true
            groupHeightConstraint = c
        }
        invalidateIntrinsicContentSize()
    }

    // MARK: Measured height (used by cell coordinator)

    func measuredHeight() -> CGFloat {
        rowViews.reduce(0) { $0 + $1.displayedHeight() }
    }

    // provide intrinsic content size for auto layout
    override var intrinsicContentSize: NSSize {
        let height = measuredHeight()
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    // MARK: - Private

    private func buildViews() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        rowStack.orientation = .vertical
        rowStack.spacing = 0
        rowStack.distribution = .fill
        // default .center horizontally centers subviews in a vertical stack; keep rows flush left
        rowStack.alignment = .leading
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowStack)

        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowStack.topAnchor.constraint(equalTo: topAnchor),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

// MARK: - NativeToolCallRowView

final class NativeToolCallRowView: NSView {

    // MARK: Subviews

    private let header = ActivityHeaderView()

    // Expanded content
    private let contentContainer = NSView()
    private let argumentsSectionTitle = NSTextField(labelWithString: L("ARGUMENTS"))
    private var resultSectionTitle: NSTextField?
    private var argsView: NativeMarkdownView?
    private var resultView: NativeMarkdownView?

    var linkContextProvider: (() -> ChatLinkContext)? {
        didSet {
            argsView?.linkContextProvider = linkContextProvider
            resultView?.linkContextProvider = linkContextProvider
        }
    }
    /// Cursor-style terminal pane. Mounts in two distinct cases:
    ///   1. .live(entry) — LiveExecRegistry has a running entry for
    ///      this row's tool-call-id. Streams chunks into the view,
    ///      shows [Terminate].
    ///   2. .completed(snapshot) — this row's tool is `sandbox_exec`
    ///      / `shell_run` and the envelope decoded successfully. The
    ///      view renders the static stdout+stderr through the same
    ///      chrome the live pane used.
    /// Mutually exclusive with `resultView` in the layout pin so we
    /// never double-pin contentContainer's bottom.
    private var terminalView: TerminalDisplayView?
    private var terminalBottomConstraint: NSLayoutConstraint?
    private var terminalHeightConstraint: NSLayoutConstraint?
    private var liveExecSubscription: AnyCancellable?
    private var liveExecBoundCallId: String?
    // Upstream's unified subagent feed pane (docs/SUBAGENTS_INTEL.md).
    /// Fixed height for the subagent feed pane (header + a few visible rows;
    /// the list scrolls internally). Kept constant so the row's
    /// `measuredHeight` is predictable as events stream in.
    private static let subagentPaneHeight: CGFloat = 220
    /// Unified subagent activity feed pane. Mounts for ANY subagent row
    /// (spawn / image / computer_use) when
    /// `SubagentFeedRegistry` has a feed for this row's tool-call-id (live run
    /// or grace tail). A SwiftUI `SubagentFeedView` hosted in AppKit. Mutually
    /// exclusive with `terminalView` / `resultView` on the `contentContainer`
    /// bottom pin.
    private var subagentFeedHostingView: NSView?
    private var subagentFeedBottomConstraint: NSLayoutConstraint?
    private var subagentFeedHeightConstraint: NSLayoutConstraint?
    private var subagentFeedSubscription: AnyCancellable?
    private var subagentFeedBoundCallId: String?
    /// Tool-call id the hosted pane was built for; a reused row re-hosts
    /// when it is configured for a different call.
    private var subagentFeedHostedCallId: String?
    /// pins contentContainer height for hit-testing; toggled when result section is shown
    private var contentBottomToArgs: NSLayoutConstraint?
    private var contentBottomToResult: NSLayoutConstraint?
    private var resultTitleTopToArgs: NSLayoutConstraint?
    private var resultViewTopToTitle: NSLayoutConstraint?

    /// The section text sits on the title's text edge, which the content
    /// container is already inset to.
    private static let sectionContentInset: CGFloat = 0
    private var sectionMarkdownWidthDeduction: CGFloat { metrics.contentLeading + metrics.contentTrailing }

    // MARK: Self-sizing height constraint

    private var rowHeight: NSLayoutConstraint?
    private let heightAnimation = DisclosureHeightAnimation()

    // MARK: State

    private var isExpanded = false
    private var cachedArgs: String?
    private var currentItemId: String = ""
    private var currentItem: ToolCallItem?
    private var currentWidth: CGFloat = 0
    private var lastConfiguredTheme: (any ThemeProtocol)?
    private var metrics = ActivityRowMetrics(LightTheme())
    private var isStreaming = false
    /// `nonisolated(unsafe)` so deinit can read it; only ever set in
    /// init on the main actor.
    nonisolated(unsafe) private var ttsObservation: NSObjectProtocol?
    nonisolated(unsafe) private var mcpProgressObservation: NSObjectProtocol?
    /// "N files changed" link on a collapsed completed row whose call
    /// changed files (shell commands, copies…); opens the File Changes
    /// inspector on that change set. Write/edit calls get the diff card
    /// instead. Upstream #2907 part A.
    private let fileChangesButton = NSButton()
    private var fileChangeSet: FileChangeSet?
    private var fileChangeLookupCallId: String?
    nonisolated(unsafe) private var fileChangeObservation: NSObjectProtocol?
    // MARK: Callbacks

    var onHeightChanged: (() -> Void)?

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
        ttsObservation = NotificationCenter.default.addObserver(
            forName: .ttsPlaybackStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyStatus()
            }
        }
        mcpProgressObservation = NotificationCenter.default.addObserver(
            forName: .mcpToolProgressChanged,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let callId = note.object as? String
            MainActor.assumeIsolated {
                guard let self, callId == self.currentItem?.call.id else { return }
                self.applyStatus()
            }
        }
        fileChangeObservation = NotificationCenter.default.addObserver(
            forName: .fileChangesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fileChangeLookupCallId = nil
                self?.refreshFileChangesLink()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observation = ttsObservation {
            NotificationCenter.default.removeObserver(observation)
        }
        if let observation = fileChangeObservation {
            NotificationCenter.default.removeObserver(observation)
        }
        if let observation = mcpProgressObservation {
            NotificationCenter.default.removeObserver(observation)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let h = hit {
            if h === contentContainer && isExpanded {
                if let a = argsView {
                    let pa = convert(point, to: a)
                    if let inner = a.hitTest(pa) { return inner }
                }
                if let r = resultView, !r.isHidden {
                    let pr = convert(point, to: r)
                    if let inner = r.hitTest(pr) { return inner }
                }
            }
            return h
        }
        guard isExpanded else { return nil }
        let pc = convert(point, to: contentContainer)
        return contentContainer.hitTest(pc)
    }

    // MARK: Configure

    func configure(
        item: ToolCallItem,
        isExpanded: Bool,
        isStreaming: Bool,
        width: CGFloat,
        theme: any ThemeProtocol,
        onToggle: @escaping () -> Void,
        onHeightChanged: @escaping () -> Void
    ) {
        heightAnimation.isConfiguring = true
        header.onTap = onToggle
        self.onHeightChanged = onHeightChanged
        self.isStreaming = isStreaming
        self.currentWidth = width
        self.lastConfiguredTheme = theme
        metrics = ActivityRowMetrics(theme)

        let isNew = item.call.id != currentItemId
        if isNew {
            stopRegistryObservation()
            heightAnimation.cancel()
        }
        let toggled = !isNew && isExpanded != self.isExpanded
        // Upstream #3203: a running call's arguments can still grow (streamed
        // or replayed), so the pretty-printed copy is rebuilt when they change.
        let argumentsChanged = item.call.function.arguments != currentItem?.call.function.arguments
        if argumentsChanged { cachedArgs = nil }
        currentItemId = item.call.id
        currentItem = item

        self.isExpanded = isExpanded
        header.apply(metrics: metrics, theme: theme)
        applyStatus()
        applyDetail()
        header.setExpanded(isExpanded)
        // A row on its way shut keeps its details drawn until it is.
        let showsContent = isExpanded || toggled || heightAnimation.isRunning
        contentContainer.isHidden = !showsContent

        if isNew {
            fileChangeLookupCallId = nil
            fileChangeSet = nil
            setFileChangesLinkHidden(true)
        }
        refreshFileChangesLink(expanded: isExpanded)

        if isExpanded {
            applyToolDetailSectionHeading(to: argumentsSectionTitle, text: "ARGUMENTS", theme: theme)

            let rawArgs = item.call.function.arguments
            if isNew || argumentsChanged || cachedArgs == nil {
                let pretty = JSONFormatter.prettyJSON(rawArgs)
                cachedArgs = pretty.isEmpty ? rawArgs : pretty
            }
            if let args = cachedArgs {
                let av = ensureArgsView()
                let textW = max(0, width - sectionMarkdownWidthDeduction)
                av.configure(
                    text: "```json\n\(args)\n```",
                    width: textW,
                    theme: theme,
                    cacheKey: "args-\(item.call.id)",
                    isStreaming: false
                )
                av.onHeightChanged = { [weak self] in self?.applyHeight() }
            }
            // M12 Gap 3: render the tool RESULT section on Intel too. The
            // markdown-result fallback inside `applyResultOrLiveState` is not
            // amputated — only the live-terminal streaming (LiveExecRegistry
            // subscription via `bindLiveOutputIfPresent`) is. Previously the
            // whole call was gated, so Intel cards showed args but no result
            // (and after we stopped dumping the raw result turn into the chat,
            // the result vanished entirely — Renée 2026-06-03).
            applyResultOrLiveState(width: width, theme: theme)
            bindLiveOutputIfPresent(toolCallId: item.call.id)
            // Upstream: every expanded row watches the subagent feed registry
            // so subagent rows mount the live activity pane.
            bindSubagentFeedIfPresent(toolCallId: item.call.id)
        }

        // Tear down panes when the row collapses.
        if !showsContent { tearDownCollapsedContent() }

        heightAnimation.isConfiguring = false
        guard toggled else { return applyHeight() }
        heightAnimation.run(
            on: self,
            from: rowHeight?.constant ?? metrics.height,
            target: { [weak self] in self?.measuredHeight() ?? 0 },
            apply: { [weak self] in self?.setHeight($0) },
            finish: { [weak self] in
                guard let self, !self.isExpanded else { return }
                self.contentContainer.isHidden = true
                self.tearDownCollapsedContent()
            }
        )
    }

    private func tearDownCollapsedContent() {
        stopRegistryObservation()
        tearDownTerminalView()
        tearDownSubagentFeedView()
    }

    // MARK: Measured height

    func measuredHeight() -> CGFloat {
        let rowH = metrics.height
        guard isExpanded else { return rowH }
        // matches InlineToolCallView ToolDetailSection header row (~9pt bold + padding)
        let sectionTitleH: CGFloat = 22
        let textW = max(0, currentWidth - sectionMarkdownWidthDeduction)
        let argsH = argsView?.measuredHeight(for: textW) ?? 0
        let resultH: CGFloat
        if let rv = resultView, !rv.isHidden {
            resultH = 8 + sectionTitleH + rv.measuredHeight(for: textW)
        } else {
            resultH = 0
        }
        // Live mode locks at maxBodyHeight; completed mode uses the
        // view's adaptive measured height (60–140pt body + 30pt header).
        let terminalH: CGFloat
        if let tv = terminalView {
            terminalH = 8 + tv.currentMeasuredHeight
        } else {
            terminalH = 0
        }
        let subagentH: CGFloat = subagentFeedHostingView != nil ? (8 + Self.subagentPaneHeight) : 0
        return rowH + metrics.contentTopGap + sectionTitleH + argsH + terminalH + subagentH + resultH
            + metrics.contentBottomPadding
    }

    // MARK: - Terminal pane bindings

    /// Re-evaluate which expanded section to show given the current
    /// `LiveExecRegistry` snapshot AND the tool name. Called from
    /// `configure(item:)` for the initial mount AND from the registry
    /// subscription closure on every entry-change tick.
    ///
    /// Routing:
    ///   - tool is running                    → mount terminal in
    ///                                         .live(entry) mode
    ///   - tool is shell (sandbox_exec/run)  + completed
    ///                                       → mount terminal in
    ///                                         .completed(snapshot) mode
    ///   - any other completed tool           → fall back to the
    ///                                         markdown result section
    /// Live → completed transitions carry the same view through both
    /// modes so the row chrome doesn't visually shift when streaming
    /// ends.
    private func applyResultOrLiveState(width: CGFloat, theme: any ThemeProtocol) {
        guard let item = currentItem else { return }

        // 0) Unified subagent feed (upstream): a row whose tool-call-id has a
        //    live (or grace-tail) `SubagentFeed` renders the activity pane.
        //    A finished run whose live feed is gone (grace tail elapsed, or
        //    the chat was reopened) replays its saved log from
        //    `SubagentRunLogArchive` (upstream; W-subagents stage 5).
        if let feed = SubagentFeedRegistry.shared.feed(for: item.call.id)
            ?? SubagentRunLogArchive.shared.feed(for: item.call.id)
        {
            tearDownResultSection()
            tearDownTerminalView()
            mountSubagentFeedView(feed: feed, theme: theme)
            return
        }
        tearDownSubagentFeedView()

        // 1) Live path takes priority while a tool is actively running.
        if let entry = LiveExecRegistry.shared.currentEntries()[item.call.id],
            entry.currentStatus() == .running
        {
            tearDownResultSection()
            mountTerminalView(mode: .live(entry), theme: theme)
            return
        }

        // 2) Completed shell tool → snapshot rendering through the
        //    same terminal chrome. The factory returns nil for non-
        //    shell tools and error envelopes, which then fall through
        //    to the markdown path below.
        if let result = item.result,
            let snapshot = TerminalSnapshot.from(toolResult: result, item: item)
        {
            tearDownResultSection()
            mountTerminalView(mode: .completed(snapshot), theme: theme)
            return
        }

        // 3) Markdown fallback for everything else.
        tearDownTerminalView()
        guard let result = item.result else {
            tearDownResultSection()
            return
        }
        ensureResultSectionTitle(theme: theme).isHidden = false
        let rv = ensureResultView()
        rv.isHidden = false
        let textW = max(0, width - sectionMarkdownWidthDeduction)
        let resultMarkdown = Self.markdownForToolResultDisplay(result)
        rv.configure(
            text: resultMarkdown,
            width: textW,
            theme: theme,
            cacheKey: "result-\(item.call.id)",
            isStreaming: false
        )
        rv.onHeightChanged = { [weak self] in self?.applyHeight() }
        contentBottomToArgs?.isActive = false
        contentBottomToResult?.isActive = true
        applyHeight()
    }

    /// Subscribe to `LiveExecRegistry` and re-run `applyResultOrLiveState`
    /// on every entries snapshot. Handles three transitions:
    ///   - tool registers → live pane mounts
    ///   - tool unregisters mid-grace (rare) → falls through to static
    ///   - 60 s grace expires → falls through to static result if any
    ///
    /// Idempotent on the same id so layout-only re-configures don't
    /// re-subscribe.
    ///
    /// Upstream #3210: the sink reads the row's current width and theme and
    /// re-checks that it still shows this call, expanded, instead of a
    /// width and theme captured at subscribe time.
    private func bindLiveOutputIfPresent(toolCallId: String) {
        if liveExecBoundCallId == toolCallId, liveExecSubscription != nil {
            return
        }
        liveExecSubscription?.cancel()
        liveExecBoundCallId = toolCallId

        liveExecSubscription = LiveExecRegistry.shared.entriesPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isExpanded, self.currentItemId == toolCallId,
                        let theme = self.lastConfiguredTheme else { return }
                    self.applyResultOrLiveState(width: self.currentWidth, theme: theme)
                }
            }
    }

    /// Observation belongs to the expanded row, including the interval before
    /// dispatch registers a terminal or feed. Removing a pane must not cancel
    /// the observer that will discover its replacement (upstream #3210).
    private func stopRegistryObservation() {
        liveExecSubscription?.cancel()
        liveExecSubscription = nil
        liveExecBoundCallId = nil
        subagentFeedSubscription?.cancel()
        subagentFeedSubscription = nil
        subagentFeedBoundCallId = nil
    }

    /// Lazily install (or reuse) a `TerminalDisplayView` and bind it
    /// in the given mode. The view itself decides between the live
    /// streaming path and the static snapshot render based on the
    /// passed `mode`.
    private func mountTerminalView(
        mode: TerminalDisplayView.Mode,
        theme: any ThemeProtocol
    ) {
        let view: TerminalDisplayView
        if let existing = terminalView {
            view = existing
        } else {
            view = TerminalDisplayView()
            view.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(view)
            let av = ensureArgsView()
            // The view itself needs an explicit height because its body
            // is an NSScrollView (no intrinsic size); without this the
            // layout solver gives it 0 height and the row reserves
            // space for nothing. We start at the live-mode max height
            // and adjust per-bind below for completed mode.
            let heightConst = view.heightAnchor.constraint(
                equalToConstant: TerminalDisplayView.liveModeMeasuredHeight()
            )
            terminalHeightConstraint = heightConst
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(
                    equalTo: contentContainer.leadingAnchor,
                    constant: Self.sectionContentInset
                ),
                view.trailingAnchor.constraint(
                    equalTo: contentContainer.trailingAnchor,
                    constant: -Self.sectionContentInset
                ),
                view.topAnchor.constraint(equalTo: av.bottomAnchor, constant: 8),
                heightConst,
            ])
            let pin = contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            terminalBottomConstraint = pin
            terminalView = view
        }
        // CRITICAL: this branch runs on EVERY mount — including the
        // "view already exists" path — because `applyResultOrLiveState`
        // → `tearDownResultSection` re-activates `contentBottomToArgs`
        // every tick. Two active bottom pins on `contentContainer`
        // (args AND live) would let Auto Layout silently pick whichever
        // gives the bigger height, and the textView pinned to the
        // shorter live constraint ends up clipped outside the visible
        // contentContainer region. Always swap pins atomically here.
        contentBottomToArgs?.isActive = false
        terminalBottomConstraint?.isActive = true
        view.bind(mode, theme: theme)
        // After bind, `currentMeasuredHeight` reflects the right size
        // (completed = adaptive 60–140pt body).
        terminalHeightConstraint?.constant = view.currentMeasuredHeight
        applyHeight()
    }

    private func tearDownTerminalView() {
        guard let view = terminalView else { return }
        view.unbind()
        terminalBottomConstraint?.isActive = false
        terminalBottomConstraint = nil
        terminalHeightConstraint = nil
        view.removeFromSuperview()
        terminalView = nil
    }

    // MARK: - Unified subagent feed pane

    /// Subscribe to `SubagentFeedRegistry` and re-run `applyResultOrLiveState`
    /// on every snapshot so the shared activity pane mounts when the host
    /// registers a run's feed and falls through to the markdown summary once
    /// the grace tail drops it. Idempotent on the same id.
    private func bindSubagentFeedIfPresent(toolCallId: String) {
        if subagentFeedBoundCallId == toolCallId, subagentFeedSubscription != nil { return }
        subagentFeedSubscription?.cancel()
        subagentFeedBoundCallId = toolCallId
        subagentFeedSubscription = SubagentFeedRegistry.shared.feedsPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isExpanded, self.currentItemId == toolCallId,
                        let theme = self.lastConfiguredTheme else { return }
                    self.applyResultOrLiveState(width: self.currentWidth, theme: theme)
                }
            }
    }

    /// Mount (or reuse) the SwiftUI feed pane for `feed`. Mirrors
    /// `mountTerminalView`'s constraint swap so `contentContainer` never has
    /// two active bottom pins.
    private func mountSubagentFeedView(feed: SubagentFeed, theme: any ThemeProtocol) {
        let host: NSView
        // Rows are reused across tool calls: a pane built for another call
        // (or for this call's live feed, now replaced by its saved log with
        // identical content) must not be shown for a different run.
        if subagentFeedHostingView != nil, subagentFeedHostedCallId != feed.toolCallId {
            removeSubagentFeedHost()
        }
        if let existing = subagentFeedHostingView {
            host = existing
        } else {
            let hosting = NSHostingView.embedded(rootView: SubagentFeedView(feed: feed))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(hosting)
            let av = ensureArgsView()
            let heightConst = hosting.heightAnchor.constraint(
                equalToConstant: Self.subagentPaneHeight
            )
            subagentFeedHeightConstraint = heightConst
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(
                    equalTo: contentContainer.leadingAnchor,
                    constant: Self.sectionContentInset
                ),
                hosting.trailingAnchor.constraint(
                    equalTo: contentContainer.trailingAnchor,
                    constant: -Self.sectionContentInset
                ),
                hosting.topAnchor.constraint(equalTo: av.bottomAnchor, constant: 8),
                heightConst,
            ])
            let pin = contentContainer.bottomAnchor.constraint(equalTo: hosting.bottomAnchor)
            subagentFeedBottomConstraint = pin
            subagentFeedHostingView = hosting
            subagentFeedHostedCallId = feed.toolCallId
            host = hosting
        }
        // Swap pins atomically (see mountTerminalView for why).
        contentBottomToArgs?.isActive = false
        subagentFeedBottomConstraint?.isActive = true
        _ = host
        applyHeight()
    }

    private func tearDownSubagentFeedView() {
        guard subagentFeedHostingView != nil else { return }
        removeSubagentFeedHost()
        contentBottomToArgs?.isActive = true
        applyHeight()
    }

    /// Remove the hosted pane and its constraints, leaving the registry
    /// subscription intact (used when re-hosting for a different call).
    private func removeSubagentFeedHost() {
        guard let host = subagentFeedHostingView else { return }
        subagentFeedBottomConstraint?.isActive = false
        subagentFeedBottomConstraint = nil
        subagentFeedHeightConstraint = nil
        host.removeFromSuperview()
        subagentFeedHostingView = nil
        subagentFeedHostedCallId = nil
    }

    // MARK: - Private

    /// JSON → fenced `json` block (pretty-printed). Anything else → raw markdown so prose/lists/**bold** render.
    ///
    /// Special case: a `ToolEnvelope` success result whose payload is a
    /// `{"text": "..."}` carrier renders as the prose verbatim (markdown).
    /// This keeps file_tree / file_read / capability listings readable in
    /// the tool-call card instead of getting buried under a JSON wrapper.
    private static func markdownForToolResultDisplay(_ result: String) -> String {
        if ToolEnvelope.isError(result) {
            return result
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        if let payload = ToolEnvelope.successPayload(result) as? [String: Any] {
            // Directory listings are structured (`kind: "listing"`, upstream
            // #1313) — the model acts on `entries`, but the card renders a
            // readable tree from the same structure.
            if payload["kind"] as? String == "listing",
                let entries = payload["entries"] as? [[String: Any]]
            {
                let path = payload["path"] as? String ?? "."
                let truncated = payload["truncated"] as? Bool ?? false
                return markdownForListing(path: path, entries: entries, truncated: truncated)
            }
            // Filename-search results (`kind: "search"`) share the actionable
            // `entries[]` shape; render the candidate list like a listing.
            if payload["kind"] as? String == "search",
                let entries = payload["entries"] as? [[String: Any]]
            {
                let query = payload["query"] as? String ?? ""
                let truncated = payload["truncated"] as? Bool ?? false
                return markdownForSearch(query: query, entries: entries, truncated: truncated)
            }
            if payload.count == 1, let text = payload["text"] as? String {
                return text
            }
        }
        if let pretty = JSONFormatter.prettyPrintedJSONIfValid(trimmed) {
            return "```json\n\(pretty)\n```"
        }
        return trimmed
    }

    /// Render a structured directory listing as an indented tree for display.
    /// Entry `path` values are relative to the working root (or absolute
    /// sandbox paths); we strip the listed root prefix and indent by the
    /// remaining depth so the card reads like a tree without the model ever
    /// seeing one.
    private static func markdownForListing(
        path: String,
        entries: [[String: Any]],
        truncated: Bool
    ) -> String {
        if entries.isEmpty {
            return "`\(path)` — (empty directory)"
        }
        let countLabel = entries.count == 1 ? "1 entry" : "\(entries.count) entries"
        var lines: [String] = ["`\(path)` — \(countLabel)"]
        let prefix: String = {
            guard path != ".", !path.isEmpty else { return "" }
            return path.hasSuffix("/") ? path : path + "/"
        }()
        for entry in entries {
            guard let entryPath = entry["path"] as? String else { continue }
            let isDir = (entry["type"] as? String) == "directory"
            var display = entryPath
            if !prefix.isEmpty, display.hasPrefix(prefix) {
                display = String(display.dropFirst(prefix.count))
            }
            let depth = max(0, display.components(separatedBy: "/").count - 1)
            let indent = String(repeating: "  ", count: depth)
            let leaf = (display as NSString).lastPathComponent
            lines.append("\(indent)- \(leaf)\(isDir ? "/" : "")")
        }
        if truncated {
            lines.append("… (listing truncated — use `file_search` to find a specific file)")
        }
        return lines.joined(separator: "\n")
    }

    /// Render a structured filename-search result (`kind: "search"`) as a flat
    /// candidate list. Mirrors `markdownForListing` but keyed on the query
    /// rather than a directory path; the model picks among the candidates.
    private static func markdownForSearch(
        query: String,
        entries: [[String: Any]],
        truncated: Bool
    ) -> String {
        if entries.isEmpty {
            return "No files matched `\(query)`"
        }
        let countLabel = entries.count == 1 ? "1 match" : "\(entries.count) matches"
        var lines: [String] = ["`\(query)` — \(countLabel)"]
        for entry in entries {
            guard let entryPath = entry["path"] as? String else { continue }
            let isDir = (entry["type"] as? String) == "directory"
            lines.append("- \(entryPath)\(isDir ? "/" : "")")
        }
        if truncated {
            lines.append("… (search truncated — narrow the path or use a more specific token)")
        }
        return lines.joined(separator: "\n")
    }


    /// The height on screen: mid-disclosure the moving one.
    func displayedHeight() -> CGFloat { heightAnimation.displayed ?? measuredHeight() }

    private func applyHeight() {
        guard !heightAnimation.holdsHeight else { return }
        setHeight(measuredHeight())
    }

    private func setHeight(_ height: CGFloat) {
        rowHeight?.constant = height
        invalidateIntrinsicContentSize()
        onHeightChanged?()
    }

    private func buildViews() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        fileChangesButton.title = ""
        fileChangesButton.isHidden = true
        fileChangesButton.target = self
        fileChangesButton.action = #selector(openFileChanges)
        header.addAccessory(fileChangesButton)
        addSubview(header)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.isHidden = true
        addSubview(contentContainer)

        argumentsSectionTitle.translatesAutoresizingMaskIntoConstraints = false
        argumentsSectionTitle.isEditable = false
        argumentsSectionTitle.isBordered = false
        argumentsSectionTitle.drawsBackground = false
        contentContainer.addSubview(argumentsSectionTitle)

        // self-sizing height constraint
        let h = heightAnchor.constraint(equalToConstant: metrics.height)
        h.priority = NSLayoutConstraint.Priority(rawValue: 750)
        h.isActive = true
        rowHeight = h

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.contentLeading),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -metrics.contentTrailing),
            contentContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: metrics.contentTopGap),
            argumentsSectionTitle.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            argumentsSectionTitle.trailingAnchor.constraint(lessThanOrEqualTo: contentContainer.trailingAnchor),
            argumentsSectionTitle.topAnchor.constraint(equalTo: contentContainer.topAnchor),
        ])
    }

    private func ensureArgsView() -> NativeMarkdownView {
        if let v = argsView { return v }
        let v = NativeMarkdownView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.linkContextProvider = linkContextProvider
        v.onHeightChanged = { [weak self] in self?.applyHeight() }
        contentContainer.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: Self.sectionContentInset),
            v.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -Self.sectionContentInset),
            v.topAnchor.constraint(equalTo: argumentsSectionTitle.bottomAnchor, constant: 4),
        ])
        argsView = v

        let pinArgs = contentContainer.bottomAnchor.constraint(equalTo: v.bottomAnchor)
        pinArgs.isActive = true
        contentBottomToArgs = pinArgs
        return v
    }

    private func ensureResultSectionTitle(theme: any ThemeProtocol) -> NSTextField {
        let resultLabel = L("RESULT")
        if let t = resultSectionTitle {
            applyToolDetailSectionHeading(to: t, text: resultLabel, theme: theme)
            return t
        }
        let t = NSTextField(labelWithString: resultLabel)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.isEditable = false
        t.isBordered = false
        t.drawsBackground = false
        t.alignment = .left
        applyToolDetailSectionHeading(to: t, text: resultLabel, theme: theme)
        contentContainer.addSubview(t)
        let av = ensureArgsView()
        let top = t.topAnchor.constraint(equalTo: av.bottomAnchor, constant: 8)
        top.isActive = true
        resultTitleTopToArgs = top
        NSLayoutConstraint.activate([
            t.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: Self.sectionContentInset),
            t.trailingAnchor.constraint(lessThanOrEqualTo: contentContainer.trailingAnchor),
        ])
        resultSectionTitle = t
        return t
    }

    private func ensureResultView() -> NativeMarkdownView {
        if let v = resultView { return v }
        // Lazily create args / result-title if missing (defensive against unexpected
        // call ordering during rapid cell reconfiguration or reuse).
        if resultSectionTitle == nil || argsView == nil {
            assertionFailure("ensureResultView: expected ensureResultSectionTitle to be called first")
            if argsView == nil {
                _ = ensureArgsView()
            }
            if resultSectionTitle == nil {
                _ = ensureResultSectionTitle(theme: lastConfiguredTheme ?? LightTheme())
            }
        }
        guard let rt = resultSectionTitle else {
            // Should never reach here after the above, but return a detached view
            // rather than crashing in production.
            let v = NativeMarkdownView()
            resultView = v
            return v
        }
        let v = NativeMarkdownView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.linkContextProvider = linkContextProvider
        v.onHeightChanged = { [weak self] in self?.applyHeight() }
        contentContainer.addSubview(v)

        contentBottomToArgs?.isActive = false
        let pinResult = contentContainer.bottomAnchor.constraint(equalTo: v.bottomAnchor)
        pinResult.isActive = true
        contentBottomToResult = pinResult

        let topToTitle = v.topAnchor.constraint(equalTo: rt.bottomAnchor, constant: 4)
        topToTitle.isActive = true
        resultViewTopToTitle = topToTitle

        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: Self.sectionContentInset),
            v.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -Self.sectionContentInset),
        ])
        resultView = v
        return v
    }

    /// removes result UI so the args section can own `contentContainer.bottom` without conflicting constraints
    private static func toolDetailSectionHeadingFont() -> NSFont {
        let base = NSFont.systemFont(ofSize: 9, weight: .bold)
        guard let roundedDesc = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: roundedDesc, size: 9) ?? base
    }

    private func applyToolDetailSectionHeading(to field: NSTextField, text: String, theme: any ThemeProtocol) {
        let font = Self.toolDetailSectionHeadingFont()
        let s = NSMutableAttributedString(string: text)
        let full = NSRange(location: 0, length: s.length)
        s.addAttribute(.font, value: font, range: full)
        s.addAttribute(.kern, value: 0.8, range: full)
        s.addAttribute(.foregroundColor, value: NSColor(theme.tertiaryText), range: full)
        field.attributedStringValue = s
    }

    private func tearDownResultSection() {
        resultTitleTopToArgs?.isActive = false
        resultViewTopToTitle?.isActive = false
        resultTitleTopToArgs = nil
        resultViewTopToTitle = nil

        contentBottomToResult?.isActive = false
        contentBottomToResult = nil

        resultSectionTitle?.removeFromSuperview()
        resultSectionTitle = nil
        resultView?.removeFromSuperview()
        resultView = nil

        contentBottomToArgs?.isActive = true
    }

    /// Memoized `ToolEnvelope.readsAsFailed` verdict. The sniff scans the whole result
    /// string, which gets expensive for large tool results, and the status color is
    /// recomputed on every cell (re)configure tick while a response streams. Results
    /// are write-once per call, so the verdict is keyed by (call id, byte length).
    private var cachedErrorVerdict: (callId: String, resultBytes: Int, isError: Bool)?

    private func isErrorResult(_ result: String, callId: String) -> Bool {
        let bytes = result.utf8.count
        if let cached = cachedErrorVerdict,
            cached.callId == callId, cached.resultBytes == bytes
        {
            return cached.isError
        }
        let verdict = ToolEnvelope.readsAsFailed(result)
        cachedErrorVerdict = (callId, bytes, verdict)
        return verdict
    }

    /// Apply the run's state to the row: a running call shimmers its title, a
    /// failed one shows a red cross, and anything else stays quiet. Also called
    /// from the TTS and MCP progress observers, so a `speak` call counts as
    /// running while it plays.
    private func applyStatus() {
        guard let item = currentItem, let theme = lastConfiguredTheme else { return }
        let toolName = item.call.function.name
        let speaking = toolName == "speak" && TTSService.shared.activeSpeakCallId == item.call.id
        let running = speaking || (item.result == nil && isStreaming)
        let failed = item.result.map { isErrorResult($0, callId: item.call.id) } ?? false
        // Upstream `W-tool-catalog-ui`: plain words ("Read a file"); the open
        // row adds the raw tool name in its details.
        var title = ToolDisplayName.friendly(
            for: toolName, running: speaking || item.result == nil,
            arguments: item.call.function.arguments, failed: failed)
        // A running MCP call that reports progress shows it (upstream #2990).
        if item.result == nil, let progress = MCPToolProgressRegistry.shared.message(for: item.call.id) {
            title += " · \(progress)"
        }
        header.setIcon(
            failed ? "xmark.circle.fill" : ToolCategory.from(toolName: toolName).icon,
            color: NSColor(failed ? theme.errorColor : running ? theme.secondaryText : theme.tertiaryText))
        header.setTitle(title, running: running, theme: theme)
    }

    private func applyDetail() {
        guard let item = currentItem, let theme = lastConfiguredTheme else { return }
        var detail = ActivityDetail(theme: theme)
        if isExpanded { detail.add(item.call.function.name) }
        if let elapsed = item.duration { detail.add(ActivityText.duration(elapsed)) }
        // #3434: an audit marker for a call that ran without its approval card.
        if item.approvalSkip != nil { detail.add(L("Ran without asking")) }
        if !isExpanded,
            let preview = PreviewGenerator.jsonPreview(item.call.function.arguments, maxLength: 80)
        {
            detail.add(preview)
        }
        header.setDetail(detail.text)
        header.setToolTip(item.approvalSkip?.displayDetail)
    }

    /// Show or hide the files link. Writes only on change: reassigning an
    /// `NSButton`'s state while the mouse is down on it ends the click.
    private func setFileChangesLinkHidden(_ hidden: Bool) {
        if fileChangesButton.isHidden != hidden { fileChangesButton.isHidden = hidden }
    }

    // MARK: - File changes link (upstream #2907 part A)

    private func refreshFileChangesLink(expanded: Bool? = nil) {
        guard let item = currentItem, item.result != nil, !(expanded ?? isExpanded),
            !FileDiff.diffProducingToolNames.contains(item.call.function.name)
        else {
            setFileChangesLinkHidden(true)
            return
        }
        let callId = item.call.id
        guard fileChangeLookupCallId != callId else {
            applyFileChangesLink()
            return
        }
        fileChangeLookupCallId = callId
        Task { @MainActor [weak self] in
            let set = await FileChangeJournal.shared.changeSet(forToolCallId: callId)
            guard let self, self.currentItemId == callId else { return }
            self.fileChangeSet = set
            self.applyFileChangesLink()
        }
    }

    private func applyFileChangesLink() {
        guard let set = fileChangeSet, !isExpanded, let theme = lastConfiguredTheme,
            !set.entries.isEmpty || set.status == .untracked
        else {
            setFileChangesLinkHidden(true)
            return
        }
        let count = set.entries.count
        var title: String
        switch set.status {
        case .untracked: title = L("Changes not tracked")
        default: title = L("\(count) files changed")
        }
        if set.status == .reverted { title += " · " + L("reverted") }
        let styled = ActivityText.link(
            title, color: NSColor(set.status == .reverted ? theme.tertiaryText : theme.accentColor), theme: theme)
        if fileChangesButton.attributedTitle != styled { fileChangesButton.attributedTitle = styled }
        fileChangesButton.toolTip = L("Show in File Changes")
        setFileChangesLinkHidden(false)
    }

    @objc private func openFileChanges() {
        guard let set = fileChangeSet else { return }
        FileChangeSummaryStore.requestPanel(sessionId: set.sessionId, focusing: set.id)
    }
}
