//
//  SettingsSearchIndex.swift
//  osaurus
//
//  Declarative index of searchable settings across the Intel management tabs
//  (upstream #49, `53c24678a`). The sidebar search field queries this index
//  and shows cross-tab results, so a setting is findable from anywhere, not
//  just from the General page. Selecting a result opens its tab; entries on
//  the General page also scroll to and glow the exact control
//  (`settingsLandingAnchor`).
//
//  Intel: upstream's entries describe upstream's pages (a separate Chat tab,
//  Channels, Workspaces, local models, voice…). This list is written from the
//  Intel UI instead, and `SettingsSearchIndexTests` checks that every title
//  is a string the Intel views actually show and that every tab is visible
//  here. Keep entries in sync when a setting moves or is renamed.
//
//  The matcher is upstream 1.x's (#3366): partial words and typos match, and
//  translated titles and sections are findable in the display language.
//

import Foundation

/// A single searchable setting, addressable by the tab (and human-readable
/// section) it lives in. `keywords` widen matching beyond the visible title.
public struct SettingsSearchEntry: Identifiable, Sendable, Hashable {
    public let id: String
    public let tab: ManagementTab
    /// Human-readable area within the tab, e.g. "Chat". Empty for flat tabs.
    public let section: String
    /// The setting's visible title, e.g. "Global Hotkey".
    public let title: String
    /// Extra match terms (synonyms, related words) beyond title/section/tab.
    public let keywords: [String]
    /// Short "not this" note when names collide.
    public let disambiguation: String?
    /// Label of the settings control that hosts this entry when it differs
    /// from `title` (e.g. the "Tools" subsection hosts "Disable tools").
    public let anchorLabel: String?
    /// Sub-tab to open, as upstream does: a `VoiceTab` or `ToolsTab` raw
    /// value, or a Server page (`ServerRoute`: a tab or Network & Access sub-tab).
    public let subTab: String?

    public init(
        id: String,
        tab: ManagementTab,
        section: String = "",
        title: String,
        anchorLabel: String? = nil,
        keywords: [String] = [],
        disambiguation: String? = nil,
        subTab: String? = nil
    ) {
        self.id = id
        self.tab = tab
        self.section = section
        self.title = title
        self.keywords = keywords
        self.disambiguation = disambiguation
        self.anchorLabel = anchorLabel
        self.subTab = subTab
    }

    /// Breadcrumb shown in results, e.g. ["General", "Chat", "Temperature"].
    /// A section that repeats the tab label is collapsed.
    public var breadcrumb: [String] {
        section.isEmpty || section == tab.label
            ? [tab.label, title]
            : [tab.label, section, title]
    }

    /// Path to quote in help text, e.g. `General › Chat › Temperature`.
    public var breadcrumbPath: String {
        breadcrumb.joined(separator: " › ")
    }

    /// True for rows that open a tab rather than a single control.
    public var isTabLevel: Bool { SettingsSearchIndex.tabLevelEntryIDs.contains(id) }
}

public enum SettingsSearchIndex {

    /// Returns entries matching `query`, ranked so title hits come before
    /// section/keyword-only hits. Token/substring matching (no fuzzy
    /// subsequence) keeps results aligned with what the user typed; when that
    /// finds fewer than three, typo-tolerant matches ("hotky",
    /// "transcripton") follow every strict hit.
    public static func search(_ query: String) -> [SettingsSearchEntry] {
        searchScored(query).map(\.entry)
    }

    /// `search` in an explicit locale (tests, diagnostics). The public
    /// entry point above uses the language the UI is shown in.
    static func search(_ query: String, locale: Locale) -> [SettingsSearchEntry] {
        searchScored(query, locale: locale).map(\.entry)
    }

    /// One `search` hit with its match tier: 0 title, 1 section or keyword,
    /// 2 tab label, 3 typo-tolerant title, 4 typo-tolerant section/keyword,
    /// 5 words spread across fields (Intel).
    public struct ScoredHit: Sendable, Hashable {
        public let entry: SettingsSearchEntry
        public let rank: Int
    }

    /// `search` with the rank kept, in the same order.
    public static func searchScored(_ query: String) -> [ScoredHit] {
        searchScored(query, locale: nil)
    }

    /// `searchScored` with the catalog resolved in `locale`, or in the
    /// language `L()` shows the rows in when nil: rows whose on-screen label
    /// is translated become findable by that label, at the same rank the
    /// English title/section would earn.
    static func searchScored(_ query: String, locale: Locale?) -> [ScoredHit] {
        let prepared = SearchService.PreparedQuery(query)
        guard !prepared.tokens.isEmpty else { return [] }

        func matches(_ target: SearchService.PreparedTarget) -> Bool {
            SearchService.matches(prepared, in: target)
        }
        // Tab labels are localized, so they are prepared per search.
        var tabLabels: [ManagementTab: SearchService.PreparedTarget] = [:]
        let localized = localizedFields(for: locale)

        var ranked: [(entry: SettingsSearchEntry, rank: Int)] = []
        for (entry, fields) in zip(entries, searchFields) {
            let localizedFields = localized?[entry.id]
            if matches(fields.title) || (localizedFields?.title).map(matches) == true {
                ranked.append((entry, 0))
            } else if matches(fields.section) || fields.keywords.contains(where: matches)
                || (localizedFields?.section).map(matches) == true
            {
                ranked.append((entry, 1))
            } else {
                let tab = tabLabels[entry.tab] ?? SearchService.PreparedTarget(entry.tab.label)
                tabLabels[entry.tab] = tab
                if matches(tab) { ranked.append((entry, 2)) }
            }
        }
        if ranked.count < 3 {
            let strictIDs = Set(ranked.map(\.entry.id))
            ranked += typoTolerantMatches(prepared.tokens, locale: locale).filter { !strictIDs.contains($0.entry.id) }
        }
        // Intel: upstream wants every word in one field, so "General
        // Notifications" (tab and title) found nothing. Only then, let the
        // words come from the tab name, title, section and keywords together.
        if ranked.isEmpty {
            ranked = crossFieldMatches(prepared.tokens, locale: locale)
        }
        // Stable sort by rank, preserving declaration order within a rank.
        return
            ranked
            .enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map { ScoredHit(entry: $0.element.entry, rank: $0.element.rank) }
    }

    /// Every query word must be in a title (rank 3) or section/keyword (rank 4)
    /// word, exactly or within `typoBudget` edits.
    private static func typoTolerantMatches(
        _ tokens: [String], locale: Locale?
    ) -> [(entry: SettingsSearchEntry, rank: Int)] {
        guard tokens.contains(where: { typoBudget(for: $0) > 0 }) else { return [] }
        let prepared = tokens.map { (scalars: Array($0.unicodeScalars), budget: typoBudget(for: $0)) }

        func covers(_ words: [[Unicode.Scalar]]) -> Bool {
            prepared.allSatisfy { token in
                words.contains { word in
                    SearchService.contains(word, token.scalars)
                        || (token.budget > 0 && editDistance(token.scalars, word, limit: token.budget) <= token.budget)
                }
            }
        }

        let localized = localizedFields(for: locale)
        var ranked: [(entry: SettingsSearchEntry, rank: Int)] = []
        for (entry, fields) in zip(entries, searchFields) {
            let localizedFields = localized?[entry.id]
            if covers(fields.titleWords) || localizedFields.map({ covers($0.titleWords) }) == true {
                ranked.append((entry, 3))
            } else if covers(fields.allWords) || localizedFields.map({ covers($0.allWords) }) == true {
                ranked.append((entry, 4))
            }
        }
        return ranked
    }

    /// Rank 5: every query word is part of some word of the tab name, title,
    /// section or keywords. No typo allowance.
    private static func crossFieldMatches(
        _ tokens: [String], locale: Locale?
    ) -> [(entry: SettingsSearchEntry, rank: Int)] {
        let needles = tokens.map { Array($0.unicodeScalars) }
        let localized = localizedFields(for: locale)
        var tabWords: [ManagementTab: [[Unicode.Scalar]]] = [:]
        var ranked: [(entry: SettingsSearchEntry, rank: Int)] = []
        for (entry, fields) in zip(entries, searchFields) {
            let tab =
                tabWords[entry.tab]
                ?? SearchService.tokenize(entry.tab.label).map { Array($0.unicodeScalars) }
            tabWords[entry.tab] = tab
            let words = tab + fields.allWords + (localized?[entry.id]?.allWords ?? [])
            if needles.allSatisfy({ needle in words.contains { SearchService.contains($0, needle) } }) {
                ranked.append((entry, 5))
            }
        }
        return ranked
    }

    /// Each entry's title, section and keywords, prepared once, in `entries` order.
    private struct SearchFields {
        let title: SearchService.PreparedTarget
        let section: SearchService.PreparedTarget
        let keywords: [SearchService.PreparedTarget]
        /// Title words, then with section and keyword words, for typo-tolerant matching.
        let titleWords: [[Unicode.Scalar]]
        let allWords: [[Unicode.Scalar]]
    }

    private static let searchFields: [SearchFields] = entries.map { entry in
        let titleWords = SearchService.tokenize(entry.title).map { Array($0.unicodeScalars) }
        let otherWords = SearchService.tokenize(([entry.section] + entry.keywords).joined(separator: " "))
        return SearchFields(
            title: .init(entry.title),
            section: .init(entry.section),
            keywords: entry.keywords.map { .init($0) },
            titleWords: titleWords,
            allWords: titleWords + otherWords.map { Array($0.unicodeScalars) })
    }

    /// One entry's title/section resolved in a non-current locale, prepared
    /// the same way as `SearchFields`. Only rows whose resolved label
    /// actually differs from the English catalog string get one.
    private struct LocalizedFields {
        let title: SearchService.PreparedTarget
        let section: SearchService.PreparedTarget
        /// Title words, then with section words, for typo-tolerant matching.
        let titleWords: [[Unicode.Scalar]]
        let allWords: [[Unicode.Scalar]]
    }

    private static let localizedFieldsLock = NSLock()
    /// Resolved fields per locale, keyed by `Locale.identifier` (or a fixed
    /// key for the display language); an empty map is cached too (English,
    /// or a locale with no translated labels yet) so resolution happens at
    /// most once per locale per process.
    nonisolated(unsafe) private static var localizedFieldsCache: [String: [String: LocalizedFields]] = [:]

    /// Localized match fields for `locale` (nil: the display language), or
    /// nil when the locale adds nothing over the English fields.
    private static func localizedFields(for locale: Locale?) -> [String: LocalizedFields]? {
        let key = locale?.identifier ?? "\u{0}display"
        localizedFieldsLock.lock()
        let cached = localizedFieldsCache[key]
        localizedFieldsLock.unlock()
        if let cached { return cached.isEmpty ? nil : cached }

        var resolved: [String: LocalizedFields] = [:]
        for entry in entries {
            let title = resolveCatalogString(entry.title, locale: locale)
            let section = resolveCatalogString(entry.section, locale: locale)
            guard title != entry.title || section != entry.section else { continue }
            let titleWords = SearchService.tokenize(title).map { Array($0.unicodeScalars) }
            let sectionWords = SearchService.tokenize(section).map { Array($0.unicodeScalars) }
            resolved[entry.id] = LocalizedFields(
                title: .init(title),
                section: .init(section),
                titleWords: titleWords,
                allWords: titleWords + sectionWords)
        }
        localizedFieldsLock.lock()
        localizedFieldsCache[key] = resolved
        localizedFieldsLock.unlock()
        return resolved.isEmpty ? nil : resolved
    }

    /// A catalog string is the localization key itself (the settings-catalog
    /// rule: titles are the exact UI titles), and the UI resolves it through
    /// the same bundle, so resolving it here yields the on-screen label.
    static func resolveCatalogString(_ key: String, locale: Locale?) -> String {
        // The display language goes through `L()` itself: it is what the rows
        // show, and a `LocalizedStringResource` costs about a millisecond per
        // key, too slow for the whole index on a keystroke.
        guard let locale else { return L(String.LocalizationValue(key)) }
        // `String(localized:bundle:locale:)` falls back to the bundle's
        // preferred localization instead of selecting `locale` (verified
        // empirically in tests); LocalizedStringResource honors it.
        var resource = LocalizedStringResource(
            String.LocalizationValue(key), table: "Localizable", bundle: .atURL(Bundle.module.bundleURL))
        resource.locale = locale
        return String(localized: resource)
    }

    /// Short words must match exactly: one typo in "tts" is another word.
    static func typoBudget(for token: String) -> Int {
        switch token.count {
        case ..<4: 0
        case ..<8: 1
        default: 2
        }
    }

    /// Levenshtein distance, giving up (returning `limit + 1`) once it can't
    /// come in under `limit`.
    static func editDistance(_ lhs: String, _ rhs: String, limit: Int) -> Int {
        editDistance(Array(lhs.unicodeScalars), Array(rhs.unicodeScalars), limit: limit)
    }

    private static func editDistance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], limit: Int) -> Int {
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        var current = previous
        for i in 1...a.count {
            current[0] = i
            var rowMin = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowMin = min(rowMin, current[j])
            }
            if rowMin > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Landing anchor for the control labelled `label` inside the settings
    /// section titled `section`, if the index points at it.
    public static func anchorID(section: String, label: String) -> String? {
        anchorsBySectionAndLabel["\(section)\u{1}\(label)"]
    }

    private static let anchorsBySectionAndLabel: [String: String] = {
        var map: [String: String] = [:]
        for entry in entries where !entry.isTabLevel && !entry.section.isEmpty {
            map["\(entry.section)\u{1}\(entry.anchorLabel ?? entry.title)"] = entry.id
        }
        return map
    }()

    /// Rows that land on a tab rather than a single control.
    public static let tabLevelEntryIDs: Set<String> = [
        "themes.overview", "providers.overview", "agents.overview", "search.overview",
        "knowledge.overview", "tools.overview", "skills.overview", "commands.overview",
        "plugins.overview", "automations.overview", "insights.overview",
        "permissions.overview", "sandbox.overview", "agentRuntimes.overview", "modelDefaults.overview",
        "keys.overview", "projects.overview",
    ]

    public static let entries: [SettingsSearchEntry] = [
        // MARK: General (upstream #2950 layout)
        .init(
            id: "settings.general.hotkey", tab: .settings, section: "General",
            title: "Global Hotkey",
            keywords: ["shortcut", "keybinding", "hotkey", "summon", "keyboard shortcuts", "key bindings"],
            disambiguation:
                "The system-wide key that opens Osaurus. The shortcuts inside the app are listed in Help ▸ Keyboard Shortcuts (⌘/)."),
        .init(
            id: "settings.general.login", tab: .settings, section: "General",
            title: "Start at Login", keywords: ["launch", "startup", "autostart", "boot"]),
        .init(
            id: "settings.general.dock", tab: .settings, section: "General",
            title: "Hide Dock Icon", keywords: ["dock", "menu bar", "menubar", "hide"]),
        .init(
            id: "settings.general.updates", tab: .settings, section: "General",
            title: "Beta Updates", keywords: ["beta", "prerelease", "updates", "channel", "sparkle"]),
        .init(
            id: "settings.general.coreModel", tab: .settings, section: "Core Model",
            title: "Core Model",
            keywords: ["default model", "background model", "titles", "memory model", "utility model"]),
        .init(
            id: "settings.notifications.toasts", tab: .settings, section: "Notifications",
            title: "Show Toast Notifications", keywords: ["toast", "notifications", "popups"]),
        .init(
            id: "settings.notifications.position", tab: .settings, section: "Notifications",
            title: "Toast Position", keywords: ["toast", "corner", "placement"]),
        .init(
            id: "settings.notifications.timeout", tab: .settings, section: "Advanced",
            title: "Default Timeout", keywords: ["toast", "duration", "dismiss", "notifications"]),
        .init(
            id: "settings.notifications.maxVisible", tab: .settings, section: "Advanced",
            title: "Max Visible Toasts", keywords: ["toast", "stack", "notifications"]),
        .init(
            id: "settings.notifications.maxConcurrentTasks", tab: .settings, section: "Advanced",
            title: "Max Concurrent Tasks", keywords: ["background tasks", "parallel", "schedules"]),
        .init(
            id: "storage.backup", tab: .settings, section: "Advanced", title: "Backup & key",
            keywords: ["backup", "export data", "encryption key", "rotate key", "storage key", "data & storage"]),
        .init(
            id: "storage.encryption", tab: .settings, section: "Advanced", title: "About encrypted storage",
            keywords: ["encryption", "sqlcipher", "keychain", "at rest", "storage", "data & storage"]),
        .init(
            id: "storage.fileHistory.enabled", tab: .settings, section: "Advanced",
            title: "Save File History",
            keywords: [
                "file history", "disable file history", "folder shadows", "undo history", "file snapshots",
                "file changes", "disk space", "clear file history",
            ],
            disambiguation:
                "Controls whether agent file changes are snapshotted for revert and whether folder shadows are kept."
        ),
        .init(
            id: "storage.fileHistory.retention", tab: .settings, section: "Advanced",
            title: "Keep File History",
            keywords: [
                "file history retention", "undo history", "revert history", "file changes", "change history",
                "file snapshots", "keep changes", "delete old changes", "30 days", "90 days",
            ],
            disambiguation:
                "How long reverting agent file changes stays possible. Deleting a chat always deletes its file history."
        ),
        .init(
            id: "storage.fileHistory.sizeLimit", tab: .settings, section: "Advanced",
            title: "File History Size Limit",
            keywords: [
                "file history size", "file history disk", "undo storage", "snapshot storage", "revert storage",
                "file changes disk usage",
            ]),
        .init(
            id: "storage.fileHistory.unsnapshottedFolders", tab: .settings, section: "Advanced",
            title: "Folders Without Snapshots",
            keywords: [
                "too large to snapshot", "can't snapshot", "snapshot approval", "don't ask again for this folder",
                "untracked folders", "shell approval large folder", "skip snapshot", "gitignore",
            ],
            disambiguation:
                "Folders where shell commands run without the too-large-to-snapshot approval card. Folders are added from that card; remove one here to be asked again."
        ),
        // Upstream files these under Privacy → Activity Log; Intel has no
        // Privacy tab, so the card lives on Data & Storage (same ids).
        .init(
            id: "privacy.activityLog.retention", tab: .settings, section: "Advanced",
            title: "Keep Activity History",
            keywords: [
                "activity log", "activity log retention", "audit log retention", "retention", "keep history",
                "how long", "insights retention", "delete old activity", "7 days", "30 days", "keep forever",
                "prune",
            ],
            disambiguation:
                "Data & Storage → Activity Log. How many days of Insights activity (model requests, web searches, URL fetches, MCP calls, Router calls) stay on disk before automatic pruning. Not File History."
        ),
        .init(
            id: "privacy.activityLog.storeContent", tab: .settings, section: "Advanced",
            title: "Store Prompts and Responses",
            keywords: [
                "activity log", "audit log", "store content", "store prompts", "log bodies", "metadata only",
                "prompt logging", "response logging", "wire payload", "insights content",
            ],
            disambiguation:
                "Data & Storage → Activity Log. When off, new Insights records keep metadata (destination, bytes, tokens, timing) but replace prompt/response/tool bodies with a withheld marker."
        ),
        .init(
            id: "privacy.activityLog.openInsights", tab: .settings, section: "Advanced",
            title: "Review Activity in Insights",
            keywords: ["open insights", "review activity", "audit", "export log", "verify chain"]),
        // MARK: Keys (W-keys-credentials slice 1)
        .init(
            id: "keys.overview",
            tab: .keys,
            title: "Keys",
            keywords: [
                "api key", "api keys", "token", "tokens", "secret", "secrets", "credentials", "sign-in", "sign in",
                "keychain", "replace key", "remove key", "plugin secrets", "agent secrets", "environment variable",
            ],
            disambiguation:
                "One list of every API key, token and sign-in Osaurus keeps (cloud models, tools and MCP, web search, voice, GitHub, plugins, agents). Keys stay where they were saved; this page shows whether each is set and lets you replace or remove it. Not Access Keys (Server)."
        ),
        // MARK: Privacy (W-privacy-filter stage 4; Activity Log entries above stay under General)
        .init(
            id: "privacy.tab",
            tab: .privacy,
            title: "Privacy",
            keywords: ["redaction", "filter", "scrub", "mask", "sensitive data", "custom rules", "pii"]
        ),
        .init(
            id: "privacy.filter.enabled",
            tab: .privacy,
            section: "Filter",
            title: "Scrub PII before sending to cloud providers",
            keywords: ["privacy filter", "scrub", "redact", "pii", "cloud", "enable filter"],
            subTab: "overview"
        ),
        .init(
            id: "privacy.filter.aiDetection",
            tab: .privacy,
            section: "Filter",
            title: "AI detection (on-device model)",
            keywords: ["ai detection", "on-device model", "names", "addresses", "secrets"],
            disambiguation: "Shown as incompatible on this Mac (needs Apple Silicon); pattern rules still work.",
            subTab: "overview"
        ),
        .init(
            id: "privacy.filter.skipCode",
            tab: .privacy,
            section: "Filter",
            title: "Skip Code Blocks",
            keywords: ["code blocks", "skip code", "fenced code", "inline code"],
            subTab: "overview"
        ),
        .init(
            id: "privacy.filter.alwaysApprove",
            tab: .privacy,
            section: "Filter",
            title: "Always Approve by Default",
            keywords: ["always approve", "review sheet", "skip review", "auto approve redaction"],
            subTab: "overview"
        ),
        .init(
            id: "privacy.filter.providers",
            tab: .privacy,
            section: "Per-Provider",
            title: "Per-Provider",
            keywords: ["per provider", "provider override", "filter per provider", "exempt provider"],
            subTab: "overview"
        ),
        .init(
            id: "privacy.filter.forget",
            tab: .privacy,
            section: "Conversation Privacy",
            title: "Forget Redactions in Every Conversation",
            keywords: ["forget redactions", "clear placeholders", "reset redactions"],
            subTab: "overview"
        ),
        .init(
            id: "privacy.filter.nonInteractive",
            tab: .privacy,
            section: "Advanced",
            title: "Require Review for Background Requests",
            keywords: [
                "non-interactive", "background requests", "http api review", "schedules review",
                "silent approve",
            ],
            subTab: "overview"
        ),
        .init(
            id: "privacy.rules.detectionPatterns",
            tab: .privacy,
            section: "Rules",
            title: "Detection Patterns",
            keywords: [
                "detection patterns", "built-in patterns", "phone numbers", "international phone", "email addresses",
                "urls", "account numbers", "credit card", "luhn", "regex layer",
            ],
            disambiguation:
                "Privacy → Rules → Detection Patterns. Per-category switches for the built-in regex detectors (phone, email, URL, card numbers). National ID formats such as SSN, NINO or Aadhaar live under Preset Rules, not here.",
            subTab: "rules"
        ),
        .init(
            id: "privacy.rules.regions",
            tab: .privacy,
            section: "Rules",
            title: "My Regions",
            keywords: [
                "my regions", "region", "country", "locale", "home region", "add region", "remove region",
                "detected region", "which country", "international", "country presets",
            ],
            disambiguation:
                "Privacy → Rules → My Regions. The countries whose ID / tax / health / bank number presets are on by default. Adding a region enables its presets; removing one never disables anything. Not the Preset Rules list itself and not the app language.",
            subTab: "rules"
        ),
        .init(
            id: "privacy.rules.presets",
            tab: .privacy,
            section: "Rules",
            title: "Preset Rules",
            keywords: [
                "preset rules", "presets", "country", "national id", "passport", "ssn", "social security",
                "nino", "aadhaar", "iban", "tax id", "vat", "driver's licence", "health number", "bank account",
                "api key", "secret", "aws key", "github token", "enable all", "disable all", "ip address",
                "bitcoin", "ethereum",
            ],
            disambiguation:
                "Privacy → Rules → Preset Rules. Ready-made patterns grouped My regions → Global → Other regions, each with Enable all / Disable all and a per-row switch. Not My Regions (which picks the countries) and not Custom Rules (which you write yourself).",
            subTab: "rules"
        ),
        .init(
            id: "privacy.rules.custom",
            tab: .privacy,
            section: "Rules",
            title: "Custom Rules",
            keywords: [
                "custom rules", "add rule", "regex", "pattern", "placeholder", "codename", "customer id",
                "rule builder", "my own pattern",
            ],
            disambiguation:
                "Privacy → Rules → Custom Rules. User-written patterns (regex or builder) with their own placeholder label. Not Preset Rules (ready-made, per country).",
            subTab: "rules"
        ),
        .init(
            id: "privacy.rules.test",
            tab: .privacy,
            section: "Rules",
            title: "Test Your Rules",
            keywords: [
                "test rules", "dry run", "preview redaction", "try sample", "what gets redacted", "tester",
            ],
            subTab: "rules"
        ),
        .init(
            id: "privacy.models",
            tab: .privacy,
            section: "Models",
            title: "Detection Model",
            keywords: ["privacy model", "pii model", "rampart", "install detection model", "on-device detector"],
            disambiguation:
                "Privacy → Models. Both on-device detectors need an Apple Silicon Mac and show as incompatible on this Mac; pattern rules still work.",
            subTab: "model"
        ),

        .init(
            id: "settings.general.maintenance", tab: .settings, section: "Reset",
            title: "Factory Reset", keywords: ["factory reset", "reset", "wipe", "erase", "maintenance"]),

        // MARK: Conversation
        .init(
            id: "settings.chat.smoothStreaming", tab: .chat, section: "Appearance",
            title: "Smooth Streaming",
            keywords: ["typewriter", "streaming pace", "token reveal", "smooth tokens"]),
        .init(
            id: "settings.chat.activityRollup", tab: .chat, section: "Appearance",
            title: "Group Thinking & Tool Activity",
            keywords: [
                "group thinking", "tool activity", "rollup", "worked for",
                "collapse tools", "activity row",
            ]),
        .init(
            id: "settings.chat.spellCheck", tab: .chat, section: "Appearance",
            title: "Check Spelling While Typing",
            keywords: ["spelling", "spell check", "spellcheck", "typos", "underline", "typing"]),
        .init(
            id: "settings.chat.keepAwakeForAgentRuns", tab: .chat, section: "Agent Sessions",
            title: "Keep Mac Awake While Agents Run",
            keywords: ["sleep", "awake", "caffeinate", "idle sleep", "power", "keep awake"]),
        .init(
            id: "settings.chat.titles", tab: .chat, section: "Behavior",
            title: "Automatically Name Chats", keywords: ["chat titles", "rename", "auto title"]),
        .init(
            id: "settings.chat.generateFollowUps", tab: .chat, section: "Behavior",
            title: "Suggest Follow-Up Questions",
            keywords: ["follow up", "followup", "suggestions", "next question", "prompts", "suggested"]),
        .init(
            id: "settings.chat.agentDescriptions", tab: .chat, section: "Behavior",
            title: "Fill In Missing Agent Descriptions",
            keywords: ["agent description", "purpose", "backfill", "orchestrator"]),
        .init(
            id: "settings.chat.clipboard", tab: .chat, section: "Behavior",
            title: "Clipboard Monitoring", keywords: ["clipboard", "paste", "grab selection"]),
        .init(
            id: "settings.chat.confirmDelete", tab: .chat, section: "Behavior",
            title: "Confirm Before Deleting Chats",
            keywords: [
                "delete chat", "delete confirmation", "confirm delete", "don't ask me again",
                "dont ask again", "delete prompt", "delete warning",
            ],
            disambiguation:
                "The confirmation shown when you delete a chat from the sidebar or a chat tab. Choosing Don't ask me again in that dialog turns this off; turn it back on here. Not the approval cards for tools that delete files."
        ),
        .init(
            id: "settings.chat.collapseLongPastes", tab: .chat, section: "Behavior",
            title: "Collapse Long Pastes",
            keywords: [
                "paste", "pasted", "pasted content", "long paste", "large paste",
                "paste chip", "paste attachment", "collapse", "dictation",
                "typewhisper", "insert as text", "composer", "input",
            ],
            disambiguation:
                "Controls what happens when you paste into the message box. Clipboard Monitoring is separate and only offers text you copied elsewhere."),
        .init(
            id: "settings.chat.newChatShortcut", tab: .chat, section: "Behavior",
            title: "⌘+N Starts a New Chat in the Current Window",
            keywords: [
                "cmd n", "command n", "new chat", "new window", "shortcut", "keyboard shortcuts",
                "key bindings",
            ],
            disambiguation:
                "With it on, New Window is ⇧⌘N. Every shortcut is listed in Help ▸ Keyboard Shortcuts (⌘/)."),
        .init(
            id: "settings.chat.memory", tab: .chat, section: "Behavior",
            title: "Enable Memory", keywords: ["memory", "remember", "recall", "pinned facts"],
            disambiguation: "Turns memory on or off for chats; the Memory tab has the details."),
        .init(
            id: "settings.work.permissions", tab: .chat, section: "Folder Tool Permissions",
            title: "Folder Tool Permissions",
            keywords: ["file", "shell", "git", "write", "delete", "approve", "folder tools", "permissions"],
            disambiguation: "Approvals for folder file, shell and git tools, not macOS permissions."),
        .init(
            id: "settings.chat.thinkingDisplay", tab: .chat, section: "Advanced",
            title: "Expand Thinking While Streaming",
            keywords: [
                "thinking", "reasoning", "expand thinking", "show thinking",
                "chain of thought",
            ]),
        .init(
            id: "settings.chat.compactionModel", tab: .chat, section: "Advanced",
            title: "Compaction Model",
            keywords: [
                "compaction", "compact", "summarize", "context", "summary model",
                "compact conversation", "fallback", "context full",
            ],
            disambiguation: "Which model writes the summary. Unset means the chat's current model."),
        .init(
            id: "settings.chat.autoCompact", tab: .chat, section: "Advanced",
            title: "Compact Long Chats Automatically",
            keywords: [
                "auto compact", "automatic compaction", "compact automatically", "summarize",
                "context full", "tool chain", "85%", "extra request", "paid",
            ],
            disambiguation: "Off by default. May send an extra, possibly paid, request to the compaction model."),
        .init(
            id: "settings.chat.systemPrompt", tab: .chat, section: "Advanced",
            title: "System Prompt", keywords: ["instructions", "persona", "orchestrator prompt"],
            disambiguation: "Used by the Orchestrator when it has no prompt of its own."),
        .init(
            id: "settings.chat.temperature", tab: .chat, section: "Advanced",
            title: "Temperature", keywords: ["creativity", "randomness", "sampling"],
            disambiguation: "The Orchestrator's fallback; agents have their own."),
        .init(
            id: "settings.chat.maxTokens", tab: .chat, section: "Advanced",
            title: "Max Tokens", keywords: ["output length", "response length", "limit"]),
        .init(
            id: "settings.chat.contextLength", tab: .chat, section: "Advanced",
            title: "Context Length", keywords: ["context window", "history", "tokens"]),
        .init(
            id: "settings.chat.contextLengthCap", tab: .chat, section: "Advanced",
            title: "Context Window Cap",
            keywords: ["context window", "limit", "lower", "tokens", "cap"],
            disambiguation:
                "Lowers every model's chat window. A custom agent can set a lower cap of its own (agents[].generation_settings.context_length_cap); the tighter of the two applies. Not Context Length, which is only the window assumed for models that report none."),
        .init(
            id: "settings.chat.topP", tab: .chat, section: "Advanced",
            title: "Top P Override", keywords: ["top p", "nucleus", "sampling"]),
        .init(
            id: "settings.chat.maxToolAttempts", tab: .chat, section: "Advanced",
            title: "Max Tool Attempts", keywords: ["tool calls", "loop", "retries", "tool limit"]),

        // MARK: Developer Tools › Server
        .init(
            id: "server.cli", tab: .server, section: "Connect Apps",
            title: "Command Line Tool", keywords: ["cli", "terminal", "symlink", "install"],
            subTab: "connectApps"),

        // MARK: Themes, Credits, Identity, Permissions
        .init(
            id: "themes.overview", tab: .themes, title: "Themes",
            keywords: ["appearance", "colors", "dark mode", "light mode", "fonts", "accent"]),
        .init(
            id: "themes.borders.color", tab: .themes, section: "Borders & Effects", title: "Border Color",
            keywords: ["default border color", "popover border", "model picker border", "credits border"]),
        .init(
            id: "themes.borders.width", tab: .themes, section: "Borders & Effects", title: "Border Width",
            keywords: [
                "default border width", "menu border width", "popover border width", "model picker border width",
                "credits border width",
            ]),
        .init(
            id: "themes.borders.opacity", tab: .themes, section: "Borders & Effects", title: "Border Opacity",
            keywords: [
                "default border opacity", "dropdown border opacity", "popover opacity", "popover border opacity",
                "model picker border opacity", "credits border opacity",
            ]),
        .init(
            id: "themes.typography.smallBody", tab: .themes, section: "Text & Fonts", title: "Small body",
            keywords: ["small body size", "small text", "font size", "compact controls", "model list", "model picker"],
            disambiguation: "Compact controls and model lists"),
        .init(
            id: "themes.create", tab: .themes, title: "Create Theme",
            keywords: ["custom theme", "theme editor", "new theme"]),
        .init(
            id: "credits.balance", tab: .credits, title: "Wallet",
            keywords: ["credits", "wallet", "top up", "add credits", "billing"]),
        .init(
            id: "credits.router", tab: .credits, title: "Osaurus Router",
            keywords: ["router", "hosted models", "turn off router"]),
        .init(
            id: "credits.premiumSearch", tab: .credits, title: "Web search",
            keywords: ["premium search", "search credits", "wallet"]),
        .init(
            id: "credits.activity", tab: .credits, title: "Recent activity",
            keywords: ["usage", "requests", "cost", "cached input", "export diagnostics"]),
        .init(
            id: "identity.address", tab: .identity, title: "Master Address",
            keywords: ["identity", "address", "keys", "agent address"]),
        .init(
            id: "identity.recovery", tab: .identity, title: "View recovery phrase",
            keywords: ["recovery phrase", "24 words", "backup identity", "seed"]),
        .init(
            id: "identity.restore", tab: .identity, title: "Restore from recovery phrase",
            keywords: ["restore identity", "another mac", "import identity"]),
        .init(
            id: "permissions.overview", tab: .permissions, title: "Permissions",
            keywords: ["accessibility", "screen recording", "calendar", "contacts", "microphone", "tcc"],
            disambiguation: "macOS system permissions for Osaurus."),

        // Controls whose views already carry upstream's landing anchors
        // (`settingsLandingAnchor`) but had no entry, so search could not find
        // them (W-settings-ux-2950 stage 1). Ids and keywords follow upstream
        // #2950-era entries; titles are the strings Intel's views show.
        // MARK: Mobile (Osaurus Connect)
        .init(
            id: "settings.connect.pairing", tab: .connect, section: "Pair an iPhone",
            title: "Generate Pairing Code",
            keywords: [
                "iphone", "ios", "ipad", "mobile", "phone", "pair", "pairing code", "6 digit",
                "iosaurus", "remote", "osaurus connect",
            ]),
        .init(
            id: "settings.connect.pairedDevice", tab: .connect, section: "Paired iPhone",
            title: "Paired iPhone",
            keywords: ["unpair", "revoke phone", "paired device", "remove iphone", "mobile access"]),
        .init(
            id: "settings.connect.reachAnywhere", tab: .connect, section: "Availability",
            title: "Reach From Anywhere",
            keywords: ["relay", "remote access", "away from home", "cellular", "tunnel", "outside network"]),
        .init(
            id: "settings.connect.keepAwake", tab: .connect, section: "Availability",
            title: "Keep Mac Awake for Paired iPhone",
            keywords: ["sleep", "awake", "reachable", "phone", "remote", "idle sleep"]),
        .init(
            id: "settings.connect.continuePhoneChats", tab: .connect, section: "On This Mac",
            title: "Continue Phone Chats on This Mac",
            keywords: [
                "handoff", "continue", "resume", "iphone", "phone", "bring to front", "focus", "come back",
                "return", "unlock",
            ]),
        // MARK: Approvals (`W-attention-center`, `W-notification-routing`)
        .init(
            id: "approvals.list", tab: .approvals, title: "Approvals",
            keywords: [
                "inbox", "needs you", "waiting", "pending", "approve", "allow", "deny", "approve the rest",
                "tool approval", "permission",
            ]),
        .init(
            id: "approvals.notifications", tab: .approvals, section: "Approvals", title: "How you are notified",
            keywords: [
                "notifications", "alerts", "desktop notification", "banner", "routing", "in the app",
                "background", "agent notifications", "questions", "notifications are off", "turn on notifications",
            ]),
        // MARK: Tasks (`W-task-queue`)
        .init(
            id: "tasks.list", tab: .tasks, title: "Tasks",
            keywords: [
                "queue", "background", "running", "waiting", "stop", "cancel", "schedule runs", "jobs",
                "background runs", "history",
            ]),
        .init(
            id: "tasks.pause", tab: .tasks, section: "Tasks", title: "Pause Queue",
            keywords: ["pause", "resume", "hold", "stop new runs", "max waiting", "limit"]),
        .init(
            id: "tasks.maxConcurrent", tab: .tasks, section: "Tasks", title: "Max Concurrent Tasks",
            keywords: ["background tasks", "parallel", "at once", "limit", "concurrency", "slots"]),
        .init(
            id: "tasks.stale", tab: .tasks, section: "Tasks", title: "Stale",
            keywords: ["stale", "heartbeat", "lease", "stuck", "hung", "mark as failed"]),
        // MARK: Computer Use
        .init(
            id: "computerUse.enable", tab: .computerUse, title: "Computer Use",
            keywords: [
                "screen control", "cursor", "automation", "accessibility", "per-app",
                "autonomy", "app allowlist", "computer use", "mouse", "keyboard", "cloud vision",
            ]),
        .init(
            id: "computerUse.maxSteps", tab: .computerUse, section: "Staying in Control", title: "Max Steps per Run",
            keywords: [
                "step limit", "max steps", "max_steps", "step cap", "stops after 50 steps",
                "computer use steps", "run length", "long task",
            ],
            disambiguation:
                "How many actions one Computer Use run may take (10–300, default 50). It is the default and the ceiling: an agent can ask for fewer steps, never more. A run that reaches it stops and returns its progress so the agent can continue. Not Chat's Max Tool Attempts, which limits the chat's own tool calls."
        ),
        // MARK: Browser Use
        .init(
            id: "browser.enable", tab: .browser, title: "Turn it on",
            keywords: [
                "browser", "web", "browse", "browser use", "per agent", "enable browser", "session", "sign in",
                "login", "cookies", "webkit",
            ]),
        .init(
            id: "browser.sessions", tab: .browser, title: "Sessions",
            keywords: ["browser sessions", "profiles", "signed in", "reset browser", "browsing data"]),
        .init(
            id: "browser.maxSteps", tab: .browser, section: "Runs", title: "Max Steps per Run",
            keywords: [
                "step limit", "max steps", "max_steps", "step cap", "browser use steps", "run length",
                "long task",
            ],
            disambiguation:
                "How many actions one Browser Use run may take (10–300, default 50). It is the default and the ceiling: an agent can ask for fewer steps, never more. A run that reaches it stops and returns its progress so the agent can continue. Not Chat's Max Tool Attempts, which limits the chat's own tool calls."
        ),
        // MARK: Identity, Web Search, Server, Voice extras
        .init(
            id: "identity.osaurusId", tab: .identity, title: "Osaurus ID",
            keywords: ["osaurus id", "handle", "username", "profile", "display name", "bio", "claim", "public name"]),
        .init(
            id: "search.providers", tab: .search, section: "Web Search", title: "Built-in Sources",
            keywords: [
                "search providers", "web search", "search engine", "tavily", "exa", "brave", "serper", "kagi",
                "duckduckgo", "bing", "api key", "internet",
            ]),
        .init(
            id: "search.tryIt", tab: .search, section: "Web Search", title: "Try it",
            keywords: ["test search", "test query", "search playground", "try search"]),
        .init(
            id: "search.routing", tab: .search, section: "Advanced", title: "Category preferences",
            keywords: ["fallback", "ranking", "routing", "news", "images", "priority", "provider order"]),
        .init(
            id: "server.codexCLI", tab: .server, section: "Connect Apps", title: "Use with Codex CLI",
            keywords: ["codex", "openai codex", "config.toml", "codex home", "cli", "add to codex"],
            subTab: "connectApps"),
        .init(
            id: "voice.stt.model", tab: .voice, section: "Setup", title: "Speech Recognition",
            keywords: ["transcription model", "speech model", "apple speech", "dictation", "requirement"],
            subTab: "Setup"),
        .init(
            id: "voice.stt.confirmation", tab: .voice, section: "Transcription", title: "Confirmation Delay",
            keywords: ["confirmation", "cancel window", "delay before send"], subTab: "Transcription"),
        .init(
            id: "voice.stt.silence", tab: .voice, section: "Transcription", title: "Silence Timeout",
            keywords: ["silence", "timeout", "close voice input", "inactivity"], subTab: "Transcription"),
        .init(
            id: "voice.tts.rate", tab: .voice, section: "Text to Speech", title: "Speed",
            keywords: ["speaking rate", "speech rate", "faster", "slower", "tts speed", "read aloud"],
            subTab: "Text To Speech"),

        // MARK: Models and agents
        .init(
            id: "providers.overview", tab: .providers, title: "Cloud Models",
            keywords: ["providers", "api key", "openai", "deepseek", "anthropic", "router", "remote models"]),

        // MARK: Model Defaults (upstream 1.x, which model Osaurus uses for each kind of job)
        .init(
            id: "modelDefaults.overview", tab: .modelDefaults, title: "Model Defaults",
            keywords: [
                "default model", "default models", "which model", "model for", "fallback model",
                "background model", "model roles",
            ],
            disambiguation: "One page for the model choices. Agents can override these."),
        .init(
            id: "modelDefaults.orchestrator", tab: .modelDefaults, section: "Text", title: "Orchestrator Model",
            keywords: ["default agent model", "default chat model", "new agent model", "main chat"]),
        .init(
            id: "modelDefaults.coreModel", tab: .modelDefaults, section: "Text", title: "Core Model",
            keywords: [
                "default model", "background model", "titles", "chat titles", "follow up", "memory model",
                "agent descriptions", "transcript cleanup", "utility model",
            ]),
        .init(
            id: "modelDefaults.compactionModel", tab: .modelDefaults, section: "Text", title: "Compaction Model",
            keywords: ["compaction", "compact", "summarize", "summary model", "context full"]),
        .init(
            id: "modelDefaults.subagent", tab: .modelDefaults, section: "Subagents", title: "Subagent Model",
            keywords: ["delegation model", "spawn model", "subagents", "model override", "helper model"]),
        .init(
            id: "modelDefaults.imageGeneration", tab: .modelDefaults, section: "Images & Video",
            title: "Image Generation Model",
            keywords: ["default image model", "text to image", "generate image", "server api", "venice"]),
        .init(
            id: "modelDefaults.textToSpeech", tab: .modelDefaults, section: "Speech",
            title: "Text-to-Speech Model",
            keywords: ["tts model", "speech model", "voice model", "read aloud"]),
        .init(
            id: "modelDefaults.embedding", tab: .modelDefaults, section: "Search & Memory",
            title: "Memory Search Model",
            keywords: ["embedding model", "embedder", "vector search", "semantic search", "potion"]),
        .init(
            id: "orchestrator.prompt", tab: .orchestrator, title: "System Prompt",
            keywords: ["orchestrator", "default agent", "instructions"]),
        .init(
            id: "orchestrator.delegation", tab: .orchestrator, title: "Delegation",
            keywords: ["delegate", "subagents", "targets", "roster"]),
        .init(
            id: "orchestrator.delegation.addAllAgents", tab: .orchestrator, title: "Add all agents",
            keywords: [
                "add all agents", "empty allowlist", "allowed custom agents", "cannot delegate",
                "orchestrator cannot delegate", "restore delegation", "agents not in list",
            ],
            disambiguation:
                "Shown only while no custom agent is allowed; allows every listed agent (their models still need to be admitted)."),
        .init(
            id: "orchestrator.runtime", tab: .orchestrator, section: "Runtime", title: "Runs on",
            keywords: [
                "orchestrator runtime", "default agent runtime", "run orchestrator on claude code",
                "claude code", "harness", "built-in",
            ],
            disambiguation:
                "Where the Orchestrator runs: Osaurus itself or a runtime from Settings → Agent Runtimes. Custom agents set theirs in Agents → Configure → Runtime."),
        .init(
            id: "orchestrator.claudeCode", tab: .orchestrator, section: "Claude Code Options",
            title: "Use Osaurus Tools",
            keywords: [
                "orchestrator claude code", "default agent claude code", "osaurus tools", "mcp bridge",
                "allow osaurus configuration changes", "allow file changes", "allow shell commands",
                "claude model", "claude effort", "execution mode", "text only",
            ],
            disambiguation:
                "Shown only when the Default agent runs on Claude Code. Custom agents set theirs in Agents → Configure. Declarative block: `claude_code` on default_agent."),
        .init(
            id: "orchestrator.declarative", tab: .orchestrator, title: "Declarative Configuration",
            keywords: ["osaurus config", "configuration", "yaml", "apply plan"]),
        .init(
            id: "agents.overview", tab: .agents, title: "Agents",
            keywords: ["create agent", "new agent", "agent settings", "abilities", "database", "bundles"]),
        .init(
            id: "agents.actionBar", tab: .agents, section: "Empty State", title: "Action Bar",
            keywords: ["starter prompts", "starters", "quick actions", "quick_actions", "action icon"],
            disambiguation:
                "Custom agent → General → Action Bar: the starter buttons of a new chat with this agent; a click fills the message field with the starter's prompt. Declarative key: `quick_actions` on agents[] (label, prompt, icon); from a chat it only adds, at most 4 per apply and 8 per agent."
        ),
        .init(
            id: "agents.actionBar.suggestPrompts", tab: .agents, section: "Empty State", title: "Suggest Prompts",
            keywords: ["suggest starters", "generate starters", "generate prompts", "starter ideas"],
            disambiguation:
                "Custom agent → General → Action Bar: opens an Osaurus chat with a request for new starters, ready to send. Nothing is sent or changed until the person sends it and approves the plan."
        ),
        .init(
            id: "agents.toolApprovals", tab: .agents, section: "Tools", title: "Tool Approvals",
            keywords: [
                "tool approvals", "approval card", "never ask", "ask before running", "approvals off",
                "skip approvals", "agent approvals",
            ],
            disambiguation:
                "Per custom agent (Agents → the agent → Tools): Use Global Setting, Ask, or Never Ask. Never Ask only skips the card for ordinary tools; spending, secrets, configuration, network access, Computer Use, delegation, send and delete confirmations and destructive MCP tools still ask. The global switch is Tools & MCP → All Tools."
        ),
        .init(
            id: "agents.toolPolicies", tab: .agents, section: "Tools", title: "Per-Tool Policies",
            keywords: ["tool policy", "allow automatically", "block tool", "per agent tool permission", "ask first"],
            disambiguation:
                "Overrides one tool's Allow automatically / Ask / Block for a single custom agent, on its Tools tab. The global per-tool policy is Tools & MCP → All Tools."
        ),

        // MARK: Agent runtimes (upstream #3175 / #3180 / #3293, W-harness-runtimes stage 5)
        // Upstream #3697 Advanced tab (batch 1: index only; the page still shows these
        // under Configure, so the landing helper has nothing to scroll to yet).
        .init(
            id: "agents.generation.overrides", tab: .agents, section: "Advanced", title: "Generation Overrides",
            keywords: ["temperature", "max tokens", "top p", "sampling", "per agent generation", "inherit"],
            disambiguation:
                "Per custom agent (Advanced): overrides the global generation settings for this agent only. The global values are Conversation → Advanced."
        ),
        .init(
            id: "agents.deleteData", tab: .agents, section: "Advanced", title: "Delete All Data",
            keywords: ["wipe agent", "clear agent chats", "clear agent memory", "danger zone"],
            disambiguation: "Per custom agent: removes its chats and memory but keeps the agent."
        ),
        .init(
            id: "agents.delete", tab: .agents, section: "Advanced", title: "Delete Agent",
            keywords: ["remove agent", "danger zone"],
            disambiguation: "Per custom agent: deletes the agent itself."
        ),
        .init(
            id: "agents.memory.scope", tab: .agents, section: "Abilities", title: "Memory Scope",
            keywords: [
                "memory scope", "agent only memory", "shared memory", "private memory", "separate memory",
                "isolate memory", "per agent memory", "memory between agents", "search memory scope",
            ],
            disambiguation:
                "Per custom agent (Abilities, under the Memory switch): Shared lets the agent search every agent's memory; This agent only limits recall and search to what that agent saved itself. Your Identity profile (Memory) stays shared."
        ),
        .init(
            id: "agents.runtime", tab: .agents, section: "Runtime", title: "Runs on",
            keywords: [
                "runtime", "agent runtime", "harness", "external harness", "claude code", "pi", "pi rpc",
                "built-in loop", "osaurus built-in", "run agent on claude code", "manage runtimes",
                "switch runtime", "switch to claude code", "model picker runtime",
            ],
            disambiguation:
                "Per-agent choice between Osaurus's own loop and a registered harness (Configure tab → Runtime). The chat model picker lists the same runtimes as columns; picking one there changes this setting. Register or test harnesses under Agents → Runtimes. A runtime only runs when you choose it here or in the picker."
        ),
        .init(
            id: "agents.model.locked", tab: .agents, section: "Model", title: "Lock Model",
            keywords: [
                "lock model", "required model", "pin model", "hide model picker", "fixed model",
                "model_locked", "strictness always",
            ],
            disambiguation:
                "Custom agent, Configure, Model. On: chats with this agent always use its model, the chat model picker becomes a fixed lock chip, and a missing model or provider fails the turn instead of falling back. Templates whose main model is `strictness: always` turn it on at install. Declarative key: `model_locked` on agents[]."
        ),
        .init(
            id: "agents.claudeCode.model", tab: .agents, section: "Claude Code Options", title: "Claude model",
            keywords: ["claude code model", "sonnet", "opus", "haiku", "model alias"],
            disambiguation:
                "Shown only when the agent's runtime is Claude Code. The Claude Code column of the chat model picker sets the same value."
        ),
        .init(
            id: "agents.claudeCode.effort", tab: .agents, section: "Claude Code Options", title: "Claude effort",
            keywords: [
                "claude code effort", "effort", "thinking effort", "reasoning effort", "thinking level",
                "extra high", "xhigh", "max effort", "--effort",
            ],
            disambiguation:
                "Shown only when the agent's runtime is Claude Code. Passed to the CLI as `--effort`; Default leaves Claude Code on its own per-model default. Not the chat composer's reasoning control for built-in-loop models."
        ),
        .init(
            id: "agents.claudeCode", tab: .agents, section: "Claude Code Options", title: "Allow file changes",
            keywords: [
                "execution mode", "text only", "allow shell commands", "bash",
                "allow osaurus configuration changes", "claude code permissions", "claude code tools",
            ],
            disambiguation:
                "Claude Code permission switches on an agent whose runtime is Claude Code. File changes are scoped to the chat folder; shell commands can't be confined."
        ),
        .init(
            id: "agents.claudeCode.osaurusTools", tab: .agents, section: "Claude Code Options",
            title: "Use Osaurus Tools",
            keywords: [
                "osaurus tools", "allow osaurus read tools", "mcp bridge", "claude code osaurus tools",
                "claude code plugins", "osaurus_inspect",
            ],
            disambiguation:
                "Shown only when the agent's runtime is Claude Code. Hands Claude the tools this agent already has in Osaurus (its own tool settings decide which) over an MCP bridge, run with Osaurus's approvals. Off by default. Declarative key: `claude_code.osaurus_tools`."
        ),
        .init(
            id: "agentRuntimes.overview", tab: .agentRuntimes, title: "Agent Runtimes",
            keywords: [
                "runtimes", "harness", "harnesses", "external agent", "claude code", "pi", "pi rpc", "rpc mode",
                "agent backend", "pluggable",
            ]),
        .init(
            id: "agentRuntimes.add", tab: .agentRuntimes, title: "Add Runtime",
            keywords: [
                "new runtime", "register harness", "executable", "arguments", "environment", "protocol",
                "session id", "chat id placeholder", "system prompt file",
            ]),
        .init(
            id: "agentRuntimes.list", tab: .agentRuntimes, title: "Test",
            keywords: [
                "test runtime", "check harness", "get_state", "sign in", "claude code sign in", "claude login",
                "edit runtime", "delete runtime",
            ],
            disambiguation: "Per-runtime Test, Sign In (Claude Code), Edit, and Delete buttons in Agents → Runtimes."),
        .init(
            id: "agentRuntimes.safety", tab: .agentRuntimes, title: "How runtimes work",
            keywords: ["harness permissions", "confine", "harness sandbox", "harness folder", "osaurus_agent_token"]),

        // MARK: Capabilities
        .init(
            id: "search.overview", tab: .search, title: "Web Search",
            keywords: ["search providers", "brave", "tavily", "api key", "internet"]),
        .init(
            id: "search.custom", tab: .search, title: "Add custom provider",
            keywords: ["rest api", "custom search", "json definition"]),
        .init(
            id: "knowledge.overview", tab: .knowledge, title: "Knowledge",
            keywords: ["documents", "collections", "rag", "folders", "index"]),
        // Landing anchors live on `ProjectsView`.
        .init(
            id: "projects.overview", tab: .projects, title: "Projects",
            keywords: ["project", "group chats", "project settings", "manage projects"]),
        .init(
            id: "projects.new", tab: .projects, title: "New Project",
            keywords: ["create project", "add project"]),
        .init(
            id: "projects.name", tab: .projects, section: "General", title: "Name",
            keywords: ["project name", "rename project"]),
        .init(
            id: "projects.defaultAgent", tab: .projects, section: "General", title: "Default Agent",
            keywords: ["project agent"]),
        .init(
            id: "projects.instructions", tab: .projects, title: "Instructions",
            keywords: ["project instructions", "project prompt", "shared instructions"]),
        .init(
            id: "projects.knowledge", tab: .projects, title: "Knowledge",
            keywords: ["project knowledge", "project collections"]),
        .init(
            id: "projects.workingFolder", tab: .projects, title: "Working Folder",
            keywords: ["project folder"]),
        .init(
            id: "projects.sharedMemory", tab: .projects, title: "Shared Memory",
            keywords: ["project memory"]),
        .init(
            id: "projects.delete", tab: .projects, section: "Danger Zone", title: "Delete Project",
            keywords: ["remove project"]),
        .init(
            id: "memory.budget", tab: .memory, title: "Memory Budget",
            keywords: ["memory", "recall", "tokens"]),
        .init(
            id: "memory.retention", tab: .memory, title: "Episode Retention",
            keywords: ["episodes", "days", "forget"]),
        .init(
            id: "memory.embeddings", tab: .memory, title: "Embeddings",
            keywords: ["on-device", "vector", "semantic"]),
        .init(
            id: "memory.distillation", tab: .memory, title: "Distillation",
            keywords: ["summaries", "pinned facts", "backfill"]),
        .init(
            id: "memory.clear", tab: .memory, title: "Clear All Memory",
            keywords: ["delete memory", "wipe", "forget everything"]),
        .init(
            id: "tools.overview", tab: .tools, title: "Tools & MCP",
            keywords: ["tool permissions", "ask", "deny", "auto", "mcp", "approval", "tool catalog", "tools"]),
        // Upstream #2950 Tools & MCP tabs (subTab = ToolsTab raw value).
        .init(
            id: "tools.services", tab: .tools, section: "Services", title: "Services",
            keywords: ["mcp services", "mcp servers", "connections", "connected services", "remote tools", "mcp"],
            subTab: "Services"),
        .init(
            id: "tools.addService", tab: .tools, section: "Services", title: "Add Service",
            keywords: ["add mcp", "add connection", "add provider", "connect service", "new mcp server"],
            subTab: "Services"),
        .init(
            id: "tools.directory", tab: .tools, section: "Services", title: "Directory",
            keywords: [
                "browse services", "mcp directory", "discover mcp", "provider catalog", "custom server",
                "connectors", "legal connectors", "accounting connectors", "finance connectors",
                "healthcare connectors", "quickbooks", "xero", "docusign", "google drive", "gmail", "slack",
                "dropbox", "gusto", "microsoft 365", "outlook", "harvey",
            ],
            subTab: "Services"),
        .init(
            id: "tools.allTools", tab: .tools, section: "All Tools", title: "All Tools",
            keywords: ["tool list", "per tool permission", "auto ask deny", "enable tools", "disable tools"],
            subTab: "All"),
        .init(
            id: "tools.autoAllowAll", tab: .tools, section: "All Tools", title: "Auto-Allow All Tool Calls",
            keywords: [
                "auto allow", "auto-allow", "allow all tools", "approve tools", "approval", "always allow",
                "never ask", "tool prompt",
            ],
            subTab: "All"),
        .init(
            id: "skills.overview", tab: .skills, title: "Skills",
            keywords: ["skill", "instructions", "github import"]),
        .init(
            id: "skills.suggest", tab: .skills, section: "Skills", title: "Let Agents Suggest Skills",
            keywords: ["suggest skills", "skill catalog", "find skills", "add skill", "recommend"]),
        .init(
            id: "commands.overview", tab: .commands, title: "Commands",
            keywords: ["slash commands", "shortcuts", "/"]),
        .init(
            id: "plugins.overview", tab: .plugins, title: "Plugins",
            keywords: ["extensions", "native plugins", "install"]),

        // MARK: Automation
        .init(
            id: "automations.overview", tab: .automations, title: "Automations",
            keywords: [
                "schedule", "schedules", "watcher", "watchers", "folder watcher", "cron", "recurring", "daily",
                "run now", "fsevents", "file changes", "feed", "rss",
            ]),

        // MARK: Developer tools
        .init(
            id: "server.url", tab: .server, section: "Overview", title: "Server URL",
            keywords: ["local server", "port", "api", "localhost", "address"], subTab: "Overview"),
        .init(
            id: "server.whoCanConnect", tab: .server, section: "Overview", title: "Who Can Connect",
            keywords: ["who can reach", "network access", "this mac only", "security"], subTab: "Overview"),
        .init(
            id: "server.relays", tab: .server, section: "Overview", title: "Relays",
            keywords: ["relay", "tunnel", "public url", "internet", "agent.osaurus.ai"], subTab: "Overview"),
        .init(
            id: "server.accessKeys", tab: .server, section: "Network & Access", title: "Access Keys",
            keywords: ["api keys", "tokens", "authentication", "revoke"], subTab: "accessKeys"),
        .init(
            id: "server.requestLimits", tab: .server, section: "Network & Access",
            title: "Max Request Body (MB)",
            keywords: ["request limits", "body size", "payload", "413", "pairing body"],
            subTab: "requestLimits"),
        .init(
            id: "server.connection.port", tab: .server, section: "Network & Access", title: "Listening Port",
            keywords: ["port", "host", "bind", "1337"], subTab: "connection"),
        .init(
            id: "server.connection.expose", tab: .server, section: "Network & Access", title: "Expose to Network",
            keywords: ["network", "lan", "0.0.0.0", "127.0.0.1", "other devices", "local network"],
            subTab: "connection"),
        .init(
            id: "server.cors", tab: .server, section: "Network & Access", title: "Allowed Origins (CORS)",
            keywords: ["cors", "browser origin", "allowed origins"], subTab: "connection"),
        .init(
            id: "server.proxy", tab: .server, section: "Network & Access", title: "Proxy URL",
            keywords: ["proxy", "socks", "http proxy", "network proxy"], subTab: "globalProxy"),
        .init(
            id: "server.localAccessKey", tab: .server, section: "Network & Access",
            title: "Require an access key for local apps",
            keywords: [
                "local access key", "local api key", "require key locally", "loopback auth", "localhost key",
                "authentication", "browser origin",
            ],
            subTab: "connection"),
        .init(
            id: "server.endpoints", tab: .server, section: "API Reference", title: "API Endpoints",
            keywords: ["openai compatible", "rest", "documentation", "test endpoint"], subTab: "API Reference"),
        .init(
            id: "sandbox.overview", tab: .sandbox, title: "Sandbox",
            keywords: [
                "isolation", "container", "seatbelt", "network access", "background processes",
                "self-test", "workspace folder",
            ]),
        .init(
            id: "insights.overview", tab: .insights, title: "Insights",
            keywords: [
                "logs", "requests", "latency", "tokens", "diagnostics",
                "analytics", "usage", "charts", "metrics", "activity log", "audit log", "audit trail",
                "activity history", "what was sent to the cloud", "cloud egress", "local vs cloud",
                "web search log", "mcp call log", "export activity", "verify log", "tamper evident",
                "request history", "review activity",
            ],
            disambiguation:
                "The Insights tab is the activity log / audit dashboard: every model request, web search, URL fetch, MCP tool call, Router call and inbound API request, with Local/Cloud badges, filters, Verify and Export. Retention and content policy live under Data & Storage → Activity Log."),
        // MARK: Voice (subTab values are VoiceTab raw values; Intel titles)
        .init(
            id: "voice.stt.language", tab: .voice, section: "Recognition",
            title: "Recognition language",
            keywords: ["speech recognition", "apple speech", "dictation", "transcription", "language"],
            subTab: "Models"),
        .init(
            id: "voice.stt.server", tab: .voice, section: "Recognition",
            title: "Use Apple's servers when needed",
            keywords: ["apple servers", "server recognition", "privacy", "on device"],
            subTab: "Models"),
        // Upstream #2950: Speech To Text split into Chat Voice and
        // Transcription; VAD Mode is titled Wake Word (raw values unchanged).
        .init(
            id: "voice.chat.enable", tab: .voice, section: "Chat Voice",
            title: "Enable Voice Input",
            keywords: ["microphone", "mic", "speak to chat", "voice input", "chat voice", "speech to text"],
            subTab: "Speech To Text"),
        .init(
            id: "voice.transcription.enable", tab: .voice, section: "Transcription",
            title: "Enable Transcription Mode",
            keywords: ["transcription mode", "dictation", "type with voice", "voice typing", "any app"],
            subTab: "Transcription"),
        .init(
            id: "voice.stt.hotkey", tab: .voice, section: "Transcription",
            title: "Activation Hotkey",
            keywords: [
                "dictation hotkey", "push to talk", "voice hotkey", "transcription mode", "dictate",
            ],
            subTab: "Transcription"),
        .init(
            id: "voice.stt.cleanup", tab: .voice, section: "Transcription",
            title: "Clean Up Transcription",
            keywords: ["filler words", "uh", "um", "post-process", "tidy"],
            subTab: "Transcription"),
        .init(
            id: "voice.stt.stopMode", tab: .voice, section: "Transcription",
            title: "Stop Mode",
            keywords: ["stop mode", "automatic", "manual", "finished speaking"],
            subTab: "Transcription"),
        .init(
            id: "voice.stt.pause", tab: .voice, section: "Transcription",
            title: "Pause Detection",
            keywords: ["pause", "auto stop", "auto send", "stop after silence"],
            subTab: "Transcription"),
        .init(
            id: "voice.stt.vad", tab: .voice, section: "Wake Word",
            title: "Wake Word",
            keywords: ["wake word", "always listening", "hey", "voice activation", "vad", "agent name"],
            subTab: "VAD Mode"),
        .init(
            id: "voice.setup.sensitivity", tab: .voice, section: "Setup",
            title: "Voice Sensitivity",
            keywords: ["sensitivity", "noise", "quiet speech"],
            subTab: "Setup"),
        .init(
            id: "voice.setup.input", tab: .voice, section: "Setup",
            title: "Audio Input",
            keywords: ["microphone", "input device", "system audio"],
            subTab: "Setup"),
        .init(
            id: "voice.tts.enable", tab: .voice, section: "Text to Speech",
            title: "Enable Text-to-Speech",
            keywords: ["tts", "read aloud", "speak", "speaker button", "speech synthesis"],
            subTab: "Text To Speech"),
        .init(
            id: "voice.tts.engine", tab: .voice, section: "Text to Speech",
            title: "Engine",
            keywords: ["tts engine", "system voices", "openai compatible tts"],
            subTab: "Text To Speech"),
        .init(
            id: "voice.tts.remote", tab: .voice, section: "Text to Speech",
            title: "OpenAI-Compatible Server",
            keywords: ["remote tts", "tts endpoint", "openai tts", "kokoro", "edge tts"],
            subTab: "Text To Speech"),
    ]
}
