//
//  DispatchEnvelope.swift
//  osaurus
//
//  Display-time parser for the machine-generated envelopes that background
//  dispatch paths write into a user turn's `content`. The stored turn and
//  the model request are never touched: this only recovers the
//  human-authored text (plus a little provenance) so the chat renders a
//  message, with a badge row (`NativeDispatchBadgeRow`), instead of a
//  template. Producers expose their fixed fragments as shared constants and
//  the round-trip tests pin them, so producer and parser cannot drift.
//
//  Intel port of upstream's file (`W-chat-ux`). Kinds with a producer on
//  Intel today:
//  - self-scheduled runs (`NextRunScheduler`, upstream preamble);
//  - watcher runs (`WatcherManager.buildDispatchPrompt`, upstream #2628: the
//    watched-folder line, changed paths and guidance fragments), plus the
//    pre-#2628 framing for chats stored before it.
//  Staged until their producers land: channel messages (`W-channels`),
//  delegated tasks (upstream `AgentDelegationDispatcher`'s contract; Intel's
//  Orchestrator delegation is a one-shot with no visible delegate chat) and
//  the folder-unreadable preamble.
//
//  Performance contract (upstream): no regular expressions; every kind is
//  gated by a `hasPrefix` / `hasSuffix` check before any scan.
//

import Foundation

// MARK: - Channel envelope

/// Parsed provenance label of a channel message, e.g.
/// `"n8n connection n8n-clippy, conversation demo-helpdesk, sender workflow"`
/// → provider `n8n`, parts `[connection: n8n-clippy, conversation: demo-helpdesk, sender: workflow]`.
struct ChannelMessageSource: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let label: String
        let value: String
    }

    /// Provider name as the adapter spelled it ("n8n", "Slack", "Discord",
    /// "Telegram", "WhatsApp", "iMessage").
    let provider: String
    let parts: [Part]
    /// The verbatim label, for tooltips.
    let raw: String

    /// First part whose label matches any of the given names, in order.
    func value(forAny labels: [String]) -> String? {
        for label in labels {
            if let part = parts.first(where: { $0.label == label }) { return part.value }
        }
        return nil
    }

    /// Where the message came from within the provider (conversation,
    /// channel, chat, or room), whichever the adapter supplied.
    var conversation: String? {
        value(forAny: ["conversation", "channel", "chat", "room"])
    }

    var sender: String? { value(forAny: ["sender"]) }

    /// Every adapter emits `"<Provider> <label> <value>, <label> <value>, …"`.
    /// Segments without a label/value pair are kept as unlabeled values so
    /// nothing the adapter wrote is silently dropped.
    static func parse(_ label: String) -> ChannelMessageSource {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let segments = trimmed.components(separatedBy: ", ")
        var provider = ""
        var parts: [Part] = []
        for (index, segment) in segments.enumerated() {
            let tokens = segment.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if index == 0 {
                guard let first = tokens.first else { continue }
                provider = first
                if tokens.count >= 3 {
                    parts.append(Part(label: tokens[1], value: tokens.dropFirst(2).joined(separator: " ")))
                } else if tokens.count == 2 {
                    parts.append(Part(label: "", value: tokens[1]))
                }
            } else if tokens.count >= 2 {
                parts.append(Part(label: tokens[0], value: tokens.dropFirst().joined(separator: " ")))
            } else if let only = tokens.first {
                parts.append(Part(label: "", value: only))
            }
        }
        return ChannelMessageSource(provider: provider, parts: parts, raw: trimmed)
    }
}

// MARK: - Dispatch envelope

/// A user turn whose stored content is a machine-generated dispatch envelope,
/// reduced to the human-authored text plus provenance for the badge row.
struct DispatchEnvelope: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case selfScheduledRun(scheduledBy: String?, scheduledAt: String?, previousRun: String?)
        case watcherRun(watchedFolder: String?, changedPaths: [String], overflowCount: Int, iteration: Int?)
        case delegatedTask(resuming: Bool)
    }

    let kind: Kind?
    /// What the bubble should show in place of the raw content.
    let displayText: String

    /// Recover the display text from an envelope. Returns nil when the
    /// content is not an envelope (or reduces to nothing), so the caller
    /// falls back to the raw text. The watcher framing has no markers of its
    /// own, so it is only tried for `.watcher` sessions (upstream).
    static func parse(_ content: String, sessionSource: SessionSource) -> DispatchEnvelope? {
        var kind: Kind?
        var display = content
        if let delegated = parseDelegation(content) {
            kind = .delegatedTask(resuming: delegated.resuming)
            display = delegated.input
        } else if let scheduled = parseSelfScheduled(content) {
            kind = scheduled.kind
            display = scheduled.instructions
        } else if sessionSource == .watcher, let watcher = parseWatcher(content) {
            kind = watcher.kind
            display = watcher.instructions
        }
        guard kind != nil else { return nil }
        let trimmedDisplay = display.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDisplay.isEmpty else { return nil }
        return DispatchEnvelope(kind: kind, displayText: trimmedDisplay)
    }

    /// The task alone when `content` is a delegated task or follow-up, else
    /// `content` unchanged. Memory stores and searches this text: the
    /// delegation contract is the same about 1,000 characters every time, so
    /// with it in place unrelated short tasks look alike (upstream #3974).
    static func withoutDelegationContract(_ content: String) -> String {
        guard let envelope = parse(content, sessionSource: .delegation), case .delegatedTask = envelope.kind
        else { return content }
        return envelope.displayText
    }

    // MARK: Delegation

    private static func parseDelegation(_ text: String) -> (input: String, resuming: Bool)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates: [(open: String, close: String, resuming: Bool)] = [
            (AgentDelegationDispatcher.delegatedTaskOpen, AgentDelegationDispatcher.delegatedTaskClose, false),
            (AgentDelegationDispatcher.delegatedFollowUpOpen, AgentDelegationDispatcher.delegatedFollowUpClose, true),
        ]
        for candidate in candidates where trimmed.hasSuffix(candidate.close) {
            // The contract is appended as "\n\n[Open]\n…"; the LAST opener is
            // the real one even if the task text quotes the marker.
            let marker = "\n\n" + candidate.open + "\n"
            guard let range = trimmed.range(of: marker, options: .backwards) else { return nil }
            return (String(trimmed[..<range.lowerBound]), candidate.resuming)
        }
        return nil
    }

    // MARK: Self-scheduled run

    private static func parseSelfScheduled(_ text: String) -> (kind: Kind, instructions: String)? {
        guard text.hasPrefix(NextRunScheduler.selfScheduledRunPrefix) else { return nil }
        let header = "\n" + NextRunScheduler.instructionsHeader + "\n"
        guard let range = text.range(of: header) else { return nil }
        let preamble = text[..<range.lowerBound]
        var scheduledBy: String?
        var scheduledAt: String?
        var previousRun: String?
        for line in preamble.split(separator: "\n", omittingEmptySubsequences: true) {
            let s = String(line)
            if s.hasPrefix(NextRunScheduler.scheduledByLinePrefix) {
                // "Scheduled by: <who>, for <when>."
                var rest = String(s.dropFirst(NextRunScheduler.scheduledByLinePrefix.count))
                if rest.hasSuffix(".") { rest.removeLast() }
                if let split = rest.range(of: ", for ") {
                    scheduledBy = String(rest[..<split.lowerBound])
                    scheduledAt = String(rest[split.upperBound...])
                } else {
                    scheduledBy = rest
                }
            } else if s.hasPrefix(NextRunScheduler.previousRunLinePrefix) {
                previousRun = s
            }
        }
        let instructions = String(text[range.upperBound...])
        return (
            .selfScheduledRun(scheduledBy: scheduledBy, scheduledAt: scheduledAt, previousRun: previousRun),
            instructions
        )
    }

    // MARK: Watcher run

    private static func parseWatcher(_ text: String) -> (kind: Kind, instructions: String)? {
        parseCurrentWatcher(text) ?? parseLegacyWatcher(text)
    }

    private static func parseCurrentWatcher(_ text: String) -> (kind: Kind, instructions: String)? {
        // Peel the fixed guidance paragraphs off the end, innermost last.
        var body = Substring(text)
        let organized = "\n" + WatcherManager.alreadyOrganizedGuidance + "\n"
        guard body.hasSuffix(organized) else { return nil }
        body = body.dropLast(organized.count)

        var iteration: Int?
        let first = "\n" + WatcherManager.firstIterationGuidance + "\n"
        let followUp = "\n" + WatcherManager.followUpIterationGuidance + "\n"
        if body.hasSuffix(first) {
            body = body.dropLast(first.count)
            iteration = 1
        } else if body.hasSuffix(followUp) {
            body = body.dropLast(followUp.count)
            iteration = 2
        } else {
            return nil
        }

        // Optional changed-path block: header line, "- `path`" lines, and an
        // overflow line. It always follows the folder line / instructions.
        var changedPaths: [String] = []
        var overflow = 0
        let changedMarker = "\n" + WatcherManager.changedSinceHeader + "\n"
        if let range = body.range(of: changedMarker, options: .backwards) {
            for line in body[range.upperBound...].split(separator: "\n", omittingEmptySubsequences: true) {
                let s = String(line)
                if s.hasPrefix("- `"), s.hasSuffix("`") {
                    changedPaths.append(String(s.dropFirst(3).dropLast()))
                } else if s.hasPrefix(WatcherManager.changedPathOverflowPrefix),
                    s.hasSuffix(WatcherManager.changedPathOverflowSuffix)
                {
                    let digits = s.dropFirst(WatcherManager.changedPathOverflowPrefix.count)
                        .dropLast(WatcherManager.changedPathOverflowSuffix.count)
                    overflow = Int(digits) ?? 0
                }
            }
            // Keep the newline that separated instructions from the block; it
            // is peeled below with the folder line / bare separator.
            body = body[..<range.lowerBound] + "\n"
        }

        // Folder line ("\n\n<prefix><path>\n") or the bare "\n" separator.
        var watchedFolder: String?
        let folderMarker = "\n\n" + WatcherManager.watchedFolderLinePrefix
        if let range = body.range(of: folderMarker, options: .backwards) {
            let after = body[range.upperBound...]
            if let lineEnd = after.firstIndex(of: "\n") {
                watchedFolder = String(after[..<lineEnd])
            } else {
                watchedFolder = String(after)
            }
            body = body[..<range.lowerBound]
        } else if body.hasSuffix("\n") {
            body = body.dropLast()
        }

        return (
            .watcherRun(
                watchedFolder: watchedFolder,
                changedPaths: changedPaths,
                overflowCount: overflow,
                iteration: iteration
            ),
            String(body)
        )
    }

    // Intel stored watcher chats with this framing before #2628 (no folder
    // line, no changed paths); keep showing them as badges.
    private static let legacyFirstRunFraming =
        "\n\nChanges were detected in the watched folder. Use `file_read` (which lists a directory when given one) and other file tools to inspect the current state of the directory and take action.\n"
    private static let legacyFollowUpFraming =
        "\n\nThis is a follow-up check after a previous organizing pass. Quickly verify the directory state with a single `file_read` call on the folder. If everything looks organized, return immediately without further inspection. Only take action if you see clearly unorganized files.\n"
    private static let legacyIdempotencyFooter =
        "\nIf all files are already properly organized, return without making changes. Do not re-organize files that are already in their correct location.\n"

    private static func parseLegacyWatcher(_ text: String) -> (kind: Kind, instructions: String)? {
        guard text.hasSuffix(legacyIdempotencyFooter) else { return nil }
        let body = text.dropLast(legacyIdempotencyFooter.count)
        for (framing, iteration) in [(legacyFirstRunFraming, 1), (legacyFollowUpFraming, 2)]
        where body.hasSuffix(framing) {
            return (
                .watcherRun(watchedFolder: nil, changedPaths: [], overflowCount: 0, iteration: iteration),
                String(body.dropLast(framing.count))
            )
        }
        return nil
    }
}

// MARK: - Badge presentation

extension DispatchEnvelope {
    /// One chip in the provenance badge row.
    struct Badge: Equatable, Sendable {
        enum Tone: Equatable, Sendable {
            case neutral
            case warning
            case error
        }

        let symbol: String
        let label: String
        let tooltip: String?
        let tone: Tone

        init(symbol: String, label: String, tooltip: String? = nil, tone: Tone = .neutral) {
            self.symbol = symbol
            self.label = label
            self.tooltip = tooltip
            self.tone = tone
        }
    }

    /// Provider-specific glyph for the channel chip.
    static func providerSymbol(_ provider: String) -> String {
        switch provider.lowercased() {
        case "n8n": return "arrow.triangle.branch"
        case "slack": return "number"
        case "discord": return "bubble.left.and.bubble.right"
        case "telegram": return "paperplane"
        case "whatsapp": return "phone"  // Intel: `phone.bubble` is macOS 14
        case "imessage": return "message"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    /// Badges in display order: provenance first, then context, then any
    /// warnings. The renderer caps the visible count and folds the rest into
    /// a "+N" chip, so order here is also priority.
    var badges: [Badge] {
        var out: [Badge] = []
        switch kind {
        case let .delegatedTask(resuming):
            out.append(
                Badge(
                    symbol: "arrow.turn.down.right",
                    label: resuming ? L("Follow-up") : L("Delegated task"),
                    tooltip: resuming
                        ? L("Continuation of a task delegated by another agent")
                        : L("Task delegated by another agent")
                )
            )

        case let .selfScheduledRun(scheduledBy, scheduledAt, previousRun):
            var tooltipLines: [String] = []
            if let scheduledBy { tooltipLines.append(L("Scheduled by \(scheduledBy)")) }
            if let previousRun { tooltipLines.append(previousRun) }
            out.append(
                Badge(
                    symbol: "alarm",
                    label: L("Self-scheduled"),
                    tooltip: tooltipLines.isEmpty ? nil : tooltipLines.joined(separator: "\n")
                )
            )
            if let scheduledAt {
                out.append(Badge(symbol: "clock", label: scheduledAt, tooltip: L("Scheduled for")))
            }

        case let .watcherRun(watchedFolder, changedPaths, overflowCount, iteration):
            out.append(
                Badge(
                    symbol: "folder.badge.gearshape",
                    label: L("Watcher run"),
                    tooltip: iteration.map { $0 == 1 ? L("First pass") : L("Follow-up pass") }
                )
            )
            if let watchedFolder {
                let name = (watchedFolder as NSString).lastPathComponent
                out.append(
                    Badge(
                        symbol: "folder",
                        label: name.isEmpty ? watchedFolder : name,
                        tooltip: watchedFolder
                    )
                )
            }
            let total = changedPaths.count + overflowCount
            if total > 0 {
                var lines = changedPaths
                if overflowCount > 0 { lines.append(L("…and \(overflowCount) more")) }
                out.append(
                    Badge(
                        symbol: "doc.text.magnifyingglass",  // Intel: `doc.badge.clock` is macOS 14
                        label: total == 1 ? L("1 changed") : L("\(total) changed"),
                        tooltip: lines.joined(separator: "\n")
                    )
                )
            }

        case nil:
            break
        }
        return out
    }
}
