//
//  ChatImportReviewSheet.swift
//  osaurus
//
//  The review step of chat import (`W-chat-import`), shown as themed-alert
//  custom content after the picked files were read and before anything is
//  saved: counts, one row per chat (title, dates, size, new or duplicate),
//  a checkbox per chat, and the warnings for anything skipped or unreadable.
//  Intel-only; Ventura-safe controls (`ThemedCheckboxToggleStyle`).
//

import SwiftUI

@MainActor
final class ChatImportReviewModel: ObservableObject {
    let candidates: [ChatImportCandidate]
    let skipped: [ChatImportSkipped]
    let failedFiles: [(name: String, reason: String)]
    let unreadableCount: Int
    let truncatedAt: Int?
    /// Review-row ids that will be imported. New chats start ticked;
    /// duplicates start unticked.
    @Published var selection: Set<UUID>

    init(read: ChatImportReadResult) {
        candidates = read.candidates
        skipped = read.skipped
        failedFiles = read.failedFiles
        unreadableCount = read.unreadableCount
        truncatedAt = read.truncatedAt
        selection = Set(read.candidates.filter { !$0.isDuplicate }.map(\.id))
    }

    var newCount: Int { candidates.filter { !$0.isDuplicate }.count }
    var duplicateCount: Int { candidates.count - newCount }
    var selectedCandidates: [ChatImportCandidate] { candidates.filter { selection.contains($0.id) } }

    func setAll(_ ids: Set<UUID>) { selection = ids }

    func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { self.selection.contains(id) },
            set: { on in
                if on { self.selection.insert(id) } else { self.selection.remove(id) }
            })
    }

    /// Warning lines for the sheet, localized. Pure of the view.
    var warningLines: [String] {
        var lines: [String] = []
        if !skipped.isEmpty {
            lines.append(
                skipped.count == 1
                    ? L("1 chat was skipped and won't be imported:")
                    : L("\(skipped.count) chats were skipped and won't be imported:"))
            for item in skipped.prefix(8) {
                lines.append("• \(item.name ?? item.file): \(item.reason)")
            }
            if skipped.count > 8 { lines.append(L("…and \(skipped.count - 8) more.")) }
        }
        if unreadableCount > 0 {
            lines.append(
                unreadableCount == 1
                    ? L("1 conversation in the files couldn't be read.")
                    : L("\(unreadableCount) conversations in the files couldn't be read."))
        }
        for failure in failedFiles {
            lines.append(L("\(failure.name) couldn't be imported: \(failure.reason)"))
        }
        if let limit = truncatedAt {
            lines.append(L("Only the first \(limit) chats are shown. Import the rest in a second pass."))
        }
        return lines
    }
}

struct ChatImportReviewSheet: View {
    @ObservedObject var model: ChatImportReviewModel
    let onCancel: () -> Void
    let onImport: () -> Void

    @Environment(\.theme) private var theme

    private let contentWidth: CGFloat = 520

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(summaryLine)
                .font(.system(size: 13))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text("Nothing has been saved yet. Untick any chat you don't want.", bundle: .module)
                .font(.system(size: 12))
                .foregroundColor(theme.tertiaryText)

            HStack(spacing: 14) {
                Button {
                    model.setAll(Set(model.candidates.filter { !$0.isDuplicate }.map(\.id)))
                } label: {
                    Text("Select new", bundle: .module)
                }
                Button {
                    model.setAll([])
                } label: {
                    Text("Select none", bundle: .module)
                }
                Spacer()
            }
            .buttonStyle(PlainButtonStyle())
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(theme.accentColor)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(model.candidates) { candidate in
                        row(candidate)
                    }
                }
            }
            .frame(height: 280)

            if !model.warningLines.isEmpty { warnings }

            HStack {
                Spacer()
                Button(action: onCancel) {
                    Text("Cancel", bundle: .module)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.cancelAction)

                Button(action: onImport) {
                    Text(importTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.action.primary.default.foreground)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.action.primary.default.background.opacity(model.selection.isEmpty ? 0.35 : 1))
                        )
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(model.selection.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: contentWidth)
    }

    private var summaryLine: String {
        var parts = [
            model.candidates.count == 1
                ? L("1 chat found")
                : L("\(model.candidates.count) chats found"),
            L("\(model.newCount) new"),
        ]
        if model.duplicateCount > 0 {
            parts.append(L("\(model.duplicateCount) already in your history"))
        }
        return parts.joined(separator: " · ")
    }

    private var importTitle: String {
        model.selection.count == 1
            ? L("Import 1 chat")
            : L("Import \(model.selection.count) chats")
    }

    private func row(_ candidate: ChatImportCandidate) -> some View {
        let ticked = model.selection.contains(candidate.id)
        return HStack(alignment: .top, spacing: 10) {
            Toggle(isOn: model.binding(for: candidate.id)) { EmptyView() }
                .toggleStyle(ThemedCheckboxToggleStyle())
                .labelsHidden()
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(candidate.session.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    badge(candidate)
                }
                Text(detailLine(candidate))
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if candidate.isDuplicate && ticked {
                    Text("Will be imported as a copy", bundle: .module)
                        .font(.system(size: 11))
                        .foregroundColor(theme.warningColor)
                }
                ForEach(candidate.notes, id: \.self) { note in
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundColor(theme.warningColor)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.tertiaryBackground.opacity(0.4))
        )
    }

    @ViewBuilder
    private func badge(_ candidate: ChatImportCandidate) -> some View {
        switch candidate.status {
        case .new:
            EmptyView()
        case .duplicateOfExisting:
            Text("Already imported", bundle: .module)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(theme.warningColor)
        case .duplicateInBatch:
            Text("Repeated in these files", bundle: .module)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(theme.warningColor)
        }
    }

    private func detailLine(_ candidate: ChatImportCandidate) -> String {
        let date = candidate.session.updatedAt.formatted(date: .abbreviated, time: .omitted)
        var parts = [
            candidate.formatName, date,
            candidate.messageCount == 1
                ? L("1 message")
                : L("\(candidate.messageCount) messages"),
        ]
        if candidate.attachmentCount > 0 {
            parts.append(
                candidate.attachmentCount == 1
                    ? L("1 attachment")
                    : L("\(candidate.attachmentCount) attachments"))
        }
        return parts.joined(separator: " · ")
    }

    private var warnings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(model.warningLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11))
                        .foregroundColor(theme.warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(8)
        }
        .frame(maxHeight: 110)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.warningColor.opacity(0.1))
        )
    }
}
