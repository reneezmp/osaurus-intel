//
//  NativeActivityGroupView.swift
//  osaurus
//
//  Pure AppKit rollup for a run of consecutive activity: thinking, tool calls,
//  file changes and the pending call. Collapsed it is a single row, either
//  what the run is doing now ("Writing index.html") or what it did ("Worked
//  for 12s · index.html +48 −24"). Expanded it stacks the run's individual
//  rows beside a guide line; their own expansion keeps working through the
//  shared expandedIds set. (Upstream #3962.)
//
//  Self-sizing: owns a selfHeight constraint (priority 750) like
//  NativeThinkingView so it reports height to the coordinator without a
//  bottomAnchor pin to the cell.
//
//  Intel adaptations: session redactions are passed down to thinking children;
//  step glyphs come from `ToolCategory`; a plain alpha fade instead of
//  `ExpandFade`.
//

import AppKit

final class NativeActivityGroupView: NSView {

    // MARK: Subviews

    private let header = ActivityHeaderView()
    /// Shown while the group is expanded — expands every step inside the
    /// group (in batches, see `expandAllTapped`).
    private let expandAllButton = NSButton()
    private let contentContainer = NSView()
    private let guideLine = NSView()
    private let childStack = NSStackView()

    // MARK: Layout

    private var selfHeight: NSLayoutConstraint?
    private let heightAnimation = DisclosureHeightAnimation()
    private var metrics = ActivityRowMetrics(LightTheme())

    // MARK: State

    private var isExpanded = false
    private var currentWidth: CGFloat = 0
    private var configuredBlockId: String?
    /// Child views keyed by their block id, reused across reconfigures so
    /// streaming appends don't rebuild existing children.
    private var childViews: [String: NSView] = [:]
    private var childOrder: [String] = []
    /// Last configured children/expansion — the expand-all action needs the
    /// per-step toggle ids and which of them are still collapsed.
    private var lastChildren: [ContentBlock] = []
    private var lastExpandedIds: Set<String> = []
    private var onToggleChild: ((String) -> Void)?
    /// Invalidates in-flight expand-all batches on collapse/teardown.
    private var expandAllGeneration = 0
    /// Results are written once per call, and deciding whether one failed
    /// parses it, so verdicts are kept by call id and byte length.
    private var errorVerdicts: [String: (bytes: Int, isError: Bool)] = [:]

    // MARK: Callbacks

    var onHeightChanged: (() -> Void)?

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Configure

    func configure(
        children: [ContentBlock],
        expandedIds: Set<String>,
        width: CGFloat,
        theme: any ThemeProtocol,
        isStreaming: Bool,
        blockId: String,
        sessionRedactions: [String: String] = [:],
        onToggleChild: @escaping (String) -> Void,
        onToggle: @escaping () -> Void,
        onHeightChanged: @escaping () -> Void
    ) {
        heightAnimation.isConfiguring = true
        metrics = ActivityRowMetrics(theme)
        header.onTap = onToggle
        self.onHeightChanged = onHeightChanged
        self.onToggleChild = onToggleChild
        currentWidth = width
        lastChildren = children
        lastExpandedIds = expandedIds

        let expanded = expandedIds.contains(blockId)
        let isSameBlock = configuredBlockId == blockId
        if !isSameBlock {
            errorVerdicts = [:]
            heightAnimation.cancel()
        }
        // Same-block collapsed → expanded: fade the children in instead of
        // popping (cell recycling and streaming reconfigures must not fade).
        let toggled = isSameBlock && expanded != isExpanded
        let expandTransition = toggled && expanded
        isExpanded = expanded
        configuredBlockId = blockId

        configureHeader(children: children, isStreaming: isStreaming, theme: theme)
        guideLine.layer?.backgroundColor = NSColor(theme.tertiaryText).withAlphaComponent(0.25).cgColor
        // A group on its way shut keeps its steps drawn until it is.
        let showsContent = expanded || toggled || heightAnimation.isRunning
        contentContainer.isHidden = !showsContent

        if expanded {
            configureChildren(
                children,
                expandedIds: expandedIds,
                theme: theme,
                isStreaming: isStreaming,
                sessionRedactions: sessionRedactions,
                onToggleChild: onToggleChild
            )
        } else if !showsContent {
            // Collapsed: drop child views so a huge expanded run doesn't keep
            // its markdown/tool layers alive off-screen.
            tearDownChildren()
        }

        if expandTransition, !ThemeMotion.reduceMotionEnabled {
            childStack.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                childStack.animator().alphaValue = 1
            }
        }

        heightAnimation.isConfiguring = false
        guard toggled else { return applyHeight() }
        heightAnimation.run(
            on: self,
            from: selfHeight?.constant ?? metrics.height,
            target: { [weak self] in self?.measuredHeight() ?? 0 },
            apply: { [weak self] in self?.setHeight($0) },
            finish: { [weak self] in
                guard let self, !self.isExpanded else { return }
                self.contentContainer.isHidden = true
                self.tearDownChildren()
            }
        )
    }

    // MARK: - Header

    private func configureHeader(children: [ContentBlock], isStreaming: Bool, theme: any ThemeProtocol) {
        header.apply(metrics: metrics, theme: theme)
        let liveTitle = ContentBlock.liveActivityTitle(of: children, isStreaming: isStreaming)
        let total = ContentBlock.activityDuration(of: children)
        let title =
            liveTitle ?? (total > 0 ? L("Worked for \(ActivityText.duration(total))") : L("Worked"))
        header.setIcon("sparkles", color: NSColor(liveTitle == nil ? theme.tertiaryText : theme.secondaryText))
        header.setTitle(title, running: liveTitle != nil, theme: theme)

        var detail = ActivityDetail(theme: theme)
        // While the run works, the title already says what matters.
        if liveTitle == nil, let files = ContentBlock.activityFileSummary(of: children) {
            detail.add(files.fileName ?? L("\(files.fileCount) files"))
            detail.addCounts(added: files.added, removed: files.removed)
        }
        // Failures show without opening the group, also while it still runs.
        let failed = failedCount(in: children)
        if failed > 0 { detail.add(L("\(failed) failed"), color: NSColor(theme.errorColor)) }
        header.setDetail(detail.text)
        let steps = ContentBlock.activityStepCount(of: children)
        header.setToolTip(steps == 1 ? L("1 step") : "\(steps) \(L("steps"))")
        header.setExpanded(isExpanded)

        // Expand All / Collapse All while the group is open: expand when any
        // step is still collapsed, collapse once everything is open.
        let toggleIds = Self.stepToggleIds(of: children)
        let hidesExpandAll = !isExpanded || toggleIds.isEmpty
        if expandAllButton.isHidden != hidesExpandAll { expandAllButton.isHidden = hidesExpandAll }
        guard !hidesExpandAll else { return }
        let allStepsExpanded = toggleIds.allSatisfy { lastExpandedIds.contains($0) }
        let buttonTitle = ActivityText.link(
            allStepsExpanded ? L("Collapse All") : L("Expand All"),
            color: NSColor(theme.tertiaryText), theme: theme)
        // Rewriting a button's title ends a click in progress.
        guard expandAllButton.attributedTitle != buttonTitle else { return }
        expandAllButton.attributedTitle = buttonTitle
        expandAllButton.toolTip = allStepsExpanded ? L("Collapse all steps") : L("Expand all steps")
        expandAllButton.setAccessibilityLabel(expandAllButton.toolTip ?? "")
    }

    private func failedCount(in children: [ContentBlock]) -> Int {
        children.reduce(0) { count, child in
            guard case let .toolCallGroup(calls) = child.kind else { return count }
            return count + calls.filter { isError($0) }.count
        }
    }

    private func isError(_ call: ToolCallItem) -> Bool {
        guard let result = call.result else { return false }
        let bytes = result.utf8.count
        if let known = errorVerdicts[call.call.id], known.bytes == bytes { return known.isError }
        let verdict = ToolEnvelope.readsAsFailed(result)
        errorVerdicts[call.call.id] = (bytes, verdict)
        return verdict
    }

    /// Children carry their own hover outset, so a step's glyph lands on the
    /// group's text edge.
    private var childLeadingInset: CGFloat { metrics.contentLeading - ActivityRowMetrics.hoverOutset }
    private var childWidth: CGFloat { max(currentWidth - childLeadingInset, 100) }

    // MARK: Measured height (used by cell coordinator)

    func measuredHeight() -> CGFloat {
        guard isExpanded, !childOrder.isEmpty else { return metrics.height }
        let contentH = childOrder.reduce(CGFloat(0)) { total, id in
            switch childViews[id] {
            case let view as NativeThinkingView: return total + view.displayedHeight()
            case let view as NativeToolCallGroupView: return total + view.measuredHeight()
            case let view as NativeFileDiffView: return total + view.displayedHeight(cardWidth: childWidth)
            case let view as NativePendingToolCallView: return total + view.measuredHeight()
            default: return total
            }
        }
        return metrics.height + metrics.contentTopGap + contentH + metrics.contentBottomPadding
    }

    // MARK: - Children

    private static func makeChildView(for kind: ContentBlockKind) -> NSView? {
        switch kind {
        case .thinking: return NativeThinkingView()
        case .toolCallGroup: return NativeToolCallGroupView()
        case .fileDiff: return NativeFileDiffView()
        case .pendingToolCall: return NativePendingToolCallView()
        default: return nil
        }
    }

    private func configureChildren(
        _ children: [ContentBlock],
        expandedIds: Set<String>,
        theme: any ThemeProtocol,
        isStreaming: Bool,
        sessionRedactions: [String: String],
        onToggleChild: @escaping (String) -> Void
    ) {
        // Rearrange only when membership/order changed, and move only the
        // views that did: a step finishing swaps one row, and the others keep
        // their hover, selection and running animations.
        if children.map(\.id) != childOrder {
            var kept: [String: NSView] = [:]
            var order: [String] = []
            for child in children {
                guard kept[child.id] == nil,
                    let view = childViews[child.id] ?? Self.makeChildView(for: child.kind)
                else { continue }
                kept[child.id] = view
                order.append(child.id)
            }
            for (id, view) in childViews where kept[id] == nil {
                childStack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            for (index, id) in order.enumerated() {
                guard let view = kept[id] else { continue }
                let arranged = childStack.arrangedSubviews
                if index < arranged.count, arranged[index] === view { continue }
                let isNew = view.superview == nil
                view.translatesAutoresizingMaskIntoConstraints = false
                childStack.insertArrangedSubview(view, at: index)
                if isNew { view.widthAnchor.constraint(equalTo: childStack.widthAnchor).isActive = true }
            }
            childViews = kept
            childOrder = order
        }

        let heightChanged: () -> Void = { [weak self] in self?.applyHeight() }
        for child in children {
            guard let view = childViews[child.id] else { continue }
            switch child.kind {
            case let .thinking(_, text, streaming, duration):
                (view as? NativeThinkingView)?.configure(
                    thinking: text,
                    thinkingLength: text.count,
                    width: childWidth,
                    isStreaming: streaming,
                    isExpanded: expandedIds.contains(child.id),
                    duration: duration,
                    theme: theme,
                    blockId: child.id,
                    sessionRedactions: sessionRedactions,
                    onToggle: { onToggleChild(child.id) },
                    onHeightChanged: heightChanged
                )
            case let .toolCallGroup(calls):
                (view as? NativeToolCallGroupView)?.configure(
                    calls: calls,
                    expandedIds: expandedIds,
                    width: childWidth,
                    theme: theme,
                    isStreaming: isStreaming,
                    onToggle: { id in onToggleChild(id) },
                    onHeightChanged: heightChanged
                )
            case let .fileDiff(diff):
                guard let diffView = view as? NativeFileDiffView else { continue }
                diffView.onToggleCollapse = { onToggleChild(child.id) }
                diffView.onHeightChanged = heightChanged
                diffView.configure(
                    diff: diff, collapsed: !expandedIds.contains(child.id), width: childWidth, theme: theme)
            case let .pendingToolCall(toolName, argPreview, argSize):
                (view as? NativePendingToolCallView)?.configure(
                    toolName: toolName, argPreview: argPreview, argSize: argSize, theme: theme)
            default:
                break
            }
        }
    }

    private func tearDownChildren() {
        // Collapsing the group cancels any in-flight expand-all batches.
        expandAllGeneration += 1
        for v in childStack.arrangedSubviews {
            childStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        childViews = [:]
        childOrder = []
    }

    // MARK: - Private

    /// The height on screen: mid-disclosure the moving one.
    func displayedHeight() -> CGFloat { heightAnimation.displayed ?? measuredHeight() }

    private func applyHeight() {
        guard !heightAnimation.holdsHeight else { return }
        setHeight(measuredHeight())
    }

    private func setHeight(_ height: CGFloat) {
        selfHeight?.constant = height
        onHeightChanged?()
    }

    private func buildViews() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        expandAllButton.target = self
        expandAllButton.action = #selector(expandAllTapped)
        expandAllButton.isHidden = true
        header.addAccessory(expandAllButton)
        addSubview(header)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true
        contentContainer.isHidden = true
        addSubview(contentContainer)

        guideLine.translatesAutoresizingMaskIntoConstraints = false
        guideLine.wantsLayer = true
        contentContainer.addSubview(guideLine)

        childStack.translatesAutoresizingMaskIntoConstraints = false
        childStack.orientation = .vertical
        childStack.spacing = 0
        childStack.alignment = .leading
        contentContainer.addSubview(childStack)

        let height = heightAnchor.constraint(equalToConstant: metrics.height)
        height.priority = NSLayoutConstraint.Priority(rawValue: 750)
        selfHeight = height

        NSLayoutConstraint.activate([
            height,
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),

            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: metrics.contentTopGap),

            guideLine.widthAnchor.constraint(equalToConstant: 1),
            guideLine.centerXAnchor.constraint(
                equalTo: contentContainer.leadingAnchor, constant: metrics.iconCenterX),
            guideLine.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            guideLine.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            childStack.leadingAnchor.constraint(
                equalTo: contentContainer.leadingAnchor, constant: childLeadingInset),
            childStack.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            childStack.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            // Bottom pin sizes the container to its children — without it the
            // container's frame resolves to zero height and hit testing culls
            // clicks on the (still-drawn) child rows.
            childStack.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    // MARK: - Expand all

    /// Toggle ids of every step in the group, in display order: a thinking
    /// or file child expands by its block id, a tool-call child by each call id.
    private static func stepToggleIds(of children: [ContentBlock]) -> [String] {
        children.flatMap { child -> [String] in
            switch child.kind {
            case .thinking: return [child.id]
            case let .toolCallGroup(calls): return calls.map { $0.call.id }
            case let .fileDiff(diff): return diff.isStreamingPreview ? [] : [child.id]
            default: return []
            }
        }
    }

    /// Expands every still-collapsed step, or — when everything is already
    /// open — collapses them all. Batched: each toggle triggers a cell
    /// reconfigure + row re-measure, so a run with dozens of steps would
    /// stutter if flipped in one burst. A few per tick keeps the table
    /// responsive and reads as a quick top-to-bottom cascade.
    @objc private func expandAllTapped() {
        let allIds = Self.stepToggleIds(of: lastChildren)
        let collapsed = allIds.filter { !lastExpandedIds.contains($0) }
        // Any collapsed step → expand those; none → collapse everything.
        let expanding = !collapsed.isEmpty
        let pending = expanding ? collapsed : allIds
        guard !pending.isEmpty, let toggle = onToggleChild else { return }

        expandAllGeneration += 1
        let generation = expandAllGeneration
        let batchSize = 3
        let batchInterval = 0.12

        for (batchIndex, start) in stride(from: 0, to: pending.count, by: batchSize).enumerated() {
            let batch = Array(pending[start ..< min(start + batchSize, pending.count)])
            DispatchQueue.main.asyncAfter(
                deadline: .now() + batchInterval * Double(batchIndex)
            ) { [weak self] in
                guard let self, self.expandAllGeneration == generation, self.isExpanded
                else { return }
                // Re-check against the latest expansion state — a step the
                // user flipped since the tap must not be toggled back the
                // other way.
                for id in batch
                where self.lastExpandedIds.contains(id) != expanding {
                    toggle(id)
                }
            }
        }
    }
}
