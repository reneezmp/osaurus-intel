//
//  LessonWindowWiringTests.swift
//  osaurusTests
//
//  The Lessons window and its anchors (batches 3 and 4 of the Intel port of
//  upstream #3650): every anchor a lesson names is drawn by a view, the
//  window's limits, the runner reaching the window through the Intel host,
//  and the entry points. Nothing here opens a real window, touches
//  UserDefaults.standard, the pasteboard or the keychain.
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct LessonWindowWiringTests {
    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static func source(_ relative: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
    }

    /// Every anchor a lesson may point at is drawn by some view with
    /// `lessonAnchor`. Intel's lessons use no settings anchors.
    @Test func everyAnchorIsRendered() throws {
        var text = ""
        for root in ["Views", "Managers"] {
            let url = Self.packageRoot.appendingPathComponent(root)
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift" else { continue }
                text += try String(contentsOf: file, encoding: .utf8)
            }
        }
        for id in LessonAnchors.lessonOnly {
            let quoted = NSRegularExpression.escapedPattern(for: "\"\(id)\"")
            let found = text.range(of: "[lL]essonAnchor[(:][^\\n]{0,60}\(quoted)", options: .regularExpression)
            #expect(found != nil, "\(id) is not on any view")
        }
        #expect(LessonAnchors.settings.isEmpty, "a settings anchor needs a settingsLandingAnchor check here")
    }

    @Test func noAnchorPointsAtADownloadStep() {
        #expect(!LessonAnchors.all.contains("lessons.recommendedModel"))
        let lessons = LessonCatalog.bundled.orderedLessons
        for lesson in lessons {
            for step in lesson.steps {
                #expect(step.go != .models, "\(lesson.id).\(step.id): Intel has no local models to download")
            }
        }
        // No bundled condition can wait for a local model.
        let json = ["lessons-index", "lessons-interview"] + lessons.map { "lesson-\($0.id)" }
        for name in json {
            let url = Self.packageRoot.appendingPathComponent("Resources/Lessons/\(name).json")
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            #expect(!text.contains("localModels"), "\(name) waits for a local model")
            #expect(!text.contains("lessons.recommendedModel"), Comment(rawValue: name))
        }
    }

    @Test func theWindowIsHeldWithinItsLimits() {
        let tiny = LessonsWindow.clamped(NSSize(width: 100, height: 100))
        #expect(tiny == LessonsWindow.minimumSize)
        let huge = LessonsWindow.clamped(NSSize(width: 4000, height: 4000))
        #expect(huge.width == LessonsWindow.maximumWidth)
        #expect(huge.height == 4000)
    }

    /// A stand-in window the host drives.
    @MainActor
    private final class FakeWindow: LessonWindowPresenting {
        var presented: [Bool] = []
        var closed = 0
        var revealed = 0
        var isInFront = false

        func present(activate: Bool) {
            presented.append(activate)
            isInFront = true
        }

        func close() {
            closed += 1
            isInFront = false
        }

        func revealHighlight() { revealed += 1 }
    }

    @Test func theRunnerReachesTheWindowThroughTheIntelHost() {
        let name = "lessons-wiring-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let runner = LessonRunner(
            catalog: .bundled, store: LessonProgressStore(defaults: defaults), host: IntelLessonHost(),
            polls: false, actionDelay: 0)
        let window = FakeWindow()
        runner.setWindowPresenter(window)
        runner.openWindow()
        #expect(window.presented == [true])
        #expect(runner.isWindowOpen)
        runner.toggleWindow()
        #expect(window.closed == 1, "in front, so the second press closes it")
        #expect(!runner.isWindowOpen)
    }

    @Test func aFakeHostIgnoresTheWindowPresenter() {
        let host = FakeLessonHost()
        let name = "lessons-wiring-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let runner = LessonRunner(
            catalog: .bundled, store: LessonProgressStore(defaults: defaults), host: host, polls: false)
        let window = FakeWindow()
        runner.setWindowPresenter(window)
        runner.openWindow()
        #expect(window.presented.isEmpty)
        #expect(host.presented == [true])
    }

    // MARK: Entry points and guards

    @Test func theHelpMenuOpensTheWindow_andNothingOpensItAtLaunch() throws {
        let menu = try String(
            contentsOf: Self.packageRoot.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("App/osaurus/osaurusApp.swift"), encoding: .utf8)
        #expect(menu.contains("appDelegate.showLessons()"))
        #expect(menu.contains("LCached(\"Lessons…\")"))
        let delegate = try Self.source("AppDelegate.swift")
        #expect(delegate.contains("func showLessons()"))
        // The window opens only from a person's action: the menu, the
        // newcomer's invite, a lesson row. No launch path calls it.
        #expect(!delegate.contains("restoreWindow()"))
        #expect(!delegate.contains("LessonRunner.shared.openOverview()"))
        // Only a fresh install is a newcomer.
        #expect(delegate.contains("if wasFreshInstall { LessonProgressStore.shared.noteFreshInstall() }"))
    }

    @Test func theInviteLivesInItsOwnView_soTheComposerObservesNothingNew() throws {
        let card = try Self.source("Views/Chat/FloatingInputCard.swift")
        #expect(!card.contains("LessonRunner"))
        #expect(!card.contains("LessonProgressStore"))
        #expect(card.contains("NotificationCenter.default.publisher(for: .lessonOpenModelPicker)"))
        let invite = try Self.source("Views/Lessons/ChatLessonsInvite.swift")
        #expect(invite.contains("if store.isNewcomer"))
    }

    @Test func lessonViewsUseNoNewerThanVenturaApi() throws {
        let banned = [
            "@Observable", "onKeyPress", "containerRelativeFrame", "scrollPosition", "symbolEffect",
            "phaseAnimator", ".smooth", "numericText(value", "@Entry", ".segmented", ".bordered",
            "toggleStyle(.switch", ".scrollTargetLayout", "onChange(of: [a-zA-Z.]+) \\{ _, ",
        ]
        let dir = Self.packageRoot.appendingPathComponent("Views/Lessons")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(files.count >= 4)
        for file in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in banned {
                let found = text.range(of: pattern, options: .regularExpression) != nil
                #expect(!found, "\(file.lastPathComponent) uses \(pattern)")
            }
        }
    }
}
