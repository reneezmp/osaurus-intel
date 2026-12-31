//
//  LessonRunnerTests.swift
//  osaurusTests
//
//  Driving a lesson: where a step takes the person, what it fills, when
//  it finishes on its own, what it holds glowing, going back a step, the
//  window's menu, the interview and its plan, and progress that survives
//  a relaunch and a changed catalog. Intel port of upstream #3650, #3668
//  and #3671, adapted to the four Intel lessons.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct LessonRunnerTests {
    private func defaults() -> UserDefaults {
        let name = "lessons-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func runner(
        _ host: FakeLessonHost = FakeLessonHost(), defaults: UserDefaults? = nil,
        catalog: LessonCatalog = .bundled
    ) -> LessonRunner {
        LessonRunner(
            catalog: catalog, store: LessonProgressStore(defaults: defaults ?? self.defaults()), host: host,
            polls: false, actionDelay: 0)
    }

    /// Lets the step's deferred field fill run.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(50))
    }

    @Test func openingALesson_takesThePersonToItsFirstStep_andFillsTheBox() async {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .homeLessons)
        await settle()
        #expect(runner.page == .lesson("start-a-chat"))
        #expect(runner.currentStep?.id == "open")
        #expect(host.visited == [.newChat])
        #expect(host.offered[.chatInput] == "What can you help me with on this Mac?")
        #expect(runner.isWindowOpen)
        #expect(host.presented == [false], "the guide comes forward without taking the keyboard")
        #expect(host.heldAnchor == "lessons.composer")
    }

    @Test func aLessonOnAStepWithNowhereToGo_stillShowsTheWindow() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        runner.completeStep()
        #expect(runner.currentStep?.id == "reply")
        runner.closeWindow()
        host.presented = []
        runner.open(lesson: "start-a-chat", source: .homeLessons)
        #expect(host.presented == [false])
        #expect(runner.isWindowOpen)
    }

    /// The read is too heavy to repeat all day for someone who isn't looking.
    @Test func theAppIsOnlyPolledWhileTheWindowIsOpen() {
        let runner = LessonRunner(
            catalog: .bundled, store: LessonProgressStore(defaults: defaults()), host: FakeLessonHost(),
            actionDelay: 0)
        #expect(!runner.isPolling)
        runner.open(lesson: "start-a-chat", source: .index)
        #expect(runner.isPolling)
        runner.closeWindow()
        #expect(runner.activeLesson != nil)
        #expect(!runner.isPolling, "an unfinished lesson doesn't keep reading the app")
        runner.openWindow()
        #expect(runner.isPolling)
        runner.windowDidClose()
        #expect(!runner.isPolling)
    }

    @Test func aStepDoneWhileTheWindowWasClosed_isCaughtUpOnTheNextRead() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        runner.closeWindow()
        host.current.counts[.chats] = 1
        runner.openWindow()
        runner.refresh()
        #expect(runner.currentStep?.id == "reply")
        #expect(runner.progress.milestones["first-chat"] != nil)
    }

    @Test func aFilledBoxIsNeverReplaced() async {
        let host = FakeLessonHost()
        host.current.fields[.chatInput] = "my own words"
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        await settle()
        #expect(host.current.fields[.chatInput] == "my own words")
        #expect(host.offered.isEmpty)
    }

    @Test func aStepFinishesOnItsOwn_whenItsCountGoesUp() {
        let host = FakeLessonHost()
        host.current.counts[.chats] = 4
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        runner.refresh()
        #expect(runner.currentStep?.id == "open", "nothing changed yet")
        host.current.counts[.chats] = 5
        runner.refresh()
        #expect(runner.currentStep?.id == "reply")
        #expect(runner.progress.record("start-a-chat").doneSteps == ["open"])
    }

    @Test func theBaselineSurvivesARelaunch() {
        let host = FakeLessonHost()
        host.current.counts[.chats] = 4
        let defaults = defaults()
        runner(host, defaults: defaults).open(lesson: "start-a-chat", source: .index)
        host.current.counts[.chats] = 5
        let relaunched = runner(host, defaults: defaults)
        #expect(relaunched.page == .lesson("start-a-chat"))
        relaunched.refresh()
        #expect(relaunched.currentStep?.id == "reply")
    }

    @Test func aStepAlreadyDone_isSkippedWithoutGoingThere() {
        // No bundled step checks a standing count (Intel has no local-model
        // download step), so give the picking lesson's last step one.
        var catalog = LessonCatalog.bundled
        catalog.lessons["picking-a-model"]?.steps[2].completeWhen = .has(.customAgents)
        catalog.lessons["picking-a-model"]?.steps[2].go = .agents
        let host = FakeLessonHost()
        host.current.counts[.customAgents] = 1
        let runner = runner(host, catalog: catalog)
        runner.open(lesson: "picking-a-model", source: .index)
        runner.completeStep()
        runner.completeStep()
        #expect(runner.currentStep?.id == "switch", "the step that already holds is passed")
        #expect(!host.visited.contains(.agents), "only the steps left are visited")
    }

    @Test func manualStepsFinishOnTheirButton_andTheLastFinishesTheLesson() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "choosing-effort", source: .index)
        #expect(runner.currentStep?.id == "check")
        runner.completeStep()
        #expect(runner.currentStep?.id == "levels")
        runner.completeStep()
        runner.completeStep()
        #expect(runner.page == .finished("choosing-effort"))
        #expect(runner.progress.isCompleted("choosing-effort"))
        #expect(runner.progress.activeLesson == nil)
        #expect(runner.completedCount == 1)
        #expect(host.heldAnchor == nil, "nothing glows once it is done")
        #expect(runner.nextLesson?.id == "picking-a-model", "a model comes before its effort")
    }

    @Test func takingAFinishedLessonAgain_keepsItFinished() {
        let runner = runner()
        runner.open(lesson: "choosing-effort", source: .index)
        for _ in 0 ..< 3 { runner.completeStep() }
        runner.open(lesson: "choosing-effort", source: .index)
        #expect(runner.currentStep?.id == "check")
        #expect(runner.progress.isCompleted("choosing-effort"))
    }

    @Test func theHighlightIsHeldOnlyWhileTheWindowShowsTheStep() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "choosing-effort", source: .index)
        #expect(host.heldAnchor == "lessons.modelPicker.effort")
        runner.closeWindow()
        #expect(host.heldAnchor == nil, "a closed guide points at nothing")
        runner.openWindow()
        #expect(host.heldAnchor == "lessons.modelPicker.effort", "it reopens on the step")
        runner.showOverview()
        #expect(host.heldAnchor == nil, "the overview is not the step")
        #expect(runner.progress.activeLesson == "choosing-effort", "leaving the page keeps the lesson")
    }

    // MARK: Window

    @Test func theRailButtonTogglesTheWindow() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.toggleWindow()
        #expect(runner.isWindowOpen && host.presented == [true])
        runner.toggleWindow()
        #expect(!runner.isWindowOpen && host.closed == 1)
    }

    @Test func aWindowBehindAnotherComesForward_insteadOfClosing() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.openWindow()
        host.isWindowInFront = false
        runner.toggleWindow()
        #expect(runner.isWindowOpen)
        #expect(host.closed == 0)
        #expect(host.presented == [true, true])
    }

    @Test func closingTheWindowItself_isRemembered_andAnOpenWindowComesBackAtLaunch() {
        let host = FakeLessonHost()
        let defaults = defaults()
        let first = runner(host, defaults: defaults)
        first.openOverview()
        #expect(first.page == .overview)
        let relaunched = runner(host, defaults: defaults)
        relaunched.restoreWindow()
        #expect(relaunched.isWindowOpen)
        #expect(host.presented.last == false, "it comes back without taking focus")

        relaunched.windowDidClose()
        let again = runner(FakeLessonHost(), defaults: defaults)
        again.restoreWindow()
        #expect(!again.isWindowOpen)
    }

    @Test func showMe_revealsTheHighlight_orBringsTheMainWindowBack() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        runner.completeStep()
        #expect(runner.currentStep?.go == nil)
        host.presented = []
        runner.showMe()
        #expect(host.focusedMain == 1, "a step with nowhere to go brings the main window back")
        #expect(host.presented == [false], "the guide stays over it")
        #expect(host.revealed == 1)
        #expect(host.heldAnchor == "lessons.composer")
    }

    // MARK: Progress moments

    @Test func aFinishedStepIsMarked_untilThePersonLeavesTheLesson() {
        let runner = runner()
        runner.open(lesson: "choosing-effort", source: .index)
        #expect(runner.justFinishedStep == nil)
        runner.completeStep()
        #expect(runner.justFinishedStep?.id == "check")
        runner.showOverview()
        #expect(runner.justFinishedStep == nil)
    }

    @Test func aSkippedStepMovesOn_withoutPraise() {
        let runner = runner()
        runner.open(lesson: "choosing-effort", source: .index)
        let skipped = runner.currentStep?.id
        runner.skipStep()
        #expect(runner.justFinishedStep == nil)
        #expect(runner.currentStep?.id != skipped)
    }

    @Test func milestonesAreRecordedOnce_withTheFirstDate() throws {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.refresh()
        #expect(runner.reachedMilestones.isEmpty)
        host.current.counts[.chats] = 1
        runner.refresh()
        let first = try #require(runner.reachedMilestones.first)
        #expect(first.milestone.id == "first-chat")
        host.current.counts[.chats] = 0
        runner.refresh()
        #expect(runner.reachedMilestones.map(\.milestone.id) == ["first-chat"], "a milestone stays reached")
        #expect(runner.reachedMilestones.first?.date == first.date)
        runner.resetAll()
        #expect(runner.reachedMilestones.count == 1, "resetting keeps what the person did")
    }

    @Test func halfwayAndEveryLessonAreMoments() {
        let runner = runner()
        #expect(runner.moment == nil)
        let lessons = runner.catalog.orderedLessons
        let half = (lessons.count + 1) / 2
        runner.store.update { progress in
            for lesson in lessons.prefix(half) { progress.lessons[lesson.id] = .init(completedAt: Date()) }
        }
        #expect(runner.moment == .halfway)
        runner.store.update { progress in
            for lesson in lessons { progress.lessons[lesson.id] = .init(completedAt: Date()) }
        }
        #expect(runner.moment == .allDone)
    }

    @Test func everyLessonSaysWhatThePersonAccomplished() {
        for lesson in LessonCatalog.bundled.orderedLessons {
            #expect(lesson.accomplishment?.isEmpty == false, "\(lesson.id)")
        }
    }

    @Test func aHeldAnchorStaysUntilReleased_andASearchLandingOutlivesIt() {
        let coordinator = SettingsHighlightCoordinator.shared
        coordinator.hold("lessons.composer")
        #expect(coordinator.held == "lessons.composer")
        #expect(coordinator.pending == "lessons.composer")
        coordinator.release("lessons.modelPicker")
        #expect(coordinator.held == "lessons.composer", "only its own id lets it go")
        coordinator.release("lessons.composer")
        #expect(coordinator.held == nil)
        #expect(coordinator.pending == nil)

        coordinator.hold("lessons.composer")
        coordinator.request("lessons.modelPicker")
        coordinator.release("lessons.composer")
        #expect(coordinator.held == nil)
        #expect(coordinator.pending == "lessons.modelPicker")
        coordinator.pending = nil
    }

    @Test func aModelNoteShowsOnlyWhileItHolds_andItsOfferSwitchesOnlyWhenPressed() throws {
        let host = FakeLessonHost()
        host.models = [.osaurusCloud: "Osaurus Cloud"]
        host.current.model = nil
        let runner = runner(host)
        runner.open(lesson: "picking-a-model", source: .index)
        let step = try #require(runner.currentStep)
        #expect(step.id == "picker")
        #expect(runner.notes(for: step).map(\.offer) == [.osaurusCloud])
        #expect(host.selected.isEmpty)
        runner.selectModel(.osaurusCloud)
        #expect(host.selected == [.osaurusCloud])

        host.current.model = .init(id: "big", displayName: "Big", kinds: [.remote, .osaurusCloud])
        runner.refresh()
        #expect(runner.notes(for: step).isEmpty)
    }

    @Test func showMe_goesBackToTheStep() {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "picking-a-model", source: .index)
        runner.showMe()
        #expect(host.visited == [.chat, .chat])
    }

    // MARK: Interview

    @Test func theInterviewMakesAPlan_strongestFirst() throws {
        let runner = runner()
        runner.openInterview()
        #expect(runner.page == .interview(0))
        let questions = runner.catalog.interview.questions
        let goal = questions[0]
        runner.choose(goal.options.first { $0.id == "automate" }!, in: goal)
        runner.nextQuestion()
        let experience = questions[1]
        runner.choose(experience.options[0], in: experience)
        runner.choose(experience.options[2], in: experience)
        #expect(runner.progress.answers[experience.id] == [experience.options[2].id], "one answer")
        runner.nextQuestion()
        #expect(runner.page == .plan)
        #expect(runner.progress.interviewCompletedAt != nil)
        #expect(runner.progress.plan == ["picking-a-model", "choosing-effort", "scheduling-work"])
        #expect(runner.nextLesson?.id == "picking-a-model")
    }

    @Test func thePlanPutsFinishedLessonsLast() {
        let catalog = LessonCatalog.bundled
        let answers = ["goal": ["answers", "automate"]]
        let plan = LessonPlan.recommend(answers: answers, catalog: catalog, completed: ["start-a-chat"])
        #expect(plan == ["picking-a-model", "choosing-effort", "scheduling-work", "start-a-chat"])
    }

    // MARK: Start here

    @Test func startHereTurnsIntoShortcuts_forPeopleWhoHaveTheThing() {
        let host = FakeLessonHost()
        let runner = runner(host)
        let schedule = runner.catalog.index.startHere.first { $0.id == "schedule" }!
        runner.refresh()
        #expect(runner.questState(schedule).title == "Schedule Your Work")
        runner.open(quest: schedule)
        #expect(runner.page == .lesson("scheduling-work"))

        host.current.counts[.automations] = 2
        runner.refresh()
        let state = runner.questState(schedule)
        #expect(state.isShortcut && state.title == "Go to Your Automations")
        host.visited = []
        runner.open(quest: schedule)
        #expect(host.visited == [.automations])
    }

    // MARK: Progress

    @Test func progressKeepsIdsTheCatalogDropped_andIgnoresThem() throws {
        let defaults = defaults()
        let saved = #"""
            {"lessons":{"gone-lesson":{"doneSteps":["x"]},"start-a-chat":{"doneSteps":["open","retired-step"]}},
             "plan":["gone-lesson","start-a-chat"],"freshInstall":true,"someFutureKey":42}
            """#
        defaults.set(Data(saved.utf8), forKey: LessonProgressStore.stateKey)
        let runner = runner(defaults: defaults)
        let chat = try #require(runner.catalog.lesson("start-a-chat"))
        #expect(runner.progress.doneCount(of: chat) == 1)
        #expect(runner.progress.currentStep(of: chat)?.id == "reply")
        #expect(runner.plan.map(\.id) == ["start-a-chat"])
        #expect(runner.progress.lessons["gone-lesson"] != nil)
    }

    @Test func unreadableProgressStartsFresh() {
        let defaults = defaults()
        defaults.set(Data("not json".utf8), forKey: LessonProgressStore.stateKey)
        #expect(LessonProgressStore(defaults: defaults).progress == LessonProgress())
    }

    @Test func milestonesTheDefaultTeamFaked_areRecheckedOnce() throws {
        let defaults = defaults()
        let reached = Date(timeIntervalSince1970: 1_000)
        let old = try JSONSerialization.data(withJSONObject: [
            "milestones": ["calendar": 1_000, "mail": 1_000, "folder": 1_000, "first-chat": 1_000]
        ])
        defaults.set(old, forKey: LessonProgressStore.stateKey)
        let store = LessonProgressStore(defaults: defaults)
        #expect(store.progress.milestones.keys.sorted() == ["first-chat"])
        #expect(store.progress.milestonesRevision == LessonProgress.latestMilestoneRevision)
        store.update { $0.milestones["calendar"] = reached }
        #expect(LessonProgressStore(defaults: defaults).progress.milestones["calendar"] == reached, "only once")
        store.reset()
        #expect(LessonProgressStore(defaults: defaults).progress.milestones["calendar"] == reached, "reset keeps them")
    }

    @Test func aNewcomerIsWelcomed_untilTheyStart() {
        let store = LessonProgressStore(defaults: defaults())
        #expect(!store.isNewcomer, "an upgrade is never welcomed")
        store.noteFreshInstall()
        #expect(store.isNewcomer)
        let runner = LessonRunner(catalog: .bundled, store: store, host: FakeLessonHost(), polls: false, actionDelay: 0)
        #expect(!runner.isWindowOpen, "Home welcomes them; the window waits until they ask")
        runner.open(lesson: "start-a-chat", source: .startHere)
        #expect(!store.isNewcomer)
    }

    @Test func resetAll_forgetsEverything() {
        let runner = runner()
        runner.open(lesson: "choosing-effort", source: .index)
        runner.completeStep()
        runner.resetAll()
        #expect(runner.progress.lessons.isEmpty)
        #expect(runner.progress.activeLesson == nil)
        #expect(runner.page == .overview)
    }

    // MARK: Show Me opens the picker

    @Test func showMe_opensTheModelPicker_onAStepThatRevealsIt() async {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "choosing-effort", source: .index)
        await settle()
        #expect(host.openedPicker == 0, "beginning the step never opens it")
        runner.completeStep()
        #expect(runner.currentStep?.id == "levels")
        runner.showMe()
        await settle()
        #expect(host.openedPicker == 1)
        #expect(host.heldAnchor == "lessons.modelPicker.effort")
    }

    @Test func showMe_leavesThePickerAlone_onOtherSteps() async {
        let host = FakeLessonHost()
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        runner.showMe()
        await settle()
        #expect(host.openedPicker == 0)
    }

    // MARK: Back

    @Test func back_returnsToThePreviousStep_whichWaitsForNext() throws {
        let host = FakeLessonHost()
        host.current.counts[.chats] = 1
        let runner = runner(host)
        runner.open(lesson: "start-a-chat", source: .index)
        #expect(!runner.canGoBack, "the first step has nothing before it")
        host.current.counts[.chats] = 2
        runner.refresh()
        #expect(runner.currentStep?.id == "reply")
        #expect(runner.canGoBack)

        runner.previousStep()
        #expect(runner.currentStep?.id == "open")
        #expect(runner.justFinishedStep == nil)
        let open = try #require(runner.currentStep)
        #expect(!runner.checksItself(open), "a step gone back to waits for Next")
        host.current.counts[.chats] = 3
        runner.refresh()
        #expect(runner.currentStep?.id == "open", "it doesn't check itself off again")

        runner.completeStep()
        #expect(runner.currentStep?.id == "reply")
        #expect(runner.revisitingStep == nil)
    }

    @Test func back_isForgottenOnLeavingTheLesson() {
        let runner = runner()
        runner.open(lesson: "choosing-effort", source: .index)
        runner.completeStep()
        runner.previousStep()
        #expect(runner.revisitingStep == "check")
        runner.showOverview()
        #expect(runner.revisitingStep == nil)
    }

    // MARK: Menu

    @Test func restartingALesson_startsItFromTheTop_andKeepsItFinished() {
        let runner = runner()
        runner.open(lesson: "choosing-effort", source: .index)
        for _ in 0 ..< 3 { runner.completeStep() }
        #expect(runner.page == .finished("choosing-effort"))
        runner.restartLesson("choosing-effort")
        #expect(runner.page == .lesson("choosing-effort"))
        #expect(runner.currentStep?.id == "check")
        #expect(runner.progress.isCompleted("choosing-effort"))

        runner.completeStep()
        runner.restartLesson("choosing-effort")
        #expect(runner.currentStep?.id == "check", "a lesson part way through starts over too")
    }

    @Test func redoingThePlan_keepsTheAnswers_orStartsFresh() {
        let runner = runner()
        let goal = runner.catalog.interview.questions[0]
        runner.openInterview()
        runner.choose(goal.options[0], in: goal)
        runner.finishInterview()
        let plan = runner.progress.plan

        runner.openInterview(keepingAnswers: true)
        #expect(runner.page == .interview(0))
        #expect(runner.isChosen(goal.options[0], in: goal))

        runner.openInterview(keepingAnswers: false)
        #expect(runner.progress.answers.isEmpty)
        #expect(runner.progress.plan == plan, "the old plan stays until the new one is made")
    }

    // MARK: Interview personas

    private func plan(_ answers: [String: [String]]) -> [String] {
        LessonPlan.recommend(answers: answers, catalog: .bundled)
    }

    @Test func everyPlanStartsWithAModelAndItsEffort() {
        #expect(plan([:]) == ["picking-a-model", "choosing-effort"], "skipping every question still teaches the basics")
        #expect(
            plan(["goal": ["answers"], "experience": ["new"]])
                == ["picking-a-model", "choosing-effort", "start-a-chat"])
        #expect(
            plan(["goal": ["answers", "automate", "model"], "experience": ["daily"]])
                == ["picking-a-model", "choosing-effort", "scheduling-work", "start-a-chat"])
        let finished = LessonPlan.recommend(
            answers: ["goal": ["answers"]], catalog: .bundled, completed: ["picking-a-model"])
        #expect(finished == ["choosing-effort", "start-a-chat", "picking-a-model"], "a finished essential moves back")
    }
}
