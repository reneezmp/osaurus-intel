import AppKit
import Foundation
import SwiftUI
import Testing

@testable import OsaurusCore

@MainActor
@Suite("Intel Ventura rendering contracts")
struct IntelVenturaRenderingTests {
    @Test("Settings native controls stay in the light Aqua appearance")
    func settingsUsesAquaAppearance() {
        let light = IntelNativeWindowRendering.appearance(
            declaredDark: false, backgroundColor: .white)
        let darkAgent = IntelNativeWindowRendering.appearance(
            declaredDark: true, backgroundColor: .black)

        #expect(light?.name == .aqua)
        #expect(darkAgent?.name == .aqua)
    }

    @Test("Sheet native controls follow the sheet theme")
    func sheetAppearanceFollowsTheme() {
        #expect(IntelNativeWindowRendering.sheetAppearance(isDark: false)?.name == .aqua)
        #expect(IntelNativeWindowRendering.sheetAppearance(isDark: true)?.name == .darkAqua)
    }

    @Test("Settings inside the chat window leaves its appearance alone; the chat's theme sets it")
    func settingsKeepsTheMainWindowAppearance() {
        let window = IntelChatWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        let host = NSHostingView(rootView: Color.clear.intelControlRendering(theme: DarkTheme()))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(window.appearance?.name == .darkAqua)
        #expect(window.backgroundColor == .black)

        let backing = IntelChatWindowBackingColor.BackingColorView(color: .white, isDark: false)
        host.addSubview(backing)
        #expect(window.appearance?.name == .aqua)
        backing.isDark = true
        backing.apply()
        #expect(window.appearance?.name == .darkAqua)
    }

    private final class CloseDelegate: NSObject, NSWindowDelegate {
        var allows = false
        var asked = 0
        var closed = 0
        func windowShouldClose(_: NSWindow) -> Bool {
            asked += 1
            return allows
        }
        func windowWillClose(_: Notification) { closed += 1 }
    }

    /// It once called itself until the app crashed: AppKit's `performClose`
    /// clicks the close button, and the button's action called `performClose`.
    @Test("The red button asks once, then closes the chat window")
    func redButtonClosesTheChatWindow() throws {
        let window = IntelChatWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let delegate = CloseDelegate()
        window.delegate = delegate
        IntelNativeWindowRendering.restoreTitlebarControls(in: window)
        let press = {
            if #available(macOS 26.0, *) {
                try #require(window.standardWindowButton(.closeButton)).performClick(nil)
            } else {
                window.closeWindowWithAllTabs(nil)
            }
        }

        try press()
        #expect(delegate.asked == 1)
        #expect(delegate.closed == 0)

        delegate.allows = true
        try press()
        #expect(delegate.asked == 2)
        #expect(delegate.closed == 1)
    }

    @Test("Our green button goes full screen; Option, or a window without full screen, zooms")
    func greenButtonGoesFullScreen() {
        #expect(IntelTrafficLightStripView.entersFullScreen(behavior: [.fullScreenPrimary], optionHeld: false))
        #expect(!IntelTrafficLightStripView.entersFullScreen(behavior: [.fullScreenPrimary], optionHeld: true))
        #expect(!IntelTrafficLightStripView.entersFullScreen(behavior: [], optionHeld: false))
    }

    /// In full screen the titlebar is lower and sits in another window.
    @Test("Our window buttons stay level with the system's hidden ones and act on their own window")
    func trafficLightsFollowTheTitlebar() throws {
        let window = IntelChatWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        IntelNativeWindowRendering.installTrafficLightStrip(in: window)
        let close = try #require(window.standardWindowButton(.closeButton))
        let strip = try #require(
            close.superview?.subviews.compactMap { $0 as? IntelTrafficLightStripView }.first)
        #expect(strip.owner === window)
        #expect(strip.frame.midY == close.frame.midY)

        close.setFrameOrigin(NSPoint(x: close.frame.minX + 3, y: close.frame.minY - 6))
        #expect(strip.frame.midY == close.frame.midY)
        #expect(strip.frame.minX == close.frame.minX)

        // Moved into another window, the buttons still belong to the first.
        let other = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        other.isReleasedWhenClosed = false
        other.contentView?.addSubview(strip)
        let delegate = CloseDelegate()
        delegate.allows = true
        window.delegate = delegate
        try #require(strip.subviews.first as? NSButton).performClick(nil)
        #expect(delegate.closed == 1)
    }

    @Test("Windows that can't be closed, such as sheets, get no traffic lights")
    func sheetsGetNoTrafficLights() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )

        IntelNativeWindowRendering.restoreManagementTitlebarControls(in: window)

        #expect(IntelNativeWindowRendering.managementTrafficLightStrip(in: window) == nil)
    }

    @Test("An off switch stands out from the card and the page in every built-in theme")
    func offSwitchContrast() throws {
        let themes: [(String, ThemeProtocol)] =
            [("default light", LightTheme()), ("default dark", DarkTheme())]
            + CustomTheme.allBuiltInPresets.map {
                ($0.metadata.name, CustomizableTheme(config: $0, fontScale: 1))
            }
        #expect(themes.count > 5)
        for (name, theme) in themes {
            let knob = try Self.rgb(.white)
            let outline = try Self.rgb(theme.tertiaryText)
            for surface in [theme.cardBackground, theme.primaryBackground] {
                let below = try Self.rgb(surface)
                let alpha = ThemedSwitchGraphic.offTrackOpacity
                let track = zip(outline, below).map { $0 * alpha + $1 * (1 - alpha) }
                // WCAG asks 3:1 for a control's outline.
                #expect(Self.contrast(outline, below) >= 3, "\(name): outline")
                #expect(Self.contrast(track, below) >= 1.8, "\(name): track on surface")
                #expect(Self.contrast(knob, track) >= 1.8, "\(name): knob on track")
            }
        }
    }

    private static func rgb(_ color: Color) throws -> [Double] {
        let converted = try #require(NSColor(color).usingColorSpace(.sRGB))
        return [converted.redComponent, converted.greenComponent, converted.blueComponent].map(Double.init)
    }

    private static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func luminance(_ c: [Double]) -> Double {
            let linear = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test("Core Model menu always owns a visible selection title")
    func coreModelSelectionTitle() {
        let item = ModelPickerItem(
            id: "deepseek/deepseek-chat",
            displayName: "deepseek-chat",
            source: .remote(providerName: "DeepSeek", providerId: UUID())
        )

        #expect(
            CoreModelSelectionPresentation.title(identifier: "", items: [item])
                == "Use chat model (default)"
        )
        #expect(
            CoreModelSelectionPresentation.title(
                identifier: "deepseek/deepseek-chat", items: [item])
                == "deepseek-chat"
        )
        #expect(
            CoreModelSelectionPresentation.title(identifier: "missing/model", items: [item])
                == "missing/model (unavailable)"
        )
    }

    @Test("Knowledge deletion waits behind the shared confirmation")
    func knowledgeDeletionRequiresConfirmation() {
        let scope = ThemedAlertScope.chat(UUID())
        var deleted = false
        KnowledgeDeleteConfirmation.present(collectionName: "Recipes", scope: scope) {
            deleted = true
        }

        #expect(!deleted)
        let request = ThemedAlertCenter.shared.active(for: scope)
        #expect(request?.title == "Delete \"Recipes\"?")
        #expect(request?.buttons.contains { $0.title == "Cancel" } == true)

        request?.buttons.first { $0.title == "Delete Collection" }?.action()
        #expect(deleted)
        if let request {
            ThemedAlertCenter.shared.dismiss(scope: scope, id: request.id)
        }
    }

    @Test("Completed assistant turns emit statistics and actions")
    func completedAssistantFooter() {
        let turn = ChatTurn(role: .assistant, content: "Done.")
        turn.timeToFirstToken = 0.4
        turn.generationTokensPerSecond = 12.5
        turn.generationTokenCount = 20

        let blocks = BlockMemoizer().blocks(from: [turn], agentName: "Assistant")

        #expect(blocks.contains { if case .generationStats = $0.kind { true } else { false } })
        #expect(blocks.contains { if case .assistantActions = $0.kind { true } else { false } })
    }

    @Test("A restored token count alone still emits statistics")
    func restoredTokenCountFooter() {
        let turn = ChatTurn(role: .assistant, content: "Restored.")
        turn.generationTokenCount = 42

        let blocks = BlockMemoizer().blocks(from: [turn], agentName: "Assistant")

        #expect(blocks.contains { if case .generationStats = $0.kind { true } else { false } })
        #expect(blocks.contains { if case .assistantActions = $0.kind { true } else { false } })
    }

    @Test("Streaming assistant turns do not emit a footer")
    func streamingAssistantHasNoFooter() {
        let turn = ChatTurn(role: .assistant, content: "Still writing")
        turn.generationTokenCount = 3

        let blocks = BlockMemoizer().blocks(
            from: [turn],
            streamingTurnId: turn.id,
            agentName: "Assistant"
        )

        #expect(!blocks.contains { if case .generationStats = $0.kind { true } else { false } })
        #expect(!blocks.contains { if case .assistantActions = $0.kind { true } else { false } })
    }
}
