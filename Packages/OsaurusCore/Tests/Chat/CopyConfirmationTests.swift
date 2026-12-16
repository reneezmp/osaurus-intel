//
//  CopyConfirmationTests.swift
//  osaurus
//
//  #3747: Copy shows a checkmark for a moment. State only; never touches
//  NSPasteboard.
//

import AppKit
import Testing

@testable import OsaurusCore

@MainActor
struct CopyConfirmationTests {
    @Test
    func flashShowsConfirmationAndSetSymbolResets() {
        let control = HeaderCircleActionControl {}
        #expect(!control.isShowingConfirmation)
        control.flashConfirmation(toolTip: "Copied")
        #expect(control.isShowingConfirmation)
        // A repeat tap keeps the first resting symbol.
        control.flashConfirmation(toolTip: "Copied")
        #expect(control.isShowingConfirmation)
        control.setSymbol(nil, toolTip: "Copy", theme: LightTheme(), iconTint: nil)
        #expect(!control.isShowingConfirmation)
    }
}
