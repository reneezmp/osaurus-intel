# Scope: Lessons, Wrapped, agent page reorg, #3795 (2026-12-16)

Read-only scoping by a Sonnet helper, reviewed by the lead. Renée asked (2026-12-16) to finish these open optional items, then build. Order chosen: #3795 small fix and agent page first, then Wrapped (seasonal: Dec 1 to Jan 2), then a trimmed Lessons. Linked from `UPSTREAM_AUDIT_1X_2026-12-14.md`.


SHAs: Lessons 0bcfaacc8 (#3650), 318f0e8b7 (#3668), 05df08ef2 (#3671); Wrapped 2b4ffa0bc (#3614), 47fe36b52 (#3633), bdf9f6a7d (#3652); Agent page f79a46f96 (#3697); 61b361192 (#3795).
Related later Lessons commits touching the same files: db420a094 (#3661 Private Cloud Chats lesson), 006048d2b (#3705), abdbcbb07 (#3727). Not in scope but would be needed for an up-to-date port.

Intel facts checked: Intel has NO Views/Home, Views/DesignSystem, Services/Onboarding, Services/Lessons/Wrapped, Resources/Lessons, no AgentCreatorController, InstalledWorkflowStore, SpaceBoardStore, WorkflowDraftStore, SyncService, EventManager, ThemedAlertDialog type, DeclaredReasoningEffort. It does have SettingsHighlightCoordinator, ChatWindowManager, ChatEmptyState, ChatModelPickerCard, AgentsView (8184 lines, heavily forked), SettingsSearchIndex, Services/Spaces (service only), AppleApps.

## 1. Lessons (#3650 + #3668 + #3671)
User value: a separate Lessons window that walks a new user through Osaurus: a learning plan (interview), step lists with a "Show Me" coach overlay that points at real UI anchors, and milestones (first chat, first agent, folder, workflow, space, widget...). Progress is tracked and shown on Home.
Size upstream: #3650 = 103 files, +7220/-3885 (7 Services/Lessons files ~1.5k lines, 5 Views/Lessons files ~1.7k lines, 13 JSON lesson files, Localizable.xcstrings +1444, tests, plus a rewrite that DELETES the old Home start card / DiscoveryCenter / FirstTask / LearnService). #3668 = 28 files, +1355 (adds Choosing Effort lesson; touches FloatingInputCard, ChatModelPickerCard, ThemedAlertDialog, DeclaredReasoningEffort). #3671 = 1 line-pair fix in LessonsWindowView.
Intel presence: nothing from the feature exists. Touchpoints that exist on Intel: ChatWindowManager/State, ChatEmptyState, FloatingInputCard, ChatModelPickerCard, SettingsHighlightCoordinator (upstream +54 lines), SettingsSearchIndex.
Prerequisites absent (blocking): LessonHost reads AgentCreatorController, InstalledWorkflowStore, WorkflowDraftStore, SpaceBoardStore, EventManager, Home widgets. Most lesson content (workflow, widget, space, customizing-home, connect-to-calendar/email/data, create-an-agent via creator chat) targets 1.x surfaces. The LessonCoach anchors need the DesignSystem/Home. The overall commit also assumes the 1.x onboarding removal (DiscoveryCenter/FirstTask) that Intel never had.
Can be adapted: LessonModels/Condition/Plan/ProgressStore/Catalog/Runner are pure Foundation (~1.3k lines) and portable; Host would need stubs for every missing store. Only ~4 of 13 lessons make sense on Intel (start-a-chat, picking-a-model, choosing-effort, maybe connect-to-calendar/email via AppleApps, scheduling-work).
Storage: LessonProgressStore uses UserDefaults only (no files, no DB, no schema bump). Safe for older builds.
Network/LLM: lessons-interview and "Get a Learning Plan" - check LessonRunner/LearnService: upstream removed LearnService (Router API) in #3650; interview appears to be local/static JSON. Any "Show Me" actions only open UI. No spending. Verify before port that no Router call remains (OsaurusRouterAPIClient changed +15/-66 lines in #3650, so Router types are touched; Intel keeps its Router consent gates).
Recommendation: DO NOT port as-is (mostly 1.x-only surface plus a Home rewrite). If wanted later: a trimmed "Lessons lite".
Plan if wanted (L, 4 batches):
 A. Pure model layer: Services/Lessons/{LessonModels,LessonCondition,LessonPlan,LessonProgressStore,LessonCatalog}.swift + Resources/Lessons JSON (start-a-chat, picking-a-model, choosing-effort, scheduling-work, index, interview) + README + LessonCatalogTests/CopyTests. Strip workflow/space/home/widget groups and conditions.
 B. LessonHost + LessonRunner against Intel stores only (ChatSessionsManager, AgentManager, SystemPermissionService, MCPProviderManager, Schedule), FakeLessonHost + LessonRunnerTests, SettingsHighlightCoordinator hold/release (+54 lines).
 C. Views/Lessons (Window, WindowView 969 lines, Coach 422, Anchors, RailButton) re-skinned to Intel theme (no DesignSystem), ChatWindowManager hook, entry point (Help menu or ChatEmptyState link), anchors in FloatingInputCard/ChatModelPickerCard.
 D. #3668 effort lesson (needs DeclaredReasoningEffort equivalent or skip), #3671 alert order, strings (de/ko/ru/zh), docs/FEATURE_PARITY, Rosy checklist.
Size: L, 4 batches; low user value on a single-user Intel fork.

## 2. Wrapped (#3614, #3633, #3652)
User value: a seasonal (Dec 1 - Jan 2) "year in review" story window: messages, streak, rhythm, top model, tools, agents leaderboard, local-vs-cloud split, shareable summary card, plus snowfall in chat and a greeting chip on the empty state. Debug builds are always in season.
Size upstream: 3 commits, 30 + 2 + 9 file touches; final = 13 Swift files (Services/Wrapped/WrappedStatsService 519 lines; Views/Wrapped x12, ~3.5k lines incl. WrappedView 883, WrappedSnowPile 492 and ~30KB) + 10 JPEG backdrops (~1.6 MB total) + Localizable.xcstrings +1978 + lint baseline tweaks. Hooks: AppDelegate (help menu item; #3652 removes 5 lines of it), ChatEmptyState (+13, greeting chip), ChatView (+29/+25, snow overlay, gated by WrappedWindow.isInSeason), FloatingInputCard +2.
Intel presence: none of the 13 files; ChatEmptyState/ChatView/FloatingInputCard exist (forked).
Prerequisites absent:
 - WrappedStatsService imports OsaurusSync and reads chats via SyncService.shared.core.conversations() (1.x sync store). Intel stores chats in ChatHistoryDatabase (+IntelChatHistoryWriter). The chat-stats half (addChatStats/addTurn/sessionObject/turnObject, ~150 lines) must be rewritten against ChatHistoryDatabase. Blocking but contained.
 - addDatabaseStats reads tasks.sqlite, workflow_runs, file_history, config_history, memory. OsaurusPaths on Intel has fileHistoryDatabaseFile and memoryDatabaseFile only; no tasksDatabaseFile / workflowRunsDatabaseFile / configHistoryDatabaseFile. Drop those stat lines (workflow runs, config snapshots, tasks) or map to Intel stores.
 - Uses a local WrappedSQLite helper with StorageKeyManager key (Intel has the same OsaurusSQLCipher + StorageKeyManager; fine) - read-only.
 - Views are SwiftUI + AppKit only, no DesignSystem; SettingsKitLint/ThemeLint baselines are 1.x tests (skip). Needs macOS 13 check: snow uses Canvas/TimelineView; verify any macOS 14 APIs (#available rule: fallback or hide).
Storage: no new files/DB/schema. One UserDefaults flag for "seen" greeting. Reads existing encrypted DBs read-only. No schema bump, no format change.
Network/LLM/spend: none seen (stats are local; share card is a rendered image, copy/save only). Verify no upload in WrappedShareCard before port.
Timing: season ends Jan 2. Anything shipped after that is dormant until Dec 1 2027 (debug always on). A release is only useful if it lands within ~2 weeks; otherwise port in Jan-Nov at leisure.
Recommendation: port, but optional and decorative. M, 3 batches:
 A. Stats: Services/Wrapped/WrappedStatsService.swift rewritten onto ChatHistoryDatabase (+ Intel paths), a WrappedStatsTests with fixture DB in temp root. (Highest-risk batch.)
 B. Views: Views/Wrapped/* (12 files) + 10 JPEGs into Package resources (check Package.swift resources/exclude), WrappedWindow, macOS 13 audit, hide Dino/others if they need newer APIs.
 C. Hooks and polish: AppDelegate Help-menu item, ChatEmptyState greeting chip, ChatView snow overlay (reduce-motion respect), #3633/#3652 fixes are folded in by porting the final upstream/main versions of the files rather than three commits; Localizable strings (5 locales; ~1978 xcstrings lines), docs + Rosy checklist.
Cheaper variant: batches A+B only, with a Help-menu entry and no snow/greeting chip (S-M, 2 batches).

## 3. Agent page reorganised (#3697)
User value: splits the long General tab into General (Identity, Model, System Prompt, Empty State, Action Bar, Follow-ups; Appearance merged in), Abilities (+Voice sub-tab), and a new Advanced tab (Response Metrics, Generation Overrides, Danger Zone); Delete actions move into the "..." menu; Shared chip on Identity.
Size upstream: 18 files, +441/-222: AgentsView +/-244, SettingsChips (new StatusChipButton), SettingsKitGallery, AgentChannelDestinationViews (Settings/), AgentDetailTabRoute, AgentAdvancedSettingsLanding, SettingsSearchIndex (+93), guides, strings, tests.
Intel presence: AgentsView exists but is a deep fork (diff vs upstream parent is 6070/-4333 lines). Intel's page uses a different structure: DetailTabGroup (General/Abilities/Connections/Automation/Memory) and its own DetailTab enum with configure, abilities, capabilities, subagents, customization (Appearance), network, connections, channels, sandbox, automation, memory, database. Upstream's page-tab model (general, abilities, appearance, sharing, automations, memory, database) is what #3697 edits, so the diff will not apply. Absent on Intel: AgentAdvancedSettingsLanding, SettingsChips.swift, Views/DesignSystem, AgentChannelDestinationViews, AgentChannelDestinationPresentation. AgentDetailTabRoute exists (the canonical set differs).
Blockers: none hard, but it is a re-implementation against Intel's layout, not a cherry-pick. Intel's Delete Agent / Delete All Data (AgentsView lines ~762, ~1651, ~5823) and customizationTabContent (line 2881) are the pieces to move.
Storage: none (UI/route only). Old deep links ("customization", "voice") must keep resolving: extend AgentDetailTabRoute.resolve with the same mapping; keep canonical set additive.
Network/spend: none.
Recommendation: port the intent only if the Intel page feels too long; M, 2 batches:
 A. Routing + model: add "advanced" (+ optional "voice") to AgentDetailTabRoute (customization -> configure mapping), AgentAdvancedSettingsLanding + test, SettingsSearchIndex subTab/disambiguation updates + self-find probe.
 B. AgentsView: merge Appearance into General, new Advanced tab (Response Metrics, Generation Overrides card, Danger Zone), delete actions in the ... menu, plus guide text and strings. Needs care with the 8k-line file; one agent, one file region at a time.
Size: M, 2 batches. Skip the Shared chip/StatusChipButton and channel-destination restyle (1.x channels not on Intel).

## 4. #3795 working folder stays connected while a chat restores (61b361192)
Upstream: 20 files, +815/-306; rewrites ChatFolderState (FolderAccess, FolderAccessIssue .loading/.unavailable, waiters/waitForAccess, injected prepare/index closures), adds ChatFolderBinding, ToolExecutionScope plumbing through ToolRegistry/FolderTools/Workflow/Capability tools, prompt composer changes.
Opinion: do not port the rewrite; a small targeted fix captures the visible benefit. Intel already has most of the behaviour: pendingRestore, contextWaitingForRestore(timeout:) used on the send path (ChatView 3927, 4017), restoreAndWait for delegated runs (ExecutionContext.swift:198).
Remaining gap: Folder/ChatFolderState.swift `restore(bookmark:path:)` (lines ~93-102) sets `context = nil` immediately. For the whole async tree scan the UI (FloatingInputCard folder chip at ~3601 `hasActiveFolder`, `rootPath`, ChatView 3192 guard) sees "no folder", and `FolderToolManager` tools are unscoped, so the chip flickers off / folder tools vanish on every chat switch or session restore.
Minimal change (~15 lines, one file + one chip tweak):
 1. In ChatFolderState add `@Published public private(set) var isRestoring = false`; set true in restore() when path non-empty, set false at the end of performPathRestore (success, failure and generation-superseded paths via defer, only when `generation == claimed`).
 2. In restore(): if `context?.rootPath.standardizedFileURL.path == standardized(path)`, keep `context` (do not nil it) and still run the rescan; otherwise nil it as today.
 3. FloatingInputCard line ~3601: treat `folderState.isRestoring || hasActiveFolder` as "has folder", showing `lastKnownPath` last component with a progress indicator instead of the empty/"Choose folder" state; keep Remove disabled while restoring.
 Add a PerChatFolderIsolation-style unit test for isRestoring and same-path restore. No on-disk change.
