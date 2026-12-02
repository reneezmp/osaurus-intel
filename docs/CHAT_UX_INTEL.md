# Chat UX batch on Intel (`W-chat-ux`)

The remaining `W-chat-ux` items from
[`INTEL_MISSING_FEATURES_BACKLOG.md`](INTEL_MISSING_FEATURES_BACKLOG.md),
ported from `upstream/main` in Renée's order (Insights → `W-chat-ux` → model
picker, 2026-10-01). Cross-block selection shipped earlier
([`CROSS_SELECTION_INTEL.md`](CROSS_SELECTION_INTEL.md)). Each slice notes
what Intel adapted; everything else is upstream verbatim.

## Composer: input history, "@" files, IME field

- **Input history:** ↑ on the composer's first line recalls this chat's
  earlier messages, newest first. ↓ on the last line walks back toward the
  draft you had. Consecutive duplicates collapse, sending resets the
  position, and switching chats drops it.
  - Files: `Models/Chat/ChatInputHistory.swift` (upstream).
  - `FloatingInputCard`: `inputHistoryProvider` / `inputHistoryKey`,
    `handleInputArrowUp/Down`.
  - `ChatContentView` passes `ChatInputHistory.entries(from: session.turns)`
    and the session id.
- **"@" file menu:** typing `@` lists the chat's work folder (home when
  none). Folders come first, dotfiles appear once a `.` is typed, and the
  list caps at 50 rows.
  - `@/…` and `@~/…` browse absolute and home paths.
  - ↑/↓/Return pick a row. A folder drills in; a file inserts its path and
    a space. Escape removes only the `@` token.
  - A folder macOS denied (TCC) offers **Grant Access** through an open
    panel.
  - The listing runs off the main actor.
  - Files: `Models/Chat/AtFileMenu.swift`, `Views/Chat/AtFileMenuPopup.swift`
    (Intel: single-value `onChange`).
  - The composer's commit, arrow and escape handlers are upstream's
    `handleInputCommit` / `handleInputArrowUp` / `handlePopupEscape`. The
    popup also suppresses window-closing Escape
    (`SlashCommandRegistry.isPopupVisible`).
- **IME-aware fields:** `Views/Common/IMEAwareTextField.swift` (upstream).
  `SearchField` now uses it, so the placeholder hides while a CJK
  composition is in progress (upstream's `SearchField`, verbatim).
- Tests: upstream `Tests/Chat/ChatInputHistoryTests.swift`. Intel
  `Tests/Chat/IntelChatUXTests.swift` covers the "@" resolver and lister;
  upstream ships no test for them.

## Follow-up suggestions

- After a clean reply, up to four next questions appear as tappable rows
  under it. Tapping one sends it. The rows clear on the next send, on stop
  or error, and on a chat switch or new chat. They aren't persisted.
- **On by default** (upstream, backlog decision 3f): Settings › Conversation
  › Behavior › **Suggest Follow-Up Questions**.
  `ChatConfiguration.generateFollowUpSuggestions` is stored in `chat.json`.
- Files, from upstream: `Views/Chat/FollowUpSuggestionsBar.swift`
  (verbatim) and `Services/Chat/FollowUpSuggestionService.swift` (prompt,
  parsing and limits verbatim).
- **Intel differences:**
  - Generation runs as one `ChatEngine.completeChat` on the Core Model,
    else the chat's model: the chat-title resolution. Upstream uses
    `CoreModelService`, which Intel doesn't compile.
  - The 30 s timeout is a task-group race.
  - Insights logs the request as `/internal/follow_up_suggestions`
    (source System).
  - No per-agent follow-up model (upstream `AgentFollowUpConfig`), so the
    Settings description leaves out upstream's "each agent can tailor…"
    sentence. `generateSuggestions(modelOverride:)` is kept for when the
    agent setting lands.
- Wiring (upstream shape):
  - `ChatSession.followUpSuggestions` / `followUpTurnId`,
    `maybeGenerateFollowUps()` (from `completeRunCleanup`),
    `clearFollowUpSuggestions()`, `sendFollowUp(_:)`.
  - A display-time `ContentBlockKind.followUpSuggestions` is inserted by
    `insertFollowUpSuggestionsIfNeeded`. The memoizer never caches it, and
    its id is `followups-<turn>`.
  - `NativeMessageCellView.configureAsFollowUpSuggestions` hosts the bar,
    with the height estimate and the entrance animation played once per
    chat (`shownFollowUpBlockIds`).
- Tests in `IntelChatUXTests`: parsing, the setting default and copy, the
  generation path through a fixture engine (with its Insights row), and no
  request without an answer.

## Compaction marker, dialog and model picker

- **Marker:** after a compaction, a thin divider ("Older messages
  summarized — ~Nk tokens reclaimed") sits below the last summarized
  message. Click it to read the summary the model now sees in place of
  the messages above; the tooltip names the model. It disappears on its own
  when an edit, regeneration or deletion retires the summary.
  - Files: `Views/Chat/NativeCompactionMarkerView.swift` (upstream; Intel
    fades with a plain alpha animation, as it has no `ExpandFade`).
  - `ContentBlockKind.compactionMarker` + `ContentBlock.compactionMarker`
    (id `compaction-<summary id>`), inserted at display time by
    `ChatSession.insertCompactionMarkerIfNeeded`, never cached.
  - The cell, kind tag and height estimate are upstream's.
- **Compaction model:** Settings › Conversation › Advanced › **Compaction
  Model** (search id `settings.chat.compactionModel`). Unset means the
  chat's current model, as upstream.
  - Stored in `chat.json` as `compactionModelProvider` /
    `compactionModelName`, the upstream keys.
  - `IntelContextCompaction.configuredModelIdentifier`,
    `effectiveModelIdentifier`, `usesChatModelFallback` and
    `saveConfiguredModel` are upstream's `ContextCompactionService` helpers.
  - The context popover's helper names the model the next run uses
    (upstream copy).
- **Progress state:** `ChatSession.compactionState`
  (`ContextCompactionUIState` with phases preparing → summarizing →
  applying, upstream types) replaces Intel's old `isCompacting` flag, which
  is now derived from it. `reset()` and loading another chat cancel a run
  in flight (upstream).
- **Dialog:** `Views/Chat/CompactionDialogView.swift` (upstream) opens only
  when no model is known: no compaction model and no chat model. Choosing
  one saves it as the compaction model and runs, with progress, the result
  and Retry in the dialog.
- **Intel differences:**
  - Automatic compaction is opt-in (2026-12-02, #3258): Settings >
    Conversation > Advanced > Compact Long Chats Automatically, off by
    default. When on, a chat doing tool work that reaches about 85% of the
    context budget is summarised between tool steps, once per run, by the
    compaction model (else the chat model). The usual marker appears and a
    toast names the model and the tokens freed; on failure a toast says it
    continues without compacting. With it off, compaction is only on
    request and the wrap-up notice stays. Code: `IntelRunCompaction`,
    `ChatExecutionContext.autoCompaction`; tests `IntelRunCompactionTests`.
  - No pre-send trigger (#136), so the dialog never shows for an auto run and
    `hasPendingSendAfterCompaction` is always false.
  - Outcomes outside the dialog stay toasts; upstream shows them as popover
    rows.
  - Copy drops the Privacy Filter (Intel has none) and "runs automatically
    near the limit". The Settings description names Intel's three triggers.
- Deleting a summarized response now adds upstream's warning line ("part of
  a conversation summary…"), which Intel had left out until compaction
  existed.
- Tests: `IntelContextCompactionTests` (model resolution, setting
  round-trip, phase order, the marker's place and its retirement, the
  no-model dialog, token formatting).

## Activity roll-up and expanding thinking while it streams

- **Roll-up:** a run of two or more thinking / tool steps (an agent loop
  across several assistant turns included) collapses into one **Worked**
  row with up to three step circles (green done, red failed, accent
  running, "+N" beyond that). While a step is live the title shimmers
  "Working". Expanded, it shows the steps, each still expandable, plus
  **Expand All / Collapse All**.
  - Settings › Conversation › Appearance › **Group Thinking & Tool
    Activity**, on by default (upstream). `UserDefaults`
    `chatActivityRollupEnabled`, memoized in
    `ContentBlock.ActivityRollupSetting`; flipping it posts
    `activityRollupSettingChanged` and open chats regroup at once.
  - Files: `Views/Chat/NativeActivityGroupView.swift` and
    `Views/Chat/ShimmerLabel.swift` (verbatim).
  - `ContentBlockKind.activityGroup`, `rollupActivityBlocks`,
    `activityStepCount`, `enclosingActivityGroupId` and `rendersToggleId`
    are upstream's, in `IntelDataConformers.swift`. The table finds the row
    to re-measure with `rendersToggleId`, and treats a roll-up holding
    streaming thinking as the streaming row.
  - `BlockMemoizer.blocks(from:)` applies the roll-up on top of
    `unrolledBlocks(from:)` (upstream's `generateBlocks`); tests that check
    raw grouping use `unrolledBlocks`.
- **Stats only under the reply's last turn** (upstream): Intel used to give
  every intermediate tool-calling turn its own speed/TTFT row, which also
  split loops into separate runs.
- **Expand Thinking While Streaming:** Settings › Conversation › Advanced,
  off by default (upstream key `chatExpandThinkingWhileStreamingEnabled`).
  While the reply is still only reasoning, its thinking block (and the
  roll-up around it) stays open, then folds once the answer or a tool call
  starts. A manual collapse mid-stream sticks.
  - A finished reply that is only reasoning opens its thinking once
    (upstream `seedAutoExpandedReasoningBlocks`).
- **Intel differences:**
  - The finished title is "Worked", never "Worked for 12s": Intel records
    no per-step durations (upstream's thinking `duration` and
    `ToolCallItem.duration`). The reply's own "Worked for" stats chip still
    shows the total.
  - Step glyphs come from `ToolCategory` (no subagent registry).
  - Intel's thinking id is `thinking-<turn>` (upstream `think-<turn>-<n>`),
    via `ContentBlock.thinkingBlockId(turnId:)`.
  - A plain alpha fade replaces upstream's `ExpandFade`.
- Tests: `IntelActivityRollupTests` in `IntelChatUXTests.swift` (grouping
  rules, loops with one stats row, the switch and its default, streaming
  expansion, reasoning-only seeding).

## Smooth streaming

- Replies type out at a steady ~180 tok/s however bursty the provider's
  SSE delivery is; a burst that arrived at once still finishes within about
  a second. Settings › Conversation › Appearance › **Smooth Streaming**, on
  by default (upstream key `chatSmoothStreamingEnabled`).
- `Utils/StreamingDeltaProcessor.swift` is now upstream's file (it was
  excluded; Intel had a pass-through that appended each delta and rebuilt
  the transcript per delta). UI syncs are throttled by reply length
  (16 → 100 ms), which also bounds main-thread work on long replies.
- `finalize()` is async and waits for the paced tail, so a tool card or
  the end of the run only lands after the text before it has typed out.
- **Intel differences:**
  - Plain `deinit` instead of upstream's `isolated deinit` (needs a newer
    runtime than macOS 13); the timers and waiters it releases are
    `nonisolated(unsafe)`.
  - `finalize(immediately: true)` when the run was stopped, so Stop
    doesn't keep typing the buffered tail.
- Tests: upstream `Tests/Chat/StreamingDeltaProcessorTests.swift` plus an
  Intel case for the immediate drain.

## Screenshot attach (`/screenshot`)

- `/screenshot` captures the main display into the chat as an artifact card
  (image preview, open, reveal in Finder) on its own assistant turn. It is a
  user action only, not a model tool. Like upstream, the model doesn't see
  the capture: blank assistant turns are skipped when the request is built.
- Needs Screen Recording permission; without it a toast says where to
  grant it. During a reply it asks you to stop first.
- Files: `Services/ScreenshotCaptureService.swift` (upstream) and upstream's
  `captureScreenshotFromSlashCommand` on `ChatSession`. The `/screenshot`
  built-in keeps upstream's id `…0105`.
- **Shared-artifact groundwork Intel lacked:**
  - `ChatTurn.sharedArtifacts` / `ChatTurnData.sharedArtifacts` (written
    to the chat JSON only when non-empty, upstream's key).
  - The `SharedArtifact` stub is now `Codable` with upstream's synthesized
    keys.
  - The block builder emits `.sharedArtifact` cards (id
    `artifact-<turn>-<artifact>`), rendered by the existing
    `NativeArtifactCardView`; an artifact counts as footer content.
  - Deleting a chat removes `artifacts/<chat id>/`, as upstream's
    `ChatSessionStore.delete` does.
- **Intel differences:**
  - Ventura has no `SCScreenshotManager` (macOS 14): the main display is
    captured with `CGDisplayCreateImage` (never draws the cursor). macOS
    14+ keeps ScreenCaptureKit; the menu bar flag needs 14.2.
  - Captures live under Intel's root, `~/.osaurus-intel/artifacts/<chat>/`.
- Tests: upstream `Tests/Tool/CaptureScreenshotCommandTests.swift` (blocks
  via `unrolledBlocks`) plus `IntelScreenshotArtifactTests` (JSON keys, no
  key on plain turns, delete cleanup).

## Chat import guide

- The history pane's **Import** button first shows upstream's guide: how to
  export from ChatGPT, Claude, Grok, Gemini and Open WebUI (all five are
  formats Intel's importer reads), each with a link to its export page,
  then **Choose File…** opens the picker. "Don't show this again" skips
  straight to the picker from then on (`UserDefaults` `ImportGuideSkip`).
- Files: `Views/Chat/ImportGuideSheet.swift` (upstream; the checkbox uses
  `ThemedCheckboxToggleStyle` for Ventura) and the upstream
  `requestImport()` in `ChatHistoryPane`.
- **Wired 2026-10-27** with onboarding (`ONBOARDING_INTEL.md`): upstream's
  one-time "Import your chat history" prompt after a fresh install finishes
  onboarding (`AppDelegate.presentImportHistoryPromptIfEligible`,
  `ImportHistoryPromptGate`).
- No telemetry on Intel, so the coordinator keeps no `source:` entry point.

## Markdown block parser and document view

- `Utils/MarkdownBlockParsing.swift` is now upstream's file: the block model
  (`MessageBlock`, `ListItem`) and `parseBlocks` moved out of
  `MarkdownMessageView`, where Intel kept an older inline copy. Two upstream
  fixes come with it:
  - `$$O(n)$$` on one line is display math even without LaTeX syntax
    (multi-line `$$` still needs a LaTeX signal, so stray `$$` can't
    swallow prose).
  - The standalone-image regex compiles once (#2817 main-thread hang fix).
- `Views/Common/MarkdownDocumentView.swift` (`MarkdownDocument`): upstream's
  self-sizing static Markdown view. No caller on upstream/main either (it
  was written for model cards); ported verbatim for the next user.
- Tests: upstream `Tests/Views/InlineMathScannerTests.swift` replaces
  Intel's older copy at `Tests/Utils/`.

## Dispatch rows (provenance badges on background-run messages)

- A user turn written by a background run now shows the human-authored
  text, with a right-aligned row of chips above the bubble:
  - **Self-scheduled** (tooltip: who scheduled it and how the previous run
    ended) and a clock chip with the scheduled time;
  - **Watcher run** (tooltip: first or follow-up pass).
  Edit is hidden on such turns: editing would replace the dispatch framing
  with free text. The stored turn and the model request are unchanged.
- Files: `Models/Chat/DispatchEnvelope.swift` (upstream's parser and badge
  model, trimmed to the kinds Intel produces) and
  `Views/Chat/NativeDispatchBadgeRow.swift` (verbatim). `IntelDispatchEnvelope`
  is gone; its watcher strip is now `DispatchEnvelope`'s watcher kind.
- `ContentBlockKind.userMessage` gained upstream's `envelope`; the block
  builder takes the session's `sessionSource` (watcher framing is only
  parsed in `.watcher` chats, as upstream). The cell, height estimate and
  minimap preview use `envelope.displayText`.
- **Self-scheduled runs follow upstream now** (`NextRunScheduler`):
  - each wake starts a fresh chat titled "Self-scheduled run — <date>";
  - the prompt opens with upstream's preamble (fresh session, who scheduled
    it and when, how the previous run ended, then the instructions);
  - Next Run › Run now uses the same builder (`makeDispatchRequest`).
  Before, Intel sent the bare instructions.
- **Staged:** channel messages (`W-channels`), delegated tasks (upstream's
  `AgentDelegationDispatcher` contract; Intel's Orchestrator delegation is a
  one-shot without a visible delegate chat), the folder-unreadable preamble,
  and the richer watcher badges (folder and changed files), which need
  upstream's newer watcher prompt. `AgentDispatchTarget` (shared workspace
  agents as run targets) belongs to `W-workspaces-sharing`.
- `SymbolImageCache` is upstream's now (sized symbols, rotated chevron), so
  the badge row, the roll-up and the compaction marker use it as upstream
  does.
- Two badge symbols are macOS 14-only and render blank on Ventura (caught
  by `IntelVenturaControlGuardTests`): WhatsApp's `phone.bubble` → `phone`,
  changed files' `doc.badge.clock` → `doc.text.magnifyingglass`.
- Tests: `Tests/Chat/DispatchEnvelopeTests.swift` (upstream's plain-text and
  self-scheduled cases, Intel watcher framing, block wiring, fresh session).

## Built-in agent guard

- Upstream `Models/Agent/BuiltInAgentGuard.swift`
  (`Agent.rejectBuiltInForExternalSurface`): the Default agent is reachable
  only from the chat window. Applied where Intel has the surface:
  - `BackgroundTaskManager.dispatchChat` (every background run);
  - `ScheduleManager.executeSchedule` (skips, logs);
  - `WatcherManager.processCurrentState` (the guard was already there,
    compiled out for lack of the helper);
  - `NextRunScheduler.dispatch` (skips and records a cancelled run).
  The schedule and watcher editors already offer only custom agents, so
  this stops records made another way (or `nil` agents).
- **Plugins (decided 2026-10-07, follow upstream):** a plugin's `dispatch`
  runs as the agent of the chat that called the plugin tool and is refused
  (`built_in_agent_not_exposable`, or `missing_agent_context` outside a chat
  call) for the Default agent, as upstream's `PluginHostAPI.planDispatch`.
  `IntelPluginTool.execute` captures `ChatExecutionContext.currentAgentId`
  before its GCD hop and `IntelLoadedPlugin.invoke(agentId:)` stores it per
  thread next to the plugin id. `BackgroundTaskManager.dispatchChat` no
  longer exempts `.plugin`. A plugin used from a Default-agent chat can't
  start background tasks; use it from a custom agent.
- Intel's local API has no agent-run endpoints, so upstream's HTTP guard
  sites have no Intel counterpart yet.
- Tests: upstream `Tests/Agent/BuiltInAgentGuardTests.swift` plus an Intel
  dispatch case.

## Slash-command registry parity

- `SlashCommandRegistry` now runs upstream's logic: matches rank exact, then
  prefix, then **substring** (`/shot` finds `/screenshot`), alphabetical
  within a rank (Intel matched prefixes only, in list order); the first load
  of custom commands runs off the main thread (upstream's app-hang fix);
  `commands(forPluginId:)` / `deleteByPluginId` as upstream.
  - Intel keeps the class in `IntelDataConformers.swift` as an
    `ObservableObject`: upstream's is `@Observable` (macOS 14). Upstream's
    `Managers/SlashCommandRegistry.swift` stays excluded but is synced, so a
    diff shows any drift.
- `Models/SlashCommand/SlashCommand.swift` is upstream's verbatim:
  localized descriptions, `/title` uses `character.cursor.ibeam`, and
  `/screenshot` is in upstream's place in the list.
- **Not here:** upstream #3017 (2026-10-05) restyles the slash and "@"
  popups on the model picker's PickerCard components. It lands with the
  model picker batch (`W-model-picker-2947`).
- Tests: `IntelSlashCommandRegistryTests` (ranking, built-in order and
  icons).

## Moved out of this batch

- **Context attribution** (`Services/Context/ContextAttribution.swift`) is
  upstream's eval-harness cost breakdown, consumed only by
  `AgentLoopEvaluator` / `PromptSurfaceEvaluator`. It belongs to
  `N-dev-tooling`, not chat UX.
- **`AgentDetailChrome`** is upstream's agent-page redesign (#1656, #2052,
  #2072: header bar, agent switcher, grouped tab strip, shared section
  cards). Intel's agent page predates it, and those commits were never
  audited. Now its own workstream, `W-agent-detail-redesign`.

## Not applicable on Intel

- `Views/Chat/ChatPersistenceNotice.swift` watches the unsaved-session set of
  upstream's SQLite chat writer (`ChatSessionStore.retryUnsaved`). Intel
  stores chats as JSON and never compiled that writer.
- `Views/Chat/RecentFoldersPanel.swift` has no callers on upstream/main
  (dead code there). Intel's folder menu already lists recent folders from
  `RecentFoldersStore`.

## Batch status (finished 2026-10-06)

All ten remaining items are done, moved or staged:

1. Compaction marker, dialog and Compaction Model: done.
2. Activity roll-up and expand thinking while streaming: done.
3. Smooth streaming: done.
4. Screenshot attach: done.
5. Chat import guide: done (the post-onboarding prompt is wired since
   2026-10-27).
6. Markdown block parser and document view: done.
7. Dispatch rows: done for self-scheduled and watcher runs; channel and
   delegated kinds wait for `W-channels` / `W-subagents`.
8. Context attribution: moved to `N-dev-tooling`.
9. `BuiltInAgentGuard`: done (plugin exemption pending Renée's decision);
   `AgentDetailChrome` moved to `W-agent-detail-redesign`.
10. Slash-command registry parity: done; the popup restyle (#3017) comes
    with the model picker.

Next: the model picker (`W-model-picker-2947`, with #3017's popup style).

## Closed (2026-10-11)

`W-chat-ux` is complete. The gap classifier's five remaining files:
`SlashCommandRegistry.swift` (excluded; Intel's synced `ObservableObject`
copy, since upstream's is `@Observable`, macOS 14), `ContextAttribution`
(`N-dev-tooling`), `AgentDetailChrome` (`W-agent-detail-redesign`),
`RecentFoldersPanel` (no callers upstream, re-checked 2026-10-11) and
`ChatPersistenceNotice` (upstream's SQLite chat writer; Intel's chat storage
is in the new `W-cov-reaudit` row).

