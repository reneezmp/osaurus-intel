//
//  ChatSessionImportCoordinator.swift
//  osaurus
//
//  Glue: NSOpenPanel UX, off-main parsing (`ChatImportReader`), the review
//  sheet (`ChatImportReviewSheet`), and saving the ticked chats
//  (`ChatImportApplier`) via ChatSessionsManager. Nothing is written before
//  the user confirms the review. Mirror image of
//  ChatSessionExportCoordinator.
//
//  Intel port of upstream 311f327c + 48c6d197. `persist` rebuilds each
//  imported session with the caller's target agent rather than mutating
//  `session.agentId` in place: the Intel `ChatSessionData.agentId` is a
//  non-optional `let` (upstream's is a mutable optional `var`). The open
//  panel uses `runModal()` (synchronous) rather than upstream's async
//  `beginModal()`, which is macOS 14+ — this fork targets Ventura.
//

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Live status line for the import progress alert. Large exports (a
/// multi-GB ChatGPT dump) parse for a long time; without visible
/// progress the app looks frozen even though the work is off-main.
@MainActor
private final class ImportProgressState: ObservableObject {
    @Published var message: String

    init(message: String) {
        self.message = message
    }
}

/// Themed-alert custom content: an indeterminate spinner next to the
/// current parsing status. No buttons — the import isn't cancellable
/// once parsing starts.
private struct ImportProgressContent: View {
    @ObservedObject var state: ImportProgressState
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)

            Text(state.message)
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.top, 2)
        .frame(width: 300)
    }
}

extension Notification.Name {
    /// Posted after an import saves sessions, so every open chat window
    /// refreshes its sidebar list (windows don't observe
    /// `ChatSessionsManager.sessions` directly).
    static let chatSessionsImported = Notification.Name("chatSessionsImported")
}

/// Transient "you just imported these" sidebar state: rows glow briefly
/// so the user can spot where the conversations landed in the list —
/// imported sessions keep their original timestamps, so they sort into
/// arbitrary positions rather than the top.
@MainActor
final class ChatSessionImportHighlight: ObservableObject {
    static let shared = ChatSessionImportHighlight()

    @Published private(set) var sessionIds: Set<UUID> = []
    private var clearTask: Task<Void, Never>?
    private init() {}

    func flash(_ ids: Set<UUID>, duration: TimeInterval = 2) {
        clearTask?.cancel()
        sessionIds = ids
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.sessionIds = []
        }
    }
}

@MainActor
enum ChatSessionImportCoordinator {

    struct ImportSummary {
        var importedSessions: [ChatSessionData] = []
        /// Duplicates the user ticked, saved as copies.
        var copies: Int = 0
        /// Chats left out in the review (unticked), duplicates included.
        var leftOut: Int = 0
        var imported: Int { importedSessions.count }
    }

    /// Presents the open panel, parses the chosen export files and saves
    /// each conversation as an `.imported` session for `agentId`.
    /// Conversations whose `externalSessionKey` already exists are
    /// skipped so re-importing the same export is idempotent.
    ///
    /// `onOpen` fires when the import produced exactly one conversation:
    /// the caller (the sidebar) loads it into the window so the user
    /// isn't left hunting the list for what they just imported.
    static func run(
        agentId: UUID?,
        scope: ThemedAlertScope = .unspecified,
        onOpen: ((ChatSessionData) -> Void)? = nil
    ) {
        let panel = NSOpenPanel()
        // Folders too: 1.x's "Export Plaintext Backup" is a folder of
        // one conversation.json per chat.
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        // PDF is selectable only so it can be refused with what to do instead.
        panel.allowedContentTypes =
            [.json, .zip, .folder, .pdf] + ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        panel.title = L("Import Conversations")
        panel.message = L(
            "Choose an export from ChatGPT, Claude, Grok, Gemini, or Open WebUI (.zip or .json), an Osaurus chat export (Markdown or Zip) or plaintext backup (folder or .zip), or an Osaurus import JSON file."
        )

        // `beginModal()`'s async form is macOS 14+; `runModal()` is the
        // macOS 13 (Ventura)-compatible synchronous equivalent used
        // throughout this fork (see e.g. `ChatSessionExportCoordinator`).
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls

        Task { @MainActor in
            let progress = ImportProgressState(message: L("Reading files…"))
            let progressAlertId = UUID()
            ThemedAlertCenter.shared.present(
                ThemedAlertRequest(
                    id: progressAlertId,
                    title: "Reading Conversations",
                    message: nil,
                    buttons: [],
                    customContent: AnyView(ImportProgressContent(state: progress)),
                    onDismiss: {}
                ),
                scope: scope
            )
            let onProgress: @Sendable (String) -> Void = { message in
                Task { @MainActor in progress.message = message }
            }

            // Parsing large exports (ChatGPT dumps run to hundreds of MB)
            // must not block the main thread. Nothing is written here: the
            // review sheet decides what is saved.
            var read: ChatImportReadResult =
                await Task.detached(priority: .userInitiated) {
                    ChatImportReader.read(urls: urls, onProgress: onProgress)
                }.value

            ThemedAlertCenter.shared.dismiss(scope: scope, id: progressAlertId)

            // Nothing readable: explain why instead of an empty review.
            if read.candidates.isEmpty {
                presentNothingToImport(read, scope: scope)
                return
            }

            let existing = ChatImportExistingIndex(
                sessions: Array(ChatSessionsManager.shared.sessions.values))
            read.candidates = ChatImportPlanner.classify(read.candidates, existing: existing)
            presentReview(read, agentId: agentId, scope: scope, onOpen: onOpen)
        }
    }

    /// Shows the review sheet; the import itself runs from its button.
    private static func presentReview(
        _ read: ChatImportReadResult,
        agentId: UUID?,
        scope: ThemedAlertScope,
        onOpen: ((ChatSessionData) -> Void)?
    ) {
        let requestId = UUID()
        let model = ChatImportReviewModel(read: read)
        let dismiss = { ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId) }
        let sheet = ChatImportReviewSheet(
            model: model,
            onCancel: { dismiss() },
            onImport: {
                let selected = model.selectedCandidates
                let leftOut = model.candidates.count - selected.count
                dismiss()
                finish(selected, leftOut: leftOut, read: read, agentId: agentId, onOpen: onOpen, scope: scope)
            }
        )
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Review Import",
                message: nil,
                buttons: [],
                showsCloseButton: true,
                customContent: AnyView(sheet),
                width: 560,
                onDismiss: { dismiss() }
            ),
            scope: scope
        )
    }

    private static func finish(
        _ selected: [ChatImportCandidate],
        leftOut: Int,
        read: ChatImportReadResult,
        agentId: UUID?,
        onOpen: ((ChatSessionData) -> Void)?,
        scope: ThemedAlertScope
    ) {
        guard !selected.isEmpty else { return }
        var summary = ImportSummary()
        do {
            let outcome = try ChatImportApplier.apply(
                selected,
                agentId: agentId,
                existingIds: Set(ChatSessionsManager.shared.sessions.keys),
                save: { ChatSessionsManager.shared.save($0) }
            )
            summary.importedSessions = outcome.saved
            summary.copies = outcome.copies
            summary.leftOut = leftOut
        } catch {
            presentError(error, scope: scope)
            return
        }
        NotificationCenter.default.post(name: .chatSessionsImported, object: nil)
        presentSummary(summary)
        if summary.importedSessions.count == 1, let only = summary.importedSessions.first {
            onOpen?(only)
        }
        let ids = Set(summary.importedSessions.map(\.id))
        // Deferred one main-actor turn: the notification's sidebar refresh
        // is itself a queued task, and the flash's scroll-to-row needs the
        // new rows in the list.
        Task { @MainActor in
            ChatSessionImportHighlight.shared.flash(ids)
        }
    }

    private static func presentNothingToImport(_ read: ChatImportReadResult, scope: ThemedAlertScope) {
        var lines: [String] = []
        if let error = read.firstError {
            lines.append((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        } else {
            lines.append(L("No importable conversations were found."))
        }
        for skipped in read.skipped.prefix(10) {
            lines.append("• \(skipped.name ?? skipped.file): \(skipped.reason)")
        }
        if read.skipped.count > 10 { lines.append(L("…and \(read.skipped.count - 10) more skipped.")) }
        presentError(
            ChatImportMessage(text: lines.joined(separator: "\n")), scope: scope)
    }

    private struct ChatImportMessage: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    /// Kept pure for regression coverage: a Claude index is informational
    /// alongside successful batches, but actionable when selected alone.
    nonisolated static func shouldReportClaudeExportIndexes(importedConversationCount: Int) -> Bool {
        importedConversationCount == 0
    }

    // MARK: - Feedback

    private static func presentSummary(_ summary: ImportSummary) {
        var parts = [
            summary.imported == 1
                ? L("1 conversation imported")
                : L("\(summary.imported) conversations imported")
        ]
        if summary.copies > 0 {
            parts.append(
                summary.copies == 1 ? L("1 imported as a copy") : L("\(summary.copies) imported as copies"))
        }
        if summary.leftOut > 0 {
            parts.append(L("\(summary.leftOut) left out"))
        }
        ToastManager.shared.success(L("Import complete"), message: parts.joined(separator: " · "))
    }

    private static func presentError(_ error: Error, scope: ThemedAlertScope) {
        let requestId = UUID()
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: requestId,
                title: "Import failed",
                message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                buttons: [.primary(L("OK")) {}],
                onDismiss: {
                    ThemedAlertCenter.shared.dismiss(scope: scope, id: requestId)
                }
            ),
            scope: scope
        )
    }
}
