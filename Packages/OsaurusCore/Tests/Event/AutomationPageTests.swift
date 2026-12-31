//
//  AutomationPageTests.swift
//  osaurusTests
//
//  The Automations page without its views: what the editor builds and
//  refuses, what an edit leaves alone, the old tab ids, search, and what a
//  row says.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct AutomationPageTests {
    private let agent = UUID()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// The least a person has to fill in for each kind.
    private func filled(_ kind: EventSourceKind) -> AutomationDraft {
        var draft = AutomationDraft(kind: kind)
        draft.name = "Mine"
        draft.instructions = "Do it"
        draft.target = .local(agent)
        switch kind {
        case .folder: draft.folder.path = "/tmp/watched"
        case .rss: draft.feed.url = "https://example.com/feed.xml"
        case .macApp: draft.macApp = MacAppSourceDraft(bundleID: "com.example.app", name: "Example")
        case .schedule, .runFailed, .app: break
        }
        return draft
    }

    private func problem(_ draft: AutomationDraft) -> String? {
        draft.problem(agentExists: { $0 == agent }, now: now)
    }

    // MARK: Build and validate

    @Test func everyKindBuildsWithBothActions() throws {
        #expect(
            Set(EventSourceRegistry.pickerKinds) == [.schedule, .folder, .rss, .macApp, .app, .runFailed])
        for kind in EventSourceRegistry.pickerKinds {
            var draft = filled(kind)
            draft.schedule.date = now.addingTimeInterval(60)
            #expect(problem(draft) == nil, "\(kind)")
            let event = draft.build(loaded: nil, current: nil, now: now)
            #expect(event.sourceKind == kind)
            #expect(event.name == "Mine")
            #expect(event.agentId == agent)
            #expect(event.delivery == draft.build(loaded: nil, current: nil, now: now).delivery)

            draft.actionKind = .prompt
            draft.target = nil
            #expect(problem(draft) == nil, "\(kind) prompt")
            #expect(draft.build(loaded: nil, current: nil, now: now).action.kind == .prompt)
        }
    }

    @Test func aNewAutomationKeepsItsKindsQueueing() {
        for kind in EventSourceRegistry.pickerKinds {
            let event = filled(kind).build(loaded: nil, current: nil, now: now)
            #expect(event.delivery == EventDeliveryPolicy.defaults(for: kind), "\(kind)")
        }
    }

    @Test func whatIsMissingIsSaid() {
        var draft = filled(.schedule)
        draft.name = "  "
        #expect(problem(draft) != nil)

        draft = filled(.schedule)
        draft.instructions = ""
        #expect(problem(draft) != nil)

        draft = filled(.schedule)
        draft.target = nil
        #expect(problem(draft) != nil)
        draft.target = .local(Agent.defaultId)
        #expect(problem(draft) != nil)
        draft.target = .local(UUID())
        #expect(problem(draft) != nil, "a deleted agent")

        draft = filled(.schedule)
        draft.schedule.type = .once
        draft.schedule.date = now.addingTimeInterval(-1)
        #expect(problem(draft) != nil)
        draft.schedule.type = .cron
        draft.schedule.cron = "every tuesday"
        #expect(problem(draft) != nil)

        draft = filled(.folder)
        draft.folder.path = nil
        #expect(problem(draft) != nil)

        draft = filled(.rss)
        draft.feed.url = "ftp://example.com"
        #expect(problem(draft) != nil)
        draft = filled(.rss)
        draft.conditions = "no equals sign"
        #expect(problem(draft) != nil)

        draft = filled(.app)
        draft.reasons = []
        #expect(problem(draft) != nil)

        draft = filled(.macApp)
        draft.macApp.events = []
        #expect(problem(draft) != nil)
        draft.macApp = MacAppSourceDraft()
        #expect(problem(draft) != nil)
    }

    // MARK: Edits keep what the editor does not show

    private func rich(_ source: EventSource) -> OsaurusEvent {
        OsaurusEvent(
            name: "Old",
            source: source,
            filter: EventFilter(
                senderAllowlist: ["a@example.com"], keywordsAny: ["one"], keywordsAll: ["two"],
                pathGlobs: ["*.md"], conditions: [EventCondition(path: "feed.title", equals: "x")]),
            action: .agent(
                AgentEventAction(
                    target: .local(agent), instructions: "Old words", folderPath: "/tmp/work",
                    folderBookmark: Data([1]), freshSessionPerFire: false)),
            delivery: EventDeliveryPolicy(
                mode: .perConversation, maxConcurrent: 3, maxQueued: 7, steerRunningTurn: true,
                dedupeWindowSeconds: 90, queueId: UUID()),
            parameters: [OsaurusEvent.pluginIdParameterKey: "com.example", "k": "v"],
            createdAt: now, updatedAt: now, lastFiredAt: now, lastRunAt: now, lastStatus: .succeeded,
            lastSessionId: UUID())
    }

    private var sources: [EventSource] {
        [
            .schedule(ScheduleSourceConfig(frequency: .daily(hour: 8, minute: 5))),
            .folder(FolderSourceConfig(path: "/tmp/w", bookmark: Data([2]), recursive: true, settleSeconds: 9)),
            .rss(RSSSourceConfig(url: "https://example.com/f", pollIntervalSeconds: 90, maxItemsPerTick: 3)),
            .runFailed(RunFailedSourceConfig()),
            .app(AppEventsSourceConfig(reasons: [.appLaunched])),
            .macApp(MacAppSourceConfig(bundleID: "com.example.app", name: "Example", events: [.quit])),
        ]
    }

    @Test func savingWithoutChangesWritesTheSameAutomation() {
        for source in sources {
            let event = rich(source)
            let draft = AutomationDraft(event: event)
            #expect(draft.build(loaded: draft, current: event) == event, "\(event.sourceKind)")
        }
    }

    @Test func renamingChangesOnlyTheName() {
        for source in sources {
            let event = rich(source)
            let loaded = AutomationDraft(event: event)
            var draft = loaded
            draft.name = "New"
            var expected = event
            expected.name = "New"
            #expect(draft.build(loaded: loaded, current: event) == expected, "\(event.sourceKind)")
        }
    }

    @Test func whatTheEngineChangedWhileTheSheetWasOpenStays() {
        let opened = rich(sources[0])
        let loaded = AutomationDraft(event: opened)
        var draft = loaded
        draft.instructions = "New words"
        var current = opened
        current.isEnabled = false
        current.lastRunAt = now.addingTimeInterval(100)
        current.lastStatus = .failed
        let saved = draft.build(loaded: loaded, current: current)
        #expect(!saved.isEnabled)
        #expect(saved.lastRunAt == now.addingTimeInterval(100))
        #expect(saved.lastStatus == .failed)
        #expect(saved.action.agent?.instructions == "New words")
        #expect(saved.action.agent?.folderPath == "/tmp/work")
        #expect(saved.delivery == opened.delivery)
        #expect(saved.filter == opened.filter)
    }

    @Test func aNewTimeLetsAOneTimeScheduleRunAgain() throws {
        let (manager, _) = try EngineFixtures.manager()
        let ran = Date().addingTimeInterval(-3600)
        var event = EngineFixtures.manual("Once")
        event.source = .schedule(ScheduleSourceConfig(frequency: .once(date: ran)))
        event.lastFiredAt = ran
        event.lastRunAt = ran
        manager.create(event)

        var renamed = event
        renamed.name = "Other"
        manager.update(renamed)
        #expect(manager.event(for: event.id)?.lastFiredAt == ran)

        var moved = renamed
        moved.source = .schedule(ScheduleSourceConfig(frequency: .once(date: Date().addingTimeInterval(3600))))
        manager.update(moved)
        #expect(manager.event(for: event.id)?.lastFiredAt == nil)
        #expect(manager.event(for: event.id)?.nextFireDate() != nil)
    }

    @Test func aOneTimeScheduleThatIsOverCanBeRenamed() {
        let event = OsaurusEvent(
            name: "Over", source: .schedule(ScheduleSourceConfig(frequency: .once(date: Date(timeIntervalSince1970: 1_700_000_000)))),
            action: .prompt(.init(instructions: "x")))
        let loaded = AutomationDraft(event: event)
        var draft = loaded
        draft.name = "Over and done"
        #expect(draft.problem(loaded: loaded, agentExists: { _ in true }) == nil)
        draft.schedule.date = Date(timeIntervalSince1970: 1_700_000_600)
        #expect(draft.problem(loaded: loaded, agentExists: { _ in true }) != nil)
    }

    @Test func anUnusualFeedIntervalStaysInTheMenu() {
        var draft = AutomationDraft(kind: .rss)
        #expect(draft.pollChoices.contains(15))
        draft.feed.pollMinutes = 47
        #expect(draft.pollChoices.contains(47))
        #expect(draft.pollChoices == draft.pollChoices.sorted())
    }

    @Test func anImportedAutomationIsNewOffAndCarriesNoFolderPermission() throws {
        var event = OsaurusEvent(
            name: "Files", source: .folder(.init(path: "/tmp/x", bookmark: Data([1]))),
            action: .agent(.init(target: .local(UUID()), instructions: "Go", folderPath: "/tmp/y", folderBookmark: Data([2]))),
            parameters: [OsaurusEvent.pluginIdParameterKey: "p"])
        event.lastFiredAt = Date()
        event.lastSessionId = UUID()
        let copy = try #require(AutomationPresentation.imported(from: AutomationPresentation.exportData(event)))
        #expect(copy.id != event.id)
        #expect(copy.name == "Files")
        #expect(!copy.isEnabled)
        #expect(copy.source.folder?.path == "/tmp/x")
        #expect(copy.source.folder?.bookmark == nil)
        #expect(copy.action.agent?.folderBookmark == nil)
        #expect(copy.lastFiredAt == nil && copy.lastSessionId == nil)
        #expect(copy.parameters.isEmpty)
        #expect(AutomationPresentation.imported(from: Data("{}".utf8)) == nil)
    }

    @Test func changingFiltersKeepsTheSenderList() {
        let event = rich(sources[2])
        let loaded = AutomationDraft(event: event)
        var draft = loaded
        draft.keywordsAny = "three, four"
        let saved = draft.build(loaded: loaded, current: event)
        #expect(saved.filter.keywordsAny == ["three", "four"])
        #expect(saved.filter.senderAllowlist == ["a@example.com"])
        #expect(saved.filter.conditions == event.filter.conditions)
        #expect(saved.filter.pathGlobs == ["*.md"])
    }

    // MARK: One page, one way in

    @Test func theOldPagesLeadToAutomations() {
        for old in ["schedules", "watchers", "events", "automations"] {
            #expect(ManagementTab.resolved(from: old) == .automations, "\(old)")
        }
        #expect(ManagementTab(rawValue: "schedules") == nil)
        #expect(ManagementTab(rawValue: "watchers") == nil)
        #expect(ManagementSection.automation.tabs.filter { $0 == .automations }.count == 1)
    }

    @Test func settingsSearchStillKnowsTheOldWords() {
        for word in ["schedule", "watcher", "cron", "automations"] {
            #expect(
                SettingsSearchIndex.search(word, locale: Locale(identifier: "en"))
                    .contains { $0.tab == .automations }, "\(word)")
        }
    }

    // MARK: List

    @Test func searchFindsByNameAndByTheOldWords() {
        let schedule = rich(sources[0])
        let folder = rich(sources[1])
        #expect(AutomationPresentation.matches(schedule, query: "schedule"))
        #expect(AutomationPresentation.matches(folder, query: "watcher"))
        #expect(!AutomationPresentation.matches(folder, query: "schedule"))
        #expect(AutomationPresentation.matches(folder, query: "OLD"))
        #expect(AutomationPresentation.matches(folder, query: " "))
        let groups = AutomationPresentation.groups([folder, schedule], query: "")
        #expect(groups.map(\.kind) == EventSourceRegistry.listKinds.filter { $0 == .schedule || $0 == .folder })
    }

    @Test func anAutomationWithoutAnAgentSaysSoAndHasNoNextRun() {
        var event = rich(sources[0])
        let gone = EventTargetLookup(agentExists: { _ in false })
        #expect(AutomationPresentation.state(event, isRunning: false, queued: 0, lookup: gone) == .needsAgent)
        event.action = .agent(AgentEventAction(target: nil, instructions: "x"))
        let there = EventTargetLookup(agentExists: { _ in true })
        #expect(AutomationPresentation.state(event, isRunning: false, queued: 0, lookup: there) == .needsAgent)
    }

    @Test func aFinishedOneTimeScheduleSaysCompleted() {
        let there = EventTargetLookup(agentExists: { _ in true })
        func state(_ date: Date) -> AutomationPresentation.State {
            var draft = filled(.schedule)
            draft.actionKind = .prompt
            var event = draft.build(loaded: nil, current: nil, now: now)
            event.source = .schedule(ScheduleSourceConfig(frequency: .once(date: date)))
            return AutomationPresentation.state(event, isRunning: false, queued: 0, lookup: there)
        }
        #expect(state(Date(timeIntervalSinceNow: -3600)) == .completed)
        #expect(state(Date(timeIntervalSinceNow: 3600)) != .completed)
    }

    /// The details page crashed for four kinds: the real manager and the
    /// real source asked each other for the status, without end.
    @Test func everyKindAnswersWithItsStatusThroughTheRealSources() throws {
        let manager = EventManager(ledger: try EngineFixtures.ledger(), persistsToDisk: false)
        manager.connectForApp()
        for kind in EventSourceRegistry.pickerKinds {
            var event = filled(kind).build(loaded: nil, current: nil, now: now)
            event.isEnabled = false
            manager.create(event)
            #expect(manager.adapter(for: kind) != nil, "\(kind)")
            #expect(manager.status(of: event.id).lastError == nil, "\(kind)")
            manager.setSourceStatus(event.id) { $0.note = "Hello" }
            if [.rss, .macApp, .app, .runFailed].contains(kind) {
                #expect(manager.status(of: event.id).note == "Hello", "\(kind)")
            }
        }
    }

    @Test func aCopyStartsOffAndBelongsToNoPlugin() {
        let event = rich(sources[1])
        let copy = AutomationPresentation.duplicate(event, now: now)
        #expect(copy.id != event.id)
        #expect(!copy.isEnabled)
        #expect(copy.lastRunAt == nil)
        #expect(copy.parameters == ["k": "v"])
        #expect(copy.source == event.source)
        #expect(copy.action == event.action)
        #expect(copy.delivery == event.delivery)
    }

    @Test func historyFilterMatchesEveryAutomationSource() {
        let id = UUID().uuidString
        for source in [SessionSource.schedule, .watcher, .automation] {
            var session = ChatSessionData()
            session.source = source
            session.externalSessionKey = id
            #expect(session.belongs(toAutomation: id))
        }
        var chat = ChatSessionData()
        chat.externalSessionKey = id
        #expect(!chat.belongs(toAutomation: id))
    }
}
