//
//  SidewaysScroll.swift
//  osaurus
//
//  Intel: tab rows that adapt to the window by arithmetic alone. `ViewThatFits`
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
