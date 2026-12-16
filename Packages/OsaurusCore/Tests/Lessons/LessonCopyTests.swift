//
//  LessonCopyTests.swift
//  osaurusTests
//
//  Lesson wording the person reads: every bold label names something the
//  app really draws, and the lessons use no internal names or position
//  words. The rules are in Resources/Lessons/README.md. Upstream checks
//  these in `OnboardingEvalHarness.lessonsWording`, which Intel doesn't
//  have, so the same rules live here.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct LessonCopyTests {
    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Every string literal in the app's own source.
    private static func appLiterals() throws -> Set<String> {
        var literals: Set<String> = []
        let pattern = try NSRegularExpression(pattern: #""((?:[^"\\\n]|\\.)*)""#)
        for root in ["Views", "Models", "Managers", "Services"] {
            let url = packageRoot.appendingPathComponent(root)
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift", !file.path.contains("/Services/Lessons/") else { continue }
                let text = try String(contentsOf: file, encoding: .utf8)
                let range = NSRange(text.startIndex..., in: text)
                for match in pattern.matches(in: text, range: range) {
                    if let literal = Range(match.range(at: 1), in: text) { literals.insert(String(text[literal])) }
                }
            }
        }
        return literals
    }

    private static func lessonTexts() -> [(label: String, text: String)] {
        LessonCatalog.bundled.orderedLessons.flatMap { lesson in
            lesson.steps.flatMap { step in
                [("\(lesson.id).\(step.id)", step.body)]
                    + (step.notes ?? []).map { ("\(lesson.id).\(step.id) note", $0.text) }
            }
        }
    }

    @Test func everyBoldLabelIsOnScreenText() throws {
        let literals = try Self.appLiterals()
        var labels = 0
        for (place, text) in Self.lessonTexts() {
            for label in LessonText.labels(in: text) {
                labels += 1
                #expect(literals.contains(label), "\(place): **\(label)** is not a label in the app")
            }
        }
        #expect(labels > 0)
    }

    @Test func boldIsParsed_andCountsAreOfTheVisibleText() {
        let text = "Click **Create Schedule** to begin."
        #expect(LessonText.labels(in: text) == ["Create Schedule"])
        #expect(LessonText.plain(text) == "Click Create Schedule to begin.")
    }

    @Test func theBannedWordsAreCaught() {
        #expect(Self.bannedWords(in: "Open the Architect below.") == ["Architect", "below"])
        #expect(Self.bannedWords(in: "Pick a **Working Folder**.").isEmpty)
        #expect(Self.bannedWords(in: "Choose a working folder.") == ["working folder"])
        #expect(Self.bannedWords(in: "Add a tool server!").count == 2)
    }

    @Test func theLessonWordsFollowTheReadme() {
        let catalog = LessonCatalog.bundled
        func clean(_ text: String, _ label: String) {
            #expect(Self.bannedWords(in: text).isEmpty, "\(label): \(Self.bannedWords(in: text))")
            #expect(!text.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "\(label): emoji")
        }
        var titles = catalog.index.startHere.flatMap { [$0.title] + ($0.existing.map { [$0.title] } ?? []) }
        titles += catalog.orderedLessons.map(\.title) + catalog.index.groups.map(\.title)
        for title in titles {
            #expect(Self.isTitleCase(title), "Title Case: \(title)")
            clean(title, title)
        }
        for lesson in catalog.orderedLessons {
            #expect(Self.isSentence(lesson.summary) && lesson.summary.count <= 100, "\(lesson.id) summary")
            #expect((1 ... 10).contains(lesson.minutes), "\(lesson.id) minutes")
            clean(lesson.summary, "\(lesson.id) summary")
            if let accomplishment = lesson.accomplishment {
                #expect(Self.isSentence(accomplishment) && accomplishment.count <= 72, "\(lesson.id) accomplishment")
                clean(accomplishment, "\(lesson.id) accomplishment")
            } else {
                Issue.record("\(lesson.id) says what the person accomplished")
            }
            for step in lesson.steps {
                let label = "\(lesson.id).\(step.id)"
                let body = LessonText.plain(step.body)
                #expect(
                    step.title.first?.isUppercase == true && !step.title.hasSuffix(".") && step.title.count <= 48,
                    "\(label) title")
                #expect(Self.isSentence(body) && body.count <= 320, "\(label) body")
                #expect((step.button ?? "").count <= 24, "\(label) button")
                clean(step.title + " " + step.body, label)
                for note in step.notes ?? [] {
                    #expect(Self.isSentence(note.text), "\(label) note")
                    clean(note.text, "\(label) note")
                }
                for case .setText(_, let text) in step.actions ?? [] {
                    #expect(!text.isEmpty && text.count <= 240, "\(label) demo text")
                }
            }
        }
        for quest in catalog.index.startHere {
            #expect(Self.isSentence(quest.detail), "\(quest.id) detail")
            clean(quest.detail, "\(quest.id) detail")
        }
        for milestone in catalog.index.milestones {
            #expect(
                milestone.title.first?.isUppercase == true && !milestone.title.hasSuffix(".")
                    && milestone.title.count <= 40, "milestone \(milestone.id)")
            clean(milestone.title, "milestone \(milestone.id)")
        }
        for question in catalog.interview.questions {
            #expect(question.title.hasSuffix("?"), "interview \(question.id) asks a question")
            clean(question.title + " " + (question.detail ?? ""), "interview \(question.id)")
            for option in question.options { clean(option.title, "interview \(question.id).\(option.id)") }
        }
    }

    /// Internal names people never see, position words that break when the
    /// layout changes, and exclamations (upstream `lessonBannedWords`).
    static func bannedWords(in text: String) -> [String] {
        let banned = [
            "run_workflow", "Orchestrator", "Configurator", "subagent", "tool call", "click here", "!",
            "Architect", "designer", "tool server", "below", "above", "under the",
        ]
        var hits = banned.filter { text.localizedCaseInsensitiveContains($0) }
        let unbolded = text.replacingOccurrences(of: "**Working Folder**", with: "")
        if unbolded.localizedCaseInsensitiveContains("working folder") { hits.append("working folder") }
        return hits
    }

    static func isTitleCase(_ text: String) -> Bool {
        let small: Set<String> = ["a", "an", "the", "and", "or", "to", "of", "in", "on", "for", "with", "at", "by"]
        let words = text.split(separator: " ")
        return words.enumerated().allSatisfy { index, word in
            guard let first = word.first, first.isLetter else { return true }
            return first.isUppercase || (index > 0 && small.contains(String(word)))
        }
    }

    static func isSentence(_ text: String) -> Bool {
        guard let first = text.first, let last = text.last else { return false }
        return first.isUppercase && ".?".contains(last)
    }
}
