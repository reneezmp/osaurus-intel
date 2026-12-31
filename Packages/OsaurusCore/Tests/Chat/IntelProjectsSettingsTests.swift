//
//  IntelProjectsSettingsTests.swift
//  OsaurusCoreTests
//
//  Settings → Projects (docs/PROJECTS_SETTINGS_INTEL.md): where the tab sits,
//  how search reaches it, list order and counts, field drafts, and what
//  deleting a project does.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel projects settings")
struct IntelProjectsSettingsTests {
    @Test("the tab sits with Knowledge and Memory and resolves from a link")
    func tabRegistration() {
        let tabs = ManagementSection.capabilities.tabs
        #expect(tabs == [.search, .knowledge, .projects, .memory, .tools, .skills, .commands, .plugins])
        #expect(ManagementTab.resolved(from: "projects") == .projects)
        #expect(ManagementTab.projects.label == L("Projects"))
        #expect(ManagementTab.projects.isAvailableOnIntel)
    }

    @Test("search finds the page and its fields")
    func searchEntries() {
        #expect(SettingsSearchIndex.search("manage projects").first?.id == "projects.overview")
        #expect(SettingsSearchIndex.search("rename project").first?.id == "projects.name")
        #expect(SettingsSearchIndex.search("delete project").contains { $0.id == "projects.delete" })
        #expect(SettingsSearchIndex.tabLevelEntryIDs.contains("projects.overview"))
    }

    @Test("projects list in Finder order and count unarchived chats")
    func listing() {
        let projects = ["Project 10", "alpha", "Project 2"].map { Project(name: $0) }
        #expect(ProjectListing.sorted(projects).map(\.name) == ["alpha", "Project 2", "Project 10"])

        let id = projects[0].id
        var archived = ChatSessionData(title: "old", agentId: Agent.defaultId, projectId: id)
        archived.archived = true
        let sessions = [
            ChatSessionData(title: "a", agentId: Agent.defaultId, projectId: id),
            archived,
            ChatSessionData(title: "loose", agentId: Agent.defaultId),
        ]
        #expect(ProjectListing.activeChatCount(of: id, in: sessions) == 1)
        // Deleting detaches archived chats too, so the dialog counts them.
        #expect(ProjectDeletionFacts(project: projects[0], sessions: sessions).chatCount == 2)
    }

    @Test("the delete dialog says what happens to chats, files and memory")
    func deletionMessage() {
        let project = Project(name: "Meetings")
        let empty = ProjectDeletionFacts(project: project, sessions: [])
        #expect(empty.chatsSentence == L("It has no chats."))
        #expect(empty.message.contains("Meetings"))
        #expect(
            empty.message.contains(
                L("No folders or files on your Mac are deleted, and knowledge collections stay.")))
        #expect(
            empty.message.contains(
                L("What its chats learned stays in Settings → Memory → Agents until you remove it there.")))

        let one = ProjectDeletionFacts(
            project: project,
            sessions: [ChatSessionData(title: "a", agentId: Agent.defaultId, projectId: project.id)])
        #expect(one.chatsSentence == L("Its chat is kept and moves out of the project."))
    }

    @Test("an untouched draft follows the stored value and never writes")
    func untouchedDraft() {
        var draft = ProjectTextDraft("old")
        #expect(draft.valueToSave == nil)
        draft.storedChanged(to: "changed elsewhere")
        #expect(draft.text == "changed elsewhere")
        #expect(draft.valueToSave == nil)
    }

    @Test("typed text wins, and our own save keeps the trailing space")
    func editedDraft() {
        var draft = ProjectTextDraft("old")
        draft.text = "typing "
        #expect(draft.valueToSave == "typing")
        draft.storedChanged(to: "changed elsewhere")
        #expect(draft.text == "typing ")
        #expect(draft.valueToSave == "typing")

        draft.storedChanged(to: "typing")
        #expect(draft.text == "typing ")
        #expect(draft.valueToSave == nil)
    }

    @Test("the built-in agent is not offered as a project default")
    func agentOptions() {
        let custom = Agent(name: "Planner")
        #expect(ProjectAgentOptions.agents([Agent.default, custom]).map(\.id) == [custom.id])
    }

    @Test("deleting keeps the chat, the working folder and its files")
    @MainActor
    func deletingKeepsChatsAndFiles() async throws {
        try await StoragePathsTestLock.shared.run { @MainActor in
            let fm = FileManager.default
            let folder = fm.temporaryDirectory.appendingPathComponent(
                "osaurus-project-delete-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: folder) }
            let file = folder.appendingPathComponent("keep.txt")
            try Data("keep".utf8).write(to: file)

            var project = ProjectManager.shared.create(name: "Doomed \(UUID().uuidString)")
            project.folderPath = folder.path
            ProjectManager.shared.update(project)
            let chat = ChatSessionData(
                title: "kept", agentId: Agent.defaultId, folderPath: folder.path, projectId: project.id)
            ChatSessionsManager.shared.save(chat)
            defer { ChatSessionsManager.shared.delete(id: chat.id) }

            ChatWindowManager.shared.deleteProject(id: project.id)
            // The record is removed on the next main-actor turn.
            for _ in 0..<100 where ProjectManager.shared.project(for: project.id) != nil {
                try await Task.sleep(nanoseconds: 10_000_000)
            }

            #expect(ProjectManager.shared.project(for: project.id) == nil)
            let kept = ChatSessionsManager.shared.sessions[chat.id]
            #expect(kept != nil)
            #expect(kept?.projectId == nil)
            #expect(kept?.folderPath == folder.path)
            #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
        }
    }
}
