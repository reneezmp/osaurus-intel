//
//  AdaptiveRow.swift
//  osaurus
//
//  Intel: a row of text with controls at its end. In a narrow window the
//  controls move below the text; side by side they squeezed it down to one
//  letter per line (Rosy build 113, docs/INTEL_NARROW_WINDOW.md).
//
//  One copy of every view, placed by `BesideOrBelow`. These rows used to be
//  nested `ViewThatFits`, which kept Rosy busy for up to a minute on pages
//  with many of them (build 115, docs/ROSY_BUILD_115_RESULTS.md).
//

import SwiftUI

struct AdaptiveRow<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 12
    /// The least room the text should have beside the controls.
    var textWidth: CGFloat = AdaptiveRowMetrics.textWidth
    /// Nil: the controls are one block that can shrink, such as a picker.
    /// Otherwise they are separate views at this distance, which wrap onto
    /// more lines once they are below the text.
    var controlSpacing: CGFloat? = nil
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        BesideOrBelow(
            leadingWidth: textWidth, gap: 2 * spacing + 8, controlSpacing: controlSpacing ?? 0,
            lineSpacing: 10, alignment: alignment, controlsBelow: .trailing
        ) {
            HStack(alignment: alignment, spacing: spacing) { leading }
            if controlSpacing == nil {
                HStack(spacing: spacing) { trailing }
            } else {
                trailing
            }
        }
    }
}

enum AdaptiveRowMetrics {
    static let textWidth: CGFloat = 200
}

/// A name with its tags right after it, or below when they don't fit.
struct NameWithTags<Name: View, Tags: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder let name: Name
    @ViewBuilder let tags: Tags

    var body: some View {
        BesideOrBelow(gap: spacing, controlSpacing: spacing, lineSpacing: 4, hugs: true) {
            HStack(spacing: spacing) { name }
            tags
        }
    }
}

/// The first view with the others beside it, or below when the line is too
/// short. Plain arithmetic: no view is built twice or swapped.
struct BesideOrBelow: Layout {
    /// The room the first view needs beside the others; nil: all it asks for.
    var leadingWidth: CGFloat? = nil
    /// The least distance between the first view and the others.
    var gap: CGFloat = 12
    var controlSpacing: CGFloat = 8
    /// Between the first view and the others below it.
    var lineSpacing: CGFloat = 10
    var alignment: VerticalAlignment = .center
    var controlsBelow: HorizontalAlignment = .leading
    /// The others follow the first view instead of sitting at the far end.
    var hugs = false

    struct Cache {
        var ideals: [CGSize]
        var width: CGFloat?
        var plan: Plan?
    }

    struct Plan {
        var size: CGSize = .zero
        var frames: [CGRect] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(ideals: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        plan(proposal.width, subviews, &cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let plan = plan(bounds.width, subviews, &cache)
        for (subview, frame) in zip(subviews, plan.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func plan(_ proposed: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> Plan {
        guard let first = subviews.first else { return Plan() }
        let ideals = cache.ideals
        let controls = ideals.dropFirst()
        let controlsWidth = controls.reduce(0) { $0 + $1.width } + CGFloat(max(0, controls.count - 1)) * controlSpacing
        let taken = controls.isEmpty ? 0 : gap + controlsWidth
        let needed = (leadingWidth ?? ideals[0].width) + taken
        let width = proposed ?? needed
        if let plan = cache.plan, cache.width == width { return plan }

        // Half a point for rounding: a row given the width it asked for fits.
        let plan = controls.isEmpty || needed <= width + 0.5
            ? beside(width, taken: taken, first, subviews, ideals)
            : below(width, first, ideals)
        cache.width = width
        cache.plan = plan
        return plan
    }

    private func beside(
        _ width: CGFloat, taken: CGFloat, _ first: LayoutSubview, _ subviews: Subviews, _ ideals: [CGSize]
    ) -> Plan {
        var sizes = ideals
        sizes[0] = first.sizeThatFits(ProposedViewSize(width: max(0, width - taken), height: nil))
        let guides = zip(subviews, sizes).map { $0.dimensions(in: ProposedViewSize($1))[alignment] }
        let line = guides.max() ?? 0
        let total = hugs ? sizes[0].width + taken : width
        var x = hugs ? sizes[0].width + gap : total - taken + gap
        var frames: [CGRect] = []
        for (index, size) in sizes.enumerated() {
            let y = line - guides[index]
            if index == 0 {
                frames.append(CGRect(origin: CGPoint(x: 0, y: y), size: size))
            } else {
                frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
                x += size.width + controlSpacing
            }
        }
        return Plan(size: CGSize(width: total, height: frames.map(\.maxY).max() ?? 0), frames: frames)
    }

    private func below(_ width: CGFloat, _ first: LayoutSubview, _ ideals: [CGSize]) -> Plan {
        let size = first.sizeThatFits(ProposedViewSize(width: width, height: nil))
        var frames = [CGRect(origin: .zero, size: size)]
        var y = size.height + lineSpacing
        var row: [CGSize] = []

        func rowWidth(_ row: [CGSize]) -> CGFloat {
            row.reduce(0) { $0 + $1.width } + CGFloat(max(0, row.count - 1)) * controlSpacing
        }
        func endRow() {
            guard let height = row.map(\.height).max() else { return }
            var x = controlsBelow == .trailing ? max(0, width - rowWidth(row)) : 0
            for size in row {
                frames.append(CGRect(origin: CGPoint(x: x, y: y + (height - size.height) / 2), size: size))
                x += size.width + controlSpacing
            }
            y += height + controlSpacing
            row = []
        }

        for ideal in ideals.dropFirst() {
            let control = CGSize(width: min(ideal.width, width), height: ideal.height)
            if !row.isEmpty, rowWidth(row + [control]) > width { endRow() }
            row.append(control)
        }
        endRow()
        return Plan(
            size: CGSize(width: hugs ? frames.map(\.maxX).max() ?? 0 : width, height: frames.map(\.maxY).max() ?? 0),
            frames: frames)
    }
}

/// Tiles of one size on one line, or two to a line when the widest needs more
/// room than that gives it.
struct EvenTiles: Layout {
    var spacing: CGFloat = 10

    private func grid(_ proposed: CGFloat?, _ subviews: Subviews) -> (columns: Int, tile: CGSize, width: CGFloat) {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        func tileWidth(_ width: CGFloat, _ columns: Int) -> CGFloat {
            max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        }
        let count = max(1, subviews.count)
        let width = proposed ?? CGFloat(count) * widest + CGFloat(count - 1) * spacing
        let columns = tileWidth(width, count) + 0.5 >= widest ? count : min(2, count)
        let tile = ProposedViewSize(width: tileWidth(width, columns), height: nil)
        let height = subviews.map { $0.sizeThatFits(tile).height }.max() ?? 0
        return (columns, CGSize(width: tileWidth(width, columns), height: height), width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let (columns, tile, width) = grid(proposal.width, subviews)
        let rows = CGFloat((subviews.count + columns - 1) / columns)
        return CGSize(width: width, height: rows * tile.height + (rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let (columns, tile, _) = grid(bounds.width, subviews)
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(index % columns) * (tile.width + spacing),
                    y: bounds.minY + CGFloat(index / columns) * (tile.height + spacing)),
                proposal: ProposedViewSize(tile))
        }
    }
}
