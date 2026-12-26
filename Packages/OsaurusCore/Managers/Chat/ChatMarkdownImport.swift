//
//  ChatMarkdownImport.swift
//  osaurus
//
//  Reads a chat exported as Markdown (1.x and Intel share the format: see
//  `ChatSessionExporter.markdown`), alone or as `chat.md` + `attachments/`
//  from the Zip export. Only that exact layout is accepted; any other
//  Markdown is refused rather than turned into a chat. PDF exports can't be
//  read back reliably. Intel-only (`W-chat-import`).
//

import Foundation

enum ChatMarkdownImport {

    enum Refusal: LocalizedError {
        case pdf
        case notAnExport
        var errorDescription: String? {
            switch self {
            case .pdf:
                return L("PDF exports can't be imported. Export the chat as Markdown or Zip instead.")
            case .notAnExport:
                return L(
                    "This Markdown file isn't an Osaurus chat export. Export the chat as Markdown or Zip.")
            }
        }
    }

    static func isMarkdownFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    /// The `chat.md` of a Zip export.
    static func isBundledChat(_ path: String) -> Bool {
        path == "chat.md" || path.hasSuffix("/chat.md")
    }

    /// `# title`, a blank line, then the `> Created: … · Updated: … · Source: …`
    /// line the exporter always writes, then at least the first turn header.
    static func isExport(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        return header(in: lines(text)) != nil
    }

    private static func lines(_ text: String) -> [String] {
        var text = text.replacingOccurrences(of: "\r\n", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text.components(separatedBy: "\n")
    }

    private struct Header {
        let title: String
        let meta: [String: String]
    }

    private static func header(in lines: [String]) -> Header? {
        guard lines.count > 4, lines[0].hasPrefix("# "), lines[1].isEmpty,
            lines[2].hasPrefix("> Created: "), lines[2].contains(" · Updated: "),
            lines[2].contains(" · Source: "),
            lines.contains(where: { turnHeader($0, expecting: 1) != nil })
        else { return nil }
        var meta: [String: String] = [:]
        for piece in lines[2].dropFirst(2).components(separatedBy: " · ") {
            guard let colon = piece.range(of: ": ") else { continue }
            meta[String(piece[..<colon.lowerBound])] = String(piece[colon.upperBound...])
        }
        return Header(title: String(lines[0].dropFirst(2)), meta: meta)
    }

    /// `## Role[ (Agent)] — turn N[ — timing]`. Only the next number in
    /// sequence counts, so a header quoted inside a message stays text.
    private static func turnHeader(_ line: String, expecting number: Int) -> MessageRole? {
        guard line.hasPrefix("## "), let mark = line.range(of: " — turn \(number)", options: .backwards)
        else { return nil }
        let rest = line[mark.upperBound...]
        guard rest.isEmpty || rest.hasPrefix(" —") else { return nil }
        let label = line[line.index(line.startIndex, offsetBy: 3) ..< mark.lowerBound]
        let role = label.components(separatedBy: " (").first ?? ""
        switch role {
        case "User": return .user
        case "Assistant": return .assistant
        case "System": return .system
        case "Tool": return .tool
        default: return nil
        }
    }

    // MARK: - Parse

    static func parse(data: Data, directory: String, source: BackupSource) -> BackupConversationParser.Outcome {
        guard let text = String(data: data, encoding: .utf8) else {
            return .skipped(title: nil, reason: Refusal.notAnExport.localizedDescription)
        }
        let all = lines(text)
        guard let head = header(in: all) else {
            return .skipped(title: nil, reason: Refusal.notAnExport.localizedDescription)
        }

        var starts: [(line: Int, role: MessageRole)] = []
        for (index, line) in all.enumerated() {
            if let role = turnHeader(line, expecting: starts.count + 1) { starts.append((index, role)) }
        }

        let created = head.meta["Created"].flatMap(date) ?? Date()
        let updated = head.meta["Updated"].flatMap(date) ?? created

        var names = Set<String>()
        var turns: [ChatTurnData] = []
        var attachmentBytes = 0
        var attachmentCount = 0
        var dropped = 0

        for (turnIndex, start) in starts.enumerated() {
            let end = turnIndex + 1 < starts.count ? starts[turnIndex + 1].line : all.count
            var body = Array(all[(start.line + 1) ..< end])
            let parts = split(&body, role: start.role)

            var attachments: [Attachment] = []
            for (attachmentIndex, listed) in parts.attachments.enumerated() {
                // Mirrors the Zip export's file naming, which counts only
                // attachments whose bytes it writes (not documents).
                guard listed.hasBytes else {
                    dropped += 1
                    continue
                }
                let base = listed.name ?? "turn\(turnIndex)-att\(attachmentIndex)"
                let file = uniqueName(base, taken: &names)
                if let attachment = resolve(
                    listed, file: file, directory: directory, source: source, budget: &attachmentBytes)
                {
                    attachments.append(attachment)
                } else {
                    dropped += 1
                }
            }
            // Tool results can't be replayed.
            if start.role == .tool { continue }
            attachmentCount += attachments.count
            if parts.content.isEmpty && attachments.isEmpty { continue }
            turns.append(
                ChatTurnData(
                    id: UUID(), role: start.role, content: parts.content, attachments: attachments,
                    thinking: parts.thinking, createdAt: created))
        }

        guard turns.contains(where: { $0.role == .user }) else {
            return .skipped(title: head.title, reason: L("The chat has no user messages."))
        }
        let session = ChatSessionData(
            title: head.title.isEmpty ? ChatSessionData.generateTitle(from: turns) : head.title,
            createdAt: created,
            updatedAt: max(updated, created),
            selectedModel: nil,
            turns: turns,
            agentId: Agent.defaultId,
            source: .imported,
            externalSessionKey: nil,
            capabilities: SessionCapability.derive(from: turns)
        )
        return .chat(
            ChatImportCandidate(
                id: session.id, session: session, formatName: L("Osaurus Markdown export"),
                sourceFile: "", attachmentCount: attachmentCount, droppedAttachments: dropped))
    }

    private struct Listed {
        let kind: String
        /// nil when the export wrote "untitled".
        let name: String?
        var hasBytes: Bool { kind == "image" || kind == "audio" || kind == "video" }
    }

    private struct Parts {
        var content = ""
        var thinking = ""
        var attachments: [Listed] = []
    }

    /// Peels the exporter's sections off a turn: from the end Diagnostics,
    /// Tool calls, Attachments; from the start the tool result id and Thinking.
    private static func split(_ body: inout [String], role: MessageRole) -> Parts {
        var parts = Parts()
        func trim() {
            while body.first?.isEmpty == true { body.removeFirst() }
            while body.last?.isEmpty == true { body.removeLast() }
        }
        trim()
        if body.last?.hasPrefix("_Diagnostics:_ ") == true {
            body.removeLast()
            trim()
        }
        if role == .assistant, let at = body.lastIndex(of: "**Tool calls**"),
            at + 1 < body.count, body[at + 1].hasPrefix("- `")
        {
            body.removeSubrange(at...)
            trim()
        }
        if let at = body.lastIndex(of: "**Attachments**"), at + 1 < body.count,
            body[(at + 1)...].allSatisfy({ $0.hasPrefix("- ") })
        {
            for line in body[(at + 1)...] {
                let item = String(line.dropFirst(2))
                let pieces = item.components(separatedBy: ": ")
                if pieces.count > 1, ["image", "audio", "document"].contains(pieces[0]) {
                    let name = pieces.dropFirst().joined(separator: ": ")
                    parts.attachments.append(Listed(kind: pieces[0], name: name == "untitled" ? nil : name))
                } else {
                    // The exporter lists video (and anything else) by name only.
                    let video = ["mp4", "mov", "m4v", "webm"].contains(
                        (item as NSString).pathExtension.lowercased())
                    parts.attachments.append(
                        Listed(kind: video ? "video" : "other", name: item == "attachment" ? nil : item))
                }
            }
            body.removeSubrange(at...)
            trim()
        }
        if role == .tool, body.first?.hasPrefix("Result for `") == true {
            body.removeFirst()
            trim()
        }
        if role == .assistant, let first = body.first, first.hasPrefix("**Thinking"), first.hasSuffix("**") {
            var rest = body.dropFirst().drop(while: \.isEmpty)
            var quoted: [String] = []
            while let line = rest.first, line == ">" || line.hasPrefix("> ") {
                quoted.append(String(line.dropFirst(2)))
                rest = rest.dropFirst()
            }
            if !quoted.isEmpty {
                parts.thinking = quoted.joined(separator: "\n")
                body = Array(rest)
                trim()
            }
        }
        parts.content = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return parts
    }

    /// The exporter's medium date + short time, in this Mac's language or
    /// US English.
    private static func date(_ string: String) -> Date? {
        for locale in [Locale.current, Locale(identifier: "en_US_POSIX"), Locale(identifier: "en_US")] {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }

    /// Same as `ChatSessionExporter`'s sanitize + `-2`, `-3` collision rule.
    private static func uniqueName(_ base: String, taken: inout Set<String>) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = base.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = cleaned.isEmpty ? "chat" : String(cleaned.prefix(60))
        if taken.insert(safe).inserted { return safe }
        let url = URL(fileURLWithPath: safe)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
            if taken.insert(candidate).inserted { return candidate }
            n += 1
        }
    }

    private static func resolve(
        _ listed: Listed, file: String, directory: String, source: BackupSource, budget: inout Int
    ) -> Attachment? {
        let prefix = directory.isEmpty ? "" : directory + "/"
        // `file` went through `uniqueName`, so it has no separators.
        guard file != ".", file != "..",
            let path = BackupSource.normalize("\(prefix)attachments/\(file)"),
            let size = source.size(path), size <= ChatImportLimits.maxAttachmentBytes,
            budget + size <= ChatImportLimits.maxAttachmentBytesPerChat,
            let bytes = source.read(path, ChatImportLimits.maxAttachmentBytes)
        else { return nil }
        budget += bytes.count
        switch listed.kind {
        case "image": return .image(bytes)
        case "audio":
            let ext = (file as NSString).pathExtension.lowercased()
            return .audio(bytes, format: ext.isEmpty ? "wav" : ext, filename: listed.name)
        default: return .video(bytes, filename: listed.name)
        }
    }
}
