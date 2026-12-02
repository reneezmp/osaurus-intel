//
//  ChatTableLayoutGuardTests.swift
//
//  Upstream #3448 (tile reentrancy guard) and #3530 (embedded hosting views),
//  ported to Intel's `CenteredMessageScrollView` (Intel has no
//  `columnWidthPolicy`; the nested `tile()` is raised from
//  `onContentWidthChanged` instead, the same path `sizeLastColumnToFit()`
//  takes in production).
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@MainActor
@Suite(.serialized)
struct ChatTableLayoutGuardTests {

    @Test func aTileRequestedDuringTilingIsDeferredAndReplayedOnce() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scrollView = CenteredMessageScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 400))
        scrollView.maxContentWidth = 600
        let table = NSTableView(frame: scrollView.bounds)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        column.width = 500
        table.addTableColumn(column)
        table.headerView = nil
        scrollView.documentView = table
        window.contentView?.addSubview(scrollView)

        var calls = 0
        var depth = 0
        var maxDepth = 0
        scrollView.onContentWidthChanged = { [weak scrollView] _ in
            calls += 1
            depth += 1
            maxDepth = max(maxDepth, depth)
            defer { depth -= 1 }
            // Simulate AppKit re-entering tile() mid-pass; the cap keeps an
            // unguarded implementation from recursing forever.
            if calls < 10 { scrollView?.tile() }
        }
        calls = 0
        maxDepth = 0
        scrollView.frame = NSRect(x: 0, y: 0, width: 800, height: 400)
        scrollView.tile()
        #expect(maxDepth == 1, "tile() ran nested \(maxDepth) deep")
        #expect(calls >= 1)
        #expect(calls <= 2, "nested tile() was not deferred: \(calls) width callbacks")
        #expect(abs(scrollView.contentInsets.left - scrollView.contentInsets.right) <= 0.5)
        scrollView.onContentWidthChanged = nil
    }

    // MARK: - Embedded hosting views (#3530)

    @Test func embeddedHostClearsSafeAreaRegionsWhereAvailable() {
        let host = NSHostingView.embedded(rootView: Text(verbatim: "Row"))
        if #available(macOS 13.3, *) {
            #expect(host.safeAreaRegions.isEmpty)
        }
    }

    @Test func chatRowFilesCreateOnlyEmbeddedHosts() throws {
        let views = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views")
        for file in [
            "Chat/NativeMessageCellView.swift", "Chat/NativeToolCallGroupView.swift",
            "Common/TableViewComponents.swift",
        ] {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            #expect(
                !source.contains("= NSHostingView(rootView:"),
                "\(file) creates a hosting view with the default safe area")
        }
    }
}
