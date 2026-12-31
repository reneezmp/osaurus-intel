//
//  ProjectEditing.swift
//  osaurus
//
//  The non-visual rules of editing projects, shared by Settings → Projects
//  and the chat window's project rail.
//

import Foundation

/// A text field's draft of a stored project value (name, instructions).
///
/// The same project can be open in Settings and in a chat window at once, so
/// a field only writes what was typed into it: an untouched draft follows the
/// stored value and never writes an older copy back over a newer one.
struct ProjectTextDraft: Equatable {
    var text: String
    /// The stored value the draft was last brought in step with.
    private var stored: String

    init(_ stored: String = "") {
        self.text = stored
        self.stored = stored
    }

    var isEdited: Bool { Self.trimmed(text) != Self.trimmed(stored) }

    /// What to write now, or nil when nothing was typed.
    var valueToSave: String? { isEdited ? Self.trimmed(text) : nil }

    /// The stored value changed (our own save, or an edit made elsewhere).
    /// Text being typed wins; otherwise the field takes the new value.
    mutating func storedChanged(to value: String) {
        // Keep the caret's trailing space or newline when only that differs.
        if !isEdited, Self.trimmed(value) != Self.trimmed(text) { text = value }
        stored = value
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Order and counts for the projects list.
enum ProjectListing {
    /// By name, the way Finder sorts ("Project 2" before "Project 10").
    static func sorted(_ projects: [Project]) -> [Project] {
        projects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Chats of a project that are not archived.
    static func activeChatCount(of projectId: UUID, in sessions: [ChatSessionData]) -> Int {
        sessions.filter { $0.projectId == projectId && !$0.archived }.count
    }
}

/// What deleting a project does, in the words of the confirmation dialog.
/// Matches `ChatSessionsManager.deleteProject(id:)`: member chats (archived
/// ones too) are detached, the project's record is removed, and nothing else
/// is touched — not the working folder, the knowledge collections or the
/// shared memory.
struct ProjectDeletionFacts: Equatable {
    let name: String
    let chatCount: Int

    init(project: Project, sessions: [ChatSessionData]) {
        name = project.name
        chatCount = sessions.filter { $0.projectId == project.id }.count
    }

    var chatsSentence: String {
        switch chatCount {
        case 0: return L("It has no chats.")
        case 1: return L("Its chat is kept and moves out of the project.")
        default: return L("Its \(chatCount) chats are kept and move out of the project.")
        }
    }

    var message: String {
        [
            L("\"\(name)\" and its instructions will be deleted."),
            chatsSentence,
            L("No folders or files on your Mac are deleted, and knowledge collections stay."),
            L("What its chats learned stays in Settings → Memory → Agents until you remove it there."),
        ].joined(separator: " ")
    }
}

/// The agents offered as a project's default: all but the built-in Osaurus
/// setup agent, which exists to configure the app.
enum ProjectAgentOptions {
    static func agents(_ all: [Agent]) -> [Agent] {
        all.filter { $0.id != Agent.defaultId }
    }
}
