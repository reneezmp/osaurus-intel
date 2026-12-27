//
//  ThemeSwitchRepaintTests.swift
//  osaurusTests
//
//  Applying a light theme with a chat open left its messages in the dark
//  theme's white text (seen on 2026-12-27): the native views compared fonts
//  and sizes only, so a theme that differs in colours alone changed nothing.
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite("Theme switch repaints open chats")
@MainActor
struct ThemeSwitchRepaintTests {
    private let dark = CustomizableTheme(config: .darkDefault, fontScale: 1)
    private let light = CustomizableTheme(config: .lightDefault, fontScale: 1)

    private func textViews(in view: NSView) -> [NSTextView] {
        view.subviews.flatMap { sub in ((sub as? NSTextView).map { [$0] } ?? []) + textViews(in: sub) }
    }

    /// Hex of the first character's colour in each text view under `view`.
    private func inks(in view: NSView) -> [String] {
        textViews(in: view).compactMap { tv in
            guard let storage = tv.textStorage, storage.length > 0,
                let color = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            else { return nil }
            return ThemeRoleSet.hex(Color(nsColor: color))
        }
    }

    @Test("message text takes the new theme's colour", arguments: ["Hello there", "Before\n\n```swift\nlet a = 1\n```\n\nAfter"])
    func messageText(text: String) {
        let view = NativeMarkdownView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
        view.configure(text: text, width: 500, theme: dark, cacheKey: nil, isStreaming: false)
        #expect(inks(in: view).contains(ThemeRoleSet.hex(dark.primaryText)))
        view.configure(text: text, width: 500, theme: light, cacheKey: nil, isStreaming: false)
        let after = inks(in: view)
        #expect(after.contains(ThemeRoleSet.hex(light.primaryText)))
        #expect(!after.contains(ThemeRoleSet.hex(dark.primaryText)))
    }

    @Test("colours, sizes and fonts change the fingerprint; the same theme does not")
    func fingerprint() {
        #expect(dark.renderFingerprint != light.renderFingerprint)
        #expect(dark.renderFingerprint == CustomizableTheme(config: .darkDefault, fontScale: 1).renderFingerprint)
        #expect(dark.renderFingerprint != CustomizableTheme(config: .darkDefault, fontScale: 1.25).renderFingerprint)
        var tinted = CustomTheme.darkDefault
        tinted.colors.primaryText = "#123456"
        #expect(dark.renderFingerprint != CustomizableTheme(config: tinted, fontScale: 1).renderFingerprint)
    }
}
