//
//  LessonCatalogTests.swift
//  osaurusTests
//
//  The bundled lesson files: they load, agree with each other, point only
//  at known anchors, and a typo fails instead of shipping. Intel port of
//  upstream #3650/#3668 (trimmed to Chat, Models, Schedules lessons).
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct LessonCatalogTests {
    static let shipped = ["picking-a-model", "choosing-effort", "start-a-chat", "scheduling-work"]

    @Test func theBundledLessonsLoad_andAgree() throws {
        let catalog = try LessonCatalog.load(directory: nil)
        #expect(catalog.problems().isEmpty, "\(catalog.problems())")
        #expect(catalog.orderedLessons.map(\.id) == Self.shipped)
        #expect(catalog == LessonCatalog.bundled)
        #expect(catalog.index.startHere.first?.opens == .interview)
        #expect(catalog.index.essentials == ["picking-a-model", "choosing-effort"])
    }

    @Test func everyStepReferencesValidIds() {
        let catalog = LessonCatalog.bundled
        for lesson in catalog.orderedLessons {
            var stepIds: Set<String> = []
            for step in lesson.steps {
                #expect(stepIds.insert(step.id).inserted, "\(lesson.id) repeats \(step.id)")
                if let id = step.highlight { #expect(LessonAnchors.all.contains(id), "\(lesson.id).\(step.id): \(id)") }
                var named = step.completeWhen?.lessonIds ?? []
                for note in step.notes ?? [] { named.formUnion(note.when.lessonIds) }
                for other in named { #expect(catalog.lessons[other] != nil, "\(lesson.id).\(step.id) names \(other)") }
                if step.reveal == .modelPicker {
                    #expect((step.highlight ?? "").hasPrefix("lessons.modelPicker"), "\(lesson.id).\(step.id)")
                }
                // A step that fills a field first opens the page that has it.
                if !(step.actions ?? []).isEmpty { #expect(step.go != nil, "\(lesson.id).\(step.id)") }
            }
        }
        for question in catalog.interview.questions {
            for option in question.options {
                #expect(!option.weights.isEmpty)
                for id in option.weights.keys { #expect(catalog.lessons[id] != nil, "\(question.id).\(option.id): \(id)") }
            }
        }
        for quest in catalog.index.startHere {
            if case .lesson(let id) = quest.opens { #expect(catalog.lessons[id] != nil, "quest \(quest.id): \(id)") }
        }
    }

    /// A step that finishes when a chat starts finishes while the answer is
    /// still coming, so the step after it must not take the person away.
    @Test func noStepLeavesAChatBeforeItsAnswer() {
        for lesson in LessonCatalog.bundled.orderedLessons {
            for (step, next) in zip(lesson.steps, lesson.steps.dropFirst()) {
                guard step.completeWhen?.countsToBaseline.contains(.chats) == true else { continue }
                #expect(next.go == nil, "\(lesson.id).\(next.id) leaves the chat \(step.id) just started")
            }
        }
    }

    @Test func anUnknownDestinationOrCountFailsToDecode() {
        let bad = [
            #"{"id":"s","title":"T","body":"B.","go":"nowhere"}"#,
            #"{"id":"s","title":"T","body":"B.","go":"workflows"}"#,
            #"{"id":"s","title":"T","body":"B.","completeWhen":{"increased":"cats"}}"#,
            #"{"id":"s","title":"T","body":"B.","completeWhen":{"has":"chats","surface":"chat"}}"#,
            #"{"id":"s","title":"T","body":"B.","control":{"permission":"telepathy"}}"#,
        ]
        for json in bad {
            #expect(throws: (any Error).self, "\(json)") {
                try JSONDecoder().decode(LessonStep.self, from: Data(json.utf8))
            }
        }
    }

    @Test func aMissingLessonOrAnchorIsAProblem() throws {
        var catalog = try LessonCatalog.load(directory: nil)
        catalog.index.groups[0].lessons.append("not-a-lesson")
        catalog.lessons["start-a-chat"]?.steps[0].highlight = "lessons.nowhere"
        let problems = catalog.problems()
        #expect(problems.contains { $0.contains("not-a-lesson") })
        #expect(problems.contains { $0.contains("lessons.nowhere") })
    }

    @Test func aLearnMoreLinkMustBeAnHttpsPage() throws {
        var catalog = try LessonCatalog.load(directory: nil)
        catalog.lessons["start-a-chat"]?.steps[0].learnMore = .init(title: "Read", url: URL(string: "http://example.com")!)
        #expect(catalog.problems().contains { $0.contains("http://example.com") })
        catalog.lessons["start-a-chat"]?.steps[0].learnMore = .init(title: "Read", url: URL(string: "https://example.com/a")!)
        #expect(catalog.problems().isEmpty)
    }

    @Test func aDirectoryOverridesTheBundle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lessons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(
            #"{"version":1,"startHere":[],"groups":[{"id":"g","title":"G","lessons":["one"]}]}"#.utf8
        ).write(to: dir.appendingPathComponent("lessons-index.json"))
        try Data(
            #"{"id":"one","title":"One","summary":"S.","icon":"star","minutes":1,"steps":[{"id":"a","title":"A","body":"B."}]}"#
                .utf8
        ).write(to: dir.appendingPathComponent("lesson-one.json"))
        try Data(#"{"questions":[]}"#.utf8).write(to: dir.appendingPathComponent("lessons-interview.json"))
        let catalog = try LessonCatalog.load(directory: dir)
        #expect(catalog.orderedLessons.map(\.id) == ["one"])

        try FileManager.default.removeItem(at: dir.appendingPathComponent("lesson-one.json"))
        #expect(throws: (any Error).self) { try LessonCatalog.load(directory: dir) }
    }

    // MARK: Conditions

    @Test func conditionsReadTheSnapshot() throws {
        var snapshot = LessonSnapshot()
        snapshot.counts[.chats] = 3
        snapshot.surface = .schedules
        snapshot.fields[.chatInput] = "  "
        snapshot.grantedPermissions = [.calendar]
        snapshot.model = .init(id: "m", displayName: "M", kinds: [.local, .smallLocal])

        func decode(_ json: String) throws -> LessonCondition {
            try JSONDecoder().decode(LessonCondition.self, from: Data(json.utf8))
        }
        #expect(try decode(#"{"has":"chats"}"#).holds(in: snapshot))
        #expect(try !decode(#"{"has":"automations"}"#).holds(in: snapshot))
        #expect(try decode(#"{"surface":"schedules"}"#).holds(in: snapshot))
        #expect(try !decode(#"{"filled":"chatInput"}"#).holds(in: snapshot), "whitespace is empty")
        #expect(try decode(#"{"permission":"calendar"}"#).holds(in: snapshot))
        #expect(try decode(#"{"model":"smallLocal"}"#).holds(in: snapshot))
        #expect(try !decode(#"{"model":"none"}"#).holds(in: snapshot))
        #expect(try decode(#"{"all":[{"model":"local"},{"not":{"model":"remote"}}]}"#).holds(in: snapshot))
        #expect(try decode(#"{"any":[{"has":"automations"},{"has":"chats"}]}"#).holds(in: snapshot))
        #expect(try decode(#"{"lessonDone":"x"}"#).holds(in: snapshot, completed: ["x"]))

        let increased = try decode(#"{"increased":"chats"}"#)
        #expect(!increased.holds(in: snapshot), "no baseline, no change")
        #expect(!increased.holds(in: snapshot, baseline: [.chats: 3]))
        #expect(increased.holds(in: snapshot, baseline: [.chats: 2]))
        #expect(increased.countsToBaseline == [.chats])

        snapshot.model = nil
        #expect(try decode(#"{"model":"none"}"#).holds(in: snapshot))
    }

    @Test func modelSizesAreReadFromTheirLabels() {
        #expect(LessonModelReading.billions("7B") == 7)
        #expect(LessonModelReading.billions("1.7B") == 1.7)
        #expect(LessonModelReading.billions("30B-A3B") == 30)
        #expect(LessonModelReading.billions("270M") == 0.27)
        #expect(LessonModelReading.billions("Q4") == nil)
        #expect(LessonModelReading.billions(nil) == nil)
    }

    @Test func modelKindsFollowTheSource() {
        let small = ModelPickerItem(id: "a", displayName: "A", source: .local, parameterCount: "1.7B")
        let big = ModelPickerItem(id: "b", displayName: "B", source: .local, parameterCount: "32B")
        let cloud = ModelPickerItem(
            id: "osaurus/x", displayName: "X",
            source: .remote(providerName: "Osaurus", providerId: RemoteProviderManager.osaurusRouterProviderId))
        let other = ModelPickerItem(id: "o/x", displayName: "X", source: .remote(providerName: "Other", providerId: UUID()))
        #expect(LessonModelReading.kinds(of: small) == [.local, .smallLocal])
        #expect(LessonModelReading.kinds(of: big) == [.local])
        #expect(LessonModelReading.kinds(of: cloud) == [.remote, .osaurusCloud])
        #expect(LessonModelReading.kinds(of: other) == [.remote])
        #expect(LessonModelReading.kinds(of: ModelPickerItem(id: "f", displayName: "F", source: .foundation)) == [.foundation])
        #expect(LessonModelReading.largestLocal(in: [small, big, cloud])?.id == "b")
    }

    @Test func effortKinds_followTheLevelInUse() {
        let raptor = ["none", "low", "high"]
        #expect(LessonModelReading.effortKinds(levels: raptor, hasThinking: true, effort: "low") == [.effortLevels, .lightEffort])
        #expect(LessonModelReading.effortKinds(levels: raptor, hasThinking: true, effort: "high") == [.effortLevels, .highEffort])
        #expect(LessonModelReading.effortKinds(levels: raptor, hasThinking: true, effort: "none") == [.effortLevels, .effortNone])
        #expect(LessonModelReading.effortKinds(levels: nil, hasThinking: true, effort: nil) == [.thinkingOnly])
        #expect(LessonModelReading.effortKinds(levels: nil, hasThinking: false, effort: nil) == [.noEffort])
        #expect(LessonModelReading.effortKinds(levels: [], hasThinking: false, effort: nil, resolved: false).isEmpty)
    }

    // MARK: Anchors

    @Test func theModelPickerHeadingsFallBackToThePickerButton() {
        #expect(LessonAnchors.candidates(for: "lessons.modelPicker.effort") == [
            "lessons.modelPicker.effort", "lessons.modelPicker.model", "lessons.modelPicker",
        ])
        #expect(LessonAnchors.isTarget("lessons.modelPicker", whileHolding: "lessons.modelPicker.provider"))
        #expect(!LessonAnchors.isTarget("lessons.composer", whileHolding: "lessons.modelPicker"))
        #expect(!LessonAnchors.isTarget("lessons.composer", whileHolding: nil))
    }

    // MARK: Plan

    @Test func thePlanStartsWithTheEssentials_thenFollowsTheAnswers() {
        let catalog = LessonCatalog.bundled
        #expect(LessonPlan.recommend(answers: [:], catalog: catalog) == catalog.index.essentials)
        let plan = LessonPlan.recommend(answers: ["goal": ["automate", "answers"]], catalog: catalog)
        #expect(Array(plan.prefix(2)) == ["picking-a-model", "choosing-effort"])
        #expect(Array(plan.dropFirst(2)) == ["start-a-chat", "scheduling-work"], "ties keep index order")
        let done = LessonPlan.recommend(answers: ["goal": ["answers"]], catalog: catalog, completed: ["picking-a-model"])
        #expect(done.last == "picking-a-model", "finished lessons go to the back")
        var everything: [String: [String]] = [:]
        for question in catalog.interview.questions { everything[question.id] = question.options.map(\.id) }
        let full = LessonPlan.recommend(answers: everything, catalog: catalog)
        #expect(Set(full) == Set(Self.shipped))
    }
}
