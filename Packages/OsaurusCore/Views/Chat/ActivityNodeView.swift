//
//  ActivityNodeView.swift
//  osaurus
//
//  The one-line row every transcript activity shares: grouped activity,
//  reasoning, tool calls, the pending tool call and file changes. A row has a
//  glyph in a fixed icon column, a title on a fixed text edge, quiet details,
//  a disclosure chevron right after them, and any links or buttons last. It
//  draws no border or box; hovering fills the row softly. (Upstream #3962.)
//
//  `ActivityRowMetrics` holds the grid. Rows and the table's height estimator
//  both read it, so nothing drifts out of line.
//
//  Intel: flat theme colours and caption fonts instead of upstream's
//  catalog/inspector assignments.
//

import AppKit
import QuartzCore

// MARK: - Metrics

struct ActivityRowMetrics: Equatable {
    /// Width reserved for the glyph; every title starts after it plus the gap.
    static let iconColumn: CGFloat = 14
    static let glyphSize: CGFloat = 12
    static let chevronSlot: CGFloat = 12
    /// The hover fill reaches this far past the reading column on both sides,
    /// which keeps the glyph itself on the column's edge.
    static let hoverOutset: CGFloat = 8
    /// Space above and below a row inside its table cell.
    static let cellInset: CGFloat = 4

    var height: CGFloat
    var paddingX: CGFloat { Self.hoverOutset }
    var iconGap: CGFloat { 8 }
    /// Leading edge of expanded content: the title's text edge.
    var contentLeading: CGFloat { paddingX + Self.iconColumn + iconGap }
    var contentTrailing: CGFloat { Self.hoverOutset }
    var contentTopGap: CGFloat { 4 }
    var contentBottomPadding: CGFloat { 8 }

    /// X of the glyph's center, where an open group draws its guide line.
    var iconCenterX: CGFloat { paddingX + Self.iconColumn / 2 }

    init(_ theme: any ThemeProtocol) {
        height = max(28, ceil(CGFloat(theme.captionSize) * 1.5) + 8)
    }
}

// MARK: - Text

enum ActivityText {
    /// "320ms", "4.2s", "30s", "1m 5s", "2h 3m".
    static func duration(_ t: TimeInterval) -> String {
        if t < 1 { return "\(Int((t * 1000).rounded()))ms" }
        if t < 10 { return String(format: "%.1fs", t) }
        if t < 60 { return "\(Int(t.rounded()))s" }
        if t < 3600 { return "\(Int(t) / 60)m \(Int(t) % 60)s" }
        return "\(Int(t) / 3600)h \(Int(t) % 3600 / 60)m"
    }

    static func attributes(
        size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, digits: Bool = false,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) -> [NSAttributedString.Key: Any] {
        let font =
            digits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = lineBreakMode
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    /// A text link or button at the end of a row.
    static func link(_ title: String, color: NSColor, theme: any ThemeProtocol) -> NSAttributedString {
        NSAttributedString(
            string: title,
            attributes: attributes(size: CGFloat(theme.captionSize) - 1, weight: .medium, color: color))
    }
}

/// The quiet text after a row's title: facts separated by an interpunct, and
/// colored line counts.
struct ActivityDetail {
    let theme: any ThemeProtocol
    private(set) var text = NSMutableAttributedString()

    init(theme: any ThemeProtocol) {
        self.theme = theme
    }

    mutating func add(_ fact: String, color: NSColor? = nil) {
        append(text.length == 0 ? "· " : " · ", color: nil)
        append(fact, color: color)
    }

    /// "+48 −24", leaving out a side with no lines.
    mutating func addCounts(added: Int, removed: Int) {
        for (sign, count, color) in [("+", added, theme.successColor), ("−", removed, theme.errorColor)]
        where count > 0 {
            append((text.length == 0 ? "" : " ") + sign + "\(count)", color: NSColor(color))
        }
    }

    private func append(_ string: String, color: NSColor?) {
        text.append(
            NSAttributedString(
                string: string,
                attributes: ActivityText.attributes(
                    size: CGFloat(theme.captionSize) - 1, color: color ?? NSColor(theme.tertiaryText),
                    digits: true)))
    }
}

// MARK: - Header row

/// The row itself. The owner stacks its expanded content underneath.
final class ActivityHeaderView: NSView {
    let icon = NSImageView()
    let titleLabel = NSTextField(labelWithString: "")
    /// Shown in place of `titleLabel` while the step runs.
    let shimmer = ShimmerLabel()
    let detailLabel = NSTextField(labelWithString: "")
    let chevron = NSImageView()

    var onTap: (() -> Void)?
    /// Called when the pointer enters or leaves the row.
    var onHover: ((Bool) -> Void)?

    private let stack = NSStackView()
    private let button = NSButton()
    private var accessories: [NSButton] = []
    private var heightConstraint: NSLayoutConstraint?
    private var tracking: NSTrackingArea?
    private var hoverFill: NSColor?
    private var chevronExpanded: Bool?
    private var title = ""
    private(set) var isHovered = false
    private(set) var isRunning = false

    private static let chevronGap: CGFloat = 2
    private static let breatheKey = "activity.breathe"

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Configure

    func apply(metrics: ActivityRowMetrics, theme: any ThemeProtocol) {
        heightConstraint?.constant = metrics.height
        stack.setCustomSpacing(metrics.iconGap, after: icon)
        hoverFill = NSColor(theme.surface.hover)
        layer?.cornerRadius = 6
        refreshFill()
        chevron.contentTintColor = NSColor(theme.tertiaryText)
    }

    /// The row's title: still text, or a shimmer over it while `running`.
    func setTitle(
        _ title: String, running: Bool, theme: any ThemeProtocol,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) {
        self.title = title
        let size = CGFloat(theme.captionSize)
        let styled = NSAttributedString(
            string: title,
            attributes: ActivityText.attributes(
                size: size, weight: .medium, color: NSColor(theme.secondaryText), lineBreakMode: lineBreakMode))
        if titleLabel.attributedStringValue != styled { titleLabel.attributedStringValue = styled }
        // Reduce Motion keeps the still title.
        let shimmers = running && !ThemeMotion.reduceMotionEnabled
        if shimmers {
            shimmer.configure(
                text: title,
                font: NSFont.systemFont(ofSize: size, weight: .medium),
                baseColor: NSColor(theme.tertiaryText),
                highlightColor: NSColor(theme.primaryText))
        }
        if titleLabel.isHidden != shimmers { titleLabel.isHidden = shimmers }
        if shimmer.isHidden == shimmers { shimmer.isHidden = !shimmers }
        if shimmers { shimmer.start() } else { shimmer.stop() }
        isRunning = running
        updateBreathing()
        updateAccessibilityLabel()
    }

    func setIcon(_ symbol: String, color: NSColor) {
        icon.image = SymbolImageCache.centered(
            symbol, side: ActivityRowMetrics.iconColumn, pointSize: ActivityRowMetrics.glyphSize, weight: .medium)
        icon.contentTintColor = color
    }

    /// Nil hides the chevron, for a row that can't open.
    func setExpanded(_ expanded: Bool?) {
        if chevron.isHidden != (expanded == nil) { chevron.isHidden = expanded == nil }
        button.setAccessibilityValue(expanded.map { $0 ? L("Expanded") : L("Collapsed") })
        guard let expanded, expanded != chevronExpanded else { return }
        chevronExpanded = expanded
        // Rotated glyph baked into the image: table relayout resets layer transforms.
        chevron.image =
            expanded
            ? SymbolImageCache.rotatedDownChevron(pointSize: 9, weight: .semibold)
            : SymbolImageCache.image(
                "chevron.right", accessibilityDescription: nil, pointSize: 9, weight: .semibold)
    }

    func setDetail(_ text: NSAttributedString?) {
        let text = text ?? NSAttributedString()
        if detailLabel.attributedStringValue != text { detailLabel.attributedStringValue = text }
        let hidden = text.length == 0
        updateAccessibilityLabel()
        guard detailLabel.isHidden != hidden else { return }
        detailLabel.isHidden = hidden
        spaceTitle()
    }

    /// The row's button carries the whole line for VoiceOver.
    private func updateAccessibilityLabel() {
        let detail = detailLabel.stringValue
        button.setAccessibilityLabel(detail.isEmpty ? title : "\(title) \(detail)")
    }

    private func spaceTitle() {
        let gap = detailLabel.isHidden ? Self.chevronGap : stack.spacing
        stack.setCustomSpacing(gap, after: titleLabel)
        stack.setCustomSpacing(gap, after: shimmer)
    }

    /// Set on the button, which covers the row.
    func setToolTip(_ text: String?) {
        if button.toolTip != text { button.toolTip = text }
    }

    /// Buttons keep their own clicks; everything else in the row toggles it.
    func addAccessory(_ accessory: NSButton) {
        accessory.translatesAutoresizingMaskIntoConstraints = false
        accessory.isBordered = false
        accessory.bezelStyle = .inline
        accessory.setContentCompressionResistancePriority(.required, for: .horizontal)
        accessory.setContentHuggingPriority(.required, for: .horizontal)
        accessories.append(accessory)
        stack.addArrangedSubview(accessory)
        stack.setCustomSpacing(10, after: accessory)
    }

    // MARK: Events

    /// The stack sits over the row's button, so route clicks here: visible
    /// buttons first, then the row.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let superview else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for accessory in accessories where !accessory.isHidden {
            if accessory.bounds.insetBy(dx: -3, dy: -4).contains(accessory.convert(local, from: self)) {
                return accessory
            }
        }
        return onTap == nil ? nil : button
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { setHovered(false) }
        updateBreathing()
    }

    private func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        refreshFill()
        onHover?(hovered)
    }

    private func refreshFill() {
        let fill = isHovered && onTap != nil ? hoverFill : nil
        layer?.backgroundColor = (fill ?? .clear).cgColor
    }

    private func updateBreathing() {
        guard let layer = icon.layer else { return }
        guard isRunning, window != nil, !ThemeMotion.reduceMotionEnabled else {
            layer.removeAnimation(forKey: Self.breatheKey)
            return
        }
        guard layer.animation(forKey: Self.breatheKey) == nil else { return }
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 1
        breathe.toValue = 0.45
        breathe.duration = 0.9
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.isRemovedOnCompletion = false
        layer.add(breathe, forKey: Self.breatheKey)
    }

    @objc private func tapped() { onTap?() }

    // MARK: Build

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerCurve = .continuous

        button.translatesAutoresizingMaskIntoConstraints = false
        button.title = ""
        button.isBordered = false
        button.bezelStyle = .inline
        button.isTransparent = true
        button.target = self
        button.action = #selector(tapped)
        addSubview(button)

        icon.wantsLayer = true
        icon.imageScaling = .scaleProportionallyDown
        shimmer.isHidden = true
        for label in [titleLabel, detailLabel] {
            label.isEditable = false
            label.isBordered = false
            label.drawsBackground = false
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.usesSingleLineMode = true
            label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        }
        detailLabel.isHidden = true
        // A narrow row truncates its details before its title.
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        shimmer.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        shimmer.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chevron.imageScaling = .scaleProportionallyDown
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.wantsLayer = true
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 5
        stack.detachesHiddenViews = true
        for view in [icon, titleLabel, shimmer, detailLabel, chevron] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(Self.chevronGap, after: detailLabel)
        spaceTitle()
        stack.setCustomSpacing(8, after: chevron)
        addSubview(stack)

        let height = heightAnchor.constraint(equalToConstant: 28)
        heightConstraint = height
        NSLayoutConstraint.activate([
            height,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ActivityRowMetrics.hoverOutset),
            stack.trailingAnchor.constraint(
                lessThanOrEqualTo: trailingAnchor, constant: -ActivityRowMetrics.hoverOutset),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: ActivityRowMetrics.iconColumn),
            icon.heightAnchor.constraint(equalToConstant: ActivityRowMetrics.iconColumn),
            chevron.widthAnchor.constraint(equalToConstant: ActivityRowMetrics.chevronSlot),
            chevron.heightAnchor.constraint(equalToConstant: ActivityRowMetrics.chevronSlot),
        ])
    }
}

// MARK: - Centered glyphs

extension SymbolImageCache {
    private nonisolated(unsafe) static let centeredCache = NSCache<NSString, NSImage>()

    /// The symbol centered by its ink in a `side` × `side` canvas, so glyphs
    /// with uneven margins line up in the icon column (upstream #3962).
    static func centered(
        _ name: String, side: CGFloat, pointSize: CGFloat, weight: NSFont.Weight = .regular
    ) -> NSImage? {
        let key = "\(name)\u{1}\(side)\u{1}\(pointSize)\u{1}\(weight.rawValue)" as NSString
        if let cached = centeredCache.object(forKey: key) { return cached }
        guard let base = image(name, pointSize: pointSize, weight: weight), let ink = inkBounds(of: base) else {
            return nil
        }
        // Only a symbol too big for the canvas shrinks.
        let scale = min(1, side / max(ink.width, ink.height))
        // Whole pixels on a 2x display keep the strokes crisp.
        func origin(_ mid: CGFloat) -> CGFloat { ((side / 2 - mid * scale) * 2).rounded() / 2 }
        let rect = NSRect(
            x: origin(ink.midX), y: origin(ink.midY),
            width: base.size.width * scale, height: base.size.height * scale)
        let centered = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        centered.isTemplate = base.isTemplate
        centeredCache.setObject(centered, forKey: key)
        return centered
    }

    /// The rectangle `image` actually paints, in its own points.
    private static func inkBounds(of image: NSImage) -> NSRect? {
        let scale: CGFloat = 4
        let width = Int(ceil(image.size.width * scale)), height = Int(ceil(image.size.height * scale))
        guard width > 0, height > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var minX = width, maxX = -1, minRow = height, maxRow = -1
        for row in 0 ..< height {
            for x in 0 ..< width where data[(row * width + x) * 4 + 3] > 64 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minRow = min(minRow, row)
                maxRow = max(maxRow, row)
            }
        }
        guard maxX >= minX else { return nil }
        // Bitmap rows run top down, the image's points bottom up.
        return NSRect(
            x: CGFloat(minX) / scale, y: CGFloat(height - 1 - maxRow) / scale,
            width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxRow - minRow + 1) / scale)
    }
}
