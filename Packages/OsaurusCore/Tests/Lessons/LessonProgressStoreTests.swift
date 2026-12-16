//
//  LessonProgressStoreTests.swift
//  osaurusTests
//
//  Progress round-trips through a test-scoped UserDefaults suite (never
//  UserDefaults.standard) and old or damaged saved state never resets it.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct LessonProgressStoreTests {
    /// A throwaway defaults suite, removed when `cleanup` runs.
    private final class Suite {
        let name = "osaurus.lessons.tests.\(UUID().uuidString)"
        let defaults: UserDefaults
        init() {
            defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
        }
        func cleanup() { defaults.removePersistentDomain(forName: name) }
    }

    @Test func progressRoundTripsThroughAReloadedStore() throws {
        let suite = Suite()
        defer { suite.cleanup() }
        let when = Date(timeIntervalSince1970: 1_000)
        let store = LessonProgressStore(defaults: suite.defaults)
        store.update {
            $0.lessons["start-a-chat"] = .init(
                doneSteps: ["open"], startedAt: when, completedAt: nil, baselineStep: "reply", baseline: ["chats": 2])
            $0.lessons["picking-a-model"] = .init(doneSteps: ["picker"], completedAt: when)
            $0.answers = ["goal": ["answers", "automate"]]
            $0.interviewCompletedAt = when
            $0.plan = ["picking-a-model", "start-a-chat"]
            $0.activeLesson = "start-a-chat"
            $0.windowOpen = true
            $0.milestones["first-chat"] = when
        }

        let reloaded = LessonProgressStore(defaults: suite.defaults)
        #expect(reloaded.progress == store.progress)
        #expect(reloaded.progress.record("start-a-chat").baseline == ["chats": 2])
        #expect(reloaded.progress.completedLessons == ["picking-a-model"])
        #expect(reloaded.progress.isStarted("start-a-chat"))
        #expect(reloaded.progress.windowOpen)

        let lesson = try #require(LessonCatalog.bundled.lesson("start-a-chat"))
        #expect(reloaded.progress.currentStep(of: lesson)?.id == "reply")
        #expect(reloaded.progress.doneCount(of: lesson) == 1)
    }

    @Test func aFreshStoreIsAnEmptyNewcomerOnlyAfterOnboarding() {
        let suite = Suite()
        defer { suite.cleanup() }
        let store = LessonProgressStore(defaults: suite.defaults)
        #expect(store.progress == LessonProgress())
        #expect(!store.isNewcomer, "people upgrading are never welcomed as newcomers")
        store.noteFreshInstall()
        #expect(store.isNewcomer)
        store.update { $0.answers = ["goal": ["answers"]] }
        #expect(!store.isNewcomer)
    }

    @Test func resetForgetsLessonsButKeepsMilestonesAndTheWindow() {
        let suite = Suite()
        defer { suite.cleanup() }
        let store = LessonProgressStore(defaults: suite.defaults)
        let when = Date(timeIntervalSince1970: 5)
        store.update {
            $0.lessons["start-a-chat"] = .init(doneSteps: ["open"], completedAt: when)
            $0.answers = ["goal": ["answers"]]
            $0.plan = ["start-a-chat"]
            $0.windowOpen = true
            $0.milestones["first-chat"] = when
        }
        store.reset()
        #expect(store.progress.lessons.isEmpty)
        #expect(store.progress.answers.isEmpty)
        #expect(store.progress.plan.isEmpty)
        #expect(store.progress.windowOpen)
        #expect(store.progress.milestones == ["first-chat": when])
        #expect(LessonProgressStore(defaults: suite.defaults).progress == store.progress)
    }

    @Test func unknownIdsAreKept_andDamagedStateFallsBackToEmpty() throws {
        let suite = Suite()
        defer { suite.cleanup() }
        suite.defaults.set(
            Data(#"{"lessons":{"gone-lesson":{"doneSteps":["x"]}},"plan":["gone-lesson"],"windowOpen":"yes"}"#.utf8),
            forKey: LessonProgressStore.stateKey)
        let store = LessonProgressStore(defaults: suite.defaults)
        #expect(store.progress.lessons["gone-lesson"]?.doneSteps == ["x"], "ids the catalog lacks are kept")
        #expect(store.progress.plan == ["gone-lesson"])
        #expect(!store.progress.windowOpen, "a field of the wrong type is dropped, not the whole state")

        suite.defaults.set(Data("not json".utf8), forKey: LessonProgressStore.stateKey)
        #expect(LessonProgressStore(defaults: suite.defaults).progress == LessonProgress())
    }

    @Test func oldProgressForgetsTheRecheckedMilestonesOnce() {
        let suite = Suite()
        defer { suite.cleanup() }
        let old = LessonProgress.milestoneRechecks.first!.ids
        let kept = "first-chat"
        var json = #"{"milestones":{"\#(kept)":0"#
        for id in old { json += #","\#(id)":0"# }
        json += "}}"
        suite.defaults.set(Data(json.utf8), forKey: LessonProgressStore.stateKey)
        let store = LessonProgressStore(defaults: suite.defaults)
        #expect(Set(store.progress.milestones.keys) == [kept])
        #expect(store.progress.milestonesRevision == LessonProgress.latestMilestoneRevision)
    }
}
