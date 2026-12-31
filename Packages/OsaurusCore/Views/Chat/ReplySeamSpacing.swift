//
//  ReplySeamSpacing.swift
//  osaurus
//
//  The gap between two rows of one long reply (see `ReplySegmenter`): what
//  the same two blocks have between them inside a single row.
//
//  Intel: upstream's, without the theme-inspector scoping it reads through.
//

import Foundation

extension ReplySeam {
    /// Space `NativeMarkdownView` leaves above and below a text view when it
    /// is not joined to a neighbor.
    static let textPaddingTop: CGFloat = 4
    static let textPaddingBottom: CGFloat = 8

    var gap: CGFloat {
        if before.isText, after.isText { return textGap + trailingLineSpacing }
        // The spacing `groupBlocksIntoSegments` puts above the lower block.
        let spacing: CGFloat = after == .code ? 14 : markdownSegmentSpacing
        return spacing
            + (before.isText ? Self.textPaddingBottom : 0)
            + (after.isText ? Self.textPaddingTop : 0)
    }

    /// Inside one text view the upper paragraph's line spacing is part of the
    /// gap; a row's own height leaves it out after the last line.
    private var trailingLineSpacing: CGFloat {
        switch before {
        case .heading: return LineSpacing.heading
        case .list: return LineSpacing.listItem
        case .rule: return 2
        default: return LineSpacing.paragraph
        }
    }

    private var textGap: CGFloat {
        switch after {
        case let .heading(level):
            if case .heading = before { return BlockSpacing.headingAfterHeading }
            return level <= 2 ? BlockSpacing.headingH1H2AfterOther : BlockSpacing.headingH3PlusAfterOther
        case .list: return BlockSpacing.listItemAfterOther
        case .rule: return BlockSpacing.horizontalRuleAfterOther
        default: return BlockSpacing.paragraphAfterOther
        }
    }
}
