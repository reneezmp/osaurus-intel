//
//  SettingsPageColumnTests.swift
//  osaurusTests
//
//  1.x page column: Settings pages stop growing at one width and sit in the
//  middle of a wide window; Insights uses the whole width.
//

import AppKit
import SwiftUI
import Testing

@testable import OsaurusCore

@Suite("Settings page column")
@MainActor
struct SettingsPageColumnTests {
    private final class Box { var frame: CGRect = .zero }

    private func contentFrame(windowWidth: CGFloat, fillsWidth: Bool = false) -> CGRect {
        let box = Box()
        let view = Color.clear
            .frame(maxWidth: .infinity)
            .background(
                GeometryReader { proxy -> Color in
                    box.frame = proxy.frame(in: .global)
                    return Color.clear
                }
            )
            .padding(.horizontal, MainPageLayout.pageInset)
            .settingsPageColumn()
            .environment(\.settingsPageFillsWidth, fillsWidth)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: windowWidth, height: 100)
        host.layoutSubtreeIfNeeded()
        return box.frame
    }

    @Test("a narrow window keeps the 24 pt insets")
    func narrow() {
        let frame = contentFrame(windowWidth: 600)
        #expect(frame.minX == 24)
        #expect(frame.width == 552)
    }

    @Test("a wide window caps and centres the content")
    func wide() {
        let frame = contentFrame(windowWidth: 1600)
        #expect(frame.width == MainPageLayout.contentWidth)
        #expect(frame.midX == 800)
    }

    @Test("a workspace page uses the whole width")
    func workspace() {
        #expect(contentFrame(windowWidth: 1600, fillsWidth: true).width == 1552)
    }

    /// The window grew to 2,759 points on Schedules: AppKit measures the
    /// content at zero width, where wrapping text is one letter per line.
    @Test("a Settings page never stretches the window")
    func noWindowDemands() {
        let text = Text(verbatim: String(repeating: "wrapping words ", count: 40))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 560)
        let bare = NSHostingController(rootView: text).sizeThatFits(in: .zero)
        #expect(bare.height > 1_000)
        let page = NSHostingController(rootView: text.withoutWindowSizeDemands())
            .sizeThatFits(in: .zero)
        #expect(page == .zero)
    }
}
