//
//  EditableTextViewLockedUndoTests.swift
//  osaurusTests
//
//  Cmd+Z in a composer that locked after its draft was deleted must not crash,
//  and the history must still work once the composer unlocks. Intel's composer
//  never turns read-only, so upstream's window test has nothing to drive here.
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite(.serialized)
@MainActor
struct EditableTextViewLockedUndoTests {
    @Test func undoRestoresADeletedDraftAfterUnlocking() throws {
        let editor = CustomNSTextView(usingTextLayoutManager: false)
        editor.allowsUndo = true
        let coordinator = EditableTextView(
            text: .constant(""),
            fontSize: 14,
            textColor: .black,
            cursorColor: .black,
            isFocused: .constant(true),
            isComposing: .constant(false)
        ).makeCoordinator()
        editor.delegate = coordinator
        let undo = try #require(editor.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        editor.insertText("Draft", replacementRange: NSRange(location: 0, length: 0))
        undo.endUndoGrouping()
        editor.breakUndoCoalescing()
        undo.beginUndoGrouping()
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        undo.endUndoGrouping()

        editor.isEditable = false
        undo.undo()
        #expect(editor.string.isEmpty)
        editor.isEditable = true
        undo.undo()
        #expect(editor.string == "Draft")
    }
}
