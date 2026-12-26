//
//  AppleScriptEffectClassifier.swift
//  OsaurusCore — AppleScript Computer Use
//
//  A stateless, deterministic read/edit/consequential classifier for a
//  generated AppleScript, mirroring the Computer Use `EffectClassifier` posture:
//  it is ESCALATE-BIASED (when uncertain it rates a script HIGHER, never lower),
//  so a misfire can only make the gate STRICTER (an extra confirm, or a blocked
//  write in read-only `mac_query` mode) — never silently run a mutation as if it
//  were a harmless read.
//
//  This is a real safety/UX refinement, not a fake guard or an allowlist: the
//  classification is surfaced to the user (the effect badge on the confirm card
//  and feed) and is used only to gate, never to coerce a script into "looking
//  safe". The loop still runs the REAL script and reports the REAL outcome.
//
//  Reuses `EffectClass` (read < navigate < edit < consequential); AppleScript
//  has no distinct "navigate" surface, so it maps to `.read` / `.edit` /
//  `.consequential`.
//

import Foundation

/// Classifies a generated AppleScript by its effect on the system, from the
/// source text alone (no execution). Pure over its input → trivially testable.
public enum AppleScriptEffectClassifier {

    /// Classify `script`. Destructive / trust-boundary commits → `.consequential`;
    /// any other state mutation (set a property, make/duplicate/move an element,
    /// keystroke/click, set the system volume/clipboard) → `.edit`; everything
    /// else (pure `get` / `return` / `count` reads, local `set <var> to …`
    /// assignments) → `.read`.
    ///
    /// `do shell script` is classified by the SHELL command it runs rather than
    /// by the AppleScript verb, and only ever ESCALATES the verb classification
    /// (never lowers it): a destructive / writing command (rm, kill, sudo, `>`,
    /// `defaults write`, …) is `.consequential`, while a pure read (pmset -g
    /// batt, system_profiler, sw_vers, …) stays a `.read` so `mac_query` can run
    /// benign shell reads instead of blocking them.
    public static func classify(_ script: String) -> EffectClass {
        let text = script.lowercased()
        let tokens = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))

        var effect: EffectClass = .read
        if containsAny(text, tokens, consequentialSignals) {
            effect = .consequential
        } else if mutatesState(text, tokens) || writesAppState(script) {
            effect = .edit
        }

        if text.contains("do shell script") {
            effect = EffectClass.max(effect, shellEffect(text, tokens))
        }
        return effect
    }

    /// Language-aware classification. AppleScript classifies normally. A JXA
    /// (JavaScript) script floors at `.edit`: the verb vocabulary above is
    /// AppleScript English, and JavaScript mutations (`note.body = …`,
    /// `.push(…)`, method calls) are statically opaque to it — so per the
    /// escalate bias a JXA script is NEVER rated a silent-auto-run `.read`.
    /// The token scan still runs so destructive names (`delete`, `send`, …)
    /// escalate JXA to `.consequential`.
    public static func classify(_ script: String, language: AppleScriptLanguage) -> EffectClass {
        switch language {
        case .appleScript:
            return classify(script)
        case .javascript:
            return EffectClass.max(.edit, classify(script))
        }
    }

    // MARK: - Vocabularies

    /// Whole-word (token) or phrase (substring) match — same scheme as
    /// `EffectClassifier.containsAny` so "send" won't fire inside "sender".
    static func containsAny(_ text: String, _ tokens: Set<String>, _ needles: Set<String>) -> Bool {
        for needle in needles {
            if needle.contains(" ") {
                if text.contains(needle) { return true }
            } else if tokens.contains(needle) {
                return true
            }
        }
        return false
    }

    /// Destructive or trust-boundary commits. Reuses the Computer Use
    /// vocabulary (delete/send/purchase/…) and adds the AppleScript-specific
    /// system commands that are hard to undo. `run shortcut` is here because a
    /// user-authored Shortcut can do ANYTHING the user built it to do (send,
    /// delete, post, purchase) — its effect is opaque to this classifier, so
    /// invoking one is a trust-boundary commit, never a read.
    static let consequentialSignals: Set<String> =
        EffectClassifier.consequentialSignals.union([
            "quit", "reopen", "relaunch", "restart", "eject", "unmount",
            "move to trash", "empty the trash", "empty trash",
            "shut down", "log out", "sleep",
            "run shortcut", "run the shortcut",
            // Runs AppleScript this classifier never sees.
            "run script",
        ])

    /// Non-destructive mutating verbs / writes that still change state the user
    /// may want to review before it runs. `do shell script` is intentionally
    /// NOT here — it is classified by its shell command in `shellEffect`.
    static let editSignals: Set<String> = [
        "make", "duplicate", "create", "add", "insert", "paste",
        "keystroke", "click", "activate", "launch", "mount", "save",
        "set volume", "set the volume", "set the clipboard", "set clipboard",
        "key code", "open location", "perform action",
        "open for access",
    ]

    /// Shell tokens / phrases that DESTROY or WRITE system / file state. Any of
    /// these inside a `do shell script` → `.consequential`, so a destructive
    /// command never auto-runs under auto-run-with-warning and is always blocked
    /// in read-only `mac_query` mode. Tools whose read/write split is
    /// argument-dependent (`defaults`, `pmset`, `networksetup`, `scutil`) are
    /// matched by their WRITE sub-form only, so their read form (`defaults
    /// read`, `pmset -g batt`) still classifies as a read.
    static let mutatingShellSignals: Set<String> = [
        // Destructive.
        "rm", "rmdir", "unlink", "kill", "killall", "pkill", "shutdown",
        "reboot", "halt", "dd", "mkfs", "sudo", "srm", "shred", "diskutil",
        "fdisk", "purge", "trash",
        // File / state writes.
        "mv", "cp", "mkdir", "touch", "chmod", "chown", "chgrp", "ln", "tee",
        "install", "installer", "launchctl", "crontab", "nvram", "systemsetup",
        "spctl", "csrutil", "kextload", "kextunload", "mount", "umount",
        "softwareupdate", "pkgutil", "git", "brew", "npm", "pip", "gem",
        "curl", "wget", "osascript", "pbcopy", "renice", "caffeinate", "say",
        // Argument-dependent tools: match the WRITE sub-form as a phrase.
        "defaults write", "defaults delete", "defaults rename",
        "networksetup -set", "scutil --set",
        "pmset -a", "pmset -c", "pmset -b", "pmset schedule", "pmset repeat",
        // Running a user Shortcut from the shell — same opaque-effect commit
        // as the AppleScript `run shortcut` form. (`shortcuts list` stays a read.)
        "shortcuts run",
    ]

    /// Shell metacharacters that redirect output (a write) or substitute a
    /// command whose effect can't be seen. Any → `.consequential`. Pipes (`|`)
    /// and simple chaining are intentionally omitted: they're common in reads
    /// (`system_profiler … | grep …`) and each piped command is still screened
    /// against `mutatingShellSignals`.
    static let writingShellMetacharacters: [String] = [">", "`", "$("]

    /// Whether the script mutates state: an explicit mutating verb, OR an
    /// app-state property write of the form `set <thing> of <thing> to …`. A
    /// bare `set <var> to <expr>` is a LOCAL assignment (read-only data
    /// gathering) and is intentionally NOT treated as a mutation.
    private static func mutatesState(_ text: String, _ tokens: Set<String>) -> Bool {
        if containsAny(text, tokens, editSignals) { return true }
        // `set … of … to` on a single line = writing an app/element property.
        // ICU `.` excludes newlines, so this stays line-scoped (no cross-line
        // false positives) and won't match `set t to name of current track`
        // (there the `of` comes AFTER the `to`).
        // Local assignments are taken out first: Mail's `to recipients` made
        // `set a to address of to recipients of m` look like a write, and a
        // lister rated as an edit counts as the requested change (build 103
        // Rosy test, B).
        if droppingLocalAssignments(text)
            .range(of: #"\bset\b[^\n]*\bof\b[^\n]*\bto\b"#, options: [.regularExpression]) != nil
        {
            return true
        }
        return false
    }

    /// `text` (lowercased) without the heads of assignments to plain local
    /// variables: `set x to`, `set {a, b} to`, and `set end of xs to` when
    /// every other assignment to `xs` is a list literal. Anything else
    /// (`set name of w to`) stays.
    static func droppingLocalAssignments(_ text: String) -> String {
        var out = text
        let names = captures(#"\bset\s+(?:the\s+)?(?:end|beginning)\s+of\s+([a-z_][a-z0-9_]*)\s+to\b"#, in: text)
        for name in Set(names) {
            let assigned = captures(#"\bset\s+\#(name)\s+to\s*(\S)"#, in: text)
            guard !assigned.isEmpty, assigned.allSatisfy({ $0 == "{" }) else { continue }
            out = out.replacingOccurrences(
                of: #"\bset\s+(?:the\s+)?(?:end|beginning)\s+of\s+\#(name)\s+to\b"#, with: " ",
                options: .regularExpression)
        }
        return out.replacingOccurrences(
            of: #"\bset\s+(?:[a-z_][a-z0-9_]*|\{[a-z0-9_,\s]*\})\s+to\b"#, with: " ", options: .regularExpression)
    }

    /// Commands that change an app or a file and that the word lists above
    /// miss. Matched on code only, so a mail subject with "move" in it is fine.
    private static let changingCommand =
        #"\b(?:move|copy\s+file|close|print|play|playpause|pause|stop|next\s+track|previous\s+track|write|redirect|bounce|import|export|open(?!\s+windows?\b))\b(?!\s+(?:of|to)\b)|(?:^|\n|\bto)[ \t]*empty[ \t]*(?:$|\n)"#

    /// One-word app properties a script can write with only `tell application`.
    private static let applicationProperties: Set<String> = [
        "selection", "visible", "frontmost", "volume", "mute", "muted", "clipboard", "view", "bounds", "position",
        "zoomed", "miniaturized", "shuffling", "repeating",
    ]

    /// Lowercase names models use for plain variables; no app writes to them.
    private static let plainVariableNames: Set<String> = [
        "out", "output", "result", "results", "res", "msg", "msgs", "txt", "idx", "lst", "acc", "str", "info",
        "found", "total", "tmp",
    ]

    /// Whether the code writes to something other than a local variable.
    ///
    /// Inside `tell note 1`, `set body to "x"` rewrites the note but reads like
    /// a local assignment, so it used to run without the approval card. Within
    /// a `tell` to an object, a bare lowercase word is therefore taken for a
    /// property. Names a dictionary can't hold (`theBody`, `body_text`, `b2`,
    /// one letter) stay variables. When unsure it is a write.
    static func writesAppState(_ script: String) -> Bool {
        let code = codeOnly(script)
        let text = code.lowercased()
        if text.range(of: changingCommand, options: .regularExpression) != nil { return true }
        let tells = text.range(of: #"\btell\b"#, options: .regularExpression) != nil
        let tellsObject =
            text.range(
                of:
                    #"\btell\s+(?!(?:application|app)\s+(?:id\s+)?""(?!\s*'s)|me\b|current\s+application\b)"#,
                options: .regularExpression) != nil

        func isVariable(_ raw: String) -> Bool {
            var name = raw.trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("|"), name.hasSuffix("|") { return true }
            for prefix in ["the ", "my "] where name.lowercased().hasPrefix(prefix) {
                name = String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            let lower = name.lowercased()
            if lower == "text item delimiters" || lower == "applescript's text item delimiters"
                || lower == "text item delimiters of applescript"
            {
                return true
            }
            guard name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else { return false }
            guard tells else { return true }
            if applicationProperties.contains(lower) { return false }
            guard tellsObject else { return true }
            return name.count == 1 || plainVariableNames.contains(lower)
                || name.range(of: #"[a-z][A-Z]|[0-9_]"#, options: .regularExpression) != nil
        }
        func isLocalTarget(_ raw: String) -> Bool {
            let target = raw.trimmingCharacters(in: .whitespaces)
            if target.hasPrefix("{"), target.hasSuffix("}") {
                return target.dropFirst().dropLast().split(separator: ",").allSatisfy {
                    isVariable(String($0.split(separator: ":").last ?? $0))
                }
            }
            // Appending to a list the script itself created.
            if let list = captures(#"(?i)^(?:the\s+)?(?:end|beginning)\s+of\s+(?:my\s+)?([a-z_][a-z0-9_]*)$"#, in: target)
                .first
            {
                let assigned = captures(#"(?i)\bset\s+\#(list)\s+to\s*(\S)"#, in: code)
                return !assigned.isEmpty && assigned.allSatisfy { $0 == "{" }
            }
            return isVariable(target)
        }

        // The target ends at the first `to`, unless that `to` opens Mail's
        // `to recipient`; then it can't be a plain variable anyway.
        let written =
            captures(#"(?i)\bset\s+([^\n]*?)\s+to\b"#, in: code)
            + captures(#"(?i)\bcopy\b[^\n]*\bto\s+([^\n]+)"#, in: code)
        return !written.allSatisfy(isLocalTarget)
    }

    /// `script` with comments removed, string literals emptied and continued
    /// lines joined, so only commands are left.
    static func codeOnly(_ script: String) -> String {
        let pattern = #""(?:\\.|[^"\\])*"|--[^\n]*|#[^\n]*|\(\*[\s\S]*?\*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return script }
        var out = script.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for match in regex.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            guard let range = Range(match.range, in: out) else { continue }
            out.replaceSubrange(range, with: out[range].hasPrefix("\"") ? "\"\"" : " ")
        }
        return out.replacingOccurrences(of: #"¬[ \t]*\n"#, with: " ", options: .regularExpression)
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// Whether the script can send something: a `send` command outside string
    /// literals and comments, or a step whose effect can't be read here (a
    /// click, a keystroke, a shell command, a Shortcut, another script).
    static func maySend(_ script: String) -> Bool {
        let text = script.lowercased()
        let opaque = [
            "click", "keystroke", "key code", "perform action", "do shell script", "run shortcut", "run the shortcut",
            "run script",
        ]
        if opaque.contains(where: { text.contains($0) }) { return true }
        return codeOnly(text).range(of: #"\bsend\b"#, options: .regularExpression) != nil
    }

    /// The effect of a `do shell script` from the shell command it runs.
    /// Escalate-biased: a destructive / writing command (or an output
    /// redirection / command substitution) is `.consequential`; anything else
    /// is a `.read` (a benign system read like `pmset -g batt` /
    /// `system_profiler`). There is deliberately no shell `.edit` tier — a shell
    /// command either writes (treat as consequential and always confirm/block)
    /// or it reads.
    static func shellEffect(_ text: String, _ tokens: Set<String>) -> EffectClass {
        if containsAny(text, tokens, mutatingShellSignals) { return .consequential }
        if writingShellMetacharacters.contains(where: { text.contains($0) }) {
            return .consequential
        }
        return .read
    }
}
