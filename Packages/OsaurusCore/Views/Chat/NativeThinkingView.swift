//
//  NativeThinkingView.swift
//  osaurus
//
//  Pure AppKit thinking/reasoning disclosure block: an activity row (see
//  `ActivityHeaderView`) with the reasoning text underneath when open.
//  Replaces the SwiftUI ThinkingBlockView for table cells, eliminating NSHostingView
//  overhead and keeping expand/collapse height changes local to the coordinator.
//
//  Self-sizing: the view owns a selfHeight constraint (priority 750) so it can
//  report the correct height to the coordinator without a bottomAnchor pin to the cell.
//

import AppKit

// MARK: - NativeThinkingView

final class NativeThinkingView: NSView {

    // MARK: Subviews

    private let header = ActivityHeaderView()
    private let contentContainer = NSView()
    private var markdownView: NativeMarkdownView?

    var linkContextProvider: (() -> ChatLinkContext)? {
        didSet { markdownView?.linkContextProvider = linkContextProvider }
    }

    // MARK: Self-sizing height constraint

    private var selfHeight: NSLayoutConstraint?
    private let heightAnimation = DisclosureHeightAnimation()
    private var configuredBlockId: String?

    // MARK: State

    private var isExpanded = false
    private var currentWidth: CGFloat = 0
    private var metrics = ActivityRowMetrics(LightTheme())

    // MARK: Callbacks

    var onHeightChanged: (() -> Void)?

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let h = hit {
            // `contentContainer` can return itself for transparent gaps; route into markdown for selection
            if h === contentContainer && isExpanded, let mdv = markdownView {
                let p = convert(point, to: mdv)
                return mdv.hitTest(p) ?? h
            }
            return h
        }
        guard isExpanded, let mdv = markdownView else { return nil }
        let p = convert(point, to: mdv)
        return mdv.hitTest(p)
    }

    // MARK: Configure

    func configure(
        thinking: String,
        thinkingLength: Int?,
        width: CGFloat,
        isStreaming: Bool,
        isExpanded: Bool,
        duration: TimeInterval? = nil,
        theme: any ThemeProtocol,
        blockId: String,
        sessionRedactions: [String: String] = [:],
        onToggle: @escaping () -> Void,
        onHeightChanged: @escaping () -> Void
    ) {
        heightAnimation.isConfiguring = true
        header.onTap = onToggle
        self.onHeightChanged = onHeightChanged
        self.currentWidth = width
        let isSameBlock = configuredBlockId == blockId
        if !isSameBlock { heightAnimation.cancel() }
        configuredBlockId = blockId
        let toggled = isSameBlock && isExpanded != self.isExpanded
        self.isExpanded = isExpanded
        metrics = ActivityRowMetrics(theme)

        let charCount = thinkingLength ?? thinking.count

        header.apply(metrics: metrics, theme: theme)
        header.setIcon(
            "brain.head.profile", color: NSColor(isStreaming ? theme.secondaryText : theme.tertiaryText))
        // Present tense while streaming; once done, past tense with the
        // elapsed time ("Thought for 30s") when known (upstream #1259).
        // The in-progress title is deliberately a separate catalog key from
        // the mode label `thinking.mode.label` (upstream #3280).
        let title: String
        if isStreaming {
            title = L("Thinking")
        } else if let duration {
            title = "\(L("Thought for")) \(ActivityText.duration(duration))"
        } else {
            title = L("Thought")
        }
        header.setTitle(title, running: isStreaming, theme: theme)
        var detail = ActivityDetail(theme: theme)
        if !isExpanded, charCount > 0 { detail.add(formatCharCount(charCount)) }
        header.setDetail(detail.text)
        header.setExpanded(isExpanded)

        // A step on its way shut keeps its text drawn until it is.
        contentContainer.isHidden = !(isExpanded || toggled || heightAnimation.isRunning)

        if isExpanded {
            let mdv = ensureMarkdownView()
            mdv.configure(
                text: thinking,
                width: contentWidth,
                theme: theme,
                cacheKey: "\(blockId)-thinking",
                isStreaming: isStreaming
            )
            // Reasoning text is assistant-side restored content (the unscrubber
            // rewrote any placeholders before it reached this view), so the
            // direction is always `.inbound`. Empty `sessionRedactions`
            // short-circuits, so chats without the Privacy Filter stay
            // allocation-free (upstream Classic final).
            mdv.setRedactionHighlights(
                RedactionHighlight.buildDictionary(from: sessionRedactions, direction: .inbound),
                theme: theme
            )
            mdv.onHeightChanged = { [weak self] in self?.applyHeight() }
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
            }
        )
    }

    private var contentWidth: CGFloat {
        max(0, currentWidth - metrics.contentLeading - metrics.contentTrailing)
    }

    // MARK: Measured height (used by cell coordinator)

    func measuredHeight() -> CGFloat {
        guard isExpanded, let mdv = markdownView else { return metrics.height }
        return metrics.height + metrics.contentTopGap + mdv.measuredHeight(for: contentWidth)
            + metrics.contentBottomPadding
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

        addSubview(header)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.isHidden = true
        addSubview(contentContainer)

        // self sizing height constraint (priority 750, overridden by external bottomAnchor if present)
        let h = heightAnchor.constraint(equalToConstant: metrics.height)
        h.priority = NSLayoutConstraint.Priority(rawValue: 750)
        h.isActive = true
        selfHeight = h

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),

            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.contentLeading),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -metrics.contentTrailing),
            contentContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: metrics.contentTopGap),
        ])
    }

    private func ensureMarkdownView() -> NativeMarkdownView {
        if let mdv = markdownView { return mdv }
        let mdv = NativeMarkdownView()
        mdv.translatesAutoresizingMaskIntoConstraints = false
        mdv.linkContextProvider = linkContextProvider
        contentContainer.addSubview(mdv)
        NSLayoutConstraint.activate([
            mdv.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            mdv.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            mdv.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            mdv.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
        markdownView = mdv
        return mdv
    }

    private func formatCharCount(_ count: Int) -> String {
        if count < 1000 { return count == 1 ? L("1 char") : L("\(count) chars") }
        if count < 10_000 { return L("\(String(format: "%.1f", Double(count) / 1000))k chars") }
        return L("\(String(count / 1000))k chars")
    }
}
