//
//  IntelLessonHostTests.swift
//  osaurusTests
//
//  The Intel host reads the right stores. Reads go through injected
//  sources and a throwaway `ChatSession` under a temporary storage root;
//  the live-sources test compares against the same singletons it should
//  read, only ever inside that temporary root. Nothing here touches the
//  user's ~/.osaurus, UserDefaults.standard, the pasteboard or the keychain.
//

import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct IntelLessonHostTests {
    private static let routerId = RemoteProviderManager.osaurusRouterProviderId

    private func item(_ id: String, _ source: ModelPickerItem.Source, size: String? = nil) -> ModelPickerItem {
        ModelPickerItem(id: id, displayName: id, source: source, parameterCount: size)
    }

    private func sources(
        session: ChatSession? = nil, chats: Int = 0, agents: Int = 0, schedules: Int = 0,
        permissions: Set<SystemPermission> = [], tab: ManagementTab? = nil
    ) -> IntelLessonHostSources {
        IntelLessonHostSources(
            activeSession: { session },
            chatCount: { chats },
            customAgentCount: { agents },
            scheduleCount: { schedules },
            grantedPermissions: { permissions },
            managementTab: { tab },
            harnessActive: { _ in false }
        )
    }

    private func navigation(_ log: Log) -> IntelLessonNavigation {
        IntelLessonNavigation(
            openChat: { log.events.append("chat") },
            newChat: { log.events.append("newChat") },
            openSettings: { log.events.append("settings:\($0.rawValue)") },
            chatWindowId: { log.windowId }
        )
    }

    private final class Log {
        var events: [String] = []
        var windowId: UUID? = UUID()
    }

    // MARK: Snapshot

    @Test func theSnapshotReadsTheChatsAgentsSchedulesAndPermissionsStores() {
        let host = IntelLessonHost(
            sources: sources(chats: 4, agents: 2, schedules: 3, permissions: [.calendar]),
            navigation: navigation(Log()))
        let snapshot = host.snapshot()
        #expect(snapshot.count(.chats) == 4)
        #expect(snapshot.count(.customAgents) == 2)
        #expect(snapshot.count(.automations) == 3)
        #expect(snapshot.grantedPermissions == [.calendar])
        #expect(snapshot.model == nil, "no chat window, no model")
        #expect(snapshot.surface == .chat)
    }

    @Test func theSnapshotReadsTheFocusedChatsComposerAndModelPicker() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.pickerItems = [
                self.item("foundation", .foundation),
                self.item("local-1b", .local, size: "1B"),
                self.item("local-7b", .local, size: "7B"),
                self.item("cloud-model", .remote(providerName: "Osaurus Cloud", providerId: Self.routerId)),
            ]
            session.selectedModel = "local-1b"
            session.input = "hello there"
            let host = IntelLessonHost(sources: self.sources(session: session), navigation: self.navigation(Log()))

            let snapshot = host.snapshot()
            #expect(snapshot.fields[.chatInput] == "hello there")
            #expect(snapshot.model?.id == "local-1b")
            #expect(snapshot.model?.kinds.isSuperset(of: [.local, .smallLocal]) == true)
            #expect(snapshot.count(.localModels) == 2)

            session.selectedModel = "cloud-model"
            let cloud = host.snapshot().model?.kinds ?? []
            #expect(cloud.contains(.remote) && cloud.contains(.osaurusCloud))
            session.selectedModel = nil
            #expect(host.snapshot().model == nil)
        }
    }

    @Test func theSurfaceFollowsTheSettingsTabOnlyWhileSettingsIsInFront() {
        #expect(IntelLessonHost.surface(for: nil) == .chat)
        #expect(IntelLessonHost.surface(for: .agents) == .agents)
        #expect(IntelLessonHost.surface(for: .providers) == .models)
        #expect(IntelLessonHost.surface(for: .modelDefaults) == .models)
        #expect(IntelLessonHost.surface(for: .automations) == .schedules)
        #expect(IntelLessonHost.surface(for: .themes) == .settings)
        let host = IntelLessonHost(sources: sources(tab: .automations), navigation: navigation(Log()))
        #expect(host.snapshot().surface == .schedules)
    }

    @Test func theSnapshotCarriesTheEffortTheComposerWouldSend() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            let model = "raptor-test-model"
            session.pickerItems = [self.item(model, .local, size: "7B")]
            session.selectedModel = model
            let host = IntelLessonHost(sources: self.sources(session: session), navigation: self.navigation(Log()))
            // An unknown model has no Effort control, which the host reads
            // from the same registry the picker does.
            let expected = LessonModelReading.effortKinds(
                levels: IntelLessonHost.effortLevels(model: model),
                hasThinking: ModelProfileRegistry.profile(for: model)?.thinkingOption != nil,
                effort: ModelProfileRegistry.effectiveReasoningEffort(for: model, values: [:]))
            #expect(host.snapshot().model?.kinds.isSuperset(of: expected) == true)

            let harness = IntelLessonHostSources(
                activeSession: { session }, chatCount: { 0 }, customAgentCount: { 0 }, scheduleCount: { 0 },
                grantedPermissions: { [] }, managementTab: { nil }, harnessActive: { _ in true })
            let kinds = IntelLessonHost(sources: harness, navigation: self.navigation(Log())).snapshot().model?.kinds
            #expect(kinds?.contains(.noEffort) == false, "a harness owns reasoning; nothing is claimed")
            #expect(kinds?.contains(.effortLevels) == false)
        }
    }

    @Test func liveSourcesReadTheRealStores() async throws {
        try await ChatHistoryTestStorage.run {
            let live = IntelLessonHostSources.live
            #expect(live.chatCount() == ChatSessionsManager.shared.sessions.count)
            #expect(live.customAgentCount() == AgentManager.shared.agents.filter { !$0.isBuiltIn }.count)
            #expect(live.scheduleCount() == EventManager.shared.events.count)
            #expect(live.managementTab() == nil, "no Settings window is key under test")
        }
    }

    // MARK: Destinations

    @Test func destinationsOpenTheRightChatAndSettingsPages() {
        let log = Log()
        let host = IntelLessonHost(sources: sources(), navigation: navigation(log))
        host.go(.chat)
        host.go(.newChat)
        host.go(.agents)
        host.go(.models)
        host.go(.automations)
        host.focusMainWindow()
        #expect(
            log.events == [
                "chat", "newChat", "settings:agents", "settings:providers", "settings:automations", "chat",
            ])
        for destination in LessonDestination.allCases {
            let tab = IntelLessonHost.managementTab(for: destination)
            #expect((tab == nil) == (destination == .chat || destination == .newChat), "\(destination)")
            if let tab { #expect(tab.isAvailableOnIntel, "\(destination) must open a tab Intel has") }
        }
    }

    @Test func showMeBringsSettingsForwardForATargetThereElseTheChatWindow() {
        let log = Log()
        let host = IntelLessonHost(sources: sources(), navigation: navigation(log))
        host.focusMainWindow()
        host.highlight("lessons.composer")
        host.focusMainWindow()
        host.highlight("lessons.createSchedule")
        host.focusMainWindow()
        host.highlight(nil)
        #expect(log.events == ["chat", "chat", "settings:automations"])
        for (anchor, raw) in LessonAnchors.settingsTab {
            #expect(LessonAnchors.lessonOnly.contains(anchor))
            #expect(ManagementTab(rawValue: raw)?.isAvailableOnIntel == true)
        }
    }

    @Test func showingTheModelPickerPostsToTheChatWindow() {
        let log = Log()
        let host = IntelLessonHost(sources: sources(), navigation: navigation(log))
        var received: [UUID] = []
        let token = NotificationCenter.default.addObserver(
            forName: .lessonOpenModelPicker, object: log.windowId, queue: nil
        ) { note in
            if let id = note.object as? UUID { received.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        host.openModelPicker()
        #expect(received == [log.windowId!])
        log.windowId = nil
        host.openModelPicker()
        #expect(received.count == 1, "no chat window, nothing to open")
    }

    // MARK: Fields and models

    @Test func offeringTextFillsOnlyAnEmptyComposer_andNeverSends() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            let host = IntelLessonHost(sources: self.sources(session: session), navigation: self.navigation(Log()))
            #expect(host.offerText("What can you help with?", in: .chatInput))
            #expect(session.input == "What can you help with?")
            #expect(session.turns.isEmpty, "offering never sends")
            #expect(!host.offerText("something else", in: .chatInput), "a filled box is never replaced")
            #expect(session.input == "What can you help with?")
        }
    }

    @Test func choosingAModelPicksFromTheSessionsOwnPickerItems() async throws {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.pickerItems = [
                self.item("local-1b", .local, size: "1B"),
                self.item("local-7b", .local, size: "7B"),
                self.item("cloud-model", .remote(providerName: "Osaurus Cloud", providerId: Self.routerId)),
            ]
            let host = IntelLessonHost(sources: self.sources(session: session), navigation: self.navigation(Log()))
            #expect(host.modelName(.largestLocal) == "local-7b")
            #expect(host.modelName(.osaurusCloud) == "cloud-model")
            #expect(host.selectModel(.largestLocal))
            #expect(session.selectedModel == "local-7b")
            let none = IntelLessonHost(sources: self.sources(), navigation: self.navigation(Log()))
            #expect(none.modelName(.largestLocal) == nil)
            #expect(!none.selectModel(.largestLocal))
        }
    }

    // MARK: Window

    @Test func windowCallsGoToThePresenter_andDoNothingWithoutOne() {
        final class Presenter: LessonWindowPresenting {
            var presented: [Bool] = []
            var closed = 0
            var revealed = 0
            var isInFront = true
            func present(activate: Bool) { presented.append(activate) }
            func close() { closed += 1 }
            func revealHighlight() { revealed += 1 }
        }
        let host = IntelLessonHost(sources: sources(), navigation: navigation(Log()))
        host.presentWindow(activate: true)
        #expect(!host.isWindowInFront)
        let presenter = Presenter()
        host.windowPresenter = presenter
        host.presentWindow(activate: false)
        host.closeWindow()
        #expect(presenter.presented == [false] && presenter.closed == 1)
        #expect(host.isWindowInFront)
    }
}
