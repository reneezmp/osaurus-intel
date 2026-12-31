//
//  SelectableTextView.swift
//  osaurus
//
//  NSTextView wrapper for web-like text selection across markdown blocks
//

import AppKit
import SwiftUI

// MARK: - Typography Spacing Constants

/// Line spacing within text blocks (space between lines of the same block)
enum LineSpacing {
    static let paragraph: CGFloat = 7  // ~1.5 line height for body text
    static let heading: CGFloat = 2  // Tighter for headings
    static let blockquote: CGFloat = 5  // Slightly open feel
    static let listItem: CGFloat = 6  // Good for multi-line items
}

/// Block spacing between different content blocks
enum BlockSpacing {
    static let paragraphAfterOther: CGFloat = 14
    static let headingH1H2AfterOther: CGFloat = 24
    static let headingH3PlusAfterOther: CGFloat = 20
    static let headingAfterHeading: CGFloat = 10
    static let blockquoteAfterOther: CGFloat = 12
    static let blockquoteAfterBlockquote: CGFloat = 4
    static let listItemAfterOther: CGFloat = 10
    static let listItemAfterListItem: CGFloat = 8
    static let horizontalRuleAfterOther: CGFloat = 8
    static let tableAfterOther: CGFloat = 14
}

// MARK: - Text Block for Rendering

/// Represents a text block to be rendered in NSTextView
enum SelectableTextBlock: Equatable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case blockquote(String)
    case listItem(text: String, index: Int, ordered: Bool, indentLevel: Int)
    case horizontalRule
    case table(headers: [String], rows: [[String]])
}

// MARK: - Custom Attribute Keys

extension NSAttributedString.Key {
    /// Marks a range as a blockquote for custom drawing (vertical accent bar)
    static let blockquoteMarker = NSAttributedString.Key("osaurus.blockquote")
    /// Marks a range as a heading that should have an underline (H1/H2)
    static let headingUnderline = NSAttributedString.Key("osaurus.headingUnderline")
    /// Marks inline code spans after `.inlinePresentationIntent` is stripped for TextKit 1 font fallback (#3740).
    static let inlineCodeSpan = NSAttributedString.Key("osaurus.inlineCodeSpan")
}

// MARK: - Selectable Text View

struct SelectableTextView: NSViewRepresentable {
    let blocks: [SelectableTextBlock]
    let baseWidth: CGFloat
    let theme: ThemeProtocol
    /// Optional cache key (turn ID) for persisting measured height across view recycling
    var cacheKey: String? = nil

    struct SettledParagraph {
        var source = ""
        var renderedLength = 0
    }

    final class Coordinator {
        var lastBlocks: [SelectableTextBlock] = []
        var lastWidth: CGFloat = 0
        var lastThemeFingerprint: Int?
        var lastMeasuredHeight: CGFloat = 0
        var cacheKey: String? = nil
        var blockLengths: [Int] = []  // per-block rendered lengths for incremental updates
        /// The start of the last paragraph that is styled for good (see
        /// `SettledInlineText`): its source, and its length once rendered.
        var settledParagraph: SettledParagraph?
        /// Disables ThreadCache lookups once content changes (prevents stale heights during streaming)
        var contentChangedSinceInit: Bool = false

        init(cacheKey: String? = nil) {
            self.cacheKey = cacheKey
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(cacheKey: cacheKey)
    }

    func makeNSView(context: Context) -> SelectableNSTextView {
        // TextKit 1 from birth — this view reads `.layoutManager` for hit
        // testing and drawing, which would otherwise force a lazy TextKit 2 → 1
        // downgrade mid-lifecycle (see EditableTextView.makeNSView).
        let textView = SelectableNSTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        // disable idle-time text features. NSTextView's defaults run these against
        // textStorage on every edit which is useless overhead for read-only model output and
        // measurably expensive at 60Hz streaming
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false

        // Don't allow scrolling - we size to fit content
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false

        // Configure text container for fixed width, unlimited height for layout
        textView.textContainer?.containerSize = NSSize(width: baseWidth, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0

        // Apply theme selection color
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(theme.selectionColor)
        ]

        // Apply cursor color
        textView.insertionPointColor = NSColor(theme.cursorColor)

        // Set theme colors for custom drawing
        textView.accentColor = NSColor(theme.accentColor)
        textView.blockquoteBarColor = NSColor(theme.accentColor).withAlphaComponent(0.6)
        textView.secondaryBackgroundColor = NSColor(theme.secondaryBackground)

        return textView
    }

    func updateNSView(_ textView: SelectableNSTextView, context: Context) {
        // compute change flags first so every guard below can reference them cheaply
        let themeFingerprint = theme.renderFingerprint
        let widthChanged = abs(context.coordinator.lastWidth - baseWidth) > 0.1
        let themeChanged = context.coordinator.lastThemeFingerprint != themeFingerprint
        let blocksChanged = context.coordinator.lastBlocks != blocks

        // setting containerSize calls textContainerChangedGeometry, which invalidates the
        // entire NSLayoutManager even when the value hasn't changed — guard it so we only
        // pay the layout cost when the width actually differs.
        if widthChanged {
            textView.textContainer?.containerSize = NSSize(width: baseWidth, height: CGFloat.greatestFiniteMagnitude)
        }

        // selectedTextAttributes triggers needsDisplay; accent colors are only used during
        // custom drawing — only push these when the theme actually changes.
        if themeChanged {
            textView.selectedTextAttributes = [
                .backgroundColor: NSColor(theme.selectionColor)
            ]
            textView.accentColor = NSColor(theme.accentColor)
            textView.blockquoteBarColor = NSColor(theme.accentColor).withAlphaComponent(0.6)
            textView.secondaryBackgroundColor = NSColor(theme.secondaryBackground)
        }

        if blocksChanged || widthChanged || themeChanged {
            let incrementalPath =
                !widthChanged && !themeChanged && !context.coordinator.lastBlocks.isEmpty
            if incrementalPath {
                updateTextStorageIncrementally(
                    textView: textView,
                    oldBlocks: context.coordinator.lastBlocks,
                    newBlocks: blocks,
                    coordinator: context.coordinator
                )
            } else {
                textView.textStorage?.setAttributedString(buildAttributedString(coordinator: context.coordinator))
            }

            if (blocksChanged || themeChanged) && !context.coordinator.lastBlocks.isEmpty {
                context.coordinator.contentChangedSinceInit = true
            }

            context.coordinator.lastMeasuredHeight = 0
            context.coordinator.lastBlocks = blocks
            context.coordinator.lastWidth = baseWidth
            context.coordinator.lastThemeFingerprint = themeFingerprint
            // incremental path already invalidated a bounded tail rect. full
            // re-assign path needs an unbounded repaint
            if !incrementalPath {
                textView.needsDisplay = true
            }
        }
    }

    // MARK: - Sizing

    /// Three-tier height cache: coordinator -> ThreadCache -> full layout measurement
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SelectableNSTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? baseWidth
        let coord = context.coordinator

        // Tier 1: coordinator cache
        if coord.lastMeasuredHeight > 0, abs(coord.lastWidth - width) < 0.5 {
            return CGSize(width: width, height: coord.lastMeasuredHeight)
        }

        // Tier 2: ThreadCache (survives view recycling, skipped during streaming)
        if !coord.contentChangedSinceInit, let key = cacheKey {
            if let cached = ThreadCache.shared.height(for: "\(key)-w\(Int(width))") {
                coord.lastWidth = width
                coord.lastMeasuredHeight = cached
                return CGSize(width: width, height: cached)
            }
        }

        // Tier 3: full layout
        nsView.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        guard let tc = nsView.textContainer, let lm = nsView.layoutManager else { return nil }
        lm.ensureLayout(for: tc)
        let measured = ceil(lm.usedRect(for: tc).height) + 8

        coord.lastWidth = width
        coord.lastMeasuredHeight = measured

        if let key = cacheKey {
            ThreadCache.shared.setHeight(measured, for: "\(key)-w\(Int(width))")
        }
        return CGSize(width: width, height: measured)
    }

    // MARK: - Incremental Updates

    /// Bring the text storage from `oldBlocks` to `newBlocks`, replacing only
    /// the characters that differ. A streamed word is then an insertion at the
    /// end: the paragraph it joins keeps its layout, its selection and any
    /// fade in progress.
    /// Returns the character offset where the change begins.
    @discardableResult
    func updateTextStorageIncrementally(
        textView: SelectableNSTextView,
        oldBlocks: [SelectableTextBlock],
        newBlocks: [SelectableTextBlock],
        coordinator: Coordinator
    ) -> Int {
        guard let storage = textView.textStorage else { return 0 }

        // Find first differing block
        var diffIndex = 0
        let commonCount = min(oldBlocks.count, newBlocks.count)
        while diffIndex < commonCount && oldBlocks[diffIndex] == newBlocks[diffIndex] {
            diffIndex += 1
        }

        // Calculate prefix length from cached block lengths
        var prefixLength = 0
        if diffIndex > 0 {
            if coordinator.blockLengths.count >= diffIndex {
                prefixLength = coordinator.blockLengths.prefix(diffIndex).reduce(0, +)
            } else {
                diffIndex = 0
            }
        }
        if prefixLength > storage.length {
            diffIndex = 0
            prefixLength = 0
        }

        var newLengths = Array(coordinator.blockLengths.prefix(diffIndex))
        let tail = NSMutableAttributedString()

        if diffIndex > 0, diffIndex == oldBlocks.count, diffIndex < newBlocks.count {
            // The block that was last gains a separator.
            tail.append(NSAttributedString(string: "\n"))
            newLengths[diffIndex - 1] += 1
        } else if diffIndex > 0, diffIndex == newBlocks.count, diffIndex < oldBlocks.count {
            // The block that is now last loses the one it had.
            prefixLength -= 1
            newLengths[diffIndex - 1] -= 1
        }

        let scale = Typography.scale(for: Typography.baseWidth)
        let bodyFontSize = CGFloat(theme.bodySize) * scale

        if let grown = growingParagraph(at: diffIndex, oldBlocks: oldBlocks, newBlocks: newBlocks) {
            let growth = renderGrowth(
                of: grown, settled: coordinator.settledParagraph,
                spacingBefore: diffIndex == 0
                    ? 0 : spacingBefore(block: newBlocks[diffIndex], previousBlock: newBlocks[diffIndex - 1]),
                fontSize: bodyFontSize)
            if prefixLength + growth.kept <= storage.length {
                tail.append(growth.rendered)
                newLengths.append(growth.kept + growth.rendered.length)
                prefixLength += growth.kept
                coordinator.settledParagraph = growth.settled
            }
        }
        if newLengths.count < newBlocks.count { coordinator.settledParagraph = nil }

        // Render and append changed/new blocks
        for i in newLengths.count ..< max(newLengths.count, newBlocks.count) {
            let isFirst = i == 0
            let rendered = renderBlock(
                newBlocks[i],
                isFirst: isFirst,
                previousBlock: isFirst ? nil : newBlocks[i - 1],
                bodyFontSize: bodyFontSize,
                scale: scale
            )
            tail.append(rendered)
            var blockLength = rendered.length
            if i < newBlocks.count - 1 {
                tail.append(NSAttributedString(string: "\n"))
                blockLength += 1
            }
            newLengths.append(blockLength)
        }
        coordinator.blockLengths = newLengths

        let kept = Self.commonPrefixLength(of: storage, from: prefixLength, with: tail)
        let start = prefixLength + kept
        let replaced = NSRange(location: start, length: storage.length - start)
        guard replaced.length > 0 || kept < tail.length else { return start }
        ChatPerfTrace.shared.count("storage.replacedChars", replaced.length)
        storage.beginEditing()
        storage.replaceCharacters(
            in: replaced,
            with: tail.attributedSubstring(from: NSRange(location: kept, length: tail.length - kept)))
        storage.endEditing()
        return start
    }

    /// The last block's text, when all that changed is that long paragraph.
    private func growingParagraph(
        at index: Int, oldBlocks: [SelectableTextBlock], newBlocks: [SelectableTextBlock]
    ) -> String? {
        guard index == newBlocks.count - 1, index == oldBlocks.count - 1,
            case .paragraph = oldBlocks[index], case let .paragraph(text) = newBlocks[index],
            text.utf8.count >= SettledInlineText.minimumLength
        else { return nil }
        return text
    }

    /// Renders what follows the settled start of `text`, and moves that start
    /// up to the last point nothing after can restyle.
    private func renderGrowth(
        of text: String, settled previous: SettledParagraph?, spacingBefore: CGFloat, fontSize: CGFloat
    ) -> (kept: Int, rendered: NSMutableAttributedString, settled: SettledParagraph) {
        var settled = SettledParagraph()
        if let previous, utf8HasPrefix(text, previous.source) { settled = previous }
        let rest = text[text.utf8.index(text.utf8.startIndex, offsetBy: settled.source.utf8.count)...]
        let cut = rest.utf8.index(rest.startIndex, offsetBy: SettledInlineText.settledLength(of: rest))

        let rendered = renderInlineMarkdown(String(rest[..<cut]), fontSize: fontSize, weight: .regular)
        let settledGrowth = rendered.length
        rendered.append(renderInlineMarkdown(String(rest[cut...]), fontSize: fontSize, weight: .regular))
        applyParagraphStyle(to: rendered, lineSpacing: LineSpacing.paragraph, spacingBefore: spacingBefore)
        return (
            settled.renderedLength, rendered,
            SettledParagraph(
                source: String(text[..<cut]), renderedLength: settled.renderedLength + settledGrowth)
        )
    }

    /// How many leading characters of `tail` the storage already holds from
    /// `location` on, with the same attributes.
    static func commonPrefixLength(
        of storage: NSTextStorage, from location: Int, with tail: NSAttributedString
    ) -> Int {
        let limit = min(storage.length - location, tail.length)
        guard limit > 0 else { return 0 }
        var old = [unichar](repeating: 0, count: limit)
        var new = [unichar](repeating: 0, count: limit)
        storage.mutableString.getCharacters(&old, range: NSRange(location: location, length: limit))
        (tail.string as NSString).getCharacters(&new, range: NSRange(location: 0, length: limit))
        var common = 0
        while common < limit, old[common] == new[common] { common += 1 }

        var checked = 0
        while checked < common {
            var oldRun = NSRange()
            var newRun = NSRange()
            let oldAttributes = storage.attributes(at: location + checked, effectiveRange: &oldRun)
            let newAttributes = tail.attributes(at: checked, effectiveRange: &newRun)
            let end = min(oldRun.upperBound - location, newRun.upperBound)
            let run = NSRange(location: checked, length: end - checked)
            guard sameRendering(oldAttributes, newAttributes, run: run, of: tail) else { break }
            checked = end
        }
        common = min(common, checked)

        // Never cut a composed character in two.
        if common > 0, common < tail.length {
            common = min(common, (tail.string as NSString).rangeOfComposedCharacterSequence(at: common).location)
        }
        if common > 0, location + common < storage.length {
            let boundary = storage.mutableString.rangeOfComposedCharacterSequence(at: location + common).location
            common = max(0, min(common, boundary - location))
        }
        return common
    }

    /// Whether the storage's attributes match the rendered ones over `run` of
    /// `tail`, looking past what the storage changed after taking the text.
    private static func sameRendering(
        _ stored: [NSAttributedString.Key: Any], _ rendered: [NSAttributedString.Key: Any],
        run: NSRange, of tail: NSAttributedString
    ) -> Bool {
        // `RedactionHighlighter` recolors the text it marks.
        if stored[.redactionPlaceholder] != nil { return true }
        if (stored as NSDictionary).isEqual(rendered as NSDictionary) { return true }
        // A text storage swaps in another font where the rendered one has no
        // glyph (emoji, some scripts). Apply the same swap before comparing.
        var (storedRest, renderedRest) = (stored, rendered)
        let storedFont = storedRest.removeValue(forKey: .font) as? NSFont
        renderedRest[.font] = nil
        guard (storedRest as NSDictionary).isEqual(renderedRest as NSDictionary) else { return false }
        let substituted = NSMutableAttributedString(attributedString: tail.attributedSubstring(from: run))
        substituted.fixFontAttribute(in: NSRange(location: 0, length: substituted.length))
        var fontRun = NSRange()
        let font = substituted.attribute(
            .font, at: 0, longestEffectiveRange: &fontRun, in: NSRange(location: 0, length: substituted.length))
        return fontRun.length == substituted.length && (font as? NSFont) == storedFont
    }

    // MARK: - Package-Internal Convenience Builder

    /// Build an attributed string for the given blocks + theme without going
    /// through the full NSViewRepresentable lifecycle. Used by NativeMarkdownView
    /// to configure a SelectableNSTextView directly.
    static func attributedString(
        for blocks: [SelectableTextBlock],
        width: CGFloat,
        theme: any ThemeProtocol
    ) -> NSMutableAttributedString {
        let view = SelectableTextView(blocks: blocks, baseWidth: width, theme: theme)
        let coord = Coordinator()
        return view.buildAttributedString(coordinator: coord)
    }

    // MARK: - Attributed String Building

    func buildAttributedString(coordinator: Coordinator) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let scale = Typography.scale(for: Typography.baseWidth)
        let bodyFontSize = CGFloat(theme.bodySize) * scale
        var lengths: [Int] = []

        for (i, block) in blocks.enumerated() {
            let isFirst = i == 0

            let attr = renderBlock(
                block,
                isFirst: isFirst,
                previousBlock: isFirst ? nil : blocks[i - 1],
                bodyFontSize: bodyFontSize,
                scale: scale
            )
            result.append(attr)

            var blockLen = attr.length
            if i < blocks.count - 1 {
                result.append(NSAttributedString(string: "\n"))
                blockLen += 1
            }
            lengths.append(blockLen)
        }

        coordinator.blockLengths = lengths
        coordinator.settledParagraph = nil
        return result
    }

    func renderBlock(
        _ block: SelectableTextBlock,
        isFirst: Bool,
        previousBlock: SelectableTextBlock?,
        bodyFontSize: CGFloat,
        scale: CGFloat
    ) -> NSMutableAttributedString {
        let spacing = isFirst ? 0 : spacingBefore(block: block, previousBlock: previousBlock)

        switch block {
        case .paragraph(let text):
            let attrString = renderInlineMarkdown(text, fontSize: bodyFontSize, weight: .regular)
            applyParagraphStyle(to: attrString, lineSpacing: LineSpacing.paragraph, spacingBefore: spacing)
            return attrString

        case .heading(let level, let text):
            let fontSize = headingSize(level: level, scale: scale)
            let weight = level <= 2 ? NSFont.Weight.bold : .semibold
            let attrString = renderInlineMarkdown(text, fontSize: fontSize, weight: weight)
            applyParagraphStyle(to: attrString, lineSpacing: LineSpacing.heading, spacingBefore: spacing)
            if level <= 2 {
                attrString.addAttribute(
                    .headingUnderline,
                    value: true,
                    range: NSRange(location: 0, length: attrString.length)
                )
            }
            return attrString

        case .blockquote(let text):
            let attrString = renderInlineMarkdown(text, fontSize: bodyFontSize, weight: .regular, isItalic: true)
            let fullRange = NSRange(location: 0, length: attrString.length)
            let secondaryColor = NSColor(theme.secondaryText)
            attrString.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
                if attributes[.link] == nil && (attributes[.inlineCodeSpan] as? Bool) != true {
                    attrString.addAttribute(.foregroundColor, value: secondaryColor, range: range)
                }
            }
            attrString.addAttribute(.blockquoteMarker, value: true, range: fullRange)
            applyParagraphStyle(
                to: attrString,
                lineSpacing: LineSpacing.blockquote,
                spacingBefore: spacing,
                leftIndent: 20
            )
            return attrString

        case .listItem(let text, let itemIndex, let ordered, let indentLevel):
            let bulletWidth: CGFloat = ordered ? 28 : 20
            let bullet = ordered ? "\(itemIndex + 1)." : "•"

            let fullLine = NSMutableAttributedString()
            fullLine.append(
                NSMutableAttributedString(
                    string: bullet,
                    attributes: [
                        .font: nsFont(size: bodyFontSize, weight: .medium),
                        .foregroundColor: NSColor(theme.accentColor),
                    ]
                )
            )
            fullLine.append(NSAttributedString(string: "\t"))
            fullLine.append(renderInlineMarkdown(text, fontSize: bodyFontSize, weight: .regular))

            applyListParagraphStyle(
                to: fullLine,
                lineSpacing: LineSpacing.listItem,
                spacingBefore: spacing,
                bulletWidth: bulletWidth,
                indentLevel: indentLevel
            )
            return fullLine

        case .horizontalRule:
            let hrText = String(repeating: "\u{2500}", count: 40)
            let hrAttr = NSMutableAttributedString(
                string: hrText,
                attributes: [
                    .font: cachedFont(size: bodyFontSize * 0.5, weight: .ultraLight, italic: false),
                    .foregroundColor: NSColor(theme.primaryBorder.opacity(0.4)),
                ]
            )
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.paragraphSpacingBefore = spacing
            style.paragraphSpacing = 4
            hrAttr.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: hrAttr.length))
            return hrAttr

        case .table(let headers, let rows):
            return renderTable(
                headers: headers,
                rows: rows,
                bodyFontSize: bodyFontSize,
                spacingBefore: spacing
            )
        }
    }

    /// Render a markdown table as an attributed string with inline markdown per cell
    /// and tab-stop-based column alignment.
    /// - Header row is rendered with semibold weight.
    /// - `**bold**` and other inline syntax in cells render as formatted text, not literal.
    /// - Long cells are capped at `maxColumnWidth` (truncated with ellipsis) so the
    ///   wrapped line never bleeds into the next column's tab stop.
    private func renderTable(
        headers: [String],
        rows: [[String]],
        bodyFontSize: CGFloat,
        spacingBefore: CGFloat
    ) -> NSMutableAttributedString {
        let fontSize = bodyFontSize * 0.95
        let columnGap: CGFloat = 16
        let maxColumnWidth: CGFloat = 280

        let columnCount = max(headers.count, rows.map(\.count).max() ?? 0)
        guard columnCount > 0 else {
            return NSMutableAttributedString(string: "")
        }

        // Render each cell (with inline markdown) into an attributed string.
        // Header cells use semibold weight.
        let headerCells: [NSMutableAttributedString] = (0 ..< columnCount).map { i in
            let text = i < headers.count ? headers[i] : ""
            return renderInlineMarkdown(text, fontSize: fontSize, weight: .semibold)
        }
        let bodyCells: [[NSMutableAttributedString]] = rows.map { row in
            (0 ..< columnCount).map { i in
                let text = i < row.count ? row[i] : ""
                return renderInlineMarkdown(text, fontSize: fontSize, weight: .regular)
            }
        }

        // Cap each cell's rendered width by truncating underlying text with an ellipsis.
        func capWidth(_ cell: NSMutableAttributedString) -> NSMutableAttributedString {
            if cell.size().width <= maxColumnWidth { return cell }
            let ellipsisAttr =
                cell.length > 0
                ? cell.attributes(at: max(cell.length - 1, 0), effectiveRange: nil)
                : [:]
            // drop characters from the end until the measured width + "…" fits
            let mutable = NSMutableAttributedString(attributedString: cell)
            while mutable.length > 0 {
                let ellipsis = NSAttributedString(string: "…", attributes: ellipsisAttr)
                let probe = NSMutableAttributedString(attributedString: mutable)
                probe.append(ellipsis)
                if probe.size().width <= maxColumnWidth {
                    mutable.append(ellipsis)
                    return mutable
                }
                mutable.deleteCharacters(in: NSRange(location: mutable.length - 1, length: 1))
            }
            return NSMutableAttributedString(string: "…", attributes: ellipsisAttr)
        }

        let cappedHeaders = headerCells.map(capWidth)
        let cappedRows = bodyCells.map { $0.map(capWidth) }

        // Column widths — max rendered width across header + rows, capped.
        var colWidths: [CGFloat] = (0 ..< columnCount).map { i in
            var w = cappedHeaders[i].size().width
            for row in cappedRows where i < row.count {
                w = max(w, row[i].size().width)
            }
            return min(ceil(w), maxColumnWidth)
        }
        // ensure non-zero widths so tab stops advance
        colWidths = colWidths.map { max($0, 1) }

        // Tab stops: cumulative column starts (column i lands at tab stop i-1).
        var tabStops: [NSTextTab] = []
        var cursor: CGFloat = 0
        for i in 0 ..< (columnCount - 1) {
            cursor += colWidths[i] + columnGap
            tabStops.append(NSTextTab(textAlignment: .left, location: cursor, options: [:]))
        }

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 2
        paragraphStyle.paragraphSpacingBefore = spacingBefore
        paragraphStyle.tabStops = tabStops
        paragraphStyle.defaultTabInterval = max(columnGap, 1)
        paragraphStyle.lineBreakMode = .byTruncatingTail

        let result = NSMutableAttributedString()

        func appendRow(_ cells: [NSMutableAttributedString], isLast: Bool) {
            for (i, cell) in cells.enumerated() {
                result.append(cell)
                if i < cells.count - 1 {
                    result.append(NSAttributedString(string: "\t"))
                }
            }
            if !isLast {
                result.append(NSAttributedString(string: "\n"))
            }
        }

        // Header row
        appendRow(cappedHeaders, isLast: false)

        // Separator — horizontal rule beneath headers
        let separatorFont = cachedFont(size: fontSize * 0.5, weight: .ultraLight, italic: false)
        let separatorWidth = (cursor + colWidths.last!)
        let separator = NSMutableAttributedString(
            string: String(repeating: "\u{2500}", count: max(Int(separatorWidth / (fontSize * 0.3)), 8)),
            attributes: [
                .font: separatorFont,
                .foregroundColor: NSColor(theme.primaryBorder.opacity(0.5)),
            ]
        )
        result.append(separator)
        result.append(NSAttributedString(string: "\n"))

        // Body rows
        for (idx, row) in cappedRows.enumerated() {
            appendRow(row, isLast: idx == cappedRows.count - 1)
        }

        result.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: 0, length: result.length)
        )
        return result
    }

    // MARK: - Paragraph Style Helpers

    private func applyParagraphStyle(
        to attrString: NSMutableAttributedString,
        lineSpacing: CGFloat,
        spacingBefore: CGFloat,
        leftIndent: CGFloat = 0
    ) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.paragraphSpacingBefore = spacingBefore
        paragraphStyle.firstLineHeadIndent = leftIndent
        paragraphStyle.headIndent = leftIndent

        attrString.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: 0, length: attrString.length)
        )
    }

    private func applyListParagraphStyle(
        to attrString: NSMutableAttributedString,
        lineSpacing: CGFloat,
        spacingBefore: CGFloat,
        bulletWidth: CGFloat,
        indentLevel: Int = 0
    ) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.paragraphSpacingBefore = spacingBefore

        // Base indent for the list, plus additional indent per nesting level
        let baseIndent: CGFloat = 24
        let indentPerLevel: CGFloat = 20
        let totalIndent = baseIndent + (CGFloat(indentLevel) * indentPerLevel)

        // Hanging indent: bullet at left margin, text indented
        paragraphStyle.firstLineHeadIndent = totalIndent
        paragraphStyle.headIndent = totalIndent + bulletWidth  // Wrap text aligns with first line text

        // Tab stop for text after bullet
        paragraphStyle.tabStops = [
            NSTextTab(textAlignment: .left, location: totalIndent + bulletWidth, options: [:])
        ]

        attrString.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: 0, length: attrString.length)
        )
    }

    private func spacingBefore(block: SelectableTextBlock, previousBlock: SelectableTextBlock?) -> CGFloat {
        guard previousBlock != nil else { return 0 }

        switch block {
        case .heading(let level, _):
            if case .heading = previousBlock {
                return BlockSpacing.headingAfterHeading
            }
            return level <= 2 ? BlockSpacing.headingH1H2AfterOther : BlockSpacing.headingH3PlusAfterOther

        case .blockquote:
            if case .blockquote = previousBlock {
                return BlockSpacing.blockquoteAfterBlockquote
            }
            return BlockSpacing.blockquoteAfterOther

        case .listItem:
            if case .listItem = previousBlock {
                return BlockSpacing.listItemAfterListItem
            }
            return BlockSpacing.listItemAfterOther

        case .paragraph:
            return BlockSpacing.paragraphAfterOther

        case .horizontalRule:
            return BlockSpacing.horizontalRuleAfterOther

        case .table:
            return BlockSpacing.tableAfterOther
        }
    }

    // MARK: - Inline Markdown Rendering

    /// Quick check if text likely contains markdown syntax (avoids expensive parsing for plain text)
    @inline(__always)
    private func likelyContainsMarkdown(_ text: String) -> Bool {
        text.contains("*") || text.contains("_") || text.contains("`") || text.contains("[") || text.contains("~")
            || (text.contains("<") && text.contains(">") && (text.contains(":") || text.contains("@")))
    }

    private func renderInlineMarkdown(
        _ text: String,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        isItalic: Bool = false
    ) -> NSMutableAttributedString {
        // Base attributes - use cached font
        let baseFont = cachedFont(size: fontSize, weight: weight, italic: isItalic)
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: NSColor(theme.primaryText),
        ]

        // Check for inline math — if present, split and render segments
        if InlineMathScanner.mayContainMath(text) {
            let segments = InlineMathScanner.split(text)
            if segments.contains(where: { $0.isMath }) {
                return withPlainTextLinks(
                    renderSegmentsWithMath(
                        segments,
                        fontSize: fontSize,
                        weight: weight,
                        isItalic: isItalic,
                        baseAttributes: baseAttributes
                    ))
            }
        }

        // Fast path: skip markdown parsing for plain text
        guard likelyContainsMarkdown(text) else {
            return withPlainTextLinks(NSMutableAttributedString(string: text, attributes: baseAttributes))
        }

        // Try to parse as markdown
        if let markdownAttr = try? NSAttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            // Convert to mutable and apply theme styling
            let mutable = NSMutableAttributedString(attributedString: markdownAttr)
            applyThemeStyling(to: mutable, baseFontSize: fontSize, baseWeight: weight, isItalic: isItalic)
            return withPlainTextLinks(mutable)
        }

        // Fallback to plain text
        return withPlainTextLinks(NSMutableAttributedString(string: text, attributes: baseAttributes))
    }

    /// Run plain-text linking passes in order: bare `http(s)://` URLs first,
    /// then knowledge-document paths (so a path inside an `http(s)://` URL is
    /// never misread as a local knowledge document).
    private func withPlainTextLinks(_ attrString: NSMutableAttributedString) -> NSMutableAttributedString {
        withKnowledgeLinks(withBareURLLinks(attrString))
    }

    /// Attach clickable links to bare `http://` and `https://` URLs.
    /// Ranges that already carry `.link` and ranges inside inline code spans
    /// are left untouched.
    private func withBareURLLinks(_ attrString: NSMutableAttributedString) -> NSMutableAttributedString {
        guard BareURLLinker.mayContainSchemeSeparator(attrString.string) else { return attrString }
        BareURLLinker.apply(
            to: attrString,
            linkColor: NSColor(theme.accentColor),
            defaultTextColor: NSColor(theme.primaryText)
        )
        return attrString
    }

    /// Attach knowledge-document links to paths written as plain prose.
    /// Ranges already linked (markdown links, backticked spans handled in
    /// `applyThemeStyling`) are left untouched.
    private func withKnowledgeLinks(_ attrString: NSMutableAttributedString) -> NSMutableAttributedString {
        let matches = KnowledgeLinkResolver.plainTextMatches(in: attrString.string)
        guard !matches.isEmpty else { return attrString }
        let accentColor = NSColor(theme.accentColor)
        for match in matches {
            guard match.range.location + match.range.length <= attrString.length,
                attrString.attribute(.link, at: match.range.location, effectiveRange: nil) == nil
            else { continue }
            attrString.addAttribute(.link, value: match.url, range: match.range)
            attrString.addAttribute(.foregroundColor, value: accentColor, range: match.range)
            attrString.addAttribute(
                .underlineStyle, value: NSUnderlineStyle.single.rawValue, range: match.range
            )
        }
        return attrString
    }

    // MARK: - Inline Math Helpers

    // The delimiter rules live in `InlineMathScanner` so they can be tested without a view.

    /// Build an attributed string from mixed text/math segments.
    private func renderSegmentsWithMath(
        _ segments: [InlineMathScanner.Segment],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        isItalic: Bool,
        baseAttributes: [NSAttributedString.Key: Any]
    ) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let textColor = NSColor(theme.primaryText)

        for segment in segments {
            if segment.isMath {
                if let image = LaTeXRenderer.shared.renderToImage(
                    latex: segment.text,
                    fontSize: fontSize,
                    textColor: textColor
                ) {
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    // Align baseline: shift down so math sits on the text baseline
                    let yOffset = -(image.size.height - fontSize) / 2 - 1
                    attachment.bounds = CGRect(
                        x: 0,
                        y: yOffset,
                        width: image.size.width,
                        height: image.size.height
                    )
                    result.append(NSAttributedString(attachment: attachment))
                } else {
                    // Typesetter rejected it — show the source exactly as written.
                    let fallback = NSMutableAttributedString(string: segment.fallback, attributes: baseAttributes)
                    result.append(fallback)
                }
            } else {
                // Render plain text through the standard markdown path
                if likelyContainsMarkdown(segment.text),
                    let markdownAttr = try? NSAttributedString(
                        markdown: segment.text,
                        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    )
                {
                    let mutable = NSMutableAttributedString(attributedString: markdownAttr)
                    applyThemeStyling(to: mutable, baseFontSize: fontSize, baseWeight: weight, isItalic: isItalic)
                    result.append(mutable)
                } else {
                    result.append(NSMutableAttributedString(string: segment.text, attributes: baseAttributes))
                }
            }
        }
        return result
    }

    // MARK: - Font Caching

    /// Bounded font cache — evicts automatically under memory pressure.
    private static let fontCache: NSCache<NSString, NSFont> = {
        let cache = NSCache<NSString, NSFont>()
        cache.countLimit = 50
        return cache
    }()

    private func cachedFont(size: CGFloat, weight: NSFont.Weight, italic: Bool) -> NSFont {
        let key = "\(theme.primaryFontName)-\(size)-\(weight.rawValue)-\(italic)" as NSString
        if let cached = Self.fontCache.object(forKey: key) {
            return cached
        }
        let font = nsFont(size: size, weight: weight, italic: italic)
        Self.fontCache.setObject(font, forKey: key)
        return font
    }

    private func cachedMonoFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let key = "mono-\(theme.monoFontName)-\(size)-\(weight.rawValue)" as NSString
        if let cached = Self.fontCache.object(forKey: key) {
            return cached
        }
        let font = nsMonoFont(size: size, weight: weight)
        Self.fontCache.setObject(font, forKey: key)
        return font
    }

    private func applyThemeStyling(
        to attrString: NSMutableAttributedString,
        baseFontSize: CGFloat,
        baseWeight: NSFont.Weight,
        isItalic: Bool
    ) {
        let fullRange = NSRange(location: 0, length: attrString.length)

        // Cache colors to avoid repeated conversions
        let primaryTextColor = NSColor(theme.primaryText)
        let accentColor = NSColor(theme.accentColor)

        // Apply base text color
        attrString.addAttribute(.foregroundColor, value: primaryTextColor, range: fullRange)

        // Pre-cache common fonts
        let baseFont = cachedFont(size: baseFontSize, weight: baseWeight, italic: isItalic)
        let boldFont = cachedFont(size: baseFontSize, weight: .bold, italic: false)
        let boldItalicFont = cachedFont(size: baseFontSize, weight: .bold, italic: true)
        let italicFont = cachedFont(size: baseFontSize, weight: baseWeight, italic: true)
        let codeFont = cachedMonoFont(size: baseFontSize * 0.9, weight: .regular)

        // Enumerate and fix fonts/styles
        attrString.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
            var newFont = baseFont
            // Foundation's markdown parser doesn't always express a code span
            // through the font: nested forms like `**`code`**` can carry the
            // code-ness only in the presentation intent, with a non-monospace
            // font. Check both signals.
            let intent = Self.inlineIntent(attributes)
            var traits: NSFontDescriptor.SymbolicTraits = []
            if let existingFont = attributes[.font] as? NSFont {
                traits = existingFont.fontDescriptor.symbolicTraits
            }

            // Check for inline code
            if traits.contains(.monoSpace) || intent.contains(.code) {
                // Inline code styling (bold-wrapped code keeps its bold)
                let isBoldCode = traits.contains(.bold) || intent.contains(.stronglyEmphasized)
                let font = isBoldCode ? cachedMonoFont(size: baseFontSize * 0.9, weight: .bold) : codeFont
                attrString.addAttribute(.font, value: font, range: range)
                attrString.addAttribute(.foregroundColor, value: accentColor, range: range)
                attrString.addAttribute(.inlineCodeSpan, value: true, range: range)
                // A code span naming a real knowledge document becomes a
                // clickable link to it (existence-gated, so ordinary
                // path-shaped spans are untouched).
                if attributes[.link] == nil {
                    let span = attrString.attributedSubstring(from: range).string
                    if let match = KnowledgeLinkResolver.linkURL(forCodeSpan: span) {
                        let linkRange = NSRange(location: range.location, length: match.matchedLength)
                        attrString.addAttribute(.link, value: match.url, range: linkRange)
                        attrString.addAttribute(
                            .underlineStyle, value: NSUnderlineStyle.single.rawValue, range: linkRange
                        )
                    }
                }
                return
            }

            // Weight and slant come from the font or the parser's intent.
            // `NSAttributedString(markdown:)` attaches no font at all, only the
            // intent, so this must not depend on one being there: bold and
            // italic were dropped from every reply (fixed 2026-12-31).
            let isBold =
                traits.contains(.bold) || intent.contains(.stronglyEmphasized) || baseWeight == .bold
            let fontIsItalic = traits.contains(.italic) || intent.contains(.emphasized) || isItalic
            if isBold {
                newFont = fontIsItalic ? boldItalicFont : boldFont
            } else if fontIsItalic {
                newFont = italicFont
            }

            attrString.addAttribute(.font, value: newFont, range: range)

            // Style links
            if attributes[.link] != nil {
                attrString.addAttribute(.foregroundColor, value: accentColor, range: range)
                attrString.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
        }

        // Remove `.inlinePresentationIntent` once concrete fonts and `.inlineCodeSpan`
        // markers have been applied. In AppKit TextKit 1 (`NSTextStorage`), leaving
        // `NSInlinePresentationIntent` attached causes automatic font-fallback
        // fixing to skip CJK/non-Latin cascade substitution on monospace runs,
        // producing invisible zero-width null glyphs (`[]` instead of `[中文]`).
        // Upstream #3752 part 2 (#3740).
        attrString.removeAttribute(.inlinePresentationIntent, range: fullRange)
    }

    /// Read the markdown parser's inline presentation intent off a run's
    /// attributes. Bridged NSAttributedStrings carry it as an NSNumber.
    ///
    /// The NSNumber check must come first: a failing
    /// `as? InlinePresentationIntent` cast on an ObjC-bridged value forces a
    /// slow Swift runtime conformance lookup. This runs once per attribute run
    /// on the main thread during `applyThemeStyling`, so the old cast order
    /// caused app hangs on long/streaming messages.
    nonisolated static func inlineIntent(_ attributes: [NSAttributedString.Key: Any]) -> InlinePresentationIntent {
        guard let raw = attributes[.inlinePresentationIntent] else { return [] }
        if let number = raw as? NSNumber {
            return InlinePresentationIntent(rawValue: number.uintValue)
        }
        if let intent = raw as? InlinePresentationIntent {
            return intent
        }
        return []
    }

    // MARK: - Font Helpers

    private func nsFont(size: CGFloat, weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        let fontName = theme.primaryFontName

        // System font
        let kind = ThemeFontNameClassifier.kind(of: fontName)
        if kind == .system || kind == .monospaced {
            var font = ThemeFontNameClassifier.nsFont(family: fontName, size: size, weight: weight)
            if italic {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            return font
        }

        // Custom font
        if let customFont = NSFont(name: fontName, size: size) {
            var font = customFont
            if italic {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            // Apply weight
            let weightValue = weightToNumber(weight)
            font =
                NSFontManager.shared.font(
                    withFamily: fontName,
                    traits: italic ? .italicFontMask : [],
                    weight: weightValue,
                    size: size
                ) ?? font
            return font
        }

        // Fallback
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    private func nsMonoFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let fontName = theme.monoFontName

        // System mono font
        if fontName.lowercased().contains("sf mono") || fontName.isEmpty {
            return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        }

        // Custom mono font
        if let customFont = NSFont(name: fontName, size: size) {
            return customFont
        }

        // Fallback
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    private func weightToNumber(_ weight: NSFont.Weight) -> Int {
        switch weight {
        case .ultraLight: return 1
        case .thin: return 2
        case .light: return 3
        case .regular: return 5
        case .medium: return 6
        case .semibold: return 8
        case .bold: return 9
        case .heavy: return 10
        case .black: return 11
        default: return 5
        }
    }

    // MARK: - Sizing Helpers

    private func headingSize(level: Int, scale: CGFloat) -> CGFloat {
        switch level {
        case 1: return CGFloat(theme.titleSize) * scale
        case 2: return (CGFloat(theme.titleSize) - 4) * scale
        case 3: return CGFloat(theme.headingSize) * scale
        case 4: return (CGFloat(theme.headingSize) - 2) * scale
        case 5: return (CGFloat(theme.bodySize) + 2) * scale
        default: return CGFloat(theme.bodySize) * scale
        }
    }
}

// MARK: - Custom NSTextView

/// Custom NSTextView that handles link clicks, cursor changes, blockquote bars, and heading underlines.
/// Code blocks are now rendered as standalone `CodeBlockView` / `CodeNSTextView` — no code-block
/// drawing happens here.
final class SelectableNSTextView: NSTextView, CrossSelectableTextView {

    /// Static fallback link context (used when rendered outside a chat table).
    var linkContext: ChatLinkContext = ChatLinkContext()
    /// Live per-chat link context provider (reads working folder dynamically
    /// without re-rendering cells on folder changes) (#3741).
    var linkContextProvider: (() -> ChatLinkContext)?

    private var effectiveLinkContext: ChatLinkContext {
        linkContextProvider?() ?? linkContext
    }

    /// Slice of the thread-wide cross-block selection (see ChatCrossSelection).
    /// Painted at the top of `draw(_:)` — drawsBackground is false here, so
    /// AppKit's own background/selection pass never runs.
    var crossSelectionRange: NSRange? {
        didSet {
            guard oldValue != crossSelectionRange else { return }
            needsDisplay = true
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        if !isEditable, enclosingMessageScrollView?.handleScrollKey(event) == true { return }
        super.keyDown(with: event)
    }

    override func selectAll(_ sender: Any?) {
        if ChatCrossSelection.shared.selectWholeReply(containing: self) { return }
        super.selectAll(sender)
    }

    /// Context-menu Copy and Edit > Copy prefer the cross-block selection
    /// (see `copyCrossSelectionIfActive`).
    override func copy(_ sender: Any?) {
        if copyCrossSelectionIfActive() { return }
        super.copy(sender)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        crossSelectionEnablesCopy(item) || super.validateUserInterfaceItem(item)
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { needsDisplay = true }
        return result
    }

    /// Suppress NSTextView's default scroll-rect-to-visible.
    ///
    /// NSTextView calls `scrollRectToVisible` to keep its caret/selection in
    /// view as the text container lays out (in particular, while a row is
    /// dequeued and configured during the chat scroll-up — the layout pass
    /// happens before the cell's superview hierarchy is in its final
    /// position). The walk to `enclosingScrollView` then yanks the chat's
    /// `clip.y` to this view's origin, which the user perceives as a
    /// multi-row "snap to message top" mid-gesture (verified via NSLog
    /// instrumentation: −616pt single-frame jumps with no preceding
    /// `noteHeightOfRows` or self-mutation, landing exactly at the row's y).
    ///
    /// This view is read-only — the user cannot move the caret with
    /// arrow keys or text input — so the auto-scroll has no UX value here.
    /// Suppressing it eliminates the snap.
    override func scrollToVisible(_ rect: NSRect) -> Bool {
        return false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard NSPointInRect(point, bounds) else { return nil }
        return self
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .iBeam)
    }

    override func mouseDown(with event: NSEvent) {
        // table cells and overlay views sometimes prevent first responder; claim it before link handling
        if window?.firstResponder != self {
            window?.makeFirstResponder(self)
        }
        let point = convert(event.locationInWindow, from: nil)
        let charIndex = characterIndexForInsertion(at: point)

        if charIndex < textStorage?.length ?? 0,
            let link = textStorage?.attribute(.link, at: charIndex, effectiveRange: nil)
        {
            ChatLinkHandler.handle(rawLink: link, context: effectiveLinkContext)
            return
        }

        // Single-click drags route to the cross-block selection controller
        // so the highlight can span past this block (each block is its own
        // text view — native tracking can't cross that boundary, #2129).
        // Multi-clicks (word/paragraph select) keep native behavior.
        if event.clickCount == 1 {
            ChatCrossSelection.shared.beginDrag(from: self, with: event)
            return
        }
        ChatCrossSelection.shared.clear()
        super.mouseDown(with: event)
    }

    /// Route AppKit's accessibility / context-menu "Open Link" through the same
    /// resolver so it can never call NSWorkspace.open with an unvalidated URL.
    override func clicked(onLink link: Any, at charIndex: Int) {
        ChatLinkHandler.handle(rawLink: link, context: effectiveLinkContext)
    }

    // MARK: Knowledge link context menu

    /// Right-clicking a knowledge link gets a file-shaped menu (Open, Open
    /// With, Show in Finder, Copy Path) instead of NSTextView's stock text
    /// menu, whose built-in link items would act on the internal
    /// `osaurus-knowledge://` URL and do nothing useful.
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let charIndex = characterIndexForInsertion(at: point)
        guard charIndex < textStorage?.length ?? 0,
            let link = textStorage?.attribute(.link, at: charIndex, effectiveRange: nil),
            let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:)),
            url.scheme == KnowledgeLinkResolver.scheme,
            let fileURL = KnowledgeLinkResolver.fileURL(from: url)
        else { return super.menu(for: event) }

        let menu = NSMenu()
        // Explicit enabling: with auto-enable, the submenu-only Open With
        // item would not respect the empty-submenu disable below.
        menu.autoenablesItems = false

        let open = NSMenuItem(title: L("Open"), action: #selector(openKnowledgeDocument(_:)), keyEquivalent: "")
        open.target = self
        open.representedObject = fileURL
        menu.addItem(open)

        let openWith = NSMenuItem(title: L("Open With"), action: nil, keyEquivalent: "")
        let submenu = openWithSubmenu(for: fileURL)
        openWith.submenu = submenu
        openWith.isEnabled = submenu.items.isEmpty == false
        menu.addItem(openWith)

        menu.addItem(.separator())

        let reveal = NSMenuItem(
            title: L("Show in Finder"),
            action: #selector(showKnowledgeDocumentInFinder(_:)),
            keyEquivalent: ""
        )
        reveal.target = self
        reveal.representedObject = fileURL
        menu.addItem(reveal)

        let copyPath = NSMenuItem(
            title: L("Copy Path"),
            action: #selector(copyKnowledgeDocumentPath(_:)),
            keyEquivalent: ""
        )
        copyPath.target = self
        copyPath.representedObject = fileURL
        menu.addItem(copyPath)

        return menu
    }

    /// One item per app that can open the file, default handler first.
    private func openWithSubmenu(for fileURL: URL) -> NSMenu {
        let submenu = NSMenu()
        let workspace = NSWorkspace.shared
        let defaultApp = workspace.urlForApplication(toOpen: fileURL)

        var appURLs = workspace.urlsForApplications(toOpen: fileURL)
        // Dedupe (the same app can be reported at multiple paths) and put
        // the default handler first, matching Finder's Open With menu.
        var seen = Set<String>()
        appURLs = appURLs.filter { seen.insert($0.standardizedFileURL.path).inserted }
        appURLs.sort {
            $0.deletingPathExtension().lastPathComponent
                .localizedCaseInsensitiveCompare($1.deletingPathExtension().lastPathComponent)
                == .orderedAscending
        }
        if let defaultApp, let i = appURLs.firstIndex(where: {
            $0.standardizedFileURL.path == defaultApp.standardizedFileURL.path
        }) {
            appURLs.remove(at: i)
            appURLs.insert(defaultApp, at: 0)
        }

        for appURL in appURLs {
            let item = NSMenuItem(
                title: FileManager.default.displayName(atPath: appURL.path),
                action: #selector(openKnowledgeDocumentWith(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = [fileURL, appURL]
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            submenu.addItem(item)
        }
        return submenu
    }

    @objc private func openKnowledgeDocument(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        ChatLinkHandler.openFile(fileURL)
    }

    @objc private func openKnowledgeDocumentWith(_ sender: NSMenuItem) {
        guard let urls = sender.representedObject as? [URL], urls.count == 2 else { return }
        let fileURL = urls[0]
        let appURL = urls[1]
        let config = NSWorkspace.OpenConfiguration()
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: config) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    _ = ToastManager.shared.warning(L("Could Not Open File"), message: fileURL.lastPathComponent)
                }
            }
        }
    }

    @objc private func showKnowledgeDocumentInFinder(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    @objc private func copyKnowledgeDocumentPath(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fileURL.path, forType: .string)
    }

    /// Theme colors for custom drawing (set by SelectableTextView on update)
    var accentColor: NSColor = .controlAccentColor
    var blockquoteBarColor: NSColor = .controlAccentColor
    var secondaryBackgroundColor: NSColor = .clear

    /// Closure invoked on every `mouseMoved` (when the text view is
    /// the owner of an `NSTrackingArea` with `.mouseMoved`). Used by
    /// `RedactionHoverController` to drive its popover without
    /// duplicating tracking-area management. Cleared by the
    /// controller's `detach()` so streaming chat with no privacy
    /// hits doesn't pay for an idle dispatch on every cursor wiggle.
    var onMouseHover: ((NSEvent) -> Void)?
    /// Closure invoked on `mouseExited`. Drives the controller's
    /// 80ms hide debounce.
    var onMouseExitedHover: (() -> Void)?

    /// Whether the redaction-hover `.mouseMoved` tracking area should be
    /// installed. Toggled by `RedactionHoverController`. The area itself is
    /// created/destroyed inside `updateTrackingAreas()` with `owner: self`,
    /// so AppKit manages its lifecycle and it is torn down with the view —
    /// it can never be left dangling for the tracking-area manager to
    /// dispatch `mouseMoved:` into a freed owner (the
    /// `-[_NSTrackingAreaAKManager mouseMoved:]` launch SIGABRT, issue
    /// #1632). The pre-fix code added the area imperatively from the
    /// controller without reconciling it in `updateTrackingAreas()`, so a
    /// view moved between windows (prewarm) or torn down via a cell path
    /// that skipped `detach()` could leave a stale area behind.
    var wantsRedactionHoverTracking: Bool = false {
        didSet {
            guard oldValue != wantsRedactionHoverTracking else { return }
            if wantsRedactionHoverTracking { window?.acceptsMouseMovedEvents = true }
            updateTrackingAreas()
        }
    }

    /// Our owned hover tracking area. Reconciled on every
    /// `updateTrackingAreas()` pass; nil when hover tracking is disabled.
    private var redactionHoverTrackingArea: NSTrackingArea?

    /// Drives the I-beam/pointing-hand cursor. Legacy cursor rects don't
    /// survive layer-backed table-cell recycling, so the cursor comes from
    /// a `.cursorUpdate` tracking area (see `chatTextCursorUpdate`).
    private var cursorTrackingArea: NSTrackingArea?

    override func cursorUpdate(with event: NSEvent) {
        chatTextCursorUpdate(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea {
            removeTrackingArea(cursorTrackingArea)
        }
        let cursorArea = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(cursorArea)
        cursorTrackingArea = cursorArea
        // Reconcile only the area we own (tracked by reference). NSTextView
        // manages its own areas — for the I-beam cursor etc. — via
        // `super`, and we must not disturb those. Remove-then-add against
        // the current bounds so the area always matches the live geometry.
        if let existing = redactionHoverTrackingArea {
            removeTrackingArea(existing)
            redactionHoverTrackingArea = nil
        }
        guard wantsRedactionHoverTracking else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        redactionHoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseHover?(event)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseHover?(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExitedHover?()
    }

    override func draw(_ dirtyRect: NSRect) {
        drawCrossSelectionHighlight()
        guard let layoutManager = layoutManager,
            let textContainer = textContainer,
            let textStorage = textStorage
        else {
            super.draw(dirtyRect)
            return
        }

        // Only walk the characters that fall inside `dirtyRect`. Enumerating
        // the whole document forced `boundingRect(forGlyphRange:)` — and thus
        // full-document typesetting — on every draw pass, even a one-line
        // partial redraw. Restricting to the visible glyph range keeps the
        // per-draw layout cost proportional to what's actually being painted.
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: dirtyRect, in: textContainer)
        let visibleRange = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        guard visibleRange.length > 0 else {
            super.draw(dirtyRect)
            return
        }

        // Draw blockquote accent bars
        textStorage.enumerateAttribute(.blockquoteMarker, in: visibleRange, options: []) { value, range, _ in
            guard value != nil else { return }
            let gr = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = layoutManager.boundingRect(forGlyphRange: gr, in: textContainer)
            rect.origin.x = 0; rect.size.width = bounds.width

            guard rect.intersects(dirtyRect) else { return }

            secondaryBackgroundColor.withAlphaComponent(0.3).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 4, y: rect.origin.y - 2, width: rect.width - 8, height: rect.height + 4),
                xRadius: 6,
                yRadius: 6
            ).fill()

            // Inset the bar 2pt from the background's top/bottom so it stays
            // inside the corner curvature (radius 6 from x:4) instead of
            // poking past the rounded corners.
            blockquoteBarColor.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 6, y: rect.origin.y, width: 3, height: rect.height),
                xRadius: 1.5,
                yRadius: 1.5
            ).fill()
        }

        // Draw heading underlines (H1/H2)
        textStorage.enumerateAttribute(.headingUnderline, in: visibleRange, options: []) { value, range, _ in
            guard value != nil else { return }
            let gr = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: gr, in: textContainer)
            let lineRect = NSRect(x: 0, y: rect.maxY + 4, width: bounds.width, height: 1)

            guard lineRect.intersects(dirtyRect) else { return }

            NSGradient(colors: [accentColor.withAlphaComponent(0.3), accentColor.withAlphaComponent(0.05)])?
                .draw(in: lineRect, angle: 0)
        }

        super.draw(dirtyRect)
    }
}
