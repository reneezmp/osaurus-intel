//
//  ThemeEditorTab.swift
//  osaurus
//
//  The theme editor's tabs and which sections each one shows (upstream #3843,
//  on Intel's colour-by-colour editor; docs/THEME_DESIGNER_PORT_3843.md).
//

import Foundation

/// One foldable group of controls. The editor builds its pages from these, so
/// a section can't be left off a tab by accident.
enum ThemeEditorSection: CaseIterable, Hashable {
    case appearance, colors, advancedColors
    case textAndFonts, code
    case background, glass, bordersAndEffects
    case messages
    case animationAndShadows, rawJSON
}

enum ThemeEditorTab: String, CaseIterable, AnimatedTabItem {
    case colors, textAndCode, window, chat, advanced

    var title: String {
        switch self {
        case .colors: return L("Colors")
        case .textAndCode: return L("Text & Code")
        case .window: return L("Window")
        case .chat: return L("Chat")
        case .advanced: return L("Advanced")
        }
    }

    var sections: [ThemeEditorSection] {
        switch self {
        case .colors: return [.appearance, .colors, .advancedColors]
        case .textAndCode: return [.textAndFonts, .code]
        case .window: return [.background, .glass, .bordersAndEffects]
        case .chat: return [.messages]
        case .advanced: return [.animationAndShadows, .rawJSON]
        }
    }

    /// The tab holding the control a settings-search result points at.
    static func tab(forLandingAnchor anchor: String) -> ThemeEditorTab? {
        if anchor.hasPrefix("themes.borders.") { return .window }
        if anchor.hasPrefix("themes.typography.") { return .textAndCode }
        return nil
    }
}
