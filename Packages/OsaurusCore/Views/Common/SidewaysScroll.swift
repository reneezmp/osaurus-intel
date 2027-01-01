//
//  SidewaysScroll.swift
//  osaurus
//
//  Intel: rows that adapt to the window by arithmetic alone. `ViewThatFits`
//  builds every version of its content and swaps them; nested three deep on
//  the Server page it kept macOS Sonoma laying out the tab row forever
//  (Rosy build 114, docs/ROSY_BUILD_114_RESULTS.md), and on macOS 15 it crashed
//  Settings (upstream #2522).
//

import SwiftUI

/// As wide as its content while that fits, and scrolling sideways when not.
struct SidewaysScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        NoWiderThanContent {
            ScrollView(.horizontal, showsIndicators: false) { content }
                .modifier(StillWhenItFits())
        }
    }
}

private struct StillWhenItFits: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 13.3, *) {
            content.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        } else {
            content
        }
    }
}

/// A scroll view takes all the width on offer; this stops it at what its
/// content asks for.
private struct NoWiderThanContent: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, proposal.width ?? ideal.width), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Two views at the ends of one line, or the second below the first when the
/// line is too short. The first may be narrower than it asks for; an absent
/// second view takes no room.
struct EndsOrStack: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 10

    private struct Plan {
        var size: CGSize
        var first: CGSize
        var second: CGSize?
        var isStacked: Bool
    }

    private func plan(_ width: CGFloat?, _ subviews: Subviews) -> Plan {
        guard let first = subviews.first else {
            return Plan(size: .zero, first: .zero, second: nil, isStacked: false)
        }
        let ideal = first.sizeThatFits(.unspecified)
        let second = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified) : nil
        let line = ideal.width + (second.map { spacing + $0.width } ?? 0)
        let width = width.map { $0.isFinite ? $0 : line } ?? line
        let fitted = CGSize(width: min(ideal.width, width), height: ideal.height)
        guard let second else {
            return Plan(
                size: CGSize(width: width, height: fitted.height), first: fitted, second: nil, isStacked: false)
        }
        let isStacked = line > width
        let height = isStacked
            ? fitted.height + lineSpacing + second.height : max(fitted.height, second.height)
        return Plan(
            size: CGSize(width: width, height: height), first: fitted, second: second, isStacked: isStacked)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        plan(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let plan = plan(bounds.width, subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: plan.isStacked ? bounds.minY : bounds.midY - plan.first.height / 2),
            proposal: ProposedViewSize(plan.first))
        guard let second = plan.second else { return }
        subviews[1].place(
            at: plan.isStacked
                ? CGPoint(x: bounds.minX, y: bounds.minY + plan.first.height + lineSpacing)
                : CGPoint(x: bounds.maxX - second.width, y: bounds.midY - second.height / 2),
            proposal: ProposedViewSize(second))
    }
}
