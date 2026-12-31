//
//  ChatLookCheckFixesTests.swift
//  OsaurusCoreTests
//
//  Two things the look check of the new chat found in the running app.
//

import AppKit
import Testing

@testable import OsaurusCore

@Suite
struct ChatLookCheckFixesTests {

    @Test func changedLineShowsOldThenNew() {
        let diff = WorkspaceWriteSafety.unifiedDiffText(
            old: "line one\nline two\nline three\n",
            new: "line one\nLINE TWO\nline three\n",
            path: "notes.md", existed: true)
        let body = diff.text.components(separatedBy: "\n").dropFirst(2)
        #expect(Array(body.prefix(4)) == [" line one", "-line two", "+LINE TWO", " line three"])
    }

    /// Settings shares the chat's window; its recolouring must leave the
    /// chat's own icons alone and still reach everything else.
    @MainActor
    @Test func themeSweepSkipsChatMessages() {
        let root = NSView()
        let outside = NSImageView()
        let cell = NativeMessageCellView(frame: .zero)
        let inside = NSImageView()
        inside.contentTintColor = .gray
        cell.addSubview(inside)
        root.addSubview(outside)
        root.addSubview(cell)

        IntelNativeWindowRendering.applyAccent(.red, to: root)

        #expect(outside.contentTintColor == .red)
        #expect(inside.contentTintColor == .gray)
    }
}
