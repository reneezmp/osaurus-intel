//
//  NativeBlockViews.swift
//  osaurus
//
//  Pure AppKit views for block types that avoid SwiftUI in table cells.
//
//    NativeTypingIndicatorView     — bouncing CALayer dots + memory label
//    NativePendingToolCallView     — pulsing dot + tool name + scrolling arg preview
//    (NativeArtifactCardView lives in NativeArtifactCardView.swift)
//

import AppKit
import Combine
import QuartzCore

// MARK: - NativeTypingIndicatorView

final class NativeTypingIndicatorView: NSView {

    // MARK: Subviews

    private let dotStack = NSStackView()
    private var dots: [CALayer] = []
    private let memoryIcon = NSImageView()
    private let memoryLabel = NSTextField(labelWithString: "")
    private var memoryStack: NSStackView?
    private let loadingLabel = NSTextField(labelWithString: "")

    // MARK: Animation

    nonisolated(unsafe) private var bounceTimer: Timer?
    nonisolated(unsafe) private var memoryPollTimer: Timer?
    private var currentDot = 0
    private var cancellables: [Any] = []  // Combine sinks

    // MARK: State

    private var theme: (any ThemeProtocol)?
    private var isShowingLoadingLabel = false

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
        observeModelLoading()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        bounceTimer?.invalidate()
        memoryPollTimer?.invalidate()
    }

    /// Stop animations + memory polling when the cell scrolls offscreen or gets reused —
    /// otherwise every live typing indicator instance keeps firing CABasicAnimation ticks
    /// into WindowServer regardless of visibility.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startAnimation()
            observeMemory()
        } else {
            bounceTimer?.invalidate(); bounceTimer = nil
            memoryPollTimer?.invalidate(); memoryPollTimer = nil
        }
    }

    func configure(theme: any ThemeProtocol) {
        guard self.theme == nil || !isSameTheme(theme) else { return }
        self.theme = theme
        updateColors(theme)
    }

    // MARK: - Private: Build

    private func buildViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        // Dot container
        dotStack.orientation = .horizontal
        dotStack.spacing = 4
        dotStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dotStack)

        // Create 3 dot host views (CALayer circles drawn inside)
        for _ in 0 ..< 3 {
            let host = NSView()
            host.translatesAutoresizingMaskIntoConstraints = false
            host.wantsLayer = true
            host.widthAnchor.constraint(equalToConstant: 6).isActive = true
            host.heightAnchor.constraint(equalToConstant: 6).isActive = true
            let circle = CALayer()
            circle.cornerRadius = 3
            circle.backgroundColor = NSColor.tertiaryLabelColor.cgColor
            circle.frame = CGRect(x: 0, y: 0, width: 6, height: 6)
            host.layer?.addSublayer(circle)
            dotStack.addArrangedSubview(host)
            dots.append(circle)
        }

        NSLayoutConstraint.activate([
            dotStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            dotStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // "Loading Model..." label (hidden by default, shown during model load)
        loadingLabel.stringValue = "Loading Model..."
        loadingLabel.font = .systemFont(ofSize: 12, weight: .medium)
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        loadingLabel.isHidden = true
        addSubview(loadingLabel)
        NSLayoutConstraint.activate([
            loadingLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            loadingLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // height is controlled by the parent cell — no fixed height constraint here
    }

    private func observeMemory() {
        memoryPollTimer?.invalidate()
        let monitor = SystemMonitorService.shared
        let t = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateMemoryLabel(monitor: monitor)
            }
        }
        t.tolerance = 0.5
        memoryPollTimer = t

        updateMemoryLabel(monitor: monitor)
    }

    /// Mutually-exclusive states the typing indicator can advertise on its
    /// inline label. Order of evaluation in `currentLoadingPhase` encodes
    /// priority: sandbox provisioning blocks the rest of the turn, so it
    /// wins over preflight (which only runs once the model is up), which
    /// in turn wins over a raw model-load tick.
    private enum LoadingPhase {
#if !OSAURUS_INTEL
        case sandbox
#endif
        case preflight
        case modelLoad

        var labelText: String {
            switch self {
#if !OSAURUS_INTEL
            case .sandbox: "Sandbox is still loading..."
#endif
            case .preflight: "Searching capabilities..."
            case .modelLoad: "Loading Model..."
            }
        }
    }

    private func observeModelLoading() {
        // Merge every truth source the label depends on into a single Void
        // tick stream and recompute synchronously in the sink. Evaluating
        // eagerly against the MainActor singletons is cleaner than threading
        // six values through CombineLatest, especially since the sandbox
        // gate also requires a per-agent `effectiveAutonomousExec` lookup.
        let progress = InferenceProgressManager.shared
#if !OSAURUS_INTEL
        let sandbox = SandboxManager.State.shared
#endif
        let agents = AgentManager.shared

        var triggers: [AnyPublisher<Void, Never>] = [
            progress.$loadInFlightCount.map { _ in () }.eraseToAnyPublisher(),
            progress.$isPreflighting.map { _ in () }.eraseToAnyPublisher(),
        ]
#if !OSAURUS_INTEL
        triggers.append(sandbox.$status.map { _ in () }.eraseToAnyPublisher())
        triggers.append(sandbox.$isProvisioning.map { _ in () }.eraseToAnyPublisher())
#endif
        triggers.append(agents.$activeAgentId.map { _ in () }.eraseToAnyPublisher())
        triggers.append(agents.$agents.map { _ in () }.eraseToAnyPublisher())

        cancellables.append(
            Publishers.MergeMany(triggers)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refreshLoadingPhase() }
        )
    }

    /// Recompute and apply the current loading phase. Must be called on
    /// the main thread — caller is responsible for hopping there.
    private func refreshLoadingPhase() {
        applyLoadingPhase(currentLoadingPhase())
    }

    private func currentLoadingPhase() -> LoadingPhase? {
        let progress = InferenceProgressManager.shared
#if !OSAURUS_INTEL
        let sandbox = SandboxManager.State.shared
#endif
        let agents = AgentManager.shared

#if !OSAURUS_INTEL
        let agentUsesSandbox =
            agents.effectiveAutonomousExec(for: agents.activeAgentId)?.enabled == true
        let sandboxBooting = sandbox.status == .starting || sandbox.isProvisioning

        if agentUsesSandbox && sandboxBooting { return .sandbox }
#endif
        if progress.isPreflighting { return .preflight }
        if progress.loadInFlightCount > 0 { return .modelLoad }
        return nil
    }

    private func applyLoadingPhase(_ phase: LoadingPhase?) {
        let showing = phase != nil
        let expectedText = phase?.labelText ?? loadingLabel.stringValue

        guard
            showing != isShowingLoadingLabel
                || (showing && loadingLabel.stringValue != expectedText)
        else { return }

        isShowingLoadingLabel = showing
        loadingLabel.stringValue = expectedText
        loadingLabel.isHidden = !showing
        dotStack.isHidden = showing
        memoryStack?.isHidden = showing
    }

    private func updateMemoryLabel(monitor: SystemMonitorService) {
        guard monitor.totalMemoryGB > 0, !isShowingLoadingLabel else {
            memoryStack?.isHidden = true
            return
        }
        let used = monitor.usedMemoryGB
        let total = monitor.totalMemoryGB
        memoryLabel.stringValue = String(format: "%.1f / %.0f GB", used, total)

        if memoryStack == nil {
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false

            memoryIcon.image = SymbolImageCache.image("memorychip", accessibilityDescription: nil)
            memoryIcon.contentTintColor = .orange
            memoryIcon.translatesAutoresizingMaskIntoConstraints = false
            memoryIcon.widthAnchor.constraint(equalToConstant: 12).isActive = true
            memoryIcon.heightAnchor.constraint(equalToConstant: 12).isActive = true

            memoryLabel.translatesAutoresizingMaskIntoConstraints = false
            memoryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            memoryLabel.textColor = .orange

            stack.addArrangedSubview(memoryIcon)
            stack.addArrangedSubview(memoryLabel)
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: dotStack.trailingAnchor, constant: 10),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            memoryStack = stack
        }
        memoryStack?.isHidden = false
    }

    private func updateColors(_ theme: any ThemeProtocol) {
        let primary = NSColor(theme.accentColor)
        let secondary = NSColor(theme.tertiaryText).withAlphaComponent(0.6)
        for (i, dot) in dots.enumerated() {
            dot.backgroundColor = (i == currentDot ? primary : secondary).cgColor
        }
        loadingLabel.textColor = NSColor(theme.secondaryText)
    }

    private func startAnimation() {
        bounceTimer?.invalidate()
        bounceTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.bounceDot()
            }
        }
    }

    private func bounceDot() {
        let prev = currentDot
        currentDot = (currentDot + 1) % 3

        let primary = (theme.map { NSColor($0.accentColor) }) ?? .controlAccentColor
        let secondary = NSColor.tertiaryLabelColor.withAlphaComponent(0.6)

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)

        // raise current dot
        let bounce = CABasicAnimation(keyPath: "position.y")
        bounce.fromValue = dots[currentDot].position.y
        bounce.toValue = dots[currentDot].position.y + 4
        bounce.duration = 0.15
        bounce.autoreverses = true
        bounce.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dots[currentDot].add(bounce, forKey: "bounce")
        dots[currentDot].backgroundColor = primary.cgColor

        // dim previous
        dots[prev].backgroundColor = secondary.cgColor

        CATransaction.commit()
    }

    private func isSameTheme(_ t: any ThemeProtocol) -> Bool {
        theme?.primaryFontName == t.primaryFontName
    }
}

// MARK: - NativePendingToolCallView

final class NativePendingToolCallView: NSView {

    // MARK: Subviews

    private let pulseLayer = CALayer()
    private let pulseHost = NSView()
    private let categoryIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let argsContainer = NSView()
    private let argsLabel = NSTextField(labelWithString: "")

    // MARK: State

    nonisolated(unsafe) private var pulseTimer: Timer?
    private var isPulseUp = false

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        pulseTimer?.invalidate()
    }

    /// Stop the pulse when the cell leaves the window so recycled/offscreen
    /// instances don't keep driving CATransaction ticks.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startPulse()
        } else {
            pulseTimer?.invalidate()
            pulseTimer = nil
        }
    }

    // MARK: Configure

    func configure(
        toolName: String,
        argPreview: String?,
        argSize: Int,
        theme: any ThemeProtocol
    ) {
        let category = ToolCategory.from(toolName: toolName)
        categoryIcon.image = SymbolImageCache.image(category.icon, accessibilityDescription: nil)
        categoryIcon.contentTintColor = NSColor(theme.secondaryText)

        // Upstream `W-tool-catalog-ui`: the call being written reads as plain
        // words ("Writing a file…") instead of the raw tool name.
        nameLabel.stringValue = ToolDisplayName.friendly(for: toolName, running: true, pendingBytes: argSize)
        nameLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        nameLabel.textColor = NSColor(theme.primaryText)

        if argSize > 0 {
            let kb = Double(argSize) / 1024.0
            sizeLabel.stringValue = argSize < 1024 ? "\(argSize) B" : String(format: "%.1f KB", kb)
            sizeLabel.isHidden = false
        } else {
            sizeLabel.isHidden = true
        }
        sizeLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        sizeLabel.textColor = NSColor(theme.tertiaryText)

        pulseLayer.backgroundColor = NSColor(theme.accentColor).cgColor

        if let preview = argPreview, !preview.isEmpty {
            argsLabel.stringValue = Self.normalizedArgPreviewForDisplay(preview)
            argsLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            argsLabel.textColor = NSColor(theme.tertiaryText)
            argsContainer.isHidden = false
            argsContainer.layer?.backgroundColor = NSColor(theme.secondaryBackground).withAlphaComponent(0.5).cgColor
        } else {
            argsContainer.isHidden = true
        }

        startPulse()
    }

    /// streamed JSON often contains literal `\n` / `\t` pairs; show them as real newlines for the preview
    private static func normalizedArgPreviewForDisplay(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\r", with: "\r")
            .replacingOccurrences(of: "\\t", with: "\t")
    }

    override func layout() {
        super.layout()
        let w = argsContainer.bounds.width - 16
        if w > 1, abs(argsLabel.preferredMaxLayoutWidth - w) > 0.5 {
            argsLabel.preferredMaxLayoutWidth = w
            argsLabel.invalidateIntrinsicContentSize()
        }
    }

    // MARK: - Private: Build

    private func buildViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        // Pulse dot host
        pulseHost.translatesAutoresizingMaskIntoConstraints = false
        pulseHost.wantsLayer = true
        pulseLayer.cornerRadius = 4
        pulseLayer.frame = CGRect(x: 0, y: 0, width: 8, height: 8)
        pulseHost.layer?.addSublayer(pulseLayer)
        addSubview(pulseHost)

        // Category icon
        categoryIcon.translatesAutoresizingMaskIntoConstraints = false
        categoryIcon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(categoryIcon)

        // Name label
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.isEditable = false
        nameLabel.isBordered = false
        nameLabel.drawsBackground = false
        nameLabel.maximumNumberOfLines = 1
        addSubview(nameLabel)

        // Size label
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.isEditable = false
        sizeLabel.isBordered = false
        sizeLabel.drawsBackground = false
        sizeLabel.isHidden = true
        addSubview(sizeLabel)

        // Args container
        argsContainer.translatesAutoresizingMaskIntoConstraints = false
        argsContainer.wantsLayer = true
        argsContainer.layer?.cornerRadius = 4
        argsContainer.isHidden = true
        addSubview(argsContainer)

        // Args label inside container
        argsLabel.translatesAutoresizingMaskIntoConstraints = false
        argsLabel.isEditable = false
        argsLabel.isBordered = false
        argsLabel.drawsBackground = false
        argsLabel.usesSingleLineMode = false
        argsLabel.maximumNumberOfLines = 3
        argsLabel.lineBreakMode = .byWordWrapping
        if let cell = argsLabel.cell as? NSTextFieldCell {
            cell.wraps = true
        }
        argsContainer.addSubview(argsLabel)

        let rowH: CGFloat = 32
        NSLayoutConstraint.activate([
            pulseHost.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            pulseHost.centerYAnchor.constraint(equalTo: topAnchor, constant: rowH / 2),
            pulseHost.widthAnchor.constraint(equalToConstant: 8),
            pulseHost.heightAnchor.constraint(equalToConstant: 8),

            categoryIcon.leadingAnchor.constraint(equalTo: pulseHost.trailingAnchor, constant: 8),
            categoryIcon.centerYAnchor.constraint(equalTo: pulseHost.centerYAnchor),
            categoryIcon.widthAnchor.constraint(equalToConstant: 12),
            categoryIcon.heightAnchor.constraint(equalToConstant: 12),

            nameLabel.leadingAnchor.constraint(equalTo: categoryIcon.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: pulseHost.centerYAnchor),

            sizeLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            sizeLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),

            argsContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            argsContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            argsContainer.topAnchor.constraint(equalTo: topAnchor, constant: rowH + 4),
            argsContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            // ~3 lines of 10pt monospace + vertical padding
            argsContainer.heightAnchor.constraint(equalToConstant: 52),

            argsLabel.leadingAnchor.constraint(equalTo: argsContainer.leadingAnchor, constant: 8),
            argsLabel.trailingAnchor.constraint(equalTo: argsContainer.trailingAnchor, constant: -8),
            argsLabel.topAnchor.constraint(equalTo: argsContainer.topAnchor, constant: 4),
            argsLabel.bottomAnchor.constraint(lessThanOrEqualTo: argsContainer.bottomAnchor, constant: -4),
        ])
    }

    private func startPulse() {
        pulseTimer?.invalidate()
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyPulseTick()
            }
        }
    }

    private func applyPulseTick() {
        isPulseUp.toggle()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.4)
        pulseLayer.opacity = isPulseUp ? 1.0 : 0.3
        CATransaction.commit()
    }
}

// MARK: - Preflight row height (NSTableView delegate fast path)

enum PreflightCapabilitiesRowHeight {
    private static let rowHeight: CGFloat = 22
    private static let chipSpacing: CGFloat = 4
    private static let iconSize: CGFloat = 14
    private static let iconTrailingGap: CGFloat = 6

    static func estimated(items: [PreflightCapabilityItem], tableWidth: CGFloat) -> CGFloat {
        guard !items.isEmpty else { return 1 }
        let innerW = max(tableWidth - 32 - iconSize - iconTrailingGap, 40)
        var x: CGFloat = 0
        var y: CGFloat = 0
        for item in items {
            let w = CGFloat(item.name.count) * 7 + 16
            if x + w > innerW && x > 0 {
                x = 0
                y += rowHeight + chipSpacing
            }
            x += w + chipSpacing
        }
        return y + rowHeight
    }
}

// MARK: - Preflight chip cell (vertical centering)

/// default `NSTextFieldCell` baseline layout leaves uneven padding in short fixed-height pills
private final class PreflightChipTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        guard let font = font else { return super.drawingRect(forBounds: rect) }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor ?? NSColor.labelColor,
        ]
        let s = NSAttributedString(string: stringValue, attributes: attrs)
        let textH = ceil(
            s.boundingRect(
                with: NSSize(width: max(rect.width - 8, 1), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height
        )
        let y = rect.minY + floor((rect.height - textH) / 2)
        return NSRect(x: rect.minX + 4, y: y, width: rect.width - 8, height: textH)
    }

    /// `drawingRect(forBounds:)` alone is not enough: `NSTextFieldCell` still places glyphs on a
    /// baseline inside that rect (NeXT-era metrics), which reads top-heavy in flipped, short rows.
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let font = font else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor ?? NSColor.labelColor,
            .paragraphStyle: paragraphStyle,
        ]
        let s = NSAttributedString(string: stringValue, attributes: attrs)
        let r = drawingRect(forBounds: cellFrame)
        s.draw(with: r, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    override init(textCell string: String) {
        super.init(textCell: string)
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }
}

// MARK: - NativePreflightCapabilitiesView

/// icon + wrapping monospaced chips; flipped coords + manual frames; no SwiftUI
final class NativePreflightCapabilitiesView: NSView {

    static let rowHeight: CGFloat = 22
    private static let chipSpacing: CGFloat = 4
    private static let iconSize: CGFloat = 14
    private static let iconTrailingGap: CGFloat = 6

    private let iconView = NSImageView()
    private var chipFields: [NSTextField] = []
    private var heightConstraint: NSLayoutConstraint?
    private var layoutWidthHint: CGFloat = 400
    private var contentHeight: CGFloat = 0

    var onHeightChanged: (() -> Void)?

    override var isFlipped: Bool { true }

    func measuredContentHeight() -> CGFloat {
        heightConstraint?.constant ?? contentHeight
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        let hc = heightAnchor.constraint(equalToConstant: Self.rowHeight)
        hc.priority = .required
        hc.isActive = true
        heightConstraint = hc

        let rowCenter = Self.rowHeight / 2
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: topAnchor, constant: rowCenter),
            iconView.widthAnchor.constraint(equalToConstant: Self.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: Self.iconSize),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(items: [PreflightCapabilityItem], theme: any ThemeProtocol, layoutWidth: CGFloat) {
        layoutWidthHint = max(layoutWidth, 100)

        let types = Set(items.map(\.type))
        let iconName: String
        if types.count == 1, let only = types.first { iconName = only.icon } else { iconName = "sparkles" }
        iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)
        iconView.contentTintColor = NSColor(theme.tertiaryText)

        for f in chipFields { f.removeFromSuperview() }
        chipFields = []

        guard !items.isEmpty else {
            iconView.isHidden = true
            setContentHeight(0)
            return
        }

        iconView.isHidden = false
        for item in items {
            let f = makeChipField(text: item.name, theme: theme)
            addSubview(f)
            chipFields.append(f)
        }
        needsLayout = true
        layoutChips()
    }

    override func layout() {
        super.layout()
        layoutChips()
    }

    private func setContentHeight(_ h: CGFloat) {
        guard contentHeight != h else { return }
        contentHeight = h
        heightConstraint?.constant = max(h, 0)
        onHeightChanged?()
    }

    private func layoutChips() {
        guard !chipFields.isEmpty else { return }
        let leftInset = Self.iconSize + Self.iconTrailingGap
        var cw = bounds.width - leftInset
        if cw < 1 {
            let pfvW: CGFloat
            if let cell = superview, cell.bounds.width > 1 {
                pfvW = max(cell.bounds.width - 32, 40)
            } else {
                pfvW = max(layoutWidthHint - 32, 40)
            }
            cw = max(pfvW - leftInset, 1)
        }
        guard cw > 0 else { return }

        var x: CGFloat = 0
        var y: CGFloat = 0
        let rowH = Self.rowHeight
        let spacing = Self.chipSpacing

        for field in chipFields {
            let font = field.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
            let textW = (field.stringValue as NSString).size(withAttributes: [.font: font]).width
            let w = max(ceil(textW) + 16, 28)
            if x + w > cw && x > 0 {
                x = 0
                y += rowH + spacing
            }
            field.translatesAutoresizingMaskIntoConstraints = false
            field.frame = CGRect(x: leftInset + x, y: y, width: w, height: rowH)
            field.isHidden = false
            x += w + spacing
        }
        setContentHeight(y + rowH)
    }

    private func makeChipField(text: String, theme: any ThemeProtocol) -> NSTextField {
        let cell = PreflightChipTextFieldCell(textCell: text)
        cell.font = NSFont.monospacedSystemFont(ofSize: CGFloat(theme.captionSize) - 1, weight: .medium)
        cell.textColor = NSColor(theme.secondaryText)
        cell.isEditable = false
        cell.isBordered = false
        cell.drawsBackground = true
        cell.backgroundColor = NSColor(theme.tertiaryBackground).withAlphaComponent(0.4)
        cell.alignment = .center
        cell.lineBreakMode = .byTruncatingTail
        cell.usesSingleLineMode = true

        let label = NSTextField(frame: .zero)
        label.cell = cell
        label.wantsLayer = true
        label.layer?.cornerRadius = 6
        label.layer?.masksToBounds = true
        label.layer?.borderWidth = 0.5
        label.layer?.borderColor = NSColor(theme.primaryBorder).withAlphaComponent(0.3).cgColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

// MARK: - NativeCodeBlockView

final class NativeCodeBlockView: NSView {

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let sub = super.hitTest(point) { return sub }
        if NSPointInRect(point, bounds) { return self }
        return nil
    }

    // MARK: Subviews

    private let headerView = NSView()
    private let langLabel = NSTextField(labelWithString: L("code"))
    private let copyButton = PointingHandButton()
    private var codeView: CodeNSTextView?
    private var codeHeightConstraint: NSLayoutConstraint?

    // MARK: Callback

    var onHeightChanged: (() -> Void)?
    var linkContextProvider: (() -> ChatLinkContext)? {
        didSet { codeView?.linkContextProvider = linkContextProvider }
    }

    // MARK: State

    private var lastCode = ""
    private var lastLang: String? = nil
    private var lastWidth: CGFloat = 0
    private var lastThemeId = ""
    private var lastIsStreaming = false
    private var copyResetTask: Task<Void, Never>?

    // MARK: Streaming cursor state

    private var streamingCursor: StreamingCursorOverlay?
    private var idleTimer: Timer?
    private var lastCodeRevealAt: Date?
    private var cursorColor: NSColor?
    /// Deliberately much longer than the text cursor's 0.15s: local models
    /// decode at ~100-150ms per token, so a threshold in that range sits right
    /// on the natural inter-token gap and the dot flickers in and out on
    /// every token. Inside a code block the dot should only appear on a
    /// genuine stall (tool-call pause, prefill hiccup), not between tokens.
    private static let cursorPauseThreshold: TimeInterval = 0.75

    // MARK: Streaming highlight throttle

    /// Pending mid-stream highlight pass. Per-tick updates append plain text;
    /// this work item re-runs a full highlight over the current code at a
    /// bounded cadence so colors appear progressively without paying the
    /// JavaScriptCore cost on every delta.
    private var streamingHighlightWork: DispatchWorkItem?
    /// Set once the streaming code crosses `streamingHighlightMaxLength`.
    /// Per-delta appends inherit the trailing character's attributes, and
    /// the periodic full pass was what corrected them — so the first crossing
    /// does one plain rebuild (everything after streams uncolored instead of
    /// wearing the last token's color), and later passes are skipped.
    private var streamingHighlightCapped = false
    private static let streamingHighlightInterval: TimeInterval = 0.4

    /// Mid-stream passes re-highlight the entire current code every interval,
    /// synchronously on main, and JSC's tokenizer cost grows super-linearly —
    /// past this size a single pass (or a GC pause inside it) can hit the
    /// hang watchdog. Skip live coloring beyond it; the appended plain text
    /// keeps streaming, and the finalize pass (under the shared 50k gate)
    /// colorizes the finished block once.
    private static let streamingHighlightMaxLength = 16_384

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Recycled/offscreen instances must not keep the idle timer alive.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { exitStreamingMode() }
    }

    // MARK: Configure

    /// `isStreaming: true` marks a code block whose fence is still open and
    /// growing: syntax highlighting is skipped (a full Highlightr pass per
    /// delta stalls the main thread) and a blinking cursor mirrors the text
    /// path's "still going" signal during stream pauses. The one real
    /// highlight pass runs when the flag flips back to false.
    func configure(
        code: String,
        language: String?,
        width: CGFloat,
        theme: any ThemeProtocol,
        isStreaming: Bool = false
    ) {
        let resolvedHL = theme.codeHighlightTheme ?? (theme.isDark ? "auto-dark" : "auto-light")
        let themeId = "\(theme.monoFontName)|\(theme.codeSize)|\(resolvedHL)"
        let codeChanged = code != lastCode || language != lastLang
        let widthChanged = abs(width - lastWidth) > 0.5
        let themeChanged = themeId != lastThemeId
        let streamingChanged = isStreaming != lastIsStreaming

        guard codeChanged || widthChanged || themeChanged || streamingChanged else { return }

        lastCode = code
        lastLang = language
        lastWidth = width
        lastThemeId = themeId
        lastIsStreaming = isStreaming

        ensureHighlightrTheme(for: theme)
        let bgColor = highlightrThemeBackgroundNSColor()

        langLabel.stringValue = language?.lowercased() ?? "code"
        langLabel.font = NSFont.monospacedSystemFont(ofSize: CGFloat(theme.captionSize) - 1, weight: .medium)
        langLabel.textColor = NSColor(theme.tertiaryText)

        headerView.layer?.backgroundColor = bgColor.withAlphaComponent(0.6).cgColor
        layer?.backgroundColor = bgColor.cgColor

        let cv = ensureCodeView(theme: theme)
        if widthChanged {
            cv.textContainer?.containerSize = NSSize(width: width - 24, height: .greatestFiniteMagnitude)
        }
        if codeChanged || themeChanged || widthChanged || streamingChanged {
            if isStreaming {
                applyStreamingText(
                    to: cv,
                    code: code,
                    theme: theme,
                    fullRebuild: widthChanged || themeChanged
                )
                scheduleStreamingHighlight(theme: theme)
            } else {
                // Stream over (or static content): one authoritative,
                // cache-backed highlight pass.
                applyHighlighting(to: cv, code: code, language: language, theme: theme)
            }
        }

        if isStreaming {
            if codeChanged { notifyCodeReveal() }
            enterStreamingMode(theme: theme)
        } else {
            exitStreamingMode()
        }
    }

    /// Per-tick text update while the fence is still open. Appends the new
    /// tail with the trailing character's attributes when the previous
    /// content is a prefix of the new code (the overwhelmingly common case),
    /// avoiding a full TextKit rebuild per delta. Falls back to a full plain
    /// rebuild otherwise.
    private func applyStreamingText(
        to cv: CodeNSTextView,
        code: String,
        theme: any ThemeProtocol,
        fullRebuild: Bool
    ) {
        let current = cv.textStorage?.string ?? ""
        if !fullRebuild, !current.isEmpty, code.hasPrefix(current), let storage = cv.textStorage {
            let suffix = String(code.dropFirst(current.count))
            if !suffix.isEmpty {
                let attrs = storage.attributes(at: storage.length - 1, effectiveRange: nil)
                storage.append(NSAttributedString(string: suffix, attributes: attrs))
            }
        } else {
            cv.textStorage?.setAttributedString(
                CodeContentView.attributedString(
                    code: code,
                    language: lastLang,
                    baseWidth: lastWidth - 24,
                    theme: theme,
                    highlight: false
                )
            )
        }
        refreshMetricsAndHeight(cv, code: code, theme: theme)
    }

    /// Leading-edge throttle for the mid-stream highlight wave: if a pass is
    /// already pending, let it fire on schedule. Each pass re-highlights the
    /// full current code (self-correcting for tokens whose context changed
    /// retroactively, e.g. an unclosed block comment) and skips the shared
    /// highlight cache so streaming prefixes don't pollute it.
    private func scheduleStreamingHighlight(theme: any ThemeProtocol) {
        guard streamingHighlightWork == nil, !streamingHighlightCapped else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.streamingHighlightWork = nil
            guard self.lastIsStreaming, let cv = self.codeView else { return }
            guard self.lastCode.utf16.count <= Self.streamingHighlightMaxLength else {
                self.streamingHighlightCapped = true
                self.applyStreamingText(to: cv, code: self.lastCode, theme: theme, fullRebuild: true)
                return
            }
            self.applyHighlighting(
                to: cv,
                code: self.lastCode,
                language: self.lastLang,
                theme: theme,
                cacheHighlight: false
            )
        }
        streamingHighlightWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.streamingHighlightInterval,
            execute: work
        )
    }

    /// TextKit-only height for parents (`NativeMarkdownView.measuredHeight`) — must not call
    /// `layoutSubtreeIfNeeded()` on this view; that re-enters AppKit layout while a tool row is expanding.
    func measureHeightForOuterWidth(_ outerWidth: CGFloat) -> CGFloat {
        guard let cv = codeView, let tc = cv.textContainer, let lm = cv.layoutManager else {
            return max(intrinsicContentSize.height, 60)
        }
        let innerW = max(1, outerWidth - 24)
        let wasTracking = tc.widthTracksTextView
        let wasSize = tc.containerSize
        tc.widthTracksTextView = false
        tc.containerSize = NSSize(width: innerW, height: CGFloat.greatestFiniteMagnitude)
        defer {
            tc.widthTracksTextView = wasTracking
            tc.containerSize = wasSize
        }
        lm.ensureLayout(for: tc)
        let textH = ceil(lm.usedRect(for: tc).height)
        return 28 + max(textH, 1) + 8
    }

    // MARK: - Private: Build

    private func buildViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        addSubview(headerView)

        langLabel.translatesAutoresizingMaskIntoConstraints = false
        langLabel.isEditable = false; langLabel.isBordered = false; langLabel.drawsBackground = false
        headerView.addSubview(langLabel)

        copyButton.translatesAutoresizingMaskIntoConstraints = false
        copyButton.title = ""
        copyButton.image = SymbolImageCache.image("doc.on.doc", accessibilityDescription: nil)
        copyButton.isBordered = false
        copyButton.alphaValue = 1  // Ensure it's visible
        copyButton.target = self
        copyButton.action = #selector(copyCode)
        copyButton.alphaValue = 0.45
        headerView.addSubview(copyButton)

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 28),

            langLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            langLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            copyButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8),
            copyButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            copyButton.widthAnchor.constraint(equalToConstant: 20),
            copyButton.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    private func ensureCodeView(theme: any ThemeProtocol) -> CodeNSTextView {
        if let cv = codeView { return cv }
        // TextKit 1 from birth: this view reads `.layoutManager`, and a default-init
        // (TextKit 2) view lazily downgrades on that access, leaving arrow-key
        // navigation with a stale container (Sentry APPLE-MACOS-465 / APPLE-MACOS-YG, #3680).
        let cv = CodeNSTextView(usingTextLayoutManager: false)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.isEditable = false
        cv.isSelectable = true
        cv.isRichText = true
        cv.drawsBackground = false
        cv.backgroundColor = .clear
        cv.textContainerInset = .zero
        cv.isVerticallyResizable = false
        cv.isHorizontallyResizable = false
        cv.textContainer?.containerSize = NSSize(width: lastWidth - 24, height: .greatestFiniteMagnitude)
        cv.textContainer?.widthTracksTextView = false
        cv.textContainer?.lineFragmentPadding = 0
        cv.selectedTextAttributes = [.backgroundColor: NSColor(theme.selectionColor)]
        cv.insertionPointColor = NSColor(theme.cursorColor)
        cv.lineNumberColor = NSColor(theme.tertiaryText).withAlphaComponent(0.4)
        cv.linkContextProvider = linkContextProvider
        addSubview(cv)

        let hc = cv.heightAnchor.constraint(equalToConstant: 0)
        hc.isActive = true
        codeHeightConstraint = hc

        NSLayoutConstraint.activate([
            cv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            cv.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            cv.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            cv.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        codeView = cv
        return cv
    }

    // provide intrinsic content size so the view can size itself
    override var intrinsicContentSize: NSSize {
        let codeHeight = codeHeightConstraint?.constant ?? 0
        let totalHeight = 28 + codeHeight + 8  // header + code + padding
        // ensure minimum visible height even if code hasn't been measured yet
        return NSSize(width: NSView.noIntrinsicMetric, height: max(totalHeight, 60))
    }

    private func applyHighlighting(
        to cv: CodeNSTextView,
        code: String,
        language: String?,
        theme: any ThemeProtocol,
        cacheHighlight: Bool = true
    ) {
        let attrStr = CodeContentView.attributedString(
            code: code,
            language: language,
            baseWidth: lastWidth - 24,
            theme: theme,
            cacheHighlight: cacheHighlight
        )
        cv.textStorage?.setAttributedString(attrStr)
        refreshMetricsAndHeight(cv, code: code, theme: theme)
    }

    private func refreshMetricsAndHeight(_ cv: CodeNSTextView, code: String, theme: any ThemeProtocol) {
        // must match CodeContentView.buildAttributedString: gutter + headIndent use
        // bodySize * Typography.scale * 0.85 — not theme.codeSize, or drawn line
        // numbers use different metrics than the text and crowd the code when narrow
        let scale = Typography.scale(for: lastWidth - 24)
        let bodyFontSize = CGFloat(theme.bodySize) * scale
        cv.codeFontSize = bodyFontSize * 0.85
        cv.lineCount = code.components(separatedBy: "\n").count

        // update height constraint based on measured text height
        if let tc = cv.textContainer, let lm = cv.layoutManager {
            lm.ensureLayout(for: tc)
            let h = ceil(lm.usedRect(for: tc).height)
            codeHeightConstraint?.constant = h
            // invalidate intrinsic content size so the view can resize
            invalidateIntrinsicContentSize()
            // notify parent that height has changed
            onHeightChanged?()
        }
    }

    // MARK: - Streaming cursor (mirrors NativeMarkdownView's interpunct)

    /// Start the idle-check timer; the cursor itself only shows once the
    /// stream has been quiet past the pause threshold (see `idleTick`).
    private func enterStreamingMode(theme: any ThemeProtocol) {
        cursorColor = NSColor(theme.primaryText)
        guard idleTimer == nil else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.idleTick()
            }
        }
    }

    private func exitStreamingMode() {
        idleTimer?.invalidate()
        idleTimer = nil
        lastCodeRevealAt = nil
        streamingCursor?.removeFromSuperview()
        streamingCursor = nil
        streamingHighlightWork?.cancel()
        streamingHighlightWork = nil
        streamingHighlightCapped = false
    }

    /// New code landed — actively revealing is the opposite of "waiting".
    private func notifyCodeReveal() {
        lastCodeRevealAt = Date()
        streamingCursor?.removeFromSuperview()
        streamingCursor = nil
    }

    private func idleTick() {
        guard idleTimer != nil else { return }
        let elapsed = lastCodeRevealAt.map { Date().timeIntervalSince($0) }
            ?? (Self.cursorPauseThreshold + 1)
        if elapsed > Self.cursorPauseThreshold {
            if streamingCursor == nil, let color = cursorColor {
                let overlay = StreamingCursorOverlay()
                overlay.updateColor(color)
                addSubview(overlay)
                streamingCursor = overlay
            }
            repositionStreamingCursor()
        } else if streamingCursor != nil {
            streamingCursor?.removeFromSuperview()
            streamingCursor = nil
        }
    }

    /// Park the dot just past the last glyph of the code text, vertically
    /// centered on that line's cap-height band (same math as the markdown
    /// text cursor).
    private func repositionStreamingCursor() {
        guard let cursor = streamingCursor, let cv = codeView,
            let lm = cv.layoutManager, let tc = cv.textContainer,
            let storage = cv.textStorage
        else { return }
        lm.ensureLayout(for: tc)

        let origin = cv.textContainerOrigin
        let font: NSFont =
            storage.length > 0
            ? (storage.attribute(.font, at: storage.length - 1, effectiveRange: nil) as? NSFont)
                ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
            : .monospacedSystemFont(ofSize: 12, weight: .regular)
        let slotWidth: CGFloat = StreamingCursorOverlay.dotDiameter + 4
        let slotHeight: CGFloat = StreamingCursorOverlay.dotDiameter

        let trailingX: CGFloat
        let baselineInTV: CGFloat
        if storage.length == 0 {
            trailingX = origin.x + 6
            baselineInTV = origin.y + font.ascender
        } else {
            let lastGlyphIdx = lm.glyphIndexForCharacter(at: storage.length - 1)
            let usedRect = lm.lineFragmentUsedRect(forGlyphAt: lastGlyphIdx, effectiveRange: nil)
            let lineFragRect = lm.lineFragmentRect(forGlyphAt: lastGlyphIdx, effectiveRange: nil)
            let baselineOffset = lm.location(forGlyphAt: lastGlyphIdx).y
            trailingX = usedRect.maxX + origin.x + 6
            baselineInTV = lineFragRect.minY + baselineOffset + origin.y
        }

        let textMiddleInTV = baselineInTV - font.capHeight / 2
        let centerInSelf = cv.convert(NSPoint(x: trailingX, y: textMiddleInTV), to: self)
        cursor.frame = NSRect(
            x: centerInSelf.x,
            y: centerInSelf.y - slotHeight / 2,
            width: slotWidth,
            height: slotHeight
        )
    }

    // MARK: - Mouse tracking for copy button visibility

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow],
                owner: self,
                userInfo: nil
            )
        )
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            copyButton.animator().alphaValue = 1
        }
    }

    override func mouseExited(with event: NSEvent) {
        // keep a non-zero alpha so the control stays hit-testable (alpha 0 can drop clicks through to views below)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            copyButton.animator().alphaValue = 0.45
        }
    }

    // MARK: Actions

    @objc private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastCode, forType: .string)
        ToastManager.shared.success(L("Code copied to clipboard"))
        copyButton.image = SymbolImageCache.image("checkmark", accessibilityDescription: nil)
        copyButton.contentTintColor = .systemGreen
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor [weak self] in
            // A repeat tap cancels this task. `try?` alone would swallow the
            // CancellationError and run the reset at once, wiping the new
            // checkmark, so bail on cancellation instead.
            guard (try? await Task.sleep(nanoseconds: 2_000_000_000)) != nil,
                let self
            else { return }
            self.copyButton.image = SymbolImageCache.image("doc.on.doc", accessibilityDescription: nil)
            self.copyButton.contentTintColor = nil
        }
    }
}

// MARK: - PointingHandButton

/// Borderless button that shows the pointing-hand cursor on hover. Uses a
/// `.cursorUpdate` tracking area rather than cursor rects, which don't
/// survive layer-backed table-cell recycling in the message list.
private final class PointingHandButton: NSButton {
    private var cursorTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }
}

// MARK: - CellTextView

/// NSTextView subclass used as a grid cell. Keeps attributed-string formatting
/// intact on focus and supports native selection within the cell.
final class CellTextView: NSTextView, CrossSelectableTextView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isSelectable }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isSelectable }

    /// Static fallback link context (used when rendered outside a chat table).
    var linkContext: ChatLinkContext = ChatLinkContext()
    /// Live per-chat link context provider.
    var linkContextProvider: (() -> ChatLinkContext)?

    private var effectiveLinkContext: ChatLinkContext {
        linkContextProvider?() ?? linkContext
    }

    /// Slice of the thread-wide cross-block selection (see ChatCrossSelection).
    var crossSelectionRange: NSRange? {
        didSet {
            guard oldValue != crossSelectionRange else { return }
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawCrossSelectionHighlight()
        super.draw(dirtyRect)
    }

    /// Cursor comes from a `.cursorUpdate` tracking area — legacy cursor
    /// rects don't survive layer-backed table-cell recycling (see
    /// `chatTextCursorUpdate`).
    private var cursorTrackingArea: NSTrackingArea?

    override func cursorUpdate(with event: NSEvent) {
        guard isSelectable else {
            super.cursorUpdate(with: event)
            return
        }
        chatTextCursorUpdate(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea {
            removeTrackingArea(cursorTrackingArea)
        }
        guard isSelectable else {
            cursorTrackingArea = nil
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    /// See SelectableNSTextView.mouseDown — link clicks go through the shared
    /// chat link resolver; non-link single-click drags go through the
    /// cross-block selection controller (#2129).
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let charIndex = characterIndexForInsertion(at: point)
        if charIndex < textStorage?.length ?? 0,
            let link = textStorage?.attribute(.link, at: charIndex, effectiveRange: nil)
        {
            ChatLinkHandler.handle(rawLink: link, context: effectiveLinkContext)
            return
        }
        if isSelectable, event.clickCount == 1 {
            ChatCrossSelection.shared.beginDrag(from: self, with: event)
            return
        }
        ChatCrossSelection.shared.clear()
        super.mouseDown(with: event)
    }

    /// Route AppKit's accessibility / context-menu "Open Link" through the same
    /// resolver so it can never call NSWorkspace.open with an unvalidated URL (#3741).
    override func clicked(onLink link: Any, at charIndex: Int) {
        ChatLinkHandler.handle(rawLink: link, context: effectiveLinkContext)
    }

    /// See SelectableNSTextView.copy — the cross-block selection wins.
    override func copy(_ sender: Any?) {
        if copyCrossSelectionIfActive() { return }
        super.copy(sender)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        crossSelectionEnablesCopy(item) || super.validateUserInterfaceItem(item)
    }
}

// MARK: - NativeMarkdownTableView

/// Grid-based renderer for markdown tables. Each cell is a wrapping NSTextField,
/// so long cell content flows onto additional lines within its column instead of
/// overflowing into neighbours
/// Inline markdown in cells is rendered via SelectableTextView's attributed-string
/// builder so `**bold**` etc. work uniformly with the rest of the message.
final class NativeMarkdownTableView: NSView {

    // MARK: State

    private var headers: [String] = []
    private var rows: [[String]] = []
    private var lastWidth: CGFloat = 0
    private var lastThemeFingerprint: String = ""
    private var heightConstraint: NSLayoutConstraint?

    // [row][col]; row 0 is headers
    private var cellFields: [[CellTextView]] = []
    // Source text currently rendered in each cell, used to skip re-rendering
    // unchanged cells when the grid reconfigures during streaming
    private var cellTexts: [[String]] = []
    private let separator = NSBox()

    // Per-row measurement cache. A streaming table reconfigures once per
    // delta, and re-running TextKit layout for EVERY row of the whole table
    // on each tick made large tables O(rows) per delta — a >3s main-thread
    // hang in production (APPLE-MACOS-19C). Only rows whose text changed
    // since the last measure (or a new column width) are re-measured.
    private var measuredRowTexts: [[String]] = []
    private var measuredRowHeights: [CGFloat] = []
    private var measuredColumnWidth: CGFloat = -1

    /// Called after the grid re-measures and its height changes.
    var onHeightChanged: (() -> Void)?
    /// Live per-chat link context provider forwarded to every cell text view.
    var linkContextProvider: (() -> ChatLinkContext)? {
        didSet {
            for row in cellFields {
                for cell in row {
                    cell.linkContextProvider = linkContextProvider
                }
            }
        }
    }

    override var isFlipped: Bool { true }

    // MARK: Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        let hc = heightAnchor.constraint(equalToConstant: 24)
        hc.priority = .required
        hc.isActive = true
        heightConstraint = hc
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Configure

    func configure(headers: [String], rows: [[String]], width: CGFloat, theme: any ThemeProtocol) {
        let fingerprint = "\(theme.primaryFontName)|\(theme.bodySize)|\(theme.isDark)"
        let contentChanged = headers != self.headers || rows != self.rows
        let widthChanged = abs(width - lastWidth) > 0.5
        let themeChanged = fingerprint != lastThemeFingerprint
        guard contentChanged || widthChanged || themeChanged else { return }

        // Width only affects rendered text when it crosses a typography scale
        // step; otherwise a width change is purely a relayout.
        let scaleChanged =
            Typography.scale(for: max(width, 1)) != Typography.scale(for: max(lastWidth, 1))

        self.headers = headers
        self.rows = rows
        lastWidth = width
        lastThemeFingerprint = fingerprint

        if contentChanged || themeChanged || scaleChanged {
            updateCells(theme: theme, rerenderAll: themeChanged || scaleChanged)
        }
        relayout(width: width)
    }

    // MARK: Measurement

    func measuredHeight() -> CGFloat { heightConstraint?.constant ?? 24 }

    override func layout() {
        super.layout()
        if bounds.width > 0.5 {
            relayout(width: bounds.width)
        }
    }

    // MARK: - Private: Cell Construction

    /// Reconcile the cell grid against the current headers/rows in place.
    /// A streaming table reconfigures once per delta, and tearing down and
    /// recreating every NSTextView each time hangs the UI on large tables,
    /// so existing cells are reused and only changed text is re-rendered.
    private func updateCells(theme: any ThemeProtocol, rerenderAll: Bool) {
        let columnCount = max(headers.count, rows.map(\.count).max() ?? 0)

        // A theme or typography-scale change re-renders cells without
        // changing their source text, so cached row heights are stale.
        if rerenderAll {
            measuredRowTexts.removeAll()
            measuredRowHeights.removeAll()
            measuredColumnWidth = -1
        }

        // A column-count change invalidates per-cell reuse; start over.
        if columnCount == 0 || cellFields.first?.count != columnCount {
            for row in cellFields { for cell in row { cell.removeFromSuperview() } }
            cellFields.removeAll()
            cellTexts.removeAll()
            measuredRowTexts.removeAll()
            measuredRowHeights.removeAll()
            measuredColumnWidth = -1
        }
        guard columnCount > 0 else { return }

        let scale = Typography.scale(for: max(lastWidth, 1))
        let bodyFontSize = CGFloat(theme.bodySize) * scale

        // Target grid; row 0 is headers
        var grid: [[String]] = [(0 ..< columnCount).map { $0 < headers.count ? headers[$0] : "" }]
        for row in rows {
            grid.append((0 ..< columnCount).map { $0 < row.count ? row[$0] : "" })
        }

        // Drop rows that no longer exist
        while cellFields.count > grid.count {
            for cell in cellFields.removeLast() { cell.removeFromSuperview() }
            cellTexts.removeLast()
        }

        for (rowIdx, rowTexts) in grid.enumerated() {
            let weight: NSFont.Weight = rowIdx == 0 ? .semibold : .regular
            if rowIdx < cellFields.count {
                // Existing row: re-render only the cells whose text changed
                for (colIdx, text) in rowTexts.enumerated() {
                    let cell = cellFields[rowIdx][colIdx]
                    if rerenderAll {
                        cell.selectedTextAttributes = [
                            .backgroundColor: NSColor(theme.selectionColor)
                        ]
                        cell.insertionPointColor = NSColor(theme.cursorColor)
                    }
                    guard rerenderAll || cellTexts[rowIdx][colIdx] != text else { continue }
                    let attr = renderCellAttributedString(
                        text: text,
                        weight: weight,
                        fontSize: bodyFontSize,
                        theme: theme
                    )
                    cell.textStorage?.setAttributedString(attr)
                    cellTexts[rowIdx][colIdx] = text
                }
            } else {
                // New row appended by the stream
                let cells = rowTexts.map { text in
                    makeCellField(
                        text: text,
                        weight: weight,
                        fontSize: bodyFontSize,
                        theme: theme
                    )
                }
                cellFields.append(cells)
                cellTexts.append(rowTexts)
                for cell in cells { addSubview(cell) }
            }
        }
    }

    private func makeCellField(
        text: String,
        weight: NSFont.Weight,
        fontSize: CGFloat,
        theme: any ThemeProtocol
    ) -> CellTextView {
        // TextKit 1 from birth: this view reads `.layoutManager`, and a default-init
        // (TextKit 2) view lazily downgrades on that access, leaving arrow-key
        // navigation with a stale container (Sentry APPLE-MACOS-465 / APPLE-MACOS-YG, #3680).
        let tv = CellTextView(usingTextLayoutManager: false)
        tv.frame = .zero
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.lineFragmentPadding = 0
        tv.selectedTextAttributes = [.backgroundColor: NSColor(theme.selectionColor)]
        tv.insertionPointColor = NSColor(theme.cursorColor)
        tv.linkContextProvider = linkContextProvider
        let attr = renderCellAttributedString(
            text: text,
            weight: weight,
            fontSize: fontSize,
            theme: theme
        )
        tv.textStorage?.setAttributedString(attr)
        return tv
    }

    /// Render a cell's inline markdown via `NSAttributedString(markdown:)`, then apply
    /// theme fonts/weights/colors. Header cells get semibold applied to every run.
    private func renderCellAttributedString(
        text: String,
        weight: NSFont.Weight,
        fontSize: CGFloat,
        theme: any ThemeProtocol
    ) -> NSAttributedString {
        // Render as a paragraph so font size stays at body size. SelectableTextView
        // handles inline bold/italic/code and math.
        let attr = SelectableTextView.attributedString(
            for: [.paragraph(text)],
            width: lastWidth,
            theme: theme
        )
        let mutable = NSMutableAttributedString(attributedString: attr)
        let fullRange = NSRange(location: 0, length: mutable.length)

        // Tighten cell spacing.
        let tight = NSMutableParagraphStyle()
        tight.lineSpacing = 2
        tight.paragraphSpacingBefore = 0
        tight.paragraphSpacing = 0
        tight.lineBreakMode = .byWordWrapping
        mutable.addAttribute(.paragraphStyle, value: tight, range: fullRange)

        // Header row: upgrade every run's font to semibold (preserving italic/monospace).
        if weight == .semibold {
            let fontManager = NSFontManager.shared
            mutable.enumerateAttribute(.font, in: fullRange, options: []) { value, range, _ in
                guard let font = value as? NSFont else { return }
                let bold = fontManager.convert(font, toHaveTrait: .boldFontMask)
                mutable.addAttribute(.font, value: bold, range: range)
            }
        }
        return mutable
    }

    // MARK: - Private: Layout

    private func relayout(width: CGFloat) {
        let columnCount = cellFields.first?.count ?? 0
        guard columnCount > 0, width > 1 else {
            heightConstraint?.constant = 1
            return
        }

        let columnGap: CGFloat = 16
        let rowGap: CGFloat = 8
        let separatorGap: CGFloat = 6
        let headerPaddingBottom: CGFloat = 6

        let totalGaps = CGFloat(columnCount - 1) * columnGap
        let usable = max(width - totalGaps, CGFloat(columnCount) * 40)
        let columnWidth = floor(usable / CGFloat(columnCount))

        // Measure row heights via each cell's own TextKit layout, reusing the
        // cached height for rows whose text hasn't changed since the last
        // measure at this column width (see `measuredRowTexts`).
        let cacheUsable = columnWidth == measuredColumnWidth
        var rowHeights: [CGFloat] = []
        for (rowIdx, row) in cellFields.enumerated() {
            if cacheUsable,
                rowIdx < measuredRowTexts.count,
                rowIdx < cellTexts.count,
                measuredRowTexts[rowIdx] == cellTexts[rowIdx]
            {
                rowHeights.append(measuredRowHeights[rowIdx])
                continue
            }
            var maxH: CGFloat = 0
            for cell in row {
                cell.textContainer?.containerSize = NSSize(
                    width: columnWidth,
                    height: .greatestFiniteMagnitude
                )
                if let lm = cell.layoutManager, let tc = cell.textContainer {
                    lm.ensureLayout(for: tc)
                    let h = ceil(lm.usedRect(for: tc).height)
                    maxH = max(maxH, h + 2)
                }
            }
            rowHeights.append(max(maxH, 18))
        }
        measuredRowTexts = cellTexts
        measuredRowHeights = rowHeights
        measuredColumnWidth = columnWidth

        // Place cells
        var y: CGFloat = 0
        for (rowIdx, row) in cellFields.enumerated() {
            var x: CGFloat = 0
            let rowH = rowHeights[rowIdx]
            for (colIdx, field) in row.enumerated() {
                let frame = NSRect(
                    x: x,
                    y: y,
                    width: columnWidth,
                    height: rowH
                )
                // Setting an NSTextView's frame kicks off ruler and inspector
                // bar updates even when nothing moved, so skip no-op writes.
                if field.frame != frame {
                    field.frame = frame
                }
                x += columnWidth
                if colIdx < row.count - 1 { x += columnGap }
            }
            y += rowH
            if rowIdx == 0 {
                // Header → separator
                y += headerPaddingBottom
                separator.frame = NSRect(x: 0, y: y, width: width, height: 1)
                separator.isHidden = false
                y += separatorGap
            } else if rowIdx < cellFields.count - 1 {
                y += rowGap
            }
        }

        let newH = max(y, 1)
        if abs((heightConstraint?.constant ?? 0) - newH) > 0.5 {
            heightConstraint?.constant = newH
            invalidateIntrinsicContentSize()
            onHeightChanged?()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: heightConstraint?.constant ?? 1)
    }
}
