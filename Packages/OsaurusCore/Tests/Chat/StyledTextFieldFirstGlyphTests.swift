//
//  StyledTextFieldFirstGlyphTests.swift
//  osaurusTests
//
//  CL (Rosy build 94): the first character typed into a freshly focused text
//  field (agent Temperature after Inherit -> Custom, Settings search) was drawn
//  almost invisible. `NSText.didBeginEditingNotification` fires on the first
//  change, so styling the shared field editor there was one glyph late, and it
//  used `.labelColor`, not the theme's text colour.
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct StyledTextFieldFirstGlyphTests {
    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func source(_ relative: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test func fieldEditorStyleSetsTypingAttributesAndCaret() {
        let editor = NSTextView(frame: .zero)
        let text = NSColor(calibratedRed: 0.9, green: 0.8, blue: 0.1, alpha: 1)
        let caret = NSColor(calibratedRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)
        IntelFieldEditorStyle.apply(to: editor, textColor: text, cursorColor: caret)
        #expect(editor.textColor == text)
        #expect(editor.insertionPointColor == caret)
        #expect(editor.typingAttributes[.foregroundColor] as? NSColor == text)
    }

    @Test func fieldEditorIsStyledWhenItBecomesFirstResponderNotOnFirstEdit() throws {
        let rendering = try Self.source("Views/Common/IntelControlRendering.swift")
        #expect(rendering.contains("observe(\\.firstResponder"))
        #expect(rendering.contains("IntelFieldEditorStyle.apply("))
        #expect(!rendering.contains("editor.textColor = .labelColor"))
        #expect(rendering.contains("textColor: NSColor(theme.primaryText)"))
    }

    @Test func sharedFieldsDoNotAnimateForegroundColourOnFocus() throws {
        let chrome = try Self.source("Views/Agent/AgentSheetChrome.swift")
        // Focus animates the ring, never the text colour.
        #expect(chrome.contains(".foregroundColor(theme.primaryText)"))
        #expect(!chrome.contains("foregroundColor(isFocused ? theme.primaryText"))
    }
}
