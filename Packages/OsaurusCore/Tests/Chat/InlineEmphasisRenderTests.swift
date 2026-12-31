//
//  InlineEmphasisRenderTests.swift
//  osaurus
//

import AppKit
import Testing

@testable import OsaurusCore

/// `**bold**` and `*italic*` must reach the font. Foundation's parser marks
/// them with an intent only, and the styling pass used to need a font there.
@MainActor
@Suite("Bold and italic in replies")
struct InlineEmphasisRenderTests {
    private func traits(of word: String, in block: SelectableTextBlock) throws -> NSFontDescriptor.SymbolicTraits {
        let text = SelectableTextView.attributedString(
            for: [block], width: 600, theme: ThemeManager.shared.currentTheme)
        let range = (text.string as NSString).range(of: word)
        try #require(range.location != NSNotFound)
        let font = try #require(text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
        return font.fontDescriptor.symbolicTraits
    }

    @Test("a paragraph shows bold, italic and both, and leaves the rest plain")
    func paragraph() throws {
        let block = SelectableTextBlock.paragraph("Plain **strong** then *slanted* and ***both***")
        #expect(try traits(of: "strong", in: block).contains(.bold))
        #expect(try traits(of: "slanted", in: block).contains(.italic))
        #expect(try !traits(of: "slanted", in: block).contains(.bold))
        #expect(try traits(of: "both", in: block).isSuperset(of: [.bold, .italic]))
        #expect(try traits(of: "Plain", in: block).isDisjoint(with: [.bold, .italic]))
        #expect(try traits(of: "then", in: block).isDisjoint(with: [.bold, .italic]))
    }

    @Test("bold code keeps its fixed-width font")
    func boldCode() throws {
        let block = SelectableTextBlock.paragraph("Run **`make`** now")
        #expect(try traits(of: "make", in: block).isSuperset(of: [.bold, .monoSpace]))
    }
}
