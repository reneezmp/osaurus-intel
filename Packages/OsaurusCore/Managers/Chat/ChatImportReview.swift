//
//  ChatImportReview.swift
//  osaurus
//
//  Chat import with a review step (`W-chat-import`). Reading a file never
//  writes anything: `ChatImportReader` turns the chosen files into
//  `ChatImportCandidate`s (plus skipped / failed warnings), the review sheet
//  shows them with new-vs-duplicate status, and only the ticked ones reach
//  `ChatImportApplier`, which adds new sessions and never overwrites or
//  deletes an existing one.
//
//  Intel-only design: upstream's `ChatImport/*` is the agent-configuration
//  importer (`osaurus_import`: MCP servers, skills), not a chat importer, and
//  upstream's chat import (`ChatSessionImporter`) writes immediately. This
//  layer sits between the existing parsers and `ChatSessionsManager`.
//
//  Imported text is DATA. It is stored as chat turns and nothing else: no
//  tool calls, tool results, approvals or folder paths are carried over, and
//  imported `system` turns are dropped (a system message sent to a model on
//  the next reply would be an instruction channel controlled by the file).
//
//  Also reads 1.x's "Export Plaintext Backup" shape: a folder or zip with one
//  `conversation.json` per chat and an `attachments/` folder. No sample file
//  has been seen, so the reader is strict about structure (a chat needs a
//  `turns` or `messages` array and a user message) and tolerant about
//  everything else (unknown fields ignored, malformed chats listed as
//  skipped, never a crash).
//

import CryptoKit
import Foundation

// MARK: - Limits

enum ChatImportLimits {
    /// One picked file (ChatGPT dumps run to several GB; read memory-mapped).
    static let maxFileBytes: Int64 = 4 << 30
    /// Conversations kept per import run; the rest are reported, not read.
    static let maxConversations = 50_000
    /// Backup folders: chats found, and how deep below the picked folder.
    static let maxBackupChats = 20_000
    static let maxFolderDepth = 6
    /// One `conversation.json`.
    static let maxConversationBytes = 64 << 20
    /// One attachment file, and all attachments of one chat.
    static let maxAttachmentBytes = 50 << 20
    static let maxAttachmentBytesPerChat = 200 << 20
    /// Everything saved by one Import click (encoded size).
    static let maxApplyBytes = 2 << 30
}

// MARK: - Models

struct ChatImportCandidate: Identifiable, @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case new
        /// Already in Osaurus (same export id, or the same title and opening).
        case duplicateOfExisting
        /// A second copy inside the files picked now.
        case duplicateInBatch
    }

    /// Review-row id; equals `session.id` until the applier gives the saved
    /// session its own id.
    let id: UUID
    var session: ChatSessionData
    let formatName: String
    let sourceFile: String
    var status: Status = .new
    /// Attachments carried over / left out (missing, too big, unreadable).
    var attachmentCount: Int = 0
    var droppedAttachments: Int = 0
    var droppedSystemMessages: Int = 0

    var isDuplicate: Bool { status != .new }
    var messageCount: Int { session.turns.count }

    /// Short per-chat notes for the review row.
    var notes: [String] {
        var out: [String] = []
        if droppedAttachments > 0 {
            out.append(
                droppedAttachments == 1
                    ? L("1 attachment couldn't be imported")
                    : L("\(droppedAttachments) attachments couldn't be imported"))
        }
        if droppedSystemMessages > 0 {
            out.append(
                droppedSystemMessages == 1
                    ? L("1 system message left out")
                    : L("\(droppedSystemMessages) system messages left out"))
        }
        return out
    }
}

struct ChatImportSkipped: Sendable {
    let file: String
    /// Chat title or folder name when known.
    let name: String?
    let reason: String
}

struct ChatImportReadResult: @unchecked Sendable {
    var candidates: [ChatImportCandidate] = []
    /// Chats the file contained but that could not be read.
    var skipped: [ChatImportSkipped] = []
    /// Conversations the format parsers counted as unreadable without detail.
    var unreadableCount = 0
    /// Files that failed wholesale: (file name, reason).
    var failedFiles: [(name: String, reason: String)] = []
    var truncatedAt: Int?
    var firstError: Error?

    var hasWarnings: Bool {
        !skipped.isEmpty || unreadableCount > 0 || !failedFiles.isEmpty || truncatedAt != nil
    }
}

/// What Osaurus already holds, for duplicate detection.
struct ChatImportExistingIndex: Sendable {
    var keys: Set<String> = []
    var ids: Set<UUID> = []
    var fingerprints: Set<String> = []

    init(keys: Set<String> = [], ids: Set<UUID> = [], fingerprints: Set<String> = []) {
        self.keys = keys
        self.ids = ids
        self.fingerprints = fingerprints
    }

    init(sessions: [ChatSessionData]) {
        for session in sessions {
            ids.insert(session.id)
            if let key = session.externalSessionKey { keys.insert(key) }
            if session.source == .imported {
                fingerprints.insert(ChatImportPlanner.fingerprint(of: session))
            }
        }
    }
}

// MARK: - Planner (duplicates, sanitising)

enum ChatImportPlanner {

    /// Title + turn count + the opening user message. Used only for chats
    /// without an export id; never includes dates (a file without dates gets
    /// "now", which would differ on every read).
    static func fingerprint(of session: ChatSessionData) -> String {
        let opening = session.turns.first(where: { $0.role == .user })?.content ?? ""
        let text = "\(session.title)\u{1F}\(session.turns.count)\u{1F}\(opening.prefix(500))"
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Marks duplicates. A chat is a duplicate of an existing one when its
    /// export key matches (or, with no key, its fingerprint matches an
    /// imported chat), and of an earlier candidate when the key repeats in
    /// this batch. Pure: touches nothing.
    static func classify(
        _ candidates: [ChatImportCandidate],
        existing: ChatImportExistingIndex
    ) -> [ChatImportCandidate] {
        var seenKeys = Set<String>()
        var seenFingerprints = Set<String>()
        return candidates.map { original in
            var candidate = original
            let key = candidate.session.externalSessionKey
            let print = fingerprint(of: candidate.session)
            if let key {
                if existing.keys.contains(key) {
                    candidate.status = .duplicateOfExisting
                } else if seenKeys.contains(key) {
                    candidate.status = .duplicateInBatch
                }
                seenKeys.insert(key)
            } else {
                if existing.fingerprints.contains(print) {
                    candidate.status = .duplicateOfExisting
                } else if seenFingerprints.contains(print) {
                    candidate.status = .duplicateInBatch
                }
                seenFingerprints.insert(print)
            }
            return candidate
        }
    }

    /// Drops imported `system` turns (see the file header) and counts them.
    /// Also guarantees nothing but plain turns survives: no tool calls or
    /// results, whatever a parser produced.
    static func sanitize(_ candidate: ChatImportCandidate) -> ChatImportCandidate {
        var candidate = candidate
        var kept: [ChatTurnData] = []
        var dropped = 0
        for var turn in candidate.session.turns {
            if turn.role == .system || turn.role == .tool {
                dropped += turn.role == .system ? 1 : 0
                continue
            }
            turn.toolCalls = nil
            turn.toolCallId = nil
            turn.toolResults = [:]
            kept.append(turn)
        }
        candidate.droppedSystemMessages += dropped
        candidate.session.turns = kept
        return candidate
    }
}

// MARK: - Reader

enum ChatImportReader {

    /// Reads and parses every picked file or folder. Writes nothing. A bad
    /// file is recorded and skipped so it can't discard the good ones.
    /// Blocking: call from a background task.
    static func read(
        urls: [URL],
        onProgress: (@Sendable (String) -> Void)? = nil
    ) -> ChatImportReadResult {
        var result = ChatImportReadResult()
        var claudeIndexFiles: [String] = []
        var claudeIndexError: Error?
        var collected: [ChatImportCandidate] = []

        for url in urls {
            let name = url.lastPathComponent
            onProgress?(L("Reading \(name)…"))
            do {
                let isDir =
                    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    let source = try BackupSource.folder(url)
                    readBackup(source, fileName: name, into: &result, collected: &collected)
                    continue
                }
                let size =
                    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                if size > ChatImportLimits.maxFileBytes {
                    throw ReadError.tooLarge
                }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                try readFile(
                    data, url: url, fileName: name, into: &result, collected: &collected,
                    onProgress: onProgress)
            } catch let error as ChatSessionImporter.ImportError where error.isClaudeExportIndex {
                claudeIndexFiles.append(name)
                if claudeIndexError == nil { claudeIndexError = error }
            } catch {
                result.failedFiles.append((name, describe(error)))
                if result.firstError == nil { result.firstError = error }
            }
            if collected.count >= ChatImportLimits.maxConversations { break }
        }

        // A Claude index next to its batch zips is normal; it is an error
        // only when nothing else imported (same rule as before the review).
        if ChatSessionImportCoordinator.shouldReportClaudeExportIndexes(
            importedConversationCount: collected.count)
        {
            for file in claudeIndexFiles {
                result.failedFiles.append((file, describe(claudeIndexError ?? ReadError.unreadable)))
            }
            if result.firstError == nil { result.firstError = claudeIndexError }
        }

        if collected.count > ChatImportLimits.maxConversations {
            result.truncatedAt = ChatImportLimits.maxConversations
            collected = Array(collected.prefix(ChatImportLimits.maxConversations))
        }
        result.candidates = collected.map(ChatImportPlanner.sanitize)
        return result
    }

    private enum ReadError: LocalizedError {
        case tooLarge
        case unreadable
        var errorDescription: String? {
            switch self {
            case .tooLarge: return L("The file is too large to import (over 4 GB).")
            case .unreadable: return L("The file couldn't be read.")
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private static func readFile(
        _ data: Data,
        url: URL,
        fileName: String,
        into result: inout ChatImportReadResult,
        collected: inout [ChatImportCandidate],
        onProgress: (@Sendable (String) -> Void)?
    ) throws {
        if url.pathExtension.lowercased() == "pdf" || data.starts(with: Data("%PDF-".utf8)) {
            throw ChatMarkdownImport.Refusal.pdf
        }

        // Plaintext backup as a zip (any entry named conversation.json), or
        // a chat's Zip export (chat.md + attachments/).
        if ZipArchive.isArchive(data), let source = try? BackupSource.zip(data) {
            // A `chat.md` among another export's files doesn't claim the zip.
            let exports = source.markdownPaths.filter {
                source.read($0, ChatImportLimits.maxConversationBytes).map(ChatMarkdownImport.isExport) == true
            }
            if !source.conversationPaths.isEmpty || !exports.isEmpty {
                readBackup(source, fileName: fileName, into: &result, collected: &collected)
                return
            }
        }

        if ChatMarkdownImport.isMarkdownFile(url.lastPathComponent) {
            guard data.count <= ChatImportLimits.maxConversationBytes, ChatMarkdownImport.isExport(data)
            else { throw ChatMarkdownImport.Refusal.notAnExport }
            // Attachments sit beside it in `attachments/` (an unpacked Zip).
            let source = BackupSource.singleFile(
                name: url.lastPathComponent, data: data, siblingsIn: url.deletingLastPathComponent(),
                isMarkdown: true)
            readBackup(source, fileName: fileName, into: &result, collected: &collected)
            return
        }

        do {
            let parsed = try ChatSessionImporter.parse(data: data, onProgress: onProgress)
            result.unreadableCount += parsed.unreadable
            collected.append(
                contentsOf: parsed.conversations.map {
                    ChatImportCandidate(
                        id: $0.session.id, session: $0.session,
                        formatName: formatName($0.format), sourceFile: fileName,
                        attachmentCount: $0.session.turns.reduce(0) { $0 + $1.attachments.count })
                })
        } catch ChatSessionImporter.ImportError.unrecognizedFormat
            where BackupConversationParser.looksLikeBackupConversation(data)
        {
            // A single conversation.json picked on its own; attachments sit
            // beside it in `attachments/`.
            let dir = url.deletingLastPathComponent()
            let source = BackupSource.singleFile(name: url.lastPathComponent, data: data, siblingsIn: dir)
            readBackup(source, fileName: fileName, into: &result, collected: &collected)
        }
    }

    private static func readBackup(
        _ source: BackupSource,
        fileName: String,
        into result: inout ChatImportReadResult,
        collected: inout [ChatImportCandidate]
    ) {
        let markdown = Set(source.markdownPaths)
        let paths = (source.conversationPaths + source.markdownPaths).sorted()
        if paths.isEmpty {
            result.failedFiles.append((fileName, L("No conversation.json or chat.md files were found.")))
            if result.firstError == nil { result.firstError = ChatSessionImporter.ImportError.noConversations }
            return
        }
        if paths.count > ChatImportLimits.maxBackupChats {
            result.truncatedAt = ChatImportLimits.maxBackupChats
        }
        for path in paths.prefix(ChatImportLimits.maxBackupChats) {
            if collected.count >= ChatImportLimits.maxConversations { break }
            let label = BackupSource.dirname(path).split(separator: "/").last.map(String.init) ?? path
            guard let size = source.size(path), size <= ChatImportLimits.maxConversationBytes,
                let data = source.read(path, ChatImportLimits.maxConversationBytes)
            else {
                result.skipped.append(
                    ChatImportSkipped(
                        file: fileName, name: label,
                        reason: L("The chat file is missing, unreadable or too large.")))
                continue
            }
            let directory = BackupSource.dirname(path)
            let outcome =
                markdown.contains(path)
                ? ChatMarkdownImport.parse(data: data, directory: directory, source: source)
                : BackupConversationParser.parse(data: data, directory: directory, source: source)
            switch outcome {
            case .chat(var candidate):
                candidate = ChatImportCandidate(
                    id: candidate.id, session: candidate.session,
                    formatName: candidate.formatName, sourceFile: fileName,
                    attachmentCount: candidate.attachmentCount,
                    droppedAttachments: candidate.droppedAttachments)
                collected.append(candidate)
            case .skipped(let title, let reason):
                result.skipped.append(
                    ChatImportSkipped(file: fileName, name: title ?? label, reason: reason))
            }
        }
    }

    static func formatName(_ format: ChatSessionImporter.SourceFormat) -> String {
        switch format {
        case .chatGPT: return "ChatGPT"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .grok: return "Grok"
        case .openWebUI: return "Open WebUI"
        case .generic: return L("Osaurus import file")
        }
    }
}

// MARK: - Backup source (folder or zip; read-only, contained)

/// Where a plaintext backup's files come from. Entries are addressed by a
/// normalised relative path (`/`-separated, no `..`, no absolute paths). The
/// archive is never extracted to disk, and a folder is read only inside its
/// own root with symlinks refused, so a crafted path can't leave the backup.
struct BackupSource: @unchecked Sendable {
    let conversationPaths: [String]
    /// `chat.md` files (Zip export), or the one Markdown file picked.
    var markdownPaths: [String] = []
    let size: (String) -> Int?
    /// Reads at most `limit` bytes; nil when absent, too big, or refused.
    let read: (String, Int) -> Data?

    static func dirname(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// Normalises an archive/relative path; nil for anything unsafe or noise
    /// (absolute, `..`, NUL, AppleDouble metadata).
    static func normalize(_ raw: String) -> String? {
        if raw.contains("\0") || raw.hasPrefix("/") || raw.hasPrefix("\\") { return nil }
        var parts: [String] = []
        for part in raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if part == "." { continue }
            if part == ".." { return nil }
            if part == "__MACOSX" || part.hasPrefix("._") { return nil }
            parts.append(String(part))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    static func isConversationFile(_ path: String) -> Bool {
        path == "conversation.json" || path.hasSuffix("/conversation.json")
    }

    static func zip(_ data: Data) throws -> BackupSource {
        var byName: [String: ZipArchive.Entry] = [:]
        for entry in try ZipArchive.entries(in: data) {
            guard let name = normalize(entry.name), !entry.name.hasSuffix("/") else { continue }
            byName[name] = entry
        }
        return BackupSource(
            conversationPaths: byName.keys.filter(isConversationFile),
            markdownPaths: byName.keys.filter(ChatMarkdownImport.isBundledChat),
            size: { byName[$0]?.uncompressedSize },
            read: { path, limit in
                guard let entry = byName[path], entry.uncompressedSize <= limit,
                    let out = try? ZipArchive.extract(entry, from: data), out.count <= limit
                else { return nil }
                return out
            })
    }

    static func folder(_ root: URL) throws -> BackupSource {
        let fm = FileManager.default
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = resolvedRoot.path
        guard
            let walker = fm.enumerator(
                at: resolvedRoot,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles])
        else { throw ReadFailure.unreadable }

        var found: [String] = []
        var markdown: [String] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                walker.skipDescendants()
                continue
            }
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            if relative.split(separator: "/").count > ChatImportLimits.maxFolderDepth {
                walker.skipDescendants()
                continue
            }
            guard values?.isRegularFile == true, let normalized = normalize(relative) else { continue }
            if isConversationFile(normalized) {
                found.append(normalized)
            } else if ChatMarkdownImport.isBundledChat(normalized) {
                markdown.append(normalized)
            }
            if found.count + markdown.count > ChatImportLimits.maxBackupChats { break }
        }

        func resolve(_ relative: String) -> URL? {
            guard let normalized = normalize(relative) else { return nil }
            let url = resolvedRoot.appendingPathComponent(normalized)
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
            else { return nil }
            let real = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard real.hasPrefix(rootPath + "/") else { return nil }
            return url
        }
        return BackupSource(
            conversationPaths: found,
            markdownPaths: markdown,
            size: { path in
                guard let url = resolve(path),
                    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                    values.isRegularFile == true
                else { return nil }
                return values.fileSize
            },
            read: { path, limit in
                guard let url = resolve(path),
                    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                    values.isRegularFile == true, (values.fileSize ?? Int.max) <= limit
                else { return nil }
                return try? Data(contentsOf: url)
            })
    }

    /// A conversation.json picked on its own: `data` is that file; anything
    /// else (its `attachments/`) is read from `dir` through the same
    /// contained folder reader.
    static func singleFile(
        name: String, data: Data, siblingsIn dir: URL, isMarkdown: Bool = false
    ) -> BackupSource {
        let sibling = try? folder(dir)
        // Only the picked file is a conversation; siblings are for attachments.
        let key = normalize(name) ?? "conversation.json"
        return BackupSource(
            conversationPaths: isMarkdown ? [] : [key],
            markdownPaths: isMarkdown ? [key] : [],
            size: { $0 == key ? data.count : sibling?.size($0) },
            read: { path, limit in
                if path == key { return data.count <= limit ? data : nil }
                return sibling?.read(path, limit)
            })
    }

    private enum ReadFailure: Error { case unreadable }
}

// MARK: - 1.x plaintext backup: one conversation.json

enum BackupConversationParser {

    enum Outcome {
        case chat(ChatImportCandidate)
        case skipped(title: String?, reason: String)
    }

    /// Cheap sniff used when a lone .json file was not any known format.
    static func looksLikeBackupConversation(_ data: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        let chat = unwrap(root)
        return chat["turns"] is [Any]
    }

    private static func unwrap(_ root: [String: Any]) -> [String: Any] {
        if root["turns"] is [Any] || root["messages"] is [Any] { return root }
        for key in ["conversation", "session", "chat"] {
            if let inner = root[key] as? [String: Any],
                inner["turns"] is [Any] || inner["messages"] is [Any]
            {
                return inner
            }
        }
        return root
    }

    static func parse(data: Data, directory: String, source: BackupSource) -> Outcome {
        guard let any = try? JSONSerialization.jsonObject(with: data),
            let root = any as? [String: Any]
        else {
            return .skipped(title: nil, reason: L("Not valid JSON, or not a conversation object."))
        }
        let chat = unwrap(root)
        let title = (chat["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawTurns = (chat["turns"] as? [Any]) ?? (chat["messages"] as? [Any]) else {
            return .skipped(title: title, reason: L("No turns or messages list."))
        }
        let idString = (chat["id"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let chatId = idString.flatMap { $0.isEmpty ? nil : $0 }

        let createdAt = date(chat["createdAt"] ?? chat["created_at"])
        var turns: [ChatTurnData] = []
        var attachmentBytes = 0
        var attachmentCount = 0
        var droppedAttachments = 0
        var lastDate = createdAt ?? Date()

        for rawTurn in rawTurns {
            guard let turn = rawTurn as? [String: Any],
                let role = importedRole(turn["role"] as? String)
            else { continue }
            let content = text(from: turn["content"])
            var attachments: [Attachment] = []
            if let rawAttachments = turn["attachments"] as? [Any] {
                for item in rawAttachments {
                    if let attachment = resolveAttachment(
                        item, directory: directory, chatId: chatId, source: source,
                        budget: &attachmentBytes)
                    {
                        attachments.append(attachment)
                    } else {
                        droppedAttachments += 1
                    }
                }
            }
            attachmentCount += attachments.count
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty {
                continue
            }
            let when = date(turn["createdAt"] ?? turn["created_at"] ?? turn["timestamp"]) ?? lastDate
            lastDate = when
            let thinking = (turn["thinking"] as? String) ?? ""
            turns.append(
                ChatTurnData(
                    id: UUID(), role: role, content: content, attachments: attachments,
                    thinking: thinking, createdAt: when))
        }
        guard turns.contains(where: { $0.role == .user }) else {
            return .skipped(title: title, reason: L("The chat has no user messages."))
        }

        let created = createdAt ?? turns.map(\.createdAt).min() ?? Date()
        let updated = date(chat["updatedAt"] ?? chat["updated_at"]) ?? turns.map(\.createdAt).max() ?? created
        let session = ChatSessionData(
            title: title.flatMap { $0.isEmpty ? nil : $0 } ?? ChatSessionData.generateTitle(from: turns),
            createdAt: created,
            updatedAt: max(updated, created),
            selectedModel: nil,
            turns: turns,
            agentId: Agent.defaultId,
            source: .imported,
            externalSessionKey: chatId.map { "osaurus-backup:\($0.lowercased())" },
            archived: (chat["archived"] as? Bool) ?? false,
            pinned: (chat["pinned"] as? Bool) ?? false,
            capabilities: SessionCapability.derive(from: turns)
        )
        return .chat(
            ChatImportCandidate(
                id: session.id, session: session, formatName: L("Osaurus backup"), sourceFile: "",
                attachmentCount: attachmentCount, droppedAttachments: droppedAttachments))
    }

    private static func importedRole(_ raw: String?) -> MessageRole? {
        switch raw?.lowercased() {
        case "user": return .user
        case "assistant": return .assistant
        case "system": return .system
        default: return nil  // tool traffic can't be replayed
        }
    }

    private static func text(from content: Any?) -> String {
        if let text = content as? String { return text }
        if let parts = content as? [Any] {
            return parts.compactMap { part -> String? in
                if let text = part as? String { return text }
                return (part as? [String: Any])?["text"] as? String
            }.joined(separator: "\n\n")
        }
        return ""
    }

    // MARK: Dates

    /// ISO-8601 string, or a number: >1e11 epoch milliseconds, >=1e9 epoch
    /// seconds, else seconds since 2001-01-01 (Foundation's default `Date`
    /// encoding, which a Swift app's JSON would use).
    static func date(_ value: Any?) -> Date? {
        if let string = value as? String {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return fractional.date(from: string) ?? ISO8601DateFormatter().date(from: string)
        }
        guard let number = value as? NSNumber, !(value is Bool) else { return nil }
        let v = number.doubleValue
        guard v.isFinite, v > 0 else { return nil }
        if v > 1e11 { return Date(timeIntervalSince1970: v / 1000) }
        if v >= 1e9 { return Date(timeIntervalSince1970: v) }
        return Date(timeIntervalSinceReferenceDate: v)
    }

    // MARK: Attachments

    private static func resolveAttachment(
        _ item: Any,
        directory: String,
        chatId: String?,
        source: BackupSource,
        budget: inout Int
    ) -> Attachment? {
        guard let dict = item as? [String: Any] else { return nil }

        // Inline form: the app's own Codable attachment (bytes in the JSON).
        if dict["kind"] != nil,
            let raw = try? JSONSerialization.data(withJSONObject: dict),
            let attachment = try? JSONDecoder().decode(Attachment.self, from: raw),
            let size = inlineSize(attachment)
        {
            guard budget + size <= ChatImportLimits.maxAttachmentBytesPerChat,
                size <= ChatImportLimits.maxAttachmentBytes
            else { return nil }
            budget += size
            return attachment
        }

        // File form: a name resolved only inside this chat's backup area.
        let ref = (dict["filename"] ?? dict["path"] ?? dict["file"] ?? dict["name"]) as? String
        guard let ref, let base = ref.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/").last.map(String.init),
            base != "..", base != ".", !base.isEmpty, !base.contains("\0")
        else { return nil }

        let parent = BackupSource.dirname(directory)
        var bases: [String] = []
        for dir in [directory, parent] {
            let prefix = dir.isEmpty ? "" : dir + "/"
            if let chatId { bases.append("\(prefix)attachments/\(chatId)/\(base)") }
            bases.append("\(prefix)attachments/\(base)")
        }
        for path in bases {
            guard let normalized = BackupSource.normalize(path),
                let size = source.size(normalized), size <= ChatImportLimits.maxAttachmentBytes,
                budget + size <= ChatImportLimits.maxAttachmentBytesPerChat,
                let bytes = source.read(normalized, ChatImportLimits.maxAttachmentBytes)
            else { continue }
            guard let attachment = attachment(named: base, bytes: bytes) else { return nil }
            budget += bytes.count
            return attachment
        }
        return nil
    }

    private static func inlineSize(_ attachment: Attachment) -> Int? {
        switch attachment.kind {
        case .image(let data): return data.count
        case .audio(let data, _, _): return data.count
        case .video(let data, _): return data.count
        case .document(_, let content, _): return content.utf8.count
        // Hash references point into another app's blob store: unusable here.
        case .imageRef, .documentRef, .audioRef, .videoRef: return nil
        }
    }

    private static func attachment(named name: String, bytes: Data) -> Attachment? {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp":
            return .image(bytes)
        case "wav", "mp3", "m4a", "flac", "ogg", "aac":
            return .audio(bytes, format: ext, filename: name)
        case "mp4", "mov", "m4v", "webm":
            return .video(bytes, filename: name)
        case "txt", "md", "markdown", "json", "csv", "tsv", "log", "xml", "html", "yaml", "yml", "swift",
            "py", "js", "ts", "c", "h", "cpp", "java", "rb", "go", "rs", "sh", "toml":
            guard let text = String(data: bytes, encoding: .utf8) else { return nil }
            return .document(filename: name, content: text, fileSize: bytes.count)
        default:
            return nil
        }
    }
}

// MARK: - Applier

enum ChatImportApplier {

    struct Outcome {
        var saved: [ChatSessionData] = []
        /// Duplicates the user ticked, saved as copies.
        var copies = 0
    }

    enum ApplyError: LocalizedError {
        case notEncodable(String)
        case tooLarge
        var errorDescription: String? {
            switch self {
            case .notEncodable(let title):
                return L("\"\(title)\" couldn't be prepared for saving. Nothing was imported.")
            case .tooLarge:
                return L("The selected chats are too large to import at once. Nothing was imported.")
            }
        }
    }

    /// Adds the selected chats as NEW sessions. Every saved session gets a
    /// fresh id (a duplicate ticked by the user is a copy, an id clash is
    /// never an overwrite) and the target agent. Everything is encoded first;
    /// if any chat can't be encoded, or the batch is too large, nothing is
    /// saved. Existing sessions are never read for writing, replaced or
    /// deleted. `save` is the single write seam (the manager's atomic save).
    static func apply(
        _ selected: [ChatImportCandidate],
        agentId: UUID?,
        existingIds: Set<UUID>,
        save: (ChatSessionData) -> Void
    ) throws -> Outcome {
        let targetAgentId = agentId ?? Agent.defaultId
        var usedIds = existingIds
        var outcome = Outcome()
        var prepared: [ChatSessionData] = []

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var total = 0

        for candidate in selected {
            let source = candidate.session
            let isCopy = candidate.isDuplicate
            var id = isCopy ? UUID() : source.id
            while usedIds.contains(id) { id = UUID() }
            usedIds.insert(id)
            var title = source.title
            if isCopy { title = L("\(title) (copy)") }
            let session = ChatSessionData(
                id: id,
                title: title,
                createdAt: source.createdAt,
                updatedAt: source.updatedAt,
                selectedModel: nil,
                turns: source.turns,
                agentId: targetAgentId,
                source: .imported,
                externalSessionKey: source.externalSessionKey,
                archived: source.archived,
                pinned: source.pinned,
                capabilities: source.capabilities
            )
            do {
                total += try encoder.encode(session).count
            } catch {
                throw ApplyError.notEncodable(source.title)
            }
            if total > ChatImportLimits.maxApplyBytes { throw ApplyError.tooLarge }
            prepared.append(session)
            if isCopy { outcome.copies += 1 }
        }
        for session in prepared {
            save(session)
            outcome.saved.append(session)
        }
        return outcome
    }
}
