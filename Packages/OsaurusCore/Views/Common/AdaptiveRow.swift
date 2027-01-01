//
//  AdaptiveRow.swift
//  osaurus
//
//  Intel: a row of text with controls at its end. In a narrow window the
//  controls move below the text; side by side they squeezed it down to one
//  letter per line (Rosy build 113, docs/INTEL_NARROW_WINDOW.md).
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
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: spacing) {
                HStack(alignment: alignment, spacing: spacing) { leading }
                    .frame(idealWidth: textWidth)
                Spacer(minLength: 8)
                if let controlSpacing {
                    // Buttons stay on one line in longer languages.
                    HStack(spacing: controlSpacing) { trailing }.fixedSize()
                } else {
                    trailing
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: alignment, spacing: spacing) { leading }
                if let controlSpacing {
                    FlowLayout(spacing: controlSpacing, alignment: .trailing) { trailing }
                } else {
                    trailing.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum AdaptiveRowMetrics {
    static let textWidth: CGFloat = 200
}

/// A name with its tags beside it, or below when they don't fit.
struct NameWithTags<Name: View, Tags: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder let name: Name
    @ViewBuilder let tags: Tags

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                name
                tags
            }
            VStack(alignment: .leading, spacing: 4) {
                name
                FlowLayout(spacing: spacing) { tags }
            }
        }
    }
}
