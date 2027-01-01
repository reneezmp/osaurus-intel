# Upstream → Intel Sync Ledger

> [!WARNING]
> This document tracks **commit coverage**, not product parity. “Reviewed” means
> a commit received a verdict; “ported” may mean only an Intel-relevant slice;
> and “current” means the range is classified. Before any new upstream analysis,
> read [`FEATURE_PARITY.md`](FEATURE_PARITY.md) and update its feature-level
> states. Excluded, absent, large, or conflicting code must still be evaluated
> for an Intel hand port or dependency backlog.

> [!CAUTION]
> Upstream-sync and repair validation must follow
> [`TEST_STORAGE_SAFETY.md`](TEST_STORAGE_SAFETY.md). Tests that touch
> path-backed stores can otherwise write fixtures into live `~/.osaurus` data
> when process-global storage overrides race across suites. Use an isolated test
> root, the shared storage lock, an explicit serial full-suite run, and live-data
> preflight/postflight checks.

**Base commit:** `d0782cbb` (Pin vMLX main runtime and harden server boundaries, #1201)  
**Intel fork:** `github.com/reneezmp/osaurus-intel` (`intel-fork`)  
**Upstream:** `github.com/osaurus-ai/osaurus` (`main`)  
**Current state (2026-12-27):** public release **1.0.66 (build 107)**, cut from `9fb979222`, SHA-256 `90b913dfa8629626ec1c77ab4e21ca2d54a464bc806058130b8c05415407d0db`, notes `RELEASE_NOTES_INTEL_1.0.66.md` (the 1.x interface, `INTERFACE_REVAMP_INTEL.md`, plus everything held in test build 1.0.65). 1.0.65 was never released; the next build number must be above 107. The interface revamp is merged into `intel-fork`.  
**Earlier state (2026-12-04):** public release **1.0.63 (build 87)**, SHA-256 `ed6a1cac…be0d`, notes `RELEASE_NOTES_INTEL_1.0.63.md` (1.x picks: Keys, chat import, Lock Model, context cap, compaction, tasks, menu bar inbox, shortcuts, CLI, Claude Code tools, Orchestrator Runtime picker; Rosy builds 79-86 passed). Before that, 2026-11-28: public release **1.0.62 (build 75)**; parity with Osaurus Classic **0.25.33** (`upstream/classic` `29367dda`). 1.x is taken only by the owner's pick: audited through `39dd0c1eb`, `upstream/main` at `5b78c88bb` (2026-11-27) unaudited. Start from [`INTEL_MISSING_FEATURES_BACKLOG.md`](INTEL_MISSING_FEATURES_BACKLOG.md), "Where things stand — 2026-11-28". The older checkpoint lines below are history.
**Earlier checkpoint (2026-09-07):** `7e109ade` (cold-load retry ownership, #2668), era `0.24.7`.
**Last full upstream audit:** `bce907045` (2026-10-27; 11 commits after `fc75a1e06`, see [`UPSTREAM_AUDIT_2026-10-27.md`](UPSTREAM_AUDIT_2026-10-27.md)). Before that: `fc75a1e06` (2026-10-26; 102 commits after `24f4c416a`, see [`UPSTREAM_AUDIT_2026-10-26.md`](UPSTREAM_AUDIT_2026-10-26.md)). Earlier: `24f4c416a` (2026-10-10; 2 commits after `ec654e8c5`, see [`UPSTREAM_AUDIT_2026-10-10.md`](UPSTREAM_AUDIT_2026-10-10.md)). Earlier: `ec654e8c5` (2026-10-09; 5 commits after `02604ca60`, see [`UPSTREAM_AUDIT_2026-10-09.md`](UPSTREAM_AUDIT_2026-10-09.md)). Earlier: `02604ca60` (2026-10-08; 14 commits after `66ea7ebc4`, upstream 0.25.20, see [`UPSTREAM_AUDIT_2026-10-08.md`](UPSTREAM_AUDIT_2026-10-08.md)). Earlier: `66ea7ebc4` (2026-10-07; 40 commits after `4064a6fde`, see [`UPSTREAM_AUDIT_2026-10-07.md`](UPSTREAM_AUDIT_2026-10-07.md)). Earlier: `3dad2dad4` (2026-09-29; 33 commits after `a4daf94c4`, classified and the Port slices shipped — see [`UPSTREAM_AUDIT_2026-09-29.md`](UPSTREAM_AUDIT_2026-09-29.md)). Previous: `a4daf94c4` (2026-09-25; 171 commits after the last synced checkpoint)
**Counted 2026-11-11 (audited the same day):** 127 commits through `39dd0c1eb`, including **Osaurus 1.0** (#3366, `15d4089fe`, one commit, 2,230 files, +583k / −185k lines). See "Osaurus 1.0: what Intel can't take" below, the `W-upstream-1-0-audit` backlog row, and the draft classification in [`UPSTREAM_AUDIT_2026-11-11.md`](UPSTREAM_AUDIT_2026-11-11.md) (not yet reviewed).
**Commit-coverage status:** 🟢 **Classified through `a4daf94c4`**, but **synced only through `7e109ade`**. This does not claim feature parity or that any newly classified work shipped. The previous 53-commit batch after the 0.24.3 checkpoint received verdicts and applicable Intel slices were hand-ported; the new range is an assessment and backlog. Intel releases: 1.0.20 (cache + Ventura layout), 1.0.21 (0.19.15→0.20.0 absorb), 1.0.22 (deferred shelf), 1.0.23 (0.20.0→0.20.3 sync), 1.0.24 (global proxy batch), … 1.0.34 (Projects).

---

> **Release (optimized) builds and the /tmp prompt-log incident, 2026-12-27:** [`RELEASE_BUILD_INTEL.md`](RELEASE_BUILD_INTEL.md). Every public version up to 1.0.66 is a Debug build; read it before picking code under `#if DEBUG`.

> **Interface revamp (1.x look and layout), started 2026-12-27:** plan and rules in [`INTERFACE_REVAMP_INTEL.md`](INTERFACE_REVAMP_INTEL.md).

## Chat import review, 2026-12-02 (after build 78)

Checklist: the lettered round appended to [`ROSY_BUILD_78_SHORT_LIST.md`](ROSY_BUILD_78_SHORT_LIST.md)
(it becomes the build 79 list). Backlog row `W-chat-import`.

- **No upstream chat-review exists.** `upstream/main`'s `Services/ChatImport/*`,
  `PendingImportProcessor` and `ChatImportReviewView` are the *agent-config*
  importer (`osaurus_import`: MCP servers, skills, from a link or snippet), not a
  chat importer. Upstream's chat import (`ChatSessionImporter`, Intel already had
  it) writes straight away. The review step is Intel's own design.
- **Flow.** `ChatSessionImportCoordinator.run` -> `ChatImportReader.read`
  (background, writes nothing) -> `ChatImportPlanner.classify` (duplicates) ->
  `ChatImportReviewSheet` -> `ChatImportApplier.apply` for the ticked rows only.
  Files: `Managers/Chat/ChatImportReview.swift`,
  `Views/Chat/ChatImportReviewSheet.swift`, tests in
  `Tests/Chat/ChatImportReviewTests.swift`.
- **Duplicates.** Same `externalSessionKey` as an existing chat (as before), or
  the same key earlier in this batch ("Repeated in these files"), or, for chats
  without an id, the same title + message count + opening user message as an
  existing *imported* chat. Duplicates start unticked; if ticked they are saved
  as a new session titled "... (copy)". A saved session always gets a fresh id
  when its id exists: nothing is overwritten, nothing deleted.
- **All-or-nothing apply.** Every ticked chat is encoded before the first is
  saved (a chat that can't be encoded, or a batch over 2 GB, saves nothing). The
  saves themselves are the manager's atomic per-file writes.
- **Imported text is data.** Imported `system` turns are dropped (and counted on
  the row): a system message from a file would reach the model as an instruction
  on the next reply. This also applies to the old formats, which kept them
  before. Tool calls, tool results, folder paths, model ids and agent ids are never
  carried over. Nothing in this path can run a tool or raise an approval.
- **1.x "Export Plaintext Backup" (guessed shape).** Folder or zip, one
  `conversation.json` per chat, attachments in `<chat dir>/attachments/` (also
  tried: `<chat dir>/attachments/<id>/`, and the same under the parent folder).
  Parser: a chat needs a `turns` (or `messages`) array and a user message;
  `id`, `title`, dates (ISO string, epoch s / ms, or seconds since 2001),
  `archived`, `pinned`, `thinking` are read; everything else is ignored.
  Attachments: either the app's own inline `Attachment` JSON (`kind`), or a
  file name resolved *only by its last path component* inside the chat's
  attachments area (images, audio, video, text-like documents); hash
  references into 1.x's blob store can't be resolved and are counted as
  "couldn't be imported". **This was written from the backlog description, with
  no sample file. Get a real `conversation.json` from a throwaway 1.x chat and
  compare** (field names, date encoding, attachment references).
- **Safety.** Archives are never extracted to disk (entries are read in memory;
  names with `..`, absolute paths, NUL or `__MACOSX`/`._` are ignored); folders
  are read only inside the picked root, symlinks refused (checked on the file
  and on its resolved path). Caps: 4 GB per file, 50,000 chats per run, 20,000
  per backup, 64 MB per `conversation.json`, 50 MB per attachment, 200 MB of
  attachments per chat. Intel has no encrypted attachment spill store (the
  chat's own JSON is its attachment store), so imported attachments live inline
  in the new chat's file, like any attachment the user adds.
- **Known limits.** Applying runs on the main actor (thousands of chats at
  once will pause the UI for a moment). The existing zip reader still
  inflates a whole entry in memory (`ZipArchive.extract`); the backup path
  checks the declared size before and the result size after, the legacy format
  path does not.

## Fixes after release 1.0.62, 2026-12-01 (build 76 candidate)

Checklist: [`ROSY_BUILD_76_SHORT_LIST.md`](ROSY_BUILD_76_SHORT_LIST.md).

- **Pictures for remote models.** `ChatContentView` passed
  `supportsImages: false` to the composer, so `deepseek-flash` and other names
  the capability matcher doesn't know refused attachments. It now passes the
  session's answer, as upstream's `ChatView` does.
- **Sheets** (`Views/Common/IntelSheetPlacement.swift`, installed at launch).
  Found by a probe on the build Mac (macOS 27; Ventura behaviour is checked on
  Rosy): AppKit keeps an attached sheet centred on its parent and **ignores
  `setFrameOrigin` on the sheet**; moving the parent carries it. So dragging a
  sheet's top 64 points moves the window behind it, and a sheet that opens
  partly off screen shifts that window just far enough. Owner's choice
  (2026-12-01): no automatic centring on screen. Save/Open panels are left
  alone. A drag cancels any header button under the pointer by delivering a
  release far outside.
- **Test-gate note:** the build Mac's installed Osaurus 1.x writes
  `~/.osaurus` (including `sync/`, `classic-resave/`, `agents/`) while gates
  run. Compare write times with the test run and check `lsof` before treating
  a live hit as a leak.

## 1.x quick wins and fixes, 2026-12-01 (build 77 candidate)

Checklist: [`ROSY_BUILD_77_SHORT_LIST.md`](ROSY_BUILD_77_SHORT_LIST.md)
(build 76 was never tested; its checks are carried over).

- **Settings search** is upstream 1.x's matcher (#3366): partial words, typos,
  translated labels. Intel adds one last tier, used only when nothing else
  matched, across tab name, title, section and keywords (owner's choice):
  upstream finds nothing for "General Timeout". The chat, tool, plugin and
  model list filters stay plain substring (`IntelSearchService.swift`).
- **`osaurus mcp`:** tool calls wait 900 s (`OSAURUS_MCP_CALL_TIMEOUT`).
- **Security (shipped in 1.0.62, found by reading code):** Intel's bridge
  ignored `--tools`, never sent the `OSAURUS_MCP_BRIDGE_GRANT` agent token and
  sent no access key, so Claude Code's Osaurus calls arrived unscoped. Claude
  Code's own allow list and the external-surface refusals still applied. The
  bridge now matches Classic (`MCPToolFilter.swift`), and JSON 0 / 1 in tool
  schemas stay numbers.
- **Read-only working folder** (#3366/#3389): per agent, off by default, checked
  at every call, never for the built-in agent. Intel is stricter than upstream
  (`db_export`, knowledge writes, `update_skill`, browser screenshots, sandbox
  overlap, `git_status` / `git_diff`, folders handed to workers, Claude Code
  confined, Pi refused). **Not enforced, as upstream:** native plugins, MCP
  servers, AppleScript, Shortcuts, Computer Use. Also open: a call already
  running finishes; a read-only agent can delegate to a writable agent whose own
  folder is the same; the Orchestrator can switch it off through
  `osaurus_config` with approval. The Claude Code confinement flags were never
  run against a real CLI.
- **Bugs found on the way (both in 1.0.62):** saving in the agent editor reset
  settings it didn't show (image and video, Computer Use, screen context,
  Browser Use, AppleScript, delegation); agent database SQL could create files
  anywhere (`ATTACH`, `VACUUM INTO`).
- **Core Model requests** (titles, follow-ups) name the provider
  (`coreModelRequestId`); they sent the bare model name.
- **Model Defaults page** (#3366): Models › Model Defaults. Orchestrator, Core,
  Compaction, delegated-agent and server image models, each writing the existing
  setting. Omitted: app-wide video, image edit and Computer Use models (read
  only for the built-in agent, which can't run them here) and on-device speech
  and privacy models.

## Attention center, 2026-12-01 (after build 77)

Checklist: [`ROSY_BUILD_78_SHORT_LIST.md`](ROSY_BUILD_78_SHORT_LIST.md).
Backlog rows `W-attention-center` and `W-notification-routing` (built together:
routing is the preferences half of the same upstream layer).

Source: upstream 1.x `Services/Attention/*` (`AttentionItem`, `AttentionCenter`,
`AttentionProducers`, `AttentionOpener`, `NotificationPreferences`,
`NotificationChannels`, `DesktopNotificationChannel`), `Views/Approvals/ApprovalsView.swift`
(the "Inbox", `ManagementTab.approvals`), and the producer hooks in
`ToolPermissionPromptService`, `ConfigApprovalQueue`, `ComputerUsePromptQueue`,
`PrivacyReviewService`, `MCPElicitationPromptService`, `RemoteSecretPromptQueue`,
`ChatSession` prompts. Read from `upstream/main` (`5b78c88bb`); no upstream commit
was cherry-picked (the layer arrived inside #3366 and later 1.x work).

**What Intel got**

- **Approvals tab** (General, first; sidebar badge = blocking items waiting).
  One list of everything waiting: tool approvals, configuration plans, Computer
  Use steps and cloud-vision consent, privacy reviews, MCP forms, secret
  requests (Mac chat and paired-phone runs), clarifying questions, plus agent
  `notify` notices. Rows show what will happen (tool name and arguments,
  Computer Use action / app / effect / typed text / script, config plan lines).
  "Recently answered" keeps the last 10.
- **What can be answered from the list:** tool approvals (Allow, Allow for This
  Task where the card offers it, Deny), Computer Use steps (Allow, Deny),
  config plans and cloud-vision consent (**Deny only**), everything else
  **Open** only. A payload too long to show in full (tool arguments over 4000
  characters, typed text over 2000, script over 4000, a knowledge-write
  manifest, a config plan over 12 lines) drops Allow: only the card can approve
  it.
- **Notifications** (macOS, via Intel's `NotificationService`): Allow / Deny
  buttons, but `AttentionCenter.accepts` lets a notification approve **only an
  ordinary tool call** and deny anything that offers Deny. No lease, no
  "always", no config, Computer Use, secret, privacy review, billable tool or
  every-time tool. A notification names the tool, never its arguments.
  Timeout / abandoned cannot be forged from a surface. Unattended runs still get
  no card (unchanged).
- **"Approve the Rest…"** (header button, needs two or more): opens a sheet that
  lists exactly the calls it will approve, and what stays with you with the
  reason. Each call is approved **once** (no lease, no "Always Allow", no policy
  change), only if still pending at click time; requests that arrive after the
  sheet opened are not covered. Rule (`AttentionBatch.keptReason`, fail closed):
  only a tool approval raised by `ToolRegistry`'s ordinary permission gate with
  `ordinaryToolCall: true` (not `requiresApprovalEveryCall`, not an MCP
  destructive hint) whose tool name contains none of the spend / secret /
  config / network / computer fragments (`image`, `video`, `spawn`, `secret`,
  `token`, `config`, `setting`, `server`, `relay`, `computer`, `browser`,
  `pay`, `order`, ...). The billing prompts of `image` / `video` use the same
  `requestApproval` entry without the flag, so they are never covered. A false
  match costs a click; a miss would cost trust.
- **Notification routing** (`W-notification-routing`, bottom of the Approvals
  tab, in Settings search): per category (Approvals, Questions from Agents,
  Agent Notifications) switch In the app / Desktop; "Only notify on desktop when
  Osaurus is in the background" (default on). File
  `~/.osaurus/config/notifications.json` (`OsaurusPaths.notificationPreferencesFile`),
  0600, cached; tests use `NotificationPreferencesStore.setOverrideFileURL`.
  Agent `notify` now goes through the center, so it is listed and can be routed;
  default routing keeps the old behaviour (desktop banner).
- Intel's existing cards are unchanged and stay the primary place to answer.
  Every producer settles its own item when its card is answered (`settle`, no
  resolver), and a surface's answer reaches the producer through the resolver
  it passed to `raise`; the first answer wins.

**Differences from upstream (and why)**

- **"Approve the rest" is not Computer Use's lease.** Upstream's `approve_rest`
  is Computer Use's "approve this step and later ones in the same app". Owner
  rule 2026-12-01: the batch action must never cover spend, secrets, config
  apply, network exposure or Computer Use. Intel's batch is the tool-call batch
  above; Computer Use keeps "Approve remaining" only on its own card
  (`ComputerUsePromptQueue.resolveApprovingRest`, untouched).
- **Upstream lets a notification approve** config plans, Computer Use steps and
  owner approvals; Intel does not (fail closed, above).
- **Not ported (Incompatible with no Sync):** the iPhone attention feed and
  answers (`SyncAttentionFeed`, `PairedDeviceChannel`, `/attention/*`), push,
  `OwnerApprovalService` (shared agents), `Participant` names (Osaurus ID /
  wallet), `ConversationMailbox` / event log / shared-run bridges, workflow
  dialogs, inbound channel messages, the Insights logger and the attention
  JSON log file, `setAwaitingApproval` on background tasks (no Intel
  counterpart). The 6-digit phone's HTTP approval routes are unchanged.
- No toast for tool approvals (their floating panel is already the alert); toasts
  for the rest open the Approvals tab. `AttentionOpener` opens the item's chat
  window if open, else the Approvals tab (no saved-session reopen).
- Tab id is `approvals`, label "Approvals" (upstream "Inbox"); `needs-you` and
  `inbox` links resolve to it.

**Safety review notes**

- Nothing is approved without a click: the only automatic answers are timeout
  and abandon, both "no". The center never owns a continuation.
- `AttentionItem.isOrdinaryToolCall` can only be true for `.toolApproval`
  (forced false in `init`), so a forged config / Computer Use item cannot be
  made batchable; `approve(plan:)` re-checks every item at click time.
- Secret values and clarify answers never pass through the center (open-only).
- Item logs (`AttentionLog`) carry ids, kinds, outcomes and channel ids only.
- Tests (`Tests/Attention/AttentionCenterTests.swift`) use private
  `AttentionCenter()` instances and recording channels, a temp prefs file, and
  the tool-permission test presenter; no notification center, clipboard,
  keychain or `~/.osaurus`.

**Validation (2026-12-01):** full safe gate 7249 tests in 933 suites passed
(7225 before; 23 new in `Tests/Attention/AttentionCenterTests.swift` and
`ToolPermissionPromptServiceTests.swift`, the latter inside the serialized queue
suite because `resetForTesting` is process-wide), `mdat unchanged`, no live hits;
`bash scripts/i18n/check.sh` passes (65 new keys); x86_64 build compiles
(`arch -x86_64 swift build --arch x86_64`). The Approvals view, notification
buttons and every live producer path are **not run on a real Mac yet**: Rosy
checklist only. An existing test changed: `IntelSettingsRedesignTests` now
expects Approvals first in General. Found on the way: the Intel `IntelSheetChrome`
guard requires `.intelSheetChrome()` on every new sheet.

**Left for later:** a "dismiss all notices" button; remembering the last-seen
tab count; Settings search entries for each routing toggle; the Sync pieces if
Intel ever gets a Sync stand-in.

## Test Spaces, 2026-12-01 (after build 77)

Checklist: [`ROSY_BUILD_78_SHORT_LIST.md`](ROSY_BUILD_78_SHORT_LIST.md) (section
"Test Spaces"). Backlog row `W-spaces`; audit row 24
(`UPSTREAM_AUDIT_2026-11-11.md`).

Source: upstream 1.x `OsaurusRepository/SpaceRegistry.swift`,
`Services/Spaces/{SpaceKeychainScope,SpaceLauncher,SpaceActions}.swift`, the
Dock menu in `AppDelegate`, and upstream's two test files. Ported as is, with
these Intel differences:

- **What a Space is.** The Default Space is the normal install (`~/.osaurus`,
  the app's own defaults domain, the bare keychain service names). Every other
  Space has `~/.osaurus-spaces/<uuid>/data` as its Osaurus root, its own copy
  of the app's preferences (parked in `~/.osaurus-spaces/<uuid>/preferences/`
  and swapped into the live defaults domain at process start), and keychain
  services named `<base>.space.<uuid>`. Only Sparkle (`SU*`) keys and
  `AppleLanguages` are carried into a new Space; onboarding, consent and
  identity start fresh. Space ids are lowercase UUIDs only, so an id from the
  environment or a hand-edited registry cannot escape the folder.
- **Switching** is upstream's: Dock icon menu, "Space: <name>", then New
  Space..., switch, rename, reset, delete, show in Finder. Each choice records
  intent in `~/.osaurus-spaces/registry.json` and relaunches; resets and
  deletes run in `SpaceLauncher.prepareProcess()` (called from
  `OsaurusMain.main()` before any singleton reads defaults, root or keychain).
  The registry lives outside `~/.osaurus`, so a Default factory reset never
  deletes Spaces.
- **Keychain.** Every `kSecAttrService` query on Intel now goes through
  `SpaceKeychainScope.service(_)`: `MasterKey`, `MasterMnemonicStore`,
  `StorageKeyManager`, `APIKeyManager`, `WhitelistStore`, `RevocationStore`,
  `Keychain` (the central wrapper), `RemoteProviderKeychain`,
  `MCPProviderKeychain`, and `OnboardingService.wipeKeychain`. Intel has more
  such sites than upstream's list; a source-scan test
  (`SpaceKeychainScopeTests.everyServiceQueryIsScoped`) fails when a new
  `kSecAttrService as String:` line is not wrapped, and
  `everyServiceConstantIsWiped` fails when a service constant is missing from
  `OsaurusKeychainServices.all` (the list a Space reset/delete wipes). With
  the Default Space the function returns its argument unchanged, so the
  strings (including the identity master key's service; the Sparkle key is
  Sparkle's own and never touched here) are byte-identical to before.
  Outside Default, identity items are written device-only (no iCloud sync, no
  shared access group; `OsaurusKeychainGroup.writeAttemptGroups(allowsSynced:)`).
- **Found by the tests:** Intel's remote-provider and MCP-provider keychain
  wrappers use `ai.osaurus.remote.intel` / `ai.osaurus.mcp.intel`, which are in
  `OsaurusKeychainServices.all` only under `#if OSAURUS_INTEL` (the test target
  has no such flag). `SpaceKeychainScope.wipedServices` names them explicitly,
  so a Space reset/delete wipes them in app and tests alike.
- **Factory reset in a Space** wipes the Space's own root and scoped keychain
  services and leaves the legacy Application Support root alone (that one only
  fed Default).
- **Test processes** (`OSAURUS_TEST_ROOT` set, `swift test`) are always in
  Default: `SpaceRegistry.isEnabled` is false there, so tests never read the
  real registry. `OsaurusPaths.root()` order is now: `overrideRoot`,
  `OSAURUS_TEST_ROOT`, the active Space's data root, the test-process guard,
  `~/.osaurus`. `ToolsPaths.root()` (OsaurusRepository, used by the CLI) got the
  same step. `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS` still turns the keychain
  wrappers into no-ops inside a Space.
- Dropped for Intel: upstream's telemetry calls (`FeatureTelemetry.space*`,
  the `space` launch property) and `withAppHangTrackingPaused` (neither exists
  on Intel), the embedding catalog's relaunch button, the Sync key store, the
  `RegistryReviewWatchTokens` wipe entry, and `SandboxProvisioningDiagnostics`
  (Sandbox does not exist on Intel). `StorageLocationStandards` has no `.space`
  root source, so a Space root is reported as a custom location (info only).
- Not built: a separate "launch a second copy beside the real app". Upstream's
  model is one app that restarts into a Space; there is no simultaneous copy.
  To test next to the real data, switch to a Space, test, switch back.

Tests: `Tests/Spaces/SpaceRegistryTests` and `SpaceKeychainScopeTests` (Swift
Testing, upstream's, run under the gate's temp root and disabled keychain; they
use a temporary registry directory and never touch the keychain).

## Task queue, 2026-12-01 (after build 77)

Checklist: [`ROSY_BUILD_78_SHORT_LIST.md`](ROSY_BUILD_78_SHORT_LIST.md), section
"Tasks tab". Backlog row `W-task-queue` (`W-tasks-queue`), extending
`W-background-runs-sync`; audit row 9 of `UPSTREAM_AUDIT_2026-11-11.md`.

Source: upstream 1.x (`upstream/main` `5b78c88bb`) `Models/Task/{TaskModels,TaskQueue}.swift`,
`Services/Task/TaskStore.swift`, `Storage/TaskDatabase.swift`, `Views/Task/*`,
`docs/TASK_QUEUE.md`, `Resources/Guide/guide-tasks.md`, and
`BackgroundTaskManager.setAwaitingApproval` +
`AttentionProducers.beginWaiting/endWaiting`. Classic (`upstream/classic`) has
only the in-memory admission queue Intel already had since
`W-background-runs-sync` stage 1 (FIFO, global limit, per-agent cap of 5,
waiting-for-input frees the slot, retained Activity tabs); it has no ledger, no
Tasks view and no leases.

**What was already on Intel** (no change): the admission queue
(`BackgroundTaskManager.pumpQueue`, `queuedOrder`, `pendingStarts`), the global
limit (`ToastConfiguration.maxConcurrentTasks`, Settings, General, Advanced),
the per-agent cap, `.waitingForInput` freeing the slot for clarifications,
retained terminal Activity tabs (#3351), toasts / notch / plugin events.

**What Intel got**

- **Task ledger.** Every dispatched run (`BackgroundTaskManager.dispatchChat`:
  schedules, watchers, self-schedules, plugin and API dispatches, helpers)
  becomes an `OsaurusTask` (queued, running, waiting on you, succeeded, failed,
  stopped, interrupted, skipped) with an append-only journal (`TaskEvent`).
  Chat windows the user is watching (`adoptSession`) are **not** tasks, as upstream
  (`docs/TASK_QUEUE.md`, "Why chats and inference are not tasks"). The ledger
  **records only**: the run's own status drives it (a Combine sink on
  `BackgroundTaskState.$status`); the ledger never starts, resumes or re-queues
  anything, and a finished task never changes state again.
- **Persistence.** `SchedulerDatabase` (`~/.osaurus/scheduler.sqlite`, already
  SQLCipher-encrypted, rekeyed, exported and reset with the rest) gets schema v2:
  `tasks` and `task_events`. Titles can name client data, so they sit in the
  encrypted file; **the prompt is never stored** (`TaskWork` holds agent id,
  source and external key only). Retention 30 days / 5,000 finished tasks,
  500 journal rows per task, pruned at launch. Deleting an agent removes its
  tasks (`deleteAllForAgent`) and drops them from the list.
- **Restart rule (follows upstream's `recoverInterrupted`).** At launch every
  task the last launch left open is closed: waiting becomes **Stopped**
  (`reason: interrupted`), running or waiting-on-you becomes **Interrupted**.
  A queued task's payload (prompt, folder, plugin) lived only in memory, so a
  queued task **cannot** run after a restart and nothing is re-dispatched; the
  tab shows what was lost ("Closed when Osaurus quit"). This is the answer to
  "queued tasks must not auto-run unexpectedly": they survive as history, never
  as work. A schedule that was due while the app was closed is the
  scheduler's business (`ScheduleManager` / `NextRunScheduler`), unchanged.
- **Queue controls (Default queue only).** **Pause Queue / Resume Queue**: a
  paused queue admits nothing (`hasExecutionCapacity` returns false), every
  dispatch waits with reason "The queue is paused", running tasks finish,
  and nothing starts until Resume (which only pumps what was already waiting
  in this launch). Pause is stored in UserDefaults
  (`ai.osaurus.tasks.queuePolicy.v1`) so it is honoured from the first dispatch
  after launch, before the database has opened (fail closed). **Max Waiting
  Tasks** (0 = no limit): a dispatch that would have to wait while the waiting
  list is full is refused (`dispatchChat` returns nil, as for other refusals)
  and listed as **Skipped** (`queue_full`); a dispatch with a free slot is never
  refused. The concurrency limit itself stays the existing "Max Concurrent
  Tasks" setting, shown in the tab.
- **Waiting for approval frees the slot** (`setAwaitingApproval`, upstream).
  `AttentionItem.backgroundId` (the run that raised it, from
  `ChatExecutionContext.currentBackgroundId`); while any blocking card of a task
  is open (`AttentionCenter` tracks the open set per task) the task is
  `.waitingForInput` ("Waiting on You" in the Tasks tab, a card in Approvals)
  and its slot goes to the queue; the run takes it back when the last card is
  answered, times out, is denied or is retracted. Like clarifications, a
  resumed run is not re-checked against the limit (upstream behaviour).
  Answering still goes through the same gates: nothing in this slice approves
  anything.
- **Tasks tab** (Settings, Developer Tools, first row; sidebar badge = waiting +
  running, highlighted when something waits on you). Sections: Waiting on you,
  Running, Waiting (oldest first = admission order), Finished (last 25); each
  row has **Stop** (cancel: a waiting task never starts), **Open** (the chat,
  while the manager still holds it), **Details** (summary, error, result,
  timeline from the journal). Header **Pause Queue**. Limits section: Max
  Waiting Tasks. In Settings search. No reordering: upstream has none.

**Safety review notes**

- Queueing never bypasses a gate: admission only decides *when* `startWork`
  runs; consent gates (tool approvals, Computer Use, spend, privacy filter,
  read-only folder, network exposure) live inside the run and are untouched. A
  paused or full queue only ever delays or refuses a dispatch.
- Cancelling (Stop, `cancelAllTasks`, `finalizeTask`) removes `queuedOrder` and
  `pendingStarts` first, as before; the ledger cannot resurrect a task.
- No new network, keychain or clipboard use. The ledger stores no prompt text,
  tool arguments or secrets; the `summary` / `lastError` strings are the same
  short strings the toast shows, clipped to 400 characters.
- `TaskStore` is created lazily and never opens the database in a test process
  unless a test injects one (`BackgroundTaskManager.ledger` is nil there).

**Differences from upstream (and why)**

- **No new `tasks/tasks.sqlite`**: tables live in `scheduler.sqlite` so
  encryption, rekey, export and reset need no new wiring. Upstream's
  `TaskDatabase` is otherwise the same shape (indexed columns + JSON record).
- **Policy in UserDefaults**, not the database (synchronous at launch).
- **Not ported**: `TaskScheduler` / lane arbitration / `ResourceArbiter` /
  `ForegroundReservationCenter` (model-RAM claims; Intel's `TaskDispatcher` and
  chat engine stay the executors), `TaskBus` / `TaskControl`, workers
  (`AgentTurnWorker`, `PromptRunWorker`, `WorkflowRunWorker`), workflow and
  automation tasks (`W-workflows` deferred; `W-automations` built 2026-12-31, see `AUTOMATIONS_INTEL.md`), user-made queues,
  ordering modes, overflow policies other than refuse, retries, timers, run
  windows, chain-depth cap, `agent_runs` import (Intel's `agent_runs` table
  stays; it is the per-agent Activity ledger), TaskMigration, Insights task
  scope, "Tasks from this chat", History filters, Foreground section, queue
  settings sheet. Channel / workspace / `Participant` actors need Sync or
  deferred items (Incompatible / Deferred).
- **Leases are modelled but not enforced.** `TaskLease` (15 s heartbeat, 60 s
  stale) is ported as a model; nothing renews or reads it yet, so the tab has
  no "Stale" chip. Reason: Intel runs workers in-process on the main actor, a
  long quiet generation or model load would be flagged falsely, and upstream's
  staleness source (`SessionActivityMonitor` stalled state) is not wired to the
  ledger. Left for a later slice with its own test plan.
- **Retained terminal Activity tabs** were already ported (#3351, 2026-11-11).

**Files**: `Models/Task/{TaskModels,TaskQueue}.swift`,
`Services/Task/TaskStore.swift`, `Views/Task/{TasksView,TaskDetailSheet}.swift`,
`Storage/SchedulerDatabase.swift` (v2), `Managers/BackgroundTaskManager.swift`
(ledger, pause, max waiting, `setAwaitingApproval`), `Services/Attention/*`
(`backgroundId`, waiting tracker), `Models/Configuration/ManagementTab.swift`,
`SettingsSearchIndex.swift`, `ManagementBadgeStore.swift`, `AppDelegate.swift`,
`IntelManagerConformers.swift` (agent delete). Tests:
`Tests/Task/TaskLedgerTests.swift`.

**Validation (2026-12-01):** full safe gate (`gate_pty.sh queue`) 7278 tests in 938 suites passed (7249 before; 29 new in `Tests/Task/TaskLedgerTests.swift`: models, database, store, manager queue, approval waits), 6 known issues as before, `mdat unchanged`. Live hits were only `~/.osaurus/activity/activity.head` and `activity.sqlite-wal` at 20:08, held open by the installed Osaurus 1.x (`lsof`: pid 38684), not by the tests. `bash scripts/i18n/check.sh` passes (+20 keys, hand-translated de / zh-Hans / ko / ru); x86_64 build compiles (`arch -x86_64 swift build --arch x86_64`). One existing test changed: `IntelSettingsRedesignTests` expects Tasks first in Developer Tools. The Tasks tab, Pause / Resume, the approval-frees-slot path with a real run and the quit / relaunch closing are **not run on a real Mac yet**: Rosy checklist section 6 only.

## Osaurus 1.0: what Intel can't take (found 2026-11-11)

Found during `W-cov-reaudit` stage 5a. Upstream 1.0 (#3366, `15d4089fe`)
changed three constraints at once. Check these before porting anything
from 1.0 or later.

- **Two upstream products since 2026-11-09** (`docs/RELEASING.md` upstream): **Osaurus 1.x** on `main` (1.0.0 on 2026-11-10, 1.0.1 on 2026-11-11, feed `docs/appcast-next.xml`) and **Osaurus Classic 0.25.x** on the new `classic` branch (fixes only; latest 0.25.33 on 2026-11-09, feed `docs/appcast.xml`, which offers 1.0.1 to Classic users as a beta). `classic` branched at `4d8af06b3`, just before the 1.0 commit, so 1.0 exists only on `main`.
- **1.x audit 2026-12-04** (`f058620d8..34515b436`, 1.0.17): [`UPSTREAM_AUDIT_1X_2026-12-04.md`](UPSTREAM_AUDIT_1X_2026-12-04.md). 5 small ports suggested. Upstream removed `spawn_agent` in `2ebe37c52`; Intel keeps it (Workflows deferred), so never cherry-pick that commit.
- **Memory upgrade from 1.x** (#3693 fused recall, fact supersession, `remember`; #3752 Delete Data), stages 0-2 merged 2026-12-14: [`MEMORY_1X_UPGRADE_PLAN.md`](MEMORY_1X_UPGRADE_PLAN.md). The vector floors are still provisional (stage 3). The five small ports from the 2026-12-04 audit also landed. Rosy: [`ROSY_BUILD_88_SHORT_LIST.md`](ROSY_BUILD_88_SHORT_LIST.md).
- **Action Bar starters from chat** (#3825): behaviour and Intel differences in [`ACTION_BAR_STARTERS_INTEL.md`](ACTION_BAR_STARTERS_INTEL.md).
- **Tests for 1.0.68:** [`M4_CHECKS_1.0.68.md`](M4_CHECKS_1.0.68.md) (same on both Macs, done here) and [`ROSY_BUILD_112_SHORT_LIST.md`](ROSY_BUILD_112_SHORT_LIST.md) (Rosy only), then [`ROSY_BUILD_113_SHORT_LIST.md`](ROSY_BUILD_113_SHORT_LIST.md) and its [results](ROSY_BUILD_113_RESULTS.md), then [`ROSY_BUILD_114_SHORT_LIST.md`](ROSY_BUILD_114_SHORT_LIST.md) and its [results](ROSY_BUILD_114_RESULTS.md) (no `ViewThatFits` around rows or tabs), then [`ROSY_BUILD_115_SHORT_LIST.md`](ROSY_BUILD_115_SHORT_LIST.md) and its [results](ROSY_BUILD_115_RESULTS.md), then [`ROSY_BUILD_116_SHORT_LIST.md`](ROSY_BUILD_116_SHORT_LIST.md) and its [results](ROSY_BUILD_116_RESULTS.md), then [`ROSY_BUILD_117_SHORT_LIST.md`](ROSY_BUILD_117_SHORT_LIST.md) and its [results](ROSY_BUILD_117_RESULTS.md).
- **1.x audit 2026-12-14** (`34515b436..0fc55fc8d`, 130 commits): [`UPSTREAM_AUDIT_1X_2026-12-14.md`](UPSTREAM_AUDIT_1X_2026-12-14.md). 22 Port rows; batch 1 is the TextKit crash (#3680), Action Bar starters (#3695), Mail/AppleScript (#3634).
- **1.x audit 2026-12-31** (`ee02865d6..32713a07c`): [`UPSTREAM_AUDIT_1X_2026-12-31.md`](UPSTREAM_AUDIT_1X_2026-12-31.md). Small fixes ported; chosen next: #3962 ([`CHAT_LOOK_PORT_3962.md`](CHAT_LOOK_PORT_3962.md)), #3843 ([`THEME_DESIGNER_PORT_3843.md`](THEME_DESIGNER_PORT_3843.md)), #3846 ([`SERVER_SETTINGS_PORT_3846.md`](SERVER_SETTINGS_PORT_3846.md)).
- **1.x audit 2026-12-26** (`120a5960e..ee02865d6`, 66 commits): [`UPSTREAM_AUDIT_1X_2026-12-26.md`](UPSTREAM_AUDIT_1X_2026-12-26.md). 15 Port rows, first the local server gaps (a web page may spend media credits; "require a key" misses routes), then #3842 and #3831. Ported 2026-12-26 except row 10 (Renée decides) and row 15; its Status section lists where Intel differs.
- **Ventura is untested since 1.0.64:** [`VENTURA_TEST_LIST.md`](VENTURA_TEST_LIST.md) holds the checks for when a Ventura Mac is available; until then releases say so (Renée, 2026-12-25).
- **Ventura UI rules:** read [`VENTURA_UI_GUIDELINES.md`](VENTURA_UI_GUIDELINES.md) before porting any SwiftUI view (layout traps, controls that draw wrong, window flags, how to diagnose from a Rosy screenshot).
- **Intel stays on macOS 13 (Renée, 2026-11-13).** Rosy is a 2017 MacBook Retina 12-inch (MacBook10,1, Core m3, 16 GB), whose last native macOS is Ventura 13. OCLP can run Sonoma/Sequoia and (pre-release 3.0) Tahoe on it, but first-hand reports and Renée's own Sequoia test found it slow, hot and hard on battery, and updates wipe the root patches. So a fresh fork rebuilt on upstream 1.x (macOS 15 minimum) is off the table; 1.x features come one at a time with `#available` branches and Ventura fallbacks. **Update 2026-12-16:** Rosy now runs Sonoma 14.8.9 via OCLP (so Claude can test it with computer use), but the app keeps targeting macOS 13: Rosy results confirm Sonoma only, and Ventura behaviour relies on the source guards and `VENTURA_UI_GUIDELINES.md`.
- **Intel follows Classic (Renée, 2026-11-11).** Fixes come from `upstream/classic`; 1.x features are a menu, ported one at a time only when Renée picks them. Classic = `bce907045..4d8af06b3` on `main` (already in the draft audit) plus the `classic`-only commits after `4d8af06b3` (2026-11-11: #3368, #3369, #3372 release-lane plumbing, Incompatible; #3373 cron DST fix, to check). Audit later ranges with `git log <last>..upstream/classic`; list 1.x additions separately from `upstream/main`.
- **Minimum macOS 15 predates 1.0** (both appcasts say `minimumSystemVersion` 15.0; corrected 2026-11-11). `Packages/OsaurusCore/Package.swift` has
  `platforms: [.macOS(.v15)]`, so 1.0-era APIs need `#available(macOS 14 / 15, *)`
  branches with a Ventura fallback (the standing macOS 14 rule, extended
  to 15).
- **Chat storage moved onto `OsaurusSync`.** `ChatSessionStore` delegates
  to `ConversationStores.current`, the `SyncConversationStore`, built on
  `Packages/Vendor/OsaurusSync`. That package wraps
  `OsaurusSyncFFI.xcframework`, a prebuilt static library with only
  `macos-arm64` and iOS slices (no x86_64), declared macOS 14+, under a
  **proprietary licence** ("No license … is granted to use, copy, modify
  or distribute", source repo `osaurus-ai/osaurus-sync` private). Intel
  can't link it, build it, or rebuild it for x86_64. Verdict for the sync
  core and cross-device sync: **I** (incompatible: no x86_64 binary,
  closed source). Intel keeps `ChatSessionsManager`'s per-session JSON
  and ports upstream's conversation-store *behaviour* onto it (stage 5a:
  reattach by external key, turn counts, unsaved-save retry and notice).
- **Scale.** The 1.0 commit alone rewrites most of the app (design-system
  catalog views such as `catalogLayoutMetric`, workflows, a new
  onboarding, analytics). It needs its own triage before any port.

Stage 5a details are in `COV_REAUDIT.md`, "Stage 5".

---

## Classic fixes, 2026-11-11 (groups A–D)

Intel follows Osaurus Classic first (goal: parity with Classic 0.25.33), 1.x
later. The Classic rows (1–100, plus Classic-only #3373) of
`UPSTREAM_AUDIT_2026-11-11.md` were ported the same day by four groups; each
row's "Intel note" there names the commit (`git log --oneline
f917d667c..intel-fork`, 30 commits). What users get:

- **Chat and composer.** A streaming reply keeps auto-scrolling, and "Follow
  up" suggestions no longer appear mid-turn (including after attaching a
  working folder). Settings → Chat has a "Collapse Long Pastes" toggle and a
  pasted chip has a labeled "Insert as Text" button. Model cards reflow
  source-wrapped paragraphs. Several main-thread hangs are gone (appearance
  change, toast panel, placeholder lookups, blank-content checks, Credits
  activity, Knowledge git adoption). The model picker's thinking label has its
  own string.
- **Insights and context.** Insights shows Input/Output tokens marked Reported
  or Estimated, a request rate, and no invented output limit. Bodies are capped
  by UTF-8 bytes, exports carry truncation columns, presence checks skip payload
  decode, and the RAM gauge counts reclaimable memory properly. A tool result
  is counted once in the context estimate, a compaction summary that would not
  shrink the context is rejected, and retained Activity tabs are written off the
  main thread and flushed at quit.
- **Phone, providers and Claude Code.** Re-pairing the iPhone keeps every agent
  on the relay; a stopped phone reply keeps its text (a half-written tool call
  is cut); archived chats list only archived ones; the phone can read a chat's
  context usage. Anthropic, Claude Code and OpenAI offer reasoning levels from
  their live contracts (an Intel subset of #3229). A Claude Code agent no longer
  sees tools whose toggle is off. The File and Agents menus refresh after an
  agent is created, renamed or deleted.
- **Tools and schedules.** `file_read` takes several paths at once. Agents have
  per-agent switches for calculator, task checklist, clarify and artifacts
  (Agents → Abilities → Built-in Tools). A very long tool result is saved, the
  model gets a 6,000-byte preview and a `full_result` reference it can page with
  `file_read`. A schedule across a repeated DST hour fires once instead of
  looping. `MockHost.uninstall` only clears its own slot.

**OCR crash fix (lead).** `file_read` of an image or scanned PDF resumed its
text-recognition continuation twice and could crash
(`Folder/FileReadImageSupport.swift`, now guarded by `ResumeOnce`). The same code
is in upstream Classic. The retained-tab tests (#3351) and the file-diff card
test (#3301) were also updated to the new behavior.

**Left over** (backlog): `W-agent-generation-overrides`, the #3209 non-context
phone parts, the #3293 effort picker (`W-harness-runtimes`), the #3229 and #3307
declarative-config parts (`W-declarative-config`), #3307's remaining prompt
changes. Compaction deadlines (#3336) are Incompatible (local MLX swap only).

**Method.** Four Sonnet subagents each ported one group in its own git worktree
(reset to `intel-fork` first, build with `--arch x86_64 --build-tests`, filtered
gate). The lead then rebased the groups, ran the full suite on the combined
branch and only then fast-forwarded `intel-fork`.

**Lesson.** Narrow per-agent test filters missed two broken tests (the retained
tab tests after #3351 and the file-diff card test after #3301), and one group's
filtered gate hid a failing `agentLoopToolNames` expectation until the full run.
Always run the full suite on the combined branch before fast-forwarding; a
filtered gate only proves the suites you named.

---

## Classic parity work, 2026-11-18

Resumed after a week. Scratchpad files (the test gate `fullrun.sh`,
`fullrun_pty.sh` and the agents' `PORT_BRIEF.md`) were wiped by the OS
again and were recreated from the session transcript; if they are missing,
rebuild them from `TEST_STORAGE_SAFETY.md` (temp `OSAURUS_TEST_ROOT`,
`OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`, `--no-parallel --disable-xctest`,
mdat and live-folder checks).

- **Engine slice 2** (`COV_REAUDIT_STAGE5C_ENGINE.md` rows 15, 18, 21): a
  refused call skips the rest of its batch; unique call ids per round; Stop is
  not an error and a mid-reply failure is appended below the streamed text.
- **Declarative config stage 1** (`W-declarative-config`): upstream's config
  model, YAML/JSON document and secret references, with the Yams dependency
  (5.4.0, pinned in both `Package.resolved` files). Nothing applies yet.
- **Engine slice 3** (rows 5–9): announce-only and "shall I continue?"
  nudges, tool-free status steps, and a denied or `rejected` call ends a chat
  run instead of re-asking the model.
- **Engine slice 4** (rows 13–14): a Router 402 reads "You're out of credits"
  with an Add credits notice (opens the existing top-up sheet, never buys) and
  a Retry offer once the balance rises.
- `fullrun_pty.sh` needs a terminal: under some agent shells `script(1)` fails
  ("tcgetattr/ioctl: Operation not supported on socket"); the script now falls
  back to the plain gate.
- **Declarative config stage 2**: planner, applier, approval queue and
  modal, not yet reachable from the model (stage 4 swaps the tool). Open item
  before stage 4: map `delegation.spawnable_agents` onto Intel's Gate 4
  allowlist.
- **Engine slice 5** (rows 40–41): `/agents/{id}/run` and plugin runs get
  upstream's empty-turn and announce-only recovery and the history trim, and
  match upstream in not retrying reasoning-only turns or cut calls (an agent
  first added those retries; reverted: extra retries cost API money).
- Renée's `/Applications/osaurus.app` updated itself to **1.0.7** (Sparkle,
  2026-11-18 12:06). Live hits from it include 1.x-only paths
  (`classic-resave/`, `sync-local/`, `.termination-forensics-active`,
  `last-exit-verdict.json`, `runtime/<uuid>/`); Intel never writes them.
- Agents must never run a global `pkill -f swift-test`: kill only their own
  run's PIDs (one did, while another test run was active).
- **Declarative config stage 3**: the native credential sheet for keyed
  providers. **Engine slice 6** (rows 11–12): connect retry, "Retry in about
  Ns" for 429/503, cut tool calls retried before any text.
- **Declarative config stage 4**: `osaurus_config` on upstream's planner
  replaces `orchestrator_config`. `orchestrator_config`, its queue and its
  card no longer exist; older sections of this file and the Rosy checklists
  that name them describe the previous design.
- **Engine slice 7** (row 17): one round's tool calls run in parallel after
  their approvals; writes to the same path stay in order.
- **Engine slice 8** (row 30): a terminal desktop-subagent failure ends the
  chat run. This completes stage 5c.
- **Stage 5d audit** (`COV_REAUDIT_STAGE5D_PROVIDER.md`, 51 rows, 10 port
  slices): provider wire gaps, including Router billing visibility and
  `clamp_to_balance`.
- **Declarative config stage 5**: `W-declarative-config` is complete apart
  from parts waiting on other features. `/admin/config/*` deliberately differs
  from upstream: every apply needs the user's approval in the app, and browser
  callers are refused (a web page also connects over loopback).
- **Provider slice 1** (5d rows 1–5, 2026-11-19): Router one-shots stream
  with the billing summary and key, Responses usage is reported,
  `clamp_to_balance: false`, in-stream error frames and Anthropic refusals fail
  the turn instead of being retried and billed.
- **Agent templates** (`W-agent-templates`, 2026-11-19): template gallery,
  import and export, and `osaurus_config` templates; the setup wizard followed on 2026-11-28 (`939fcb7da`).
- **Bundles** (`W-osaurus-bundles`, 2026-11-19): Agents → Bundles,
  `/admin/import/*`, `osaurus import`. Found on the way: the CLI package does
  not build (`W-cli-build`).
- **Provider slice 2** (5d rows 6–8, 15, 33, 34): tool schemas narrowed for
  strict providers, tolerant SSE framing, tool-call slots without `index`.
- **Provider slice 3** (5d rows 9–14): Responses parity, including
  upstream's Codex Lite namespace payload. Rosy must re-check Codex GPT-5.6
  (Lite) before release: the old flat shape is the one that passed Rosy QA.
- **Subagents stage 1** (`W-subagents`, `W_SUBAGENTS_PLAN.md`): model and
  stores only, nothing user-visible yet.
- **Provider slice 4** (5d rows 16–18, 28, 43): discovery errors, bounded
  429/503 retry, Router connect retry, Gemini list filter, SuperGrok refresh.
- **Subagents stage 3** (2026-11-25): the Orchestrator and allowed agents can
  `spawn_agent` a remote (cloud-model) child; first visible subagent step.
- **Provider slice 6** (5d rows 21–22): API and plugin sampling, `stop` and
  JSON mode reach providers.
- **Incident, 2026-11-25:** the subagents stage 3 commit (`758d3da05`, built by
  cherry-picking an old WIP onto a newer base) silently reverted provider slice
  5's code in `CloudChatEngine.swift` and deleted `IntelChatTransportTests.swift`;
  the full suite still passed because the test went with it. Slice 6's rebase
  surfaced it (a test referencing the deleted file). Slice 5 was re-applied
  (`ca3f69b38`, `873b53294`) and the combined tree passed 6,016 tests. Lead
  rule since: before merging, `git diff intel-fork --name-status` must show no
  `D` or reverted file outside the task's scope, and any `-` lines in files
  outside the task's area are read.
- **Subagents stage 4** (2026-11-25): `osaurus_inspect`, template setup
  gate for `spawn_agent`, declarative delegation budgets live.
- **Provider slice 7** (5d rows 23–26, 35): Mistral, MiniMax, DeepSeek
  reasoning echo, inline tool calls, `none` effort; all need a live check.
- **Subagents stage 5** (2026-11-25, UI): delegation settings, Delegations
  list, run-log replay; Activity mirrors already covered. Combined suite 6,085.
- **Provider slices 8–9** (5d rows 27, 29–32, merged 2026-11-26): Gemini
  `MAX_TOKENS` and image models, OpenCode session header, Router media shape,
  send-time image sizing. Full suite 6,097 with the documented
  `BackgroundTaskAgentGroupClose` split (plus that suite alone, 3 of 3).
- **Settings (#2950)** (2026-11-26): already ported in September; 18 search
  entries added and one likely Ventura spacing fix (needs a Rosy screenshot).
- **Provider slice 10** (5d rows 36–38): real finish reason in Insights,
  request evidence on failed discovery. **Stage 5d is complete.**
- **Harness runtimes stages 1–2** (2026-11-26): model, registry, detection;
  nothing user-visible yet (`W_HARNESS_RUNTIMES_PLAN.md`).
- **Harness runtimes stage 3** (2026-11-26): process and session core, not
  wired in yet. Stage 4 waits for Renée's subprocess-environment decision.
- **Subagents stage 6** (2026-11-26): waves, background spawn, report-back,
  Stop. `W-subagents` is complete apart from media kinds. Combined suite 6,241.
- **Seatbelt sandbox stage 1** (2026-11-26): core only, not wired in
  (`W_SEATBELT_SANDBOX_PLAN.md`).
- **Seatbelt sandbox stage 2** (2026-11-26): runtime manager, still unwired.
- **Background runs stage 3** (2026-11-26): unattended runs refuse Ask
  prompts without a card, honouring the global auto-allow as upstream.
- **Stage 6 audit** (`COV_REAUDIT_STAGE6_DECLINED.md`): 12 old declined
  commits now port (top: deleting an agent leaves its chats, pinned facts,
  episodes and vectors on disk, #2355), 13 need other W-items.
- **Seatbelt sandbox stage 3** (2026-11-26): sandbox tools for opted-in
  agents only, network off by default (stricter than upstream).
- **Stage 6 batches C–D** (2026-11-26): plugin Update all, peer-call toast,
  cached tokens in API usage, picker hover.
- **Stage 6 batches A–B** (2026-11-26): deleting an agent now deletes its
  chats and memory (as upstream, the alert says so), Delete all data card,
  duplicate copies tool settings, global Disable Tools switch retired.
- **Computer Use stages 1–2** (2026-11-26): model, gate, hard stops,
  perception types; nothing acts on the screen yet (`W_COMPUTER_USE_PLAN.md`).
- **Seatbelt sandbox stages 4–5** (2026-11-26): `W-seatbelt-sandbox`
  complete except `sandbox_secret_set`. A lead-requested fix confines the
  app-side `SOUL.md` read (a symlink in the sandbox-writable folder could have
  put any file into the prompt).
- **Computer Use stage 3** (2026-11-26): native driver, not constructed yet.
  The last two XCTest files now run as Swift Testing.
- **Owner decisions, 2026-11-26 (Renée):**
  1. Local HTTP routes `/sessions`, `/agents`, `/mcp/*`: refuse browser
     requests whose `Origin` isn't listed by name in Allowed Origins, whatever
     the local access-key switch says (local tools without an Origin keep
     working), and add the missing Settings row for that switch. Deliberate
     difference from upstream Classic.
  2. Harness runtimes: Claude Code / Pi get Intel's narrow subprocess
     environment (login-shell PATH, HOME, the bridge grant and what each tool
     needs), not upstream's inherited one.
  3. Stopped background subagent workers report back as upstream does (a new
     parent reply may start after Stop); revert stage 6's Intel difference.
  4. Cut Rosy build 70 after Computer Use stage 4 and privacy filter stage 1.
- **Privacy filter stages 1–2** (2026-11-26): rules only (ML detectors need
  Apple Silicon), not wired in yet (`W_PRIVACY_FILTER_PLAN.md`).
- **Computer Use stage 4** (2026-11-26): first stage that can act on the
  screen, behind the per-agent switch (default off, no UI yet), attended chats
  only, hard stops and per-action confirm. Combined suite 6,841.
- **Owner decisions 1 and 3 done** (2026-11-26): unlisted browser Origins,
  cross-site fetches and non-loopback `Host` refused on `/sessions`,
  `/agents`, `/mcp/*`, `/runs/*`, `/tasks/*`, approvals and prompts,
  `/memory/ingest`, whatever the local-key switch says; CORS never `*` there;
  Settings row "Require an access key for local apps" (default off). Stopped
  background subagent workers report back like upstream. Combined suite 6,848.
- **(Superseded 2026-11-27: merged with stage 5.)** Harness stage 4a was not merged (branch `worktree-agent-a80f9307657960243`,
  commits `f41da36cc`, `77073cf0f`, `18136aae1`, only a filtered run): it
  removes the `claude-code/*` models, so it must ship together with stage 5
  (runtime picker). 4b (the `/mcp/*` agent-token gate, `/agents/{id}/run` and
  `SpawnDescriptors` refusals) is left too.
- **Dev-Mac UI pass, 2026-11-27** (`DEV_MAC_UI_PASS_2026-11-27.md`): server
  security, chat, config approval, templates, delete-all-data and sandbox
  self-test passed; six findings, the main one: the Sandbox page is stuck
  "Unavailable" until a sandbox agent has chatted.
- **All six fixed, 2026-11-27** (`fc13e6034`..`a21f4e639`). Behaviour change:
  Claude Code is used only when picked, so a schedule or watcher with no model
  set and no other provider now ends with "Choose a model…". A set-up sandbox
  auto-starts at launch again (upstream). All six passed the on-screen retest.
  The fixing agent's report listed two tests that were in no commit; the lead
  wrote them (rule added to `AGENT_PORT_BRIEF.md`).
- **Computer Use stage 5 merged, 2026-11-27** (`0f6c7d1f9`): settings, switch,
  Stop/quit wiring. Full suite 6,871 passed. **Harness stage 4 (4a + 4b) done
  on branch `worktree-agent-a92848c4d3ddba24d`, NOT merged** (full suite 6,871
  passed): it removes the `claude-code/*` models and reverts `83bf7264c` as dead
  code, so it ships only with stage 5 (runtime picker), which must keep "a
  harness runs only when the user chose it".
- **`sandbox_secret_set` registered, 2026-11-27** (`3ef911aeb`): the secure
  secret card opens from the Intel engine (`IntelSecretPromptIntercept`), a
  model-sent `value` is scrubbed from history, Insights and the args stream.
  Seatbelt sandbox row complete. Full suite 6,885 passed. The plan note "no
  `SecretPromptOverlay` on Intel" was stale: it was already compiled.
- **Computer Use stage 6 merged, 2026-11-27** (`420db794a`, `a06c54d38`):
  per-agent screen context, off by default (upstream: on with Computer Use).
  Full suite 6,919 passed. **Its text is sent unscrubbed** (no privacy filter
  wired yet; the UI says so): wire it through `W-privacy-filter` when that
  lands. Computer Use row complete except the composer chip.
- **Harness runtimes stages 4–5 merged, 2026-11-27** (`bbac52f69`..`6eeedb88a`):
  Claude Code and Pi run as per-agent runtimes (Settings → Agent Runtimes,
  picker columns, agent editor Runtime section, effort picker); the
  `claude-code/*` models and `IntelClaudeCodeService` are gone; saved Claude
  Code selections migrate at launch. A harness starts only when the user chose
  it (tests, plus a source scan limiting launch calls to the harness files).
  Full suite on the rebased tree: 6,951 passed. Held branches deleted. Stage 6
  (config documents, bundles) left.
- **Harness runtimes stage 6 merged, 2026-11-27** (`0de8104d7`):
  `harness_runtimes`, agent `runtime` and `default_agent.runtime` /
  `claude_code` in config documents, export, planner, applier and bundles. A
  new or changed runtime command, its environment, and moving an agent onto a
  harness are high-risk lines; applying only writes the runtime store and the
  agent, never launches. `OSAURUS_*` keys are refused in documents and bundles
  (Intel addition). As upstream, a runtime's `environment` overlay is exported
  and shown in the review window in clear: don't keep secrets there. Full suite
  6,965 passed. `W-harness-runtimes` complete.
- **Privacy filter stage 3 merged, 2026-11-27** (`914bd0a55`): the rule-only
  filter is wired into the cloud send path (`CloudChatEngine` via
  `IntelPrivacyWire`): outbound scrub before the stream (a blocked send throws
  before any request), every tool round, Responses replay items (Intel scrubs
  them in the engine; `RemoteResponsesPrivacyStream` not ported), argument and
  reply unscrub, one-shot path, Insights post-scrub bodies, 422
  `privacy_filter` on the four HTTP surfaces, inline highlights in chat
  bubbles. Screen context rides the user turn, so it is scrubbed too. Off by
  default; a test pins the off path byte-for-byte. **No review sheet yet
  (stage 4):** with the filter on and review needed, a chat send is blocked.
  Full suite 6,978 passed. Live hits in that run were the installed upstream
  app's own `activity.sqlite` (it held the file open).
- **#2835 Apple app groups merged, 2026-11-27** (`8cab57439`): Abilities → Tools and
  the Create Agent picker list one group per Apple app with a per-app switch
  and a "Permission needed" badge (re-asks, then opens System Settings, Full
  Disk Access first); the built-in agent sees none; Intel's own Overview
  "Apple Apps" section is removed (upstream has none). Permission requests fire
  only from the toggle or the badge. The rest of #2835 was already on Intel.
  Not ported: #2306's selection callback and counter, the search landing.
  Full suite 6,982 passed.
- **Privacy filter stage 4 merged, 2026-11-27** (`8694699c1`): Settings →
  General → Privacy (Filter, Rules, Models tabs; master switch off; both AI
  detectors shown "Incompatible: needs an Apple Silicon Mac", toggle disabled),
  custom rule editor, presets, tester, 14 search entries, and the chat review
  sheet registered by `ChatView` (Approve sends the scrubbed text, Cancel sends
  nothing). **Upstream bug fixed on Intel:** `PrivacyViewSaveDebouncer.flush()`
  cancelled its work item then called `perform()`, so a flush dropped the
  pending write; Intel runs the block directly (test pins it). Activity Log
  settings stay under General → Data & Storage (not duplicated). 63 catalog
  keys (60 from `upstream/classic`). Full suite 6,988 passed.
- **W-tool-list-growth merged, 2026-11-27** (`4894bde89`): Intel's
  `AgentManager` grows seeded Auto agents' (and the Default agent's, in
  `ChatConfigurationStore`) tool lists on `.toolsListChanged` with names new
  since the `AgentManager.knownToolNames.v1` snapshot, as upstream; manual
  agents untouched. **Found:** Intel's `listDynamicTools()` was a stub returning
  `[]`, so new agents in `AgentsView` were seeded with no plugin/MCP tools; it
  now lists enabled plugin, MCP and sandbox-plugin tools. **Intel divergence:**
  the session that first creates the snapshot never grows (upstream could
  re-add a switched-off tool that registered late on the first launch).
  `AgentCapabilitySnapshotTests` no longer excluded. Full suite 6,997 passed.
- **Privacy filter stage 5 merged, 2026-11-27** (`046f1ea54`): folder tools
  `detect_pii` / `redact_file` (rule engine only, no model or network; every
  result says names and street addresses are not detected; writes stay in the
  chosen folder, `.auto` like `file_edit`, undoable, external surfaces denied)
  behind the per-agent "Redaction Tools" switch (#3307, off; Default agent
  never), also in config documents. A redaction request forces `redact_file`
  via `ChatToolChoicePolicy` when offered (upstream's `ForcedToolChoiceGate`
  not ported: needs a `CloudChatEngine` hook). `osaurus_privacy`: the paired
  phone's per-call choice binds `voiceCallPrivacy` only for the owner's phone
  over the Secure Channel; nothing is saved. Bulk edits section and spoken
  numbers (#3135) were already Covered. Full suite on the rebased tree 7,029
  passed.
- **Computer Use composer chip merged, 2026-11-27** (`f0a49c7c4`): "Screen context
  from <app>" chip above the composer controls on an empty chat, only when the
  agent has Computer Use and its screen-context option on and Accessibility is
  already granted; read-only, reads `FrontmostAppTracker` and the cached
  permission state (source guard: no capture, no request). Upstream's Mode 2
  check left out (Intel has none). The preview regained upstream's "~N items
  would be masked" line (rule layer). Intel already passed `isEmptyChat`, so
  the stage 6 note that it lacked the signal was wrong. Full suite 7,033
  passed. **Computer Use row complete.**
- **Privacy filter stage 6 merged, 2026-11-27** (`127dd9f11`): Computer Use's
  `FrameScrubber` `.pii` branch on the rule-only engine (detected sub-boxes;
  whole line when Vision gives no sub-range geometry; fail closed; the
  model pass finds nothing on Intel, so names, addresses and dates stay
  readable and the new toggle caption says so). "Mask only detected sensitive
  text" toggle back in Cloud vision (off; default stays mask-all-text);
  Permission Doctor shows "attention" for it, as upstream. Highlights in
  thinking panes and activity groups. Phone `GET`/`POST /privacy/reviews`
  (owner over the Secure Channel only; plaintext 426). Insights wording kept
  (Intel's switch lives in Data & Storage). **Needs work:** `ForcedToolChoiceGate`
  (Intel's `ChatView` loop always sends `tool_choice: auto` and never calls
  `ChatToolChoicePolicy.resolve`, so stage 5's forced `redact_file` only
  applies where that policy is consulted). Full suite 7,046 passed.
  **W-privacy-filter complete** except that gate and Rosy QA.
- **Image / video subagent kinds merged, 2026-11-27** (`c3c401633`, #1753/#1682
  cloud branch): `ImageSubagentKind` / `VideoSubagentKind` run upstream's cloud
  branches on Intel's `MediaGenerationCoordinator`; `image` / `video` tools hand
  off to `SubagentSession.run` (feed row with Stop, quote, queue state, video
  ETA, elapsed). Same spend gates as before (agent switch, no fallback model,
  Deny refuses, image billing card always shown, video quote on Ask and
  re-quote at queue time); upstream's `autoApproveToolPrompts` skip not copied;
  video Deny now refuses before asking for a quote. Local MLX parts (native
  image jobs, step/ETA, editing, Wan) Incompatible: a dimmed "On-device image
  model" row. Full suite 7,071 passed on `842bb53e6`. `W-subagents` complete.
- **Forced tool choice merged, 2026-11-27** (`42088324c`, #3203, #2815):
  `ForcedToolChoiceGate`, `ChatTaskIntent` and `ChatToolChoicePolicy.resolve`
  on Intel's `ChatView` loop. **Found:** Intel's chat always sent
  `tool_choice: auto` and never consulted the policy, so stage 5's redaction
  forcing was unreachable; and `CloudChatEngine` runs the tool rounds itself and
  re-sent the same `tool_choice` every round, so a new request flag
  `toolChoiceFirstRoundOnly` (chat only, off for API callers) sends the choice
  on round 1, then `auto`. The gate refuses other tools in that round; the
  forced tool still goes through its approval. Providers that reject forced
  choices (Claude 5.x, DeepSeek) get `auto` and no gate. **Visible change
  (upstream's final behaviour):** a chat request that names an offered tool or
  asks to read a file now sends `required` on its first round.
  `containsCallableName` is now a word-boundary match (#2815). Full suite 7,102
  passed.
- **Rosy builds ship the CLI (2026-11-28).** `scripts/build/build_rosy.sh`
  now builds the `osaurus-cli` scheme (x86_64, same derived data) and copies it
  to `osaurus.app/Contents/Helpers/osaurus` before the `--deep` re-sign, as
  upstream's `build_arm64.sh` and the repo `Makefile` do; Settings → Command
  Line Tool links to that path. Checked with a CLI-only build: `Mach-O 64-bit
  executable x86_64`, `minos 13.0`, `osaurus-cli version` runs. Unlike the
  plugin host helper, a missing CLI stops the build. Closes the `W-cli-build`
  follow-up; first in the build after 71.
- **Document Builder plugins (2026-11-28, `5d6890b14`).** Upstream's built-in
  Document Builder skill (on Intel unchanged since #2050) sends the model to the
  `osaurus.xlsx` and `osaurus.pptx` plugins, which Intel's plugin repo lacked.
  Both are now vendored with the plugin SDK under `intel-plugins/xlsx`,
  `intel-plugins/pptx`, `intel-plugins/swift-sdk` (upstream SHAs and every
  change in each `INTEL.md`). Found: `.macOS(.v15)` is only a declaration (no
  14/15 API use), the SDK ABI is version 6 like Intel's host, but each dylib's
  embedded manifest said `min_macos` 15.0, which Intel's `PluginManager` would
  refuse on Ventura: changed to 13.0. Builds x86_64, minos 13.0, system-only
  linkage; upstream tests pass on arm64 (xlsx 101, pptx 82, SDK 24; the x86_64
  test helper can't run); a Rosetta C driver loaded both dylibs and ran
  `create_xlsx` / `create_presentation`. `publish-signed.sh` builds SwiftPM
  plugin folders, adds `SKILL.md` to the zip, creates a first spec, and has a
  key-free `BUILD_ONLY=1` dry run; xlsx and pptx are in its default list. New
  plugins get no `plugins.json` raw entry (builds up to 1.0.62 can't install
  them). Needs Renée's signed publish, then a Rosy install
  (`INTEL_PLUGIN_PUBLISHING.md`). No app code changed, so no gate run.
- **Template setup wizard (2026-11-28, `939fcb7da`, #3172).** Upstream's Set Up
  Agent wizard (`Views/Agent/Setup/AgentSetupWizardView.swift`,
  `Views/Template/SetupWizardParts.swift`), `AgentSetupPromptCoordinator`,
  `AgentSetupChecklistView`, the Templates intro card, setup badges and Rename.
  Use Template now opens the wizard (Intel's old plan sheet is gone); the
  Review step shows the `ConfigPlanner` plan and needs a tick for high-risk
  changes; Create saves with `AgentManager.add` like upstream, so template
  `relayEnabled` is no longer applied and the agent isn't added to the
  Orchestrator allowlist. Intel gaps stay visible: Knowledge step dimmed,
  "Download a model" dimmed, no skill step. `ConfigApplier` now marks
  `needsSetup` when an applied edit opens a gap, as upstream. The
  `.symbolEffect` icon transition (macOS 14) is dropped. Full suite 7111,
  mdat unchanged, no live hits. Not seen on screen.
- **Rosy build 72, round 1 (2026-11-28).** Passed: opens with data intact,
  network exposure and relay off, chat streams, Stop keeps the partial text.
  Keychain asks once per item for about five items (the owner: long-standing
  behaviour). Codex not testable (no access). `file_write` is not listed under
  Tools & MCP → All Tools without a folder chat; its policy is Settings → Chat
  → Folder Tool Permissions → Write Files. Two defects, fixed after 72:
  (1) Tools & MCP filter and policy pills had white text on white (Paper
  theme): Ventura ignores a custom `ButtonStyle` on `.menuStyle(.button)`, so
  `MenuPill` now draws the capsule in its label with a `.plain` menu, and
  `IntelVenturaControlGuardTests` bans that menu style. (2) A chat kept its
  first message as title: Intel's title request allowed 24 tokens, which
  upstream found empty with thinking models; `ChatSession.titleRequest` now
  sends upstream's 96 and switches thinking off where the model has the option.
  The cause on Rosy is inferred, not observed (model unknown). Full suite 7114.
- **Rosy build 72, round 2 (2026-11-28).** Passed: Write Files = Ask (second
  card never appears, nothing written), the privacy filter (review window, the
  e-mail sent as a placeholder in Insights, the reply restored), per-app Apple
  groups in the Tools tab. Folder Tool Permissions rows are now evenly spaced
  on Ventura (`W-settings-ventura-gaps` first half confirmed; the Behavior-row
  overlap is still unchecked). Failed: (1) `osaurus version` aborts with
  `Library not loaded: @rpath/libswiftCompatibilitySpan.dylib` — a macOS 13
  target needs Swift back-deployment libraries, and the CLI's rpaths miss
  `Contents/Frameworks`. The build Mac cannot show this (`/usr/lib/swift` has
  the library), so running a helper there proves nothing about Ventura.
  `build_rosy.sh` now adds `@executable_path/../Frameworks` and fails if any
  helper's `@rpath` library is missing there. (2) Native buttons and menus are
  white on white (Agent Templates sheet; Insights Copy and ⋯). (3) A chat
  still kept its first message as title with `deepseek-flash` as Core Model,
  whose thinking the engine already disables, so the 24-token budget is
  probably **not** the cause; open.
- **Rosy build 72, rounds 3–4 (2026-11-28).** Passed: Agent Runtimes (Claude
  Code found, signed in; a Claude Code agent answers and other agents keep
  their model), Computer Use page, Conversation › Behavior spacing (with the
  Folder Tool Permissions result, `W-settings-ventura-gaps` is confirmed
  fixed). Findings: (1) `osaurus version` runs once the library is found, but
  printed `dev` when run by name: `argv[0]` is only the typed word, so
  `CLIVersionResolver` now uses `Bundle.main.executablePath` (reproduced and
  verified through a `PATH` symlink). (2) Chat title cause confirmed: Core
  Model on the Osaurus Router (`deepseek-v4-1-flash`) answered with
  `finish_reason: length`, 24 output tokens and no text — the Router hides the
  reasoning and ignores `thinking: disabled`. The same app titles correctly
  with `deepseek-flash` on the DeepSeek API. `ChatSession.titleMaxTokens` is
  now 256 (upstream 96); not yet tried against the Router. (3) More
  white-on-white: native `DisclosureGroup` arrows, native text-field
  placeholders, native menu `Picker`s, and off switches that don't read as
  switches (fix in the Ventura control sweep).
- **CLI tests on Xcode 27 (2026-11-28).** Run both frameworks natively (no
  `--arch`), with `OSAURUS_TEST_ROOT`, a scratch path and
  `OSAURUS_DISABLE_KEYCHAIN=1`: the arm64 XCTest helper no longer loads an
  x86_64 bundle, so the 2026-11-19 `--arch x86_64` recipe fails. Filtered
  `Version|Import|Diagnostic`: 18 Swift Testing and 24 XCTest tests pass.
- **ToolRegistry storage race (2026-11-28).** Three full test runs aborted with
  `doesNotRecognizeSelector` in `ToolRegistry.listAllTools()`, reached from
  `AgentManager`'s `.toolsListChanged` listener (`W-tool-list-growth`, first in
  build 72). Intel's registry (`IntelStubConformers.swift`) is `@unchecked
  Sendable` where upstream's is `@MainActor`, and its storage had no lock.
  `toolsByName` and the `listTools()` memo are now locked (snapshot under the
  lock, entries built outside it; a generation counter stops a stale memo);
  `IntelToolRegistryConcurrencyTests` stresses it. **Still unguarded:** the
  sibling sets (`disabledToolNames`, `mcpToolNames`, `builtInToolNames`,
  `pluginToolGroups`, policies); moving the registry to `@MainActor` as
  upstream is the real fix.
- **Ventura control sweep (2026-11-28, `af0c2068c`).** From the build 72 Rosy
  findings: every compiled borderless or unstyled menu is themed; unstyled,
  borderless and link buttons are themed; 19 native pop-up pickers are
  `ThemedMenuPicker`; switches use the themed style with a visible off track;
  `DisclosureGroup` → `ThemedDisclosureGroup`; plain fields use
  `.themedPlaceholder`; sheets use `.intelSheetChrome()`. Guards in
  `IntelVenturaControlGuardTests` / `IntelSwiftOutline` ban native menu,
  pop-up, borderless and link styles, native switches, pickers outside menus,
  `DisclosureGroup`, native hints on plain fields and chrome-less sheets
  (unstyled buttons only in `…Sheet` and Templates / Setup views; an unstyled
  `Menu` or default `Toggle` is **not** detected). Left native: bordered text
  fields' hints, checkboxes, date pickers, steppers, sliders, menu / alert
  items; some older sheets still force light controls on dark themes. Nothing
  seen on Ventura yet; themed hints may overlap CJK text while composing.
  Also: the Intel "Share Agent" placeholder sheet had no way to close; it has a
  Done button. Full suite 7127 on the merged tree: 7 Vision OCR tests failed
  once (`TextRecognition.CRImageReaderError`) and passed on rerun (72 / 72
  with the UI guards); the build Mac's free disk was under 10 GB at the time
  (likely, not proven, cause).
- **Rosy build 73 (2026-11-28): passed.** All of
  `ROSY_BUILD_73_SHORT_LIST.md` A–M on Ventura: themed templates sheet and
  setup wizard, `osaurus version`, pickers, switches, Computer Use arrows and
  hints, Insights and Tools & MCP controls, share sheet Done, normal pages,
  a dark theme, a chat title from a Router Core Model (confirms the 256-token
  budget), and new plugin / MCP tools reaching an Auto agent. Two cosmetic
  findings only: `W-ventura-polish`.
- **Rosy build 73, older never-tried checks (2026-11-28): passed.** Seatbelt
  sandbox on Ventura (start and self-test, first ever run on Rosy); local
  server lists sessions from localhost and refuses an unlisted browser Origin
  with 403 `browser_origin_refused`; Delete All Data on a throwaway agent.
  Phone pairing not tested: the owner's iPhone is paired with an Osaurus 1.x
  Mac through Sync. Rechecked on `upstream/main` `5b78c88bb`:
  `OsaurusSyncFFI.xcframework` still ships no x86_64 macOS slice, so Sync
  stays Incompatible. Seen in the session list, cause unconfirmed: one
  generated chat title looked like leaked model reasoning (Router model).
- **Web search missing for agents with a saved tool list (2026-11-28, Rosy
  build 73; fixed `637f32bcd`).** The model got no `web_search` /
  `search_and_extract` with Web Search on, and said it had no web tools. The
  composer's switch grants omitted web search (upstream unions it), and the
  dispatch check also refused `render_chart`, `search_memory` and
  `share_artifact` for such agents. Surfaced by build 72: once
  `listDynamicTools()` returned real tools (`W-tool-list-growth`), the Tools
  tab began saving lists. Both paths now use
  `ToolRegistry.switchGrantedBuiltInNames`;
  `IntelSwitchGrantedToolsTests` compares offered built-ins with and without a
  saved list. **When porting an ability, check composer and dispatch with a
  saved list, not only a fresh agent.**
- **Chat title from reasoning (`c87dd938c`).** Streamed one-shots always said
  `finish_reason: stop`; they now report `length` / `content_filter`, and
  `ChatTitleService` (upstream `sanitize` plus rejection of cut replies, think
  blocks, unmatched brackets and self-talk) keeps the first-message title. The
  cause on Rosy (deliberation sent as `content` and cut off) is likely, not
  proven. Side effects: compaction and plugin / host one-shots now see a cut
  reply. Also: Command Line Tool card full width; the Templates "More" menu is
  a popover.
- **`W-1-0-small-fixes` (2026-11-28, upstream 1.x #3366 up to `39dd0c1eb`).**
  Ported: Bing click-URL unwrapping, GitHub `/tree/<branch>` imports with path
  checks (a branch containing `/` now fails instead of importing the default
  branch; the sub-folder is recorded, not read), plugin helper output cap,
  symlinked watch folders, proxy session drain, OAuth error text and HTTP-200
  errors, Apple tool output schemas, Mail `until`, built-in tool progress,
  pairing probe removal. Needs work: fuzzy settings search (Intel's
  `SearchService` is a substring stub), `FavoriteModelsStore`
  (`W-onboarding-1-0`), Toast reasons and remote secret queue
  (`W-attention-center`), per-sign-in refresh gate and MCP clients
  (`W-keys-credentials`), `DetachedPhoneRuns.scopedId` (workspaces), CLI
  `mcp` 15-minute timeout (not ported). Also ported #1870: the OAuth callback
  listener was reachable from the network; it is loopback only now.
  Full suite on the merged tree: 7,163 passed (6 known issues); the first
  attempt stalled on `BackgroundTaskAgentGroupCloseTests` (known) and the
  automatic retry passed.
- **Rosy build 74 (2026-11-28): passed** (A–H, K, L; J, iPhone pairing, not
  tested): web search with a saved tool list, titles on a Router Core Model,
  Command Line Tool card, "More" popover, browser sign-in, GitHub branch
  import. Not a bug: Browser Use opens pages in the agent's own hidden browser
  (upstream design), so nothing appears on screen; Settings → Browser Use → the
  agent's session → Open shows it. New cosmetic request: sheets open off-centre
  and can't be moved (`W-ventura-polish` item 3, deferred past the release).
- **Release 1.0.62 preparation (2026-11-28).** Signed plugins published
  (`osaurus-intel-plugins` `74b399941`: xlsx, pptx, time, hello, fetch, memo;
  x86_64, minimum macOS 13.0, minisign signatures and public key present, each
  download matches its SHA-256). `IntelBuildInfo` now says upstream 0.25.33,
  commit `29367dda` (the Classic tip; tag 0.25.33 differs from it only by a
  release-workflow commit); it had stayed at 0.24.7. Release notes:
  `RELEASE_NOTES_INTEL_1.0.62.md`.
- **Never run two test suites at once** (see `TEST_STORAGE_SAFETY.md`,
  2026-11-18): the gate now takes a machine-wide `lockf` lock.
- Lesson: the plain gate stalled at 0% CPU in a full run while another agent
  was building (log stopped growing for 10 minutes). Use `fullrun_pty.sh` for
  full runs; kill the stalled `swift-test` and `swiftpm-testing-helper` and the
  gate still removes its temp root.
- Live hit seen: `~/.osaurus/.storage-maintenance.json` is the upstream app's
  6-hourly `PRAGMA optimize` stamp (`lastOptimize` matched the mtime); no test
  runs `StorageMaintenance`, and under the gate its root is the temp folder.

## 2026-09-25 — Full upstream feasibility audit through `a4daf94c4`

Fetched `upstream/main` and classified every commit in
[`7e109ade6..a4daf94c4`](https://github.com/osaurus-ai/osaurus/compare/7e109ade6...a4daf94c4):
**171 of 171**, in ancestry order. The complete per-commit evidence, Intel
slice, dependency, and verdict are in
[`UPSTREAM_AUDIT_2026-09-25.md`](UPSTREAM_AUDIT_2026-09-25.md). Counts: 40 Port,
37 Stage, 24 Split, 2 Covered, 5 Superseded, and 63 Omit. A Stage verdict
means feasible after named Intel dependencies, not rejected. An Omit verdict
requires a specific product reason, generally upstream-only MLX/vMLX runtime,
arm64 release metadata, or optional telemetry/marketing.

The near-term implementation queue is MCP argument and canonical-name safety,
chat-history migration, schedule slot accounting, Core Model fallback,
theme/attachment/window fixes, and remaining hosted-model catalog/profile
work. Rich folder formats (shipped 2026-09-29), native Apple app tools
(all nine apps shipped 2026-09-29, see `APPLE_APPS_INTEL_PLAN.md`),
n8n/Channels, Workspaces, native subagents, and computer use remain
feasible staged projects with
explicit backend and Ventura gates. Their product states and order are in
[`FEATURE_PARITY.md`](FEATURE_PARITY.md) and
[`INTEL_AGENT_SETTINGS_BACKLOG.md`](INTEL_AGENT_SETTINGS_BACKLOG.md).

This audit did not port code, build a new candidate, or change Rosy's current
`1.0.52` (`53`) acceptance state. The targeted DeepSeek update immediately
below remains the only implemented slice from the new range.

---

## 2026-09-25 — DeepSeek hosted V4.1 Flash slug update

Reviewed upstream through `535ea3557` specifically for the latest DeepSeek
hosted-model implementation. Commit `a0aaa945d` records DeepSeek's 2026-09-10
rename of hosted V4.1 Flash from the retired `deepseek-v4-flash` alias to
`deepseek-flash`; `deepseek-v4-pro` remains unchanged. This is a targeted port,
not a claim that all intervening upstream commits have been classified.

Intel now recognizes `deepseek-flash` as the DSV4 family so its reasoning
profile and remote `thinking: {"type":"disabled"}` translation remain active
for the direct/instruct rail. The DeepSeek provider description, Intel chat
fallback catalog, local OpenAI-compatible `/models` response, and title-model
fallback advertise the new hosted slug. Matching for the retired V4-prefixed
form remains intentionally supported for local bundles and saved historical
configuration; AtlasCloud's provider-specific model id is likewise unchanged.
Focused compiled registry tests cover the versionless and provider-qualified
slugs, the unchanged Pro slug, negative DeepSeek V3/chat cases, and the preset
description. The upstream reasoning-policy test was also copied for parity,
although that upstream-only service/suite is excluded from Intel's package
target; Intel's compiled cloud engine already applies the same DSV4 request
translation directly.

Validation passed the focused `IntelDeepSeekHostedModelTests` suite (2 tests)
and an explicit `swift build --package-path Packages/OsaurusCore --arch x86_64`.
The build emits the repository's existing warnings, but no new error. A
residual-source audit leaves `deepseek-v4-flash` only in backward-compatible
local/model tests, a local-server diagnostic comment, and AtlasCloud's distinct
provider-specific model id.

**Rosy result, 2026-09-25:** build `1.0.52` (`53`) passed all four hosted
DeepSeek checks: current Flash/Pro catalog, direct/instruct versus reasoning
rails, Pro replies, and saved/local V4 compatibility. This accepts the
DeepSeek slice only, not the rest of `a0aaa945d` or the 171-commit audit range.
The same candidate still has open Qwen Memory, live stale-tool-call, and
Orchestrator acceptance gates, recorded in
[`ROSY_2026-09-24_RC_RETEST.md`](ROSY_2026-09-24_RC_RETEST.md).

---

## Test-storage isolation incident (2026-09-10)

Agent Settings runtime tests initially saved the global chat configuration while
other suites changed the process-wide storage root. Cross-suite concurrency let
cleanup write a sparse fixture into the live chat configuration and leave one
test agent behind. The live model and tool-attempt fields were recovered from
the preceding application log, the test agent was inspected and removed, and
the affected tests were changed to use disposable agents and the shared storage
lock.

The definitive validation used explicit `--no-parallel --disable-xctest` and
passed **902 tests in 131 suites**. The incident, guardrails, and residue checks
are recorded in [`TEST_STORAGE_SAFETY.md`](TEST_STORAGE_SAFETY.md). A green test
count is not accepted as complete validation unless live storage is also proven
unchanged.

---

## 2026-09-12 — Credits/Router Gate C1

Upstream review had established that hosted inference and the first Credits
screen existed on Intel, but it had not established modern Credits/Router or
Premium Search parity. The new `CREDITS_ROUTER_INTEL_PLAN.md` records the full
dependency chain and forbids treating commit coverage as product coverage.

Gate C1 adds a real persisted Router master switch to the compiled Intel
manager. Turning it off removes the managed Router provider and catalog,
clears cached account state, suppresses Credits polling, and shows an honest
off state after a confirmation. Turning it on reconnects. Top-up conversion is
now bounded before converting to `Int`, closing an upstream overflow trap.

Premium Search remains absent. Unlike upstream's free-only default behavior,
the Intel fork requires explicit Premium opt-in and keeps wallet auto-pay as a
second independent setting. Router enabled alone is never paid-search consent.

Focused M4 validation passed 2 tests in one suite. The signed canonical x86_64
Rosy build succeeded with macOS 13.0 minimum. C1 remains Partial until Rosy
Ventura validates persistence, model removal/restoration, and zero account
traffic while disabled.

Every important implementation or test discovery must update the owning plan,
feature-parity table, sync log, and final Rosy checklist in the same change.
These manuals are part of the product contract, not a retrospective extra.

## 2026-09-12 — Credits/Router Gate C2

The credit-unit, redeem-code, and account-detail portions of upstream commits
`6ecd2133`, `89ccb249`, and `757807f9` were re-evaluated as product behavior,
then hand-ported against the Intel Router contracts. Balances, model prices,
usage, and wallet activity now display credits; Checkout keeps the dollar
charge explicit. The Credits page can redeem a bounded code through a signed
request and presents typed, redacted error states. Its account center summarizes
the existing `/usage` and `/credits/transactions` responses without introducing
an unproven Insights link.

The upstream onboarding/welcome-credit coordinator was not copied: Intel does
not yet have that dependency, and silently coupling it to this page would turn
commit coverage into another false parity claim. It is recorded as backlog work
to link after the coordinator exists. A compile pass caught and corrected an
invalid combined Swift switch pattern before focused validation; the final C2
set passes 8 tests in 4 suites. The Rosy build succeeds as x86_64 with macOS
13.0 minimum and applies the configured signing identity. M4 strict trust
verification reports `CSSMERR_TP_NOT_TRUSTED`; Rosy launch remains the signing
and product promotion gate.

## 2026-09-12 — Credits/Router Gate C3 Premium Web Search

Selectively ported the product contract from upstream `d16b06763`: signed
hosted search and contents, web settings/usage, typed fallback and availability
backoff, and billing metadata. The Intel fork deliberately differs by keeping
Premium Search off until explicit consent and keeping wallet auto-pay as a
second setting. Router availability alone grants neither permission.

The upstream audit exposed a wire detail that source-presence review had missed:
the same idempotency key belongs in both the canonical signed JSON body and the
`Idempotency-Key` header. Focused tests now inspect both for `/v1/search` and
`/v1/contents`. Settings Try It and agent tools share one hosted-first seam;
provider credential tests remain native and pinned. Direct URL extraction runs
the existing private-address/DNS preflight before disclosing a URL to the Router,
then falls back locally once. Hosted redirect safety remains a server dependency
because the local client never follows those redirects.

An accounting review also caught optimistic wallet subtraction for included
requests. Only responses explicitly marked `paid` may now reduce the displayed
balance. Focused M4 validation passes 33 tests in 3 suites. C3 stays Partial
until the x86_64 candidate and real Router behavior pass Rosy Ventura.

## 2026-09-13 — Rosy acceptance retest, sections 1–3

The second Agent Settings acceptance pass materially changes the diagnosis from
2026-09-10. Existing agents now preserve their configuration, display and call
their stored models, reset to inherited defaults, and survive relaunch. Custom
avatar upload/removal and per-agent themes also work. Toggle colour and tab hover
feedback are repaired. These are observed Rosy Ventura results, not inferred
from Codable or M4 tests.

Four defects remain. First, changing the model in a fresh chat also rewrites the
agent's configured model, so chat-local selection and agent defaults are still
incorrectly coupled. Second, Ventura text fields still hide insertion carets,
and several controls use white labels on white backgrounds; the Add Knowledge
Collection sheet is operable only as a blind workflow. Third, no discoverable
Claude Code panel exposes Agent/Text mode or file/shell permissions. The source
contains that panel behind Claude model recognition, so its absence may be a
picker-id/conditional-rendering failure. The source also declares Delete Data
under General → Configure for non-built-in agents, but Rosy shows no visible
button for a disposable custom agent; treat it as an inaccessible UI action,
not an untested backend. Fourth, a selected custom avatar
updates chat but not the Agent Settings header, proving stale presentation state.

Native traffic lights are also still absent. The screenshots prove the visual
failure but do not isolate its owner because the test record does not yet state
whether screen sharing or recording was active; preserve that uncertainty when
repairing the titlebar. Future fixes must be tested on Ventura with explicit
screen-sharing/recording state rather than accepted from M4 appearance alone.

## 2026-09-13 — Rosy acceptance retest, section 4

Ability persistence and several broad gates now have real Ventura evidence:
whole-agent Tools off/on works for fresh and restored chats, Knowledge access is
blocked without losing assignments, Web Search tools follow their toggle, and
the picker/search/provider controls persist. These passes do not establish
per-tool runtime revocation. Rosy showed a removed tool as unselected while the
open chat could still call it. Although `runtimeCapabilityDenial` declares a
live allowlist check, the observed behavior means dispatch lacks the correct
current agent context or bypasses that boundary on the failing path.

Memory produced two distinct failures with `osaurus/qwen-3-8-max`: completed
requests failed response decoding as “The data couldn’t be read because it isn’t
in the correct format,” while attempts after relaunch were skipped as
`no_model:configured_unservable:osaurus/qwen-3-8-max`. Do not collapse these
into one configuration bug. Repair and test provider/model rediscovery across
relaunch separately from tolerant extraction and decoding of the provider's
distillation response. Until then, Memory off/on injection and saving is blocked.

Self-scheduling is currently an Automation link in the Abilities overview, not
an ability toggle, and tested agents report no scheduling tools. Web Search's
passing gate therefore says nothing about scheduling. The source also declares
Intel-unavailable rows for Database, Computer Use, Browser Use, Spawn, media,
and AppleScript, but Rosy displayed no unavailable-ability explanation. Treat
that as a candidate UI reachability/rendering mismatch and verify the shipped
x86_64 bundle rather than claiming the declarations are user-visible.

## 2026-09-13 — Rosy acceptance retest, sections 5–7

Insights now has complete Rosy Ventura acceptance for its current Intel scope.
Ordinary chats, tool-using chats, and harmless provider failures create useful
records with the expected model, duration, request/output, token, completion,
and offered/executed-tool data. The page renders existing records. Newer
per-message diagnostics remain part of the separately deferred chat-interface
revamp and are not an Insights regression.

The Agent Connections surface also passes its Intel contract. Network, Remote
Connections, and Channels open; Bonjour state changes immediately, survives
navigation and relaunch, and matches its status text; and a second device sees
`_osaurus._tcp` only while enabled. Relay, sharing, peer grants, and Channels
remain dependency-blocked, but their cards accurately say so and expose no dead
actions.

Automation remains Partial. Rosy can create and persist a schedule and observe
the next-run banner, but neither schedule nor watcher cards expose the ellipsis
menus that source code declares. Edit, run-now, pause/resume, and delete are
therefore unreachable in the shipped UI. The monitoring-mode picker is still
unreadable on Ventura. More seriously, both scheduled and watched runs lose the
assigned folder in the created chat despite `DispatchRequest` carrying
`folderPath` and `ExecutionContext` declaring Intel folder activation. A watcher
also created and persisted the user turn without generating an assistant reply.
Treat folder activation and background generation completion as separate runtime
failures; do not infer either from successful session creation.

## 2026-09-13 — Rosy acceptance retest, sections 8–10

Agent Memory's navigation and dependency boundary pass: Recent Chats and New
Chat retain the agent, all Database subtabs preserve navigation, and the absent
Intel database backend is explained without fake mutation controls. Pinned-fact,
episode, and compact-empty-state acceptance remains blocked by the existing
distillation regression. Do not record those as independent rendering failures
until Rosy can generate or load trustworthy distilled data again.

The reorganized Settings sidebar passes Rosy Ventura acceptance at narrow,
normal, and full-screen widths, including section and row ordering, counters,
selection, scrolling, the unavailable Intel group, persistent Developer Tools
reveal state, and Check for Updates.

Native Web Search passes its complete Intel acceptance set: default-off agent
gating, keyless built-ins, web/news/image categories, provider lifecycle and
secret handling, fallback/cancellation, category ordering, custom providers,
safe bounded extraction, legacy-plugin suppression, and Premium consent
separation. Image hits deliberately return structured `image_url` and
`thumbnail_url` fields; the current chat shows links because it has no tool-hit
gallery. Track inline thumbnails with chat presentation work, not as a search
backend defect. Funded Router billing remains a Credits/Router acceptance item.

## 2026-09-13 — Rosy Orchestrator acceptance correction

All screenshots and observations in this acceptance sequence were captured
directly on Rosy running Ventura. They are Intel product evidence, not images of
the current upstream build on the M4.

Rosy confirms the Orchestrator settings route, persistence, reset/inheritance,
and editable model/prompt/generation routing. It does not confirm Gates 3–5B as
a usable Orchestrator: the built-in chat receives no orchestration or delegation
tools, so admission, failure, permission, bounds, cancellation, inline-result,
and target-removal contracts cannot be exercised from the product's primary
Orchestrator surface. The same entry failure blocks every manual
`orchestrator_config` check. A manual Settings delegation sheet and automated
runtime tests are implementation evidence, not proof of model-callable
orchestration.

The audit also found two concrete upstream omissions. Upstream's `Agent.default`
sets `avatar: "green"`; Intel does not. Upstream prepends a substantial built-in
role through `DefaultAgentSystemPromptBuilder`, covering configuration reads and
writes, same-turn action, approval, secrets, and specialist delegation. That file
is compiled out under `OSAURUS_INTEL`, while Intel's replacement composer appends
no equivalent and therefore sends only the editable prompt. Rosy also reports
missing assistant message footer actions and statistics in Orchestrator chat;
track that with the broader chat presentation regression while verifying the
Intel footer-synthesis path.

## 2026-09-13 — Owner acceptance scope boundary

Renée completed direct Rosy acceptance for Native Web Search, the feature in the
later roadmap set she actively uses. She explicitly declines sole responsibility
for exhaustive manual testing of Credits/Router, Channels, Browser Use, Computer
Use, cloud Media, Privacy, and the deferred Chat/Workspaces revamps. Those areas
remain available for future-user and contributor field reports. Unchecked cases
mean untested under this owner scope; they are neither observed failures nor
evidence for **Working and tested** status.

## Settings sidebar parity (2026-09-11)

The Intel sidebar follows upstream's section sequence and row ordering for every
settings surface that exists in this fork: General, Models, Agents,
Capabilities, Automation, and Developer Tools. Developer Tools uses upstream's
persistent reveal switch. Do not add working-looking rows for roadmap features
before their settings surfaces exist. Local Models and Sandbox remain
disabled together under **Not Available on This Mac** (Voice left that section
on 2026-09-29 — see [`VOICE_INTEL.md`](VOICE_INTEL.md) — and sits under General
after Settings, as upstream orders it), immediately before the
Developer Tools footer section, so the upstream organization stays recognizable
without misrepresenting Intel support.

The Orchestrator chain is documented as an Intel dependency-ordered plan and
focused test contract in [`ORCHESTRATOR_INTEL_PLAN.md`](ORCHESTRATOR_INTEL_PLAN.md).
Intel Gates 1–4 provide persistent built-in configuration, a real settings route,
effective runtime model/prompt/generation resolution, and a manual one-turn
delegation sheet. Gate 5A adds a Settings-owned declarative planner/applier for
the existing `default_agent` and `delegation` stores. Gate 4 admits only explicitly selected custom agents and remote
cloud models; Ask/Deny/Always Allow is scoped to the exact launcher/target pair;
the child is fresh, one-turn, one-at-a-time, tool-free, bounded by input/tokens/
output/timeout, cancellable, and returned as inline text. M4 automated validation
and the x86_64 build are recorded separately from pending Rosy Ventura QA.
Child tools and model-owned autonomous delegation remain later dependency/backlog
work because Intel cloud tool-loop limits are not request-scoped.

## 2026-09-12 — Intel Orchestrator declarative configuration Gate 5A

Upstream's broad configuration plane was not transplanted. Intel exposes strict
version-1 JSON for two compiled, durable domains only: `default_agent` and
`delegation`. Orchestrator Settings exports the current slice, previews a
deterministic before/after plan, asks the user to approve that exact plan, rejects
stale/mismatched/replayed approval, writes atomically, and verifies fresh disk
bytes. Unknown domains, secret-shaped keys, and secret references fail before
mutation. Other upstream domains stay in their owning backlog until their stores
and approval contracts exist.

Two implementation traps are now part of the sync contract. Persistence
verification must bypass caches: the first adapter cached requested state before
the disk write, which could make a failed save look verified. Secret detection
must distinguish credentials from ordinary limits: a broad `token` substring
check incorrectly rejected `max_tokens`. JSON numeric decoding must also reject
bridged booleans explicitly.

This is Gate 5A, not the model-facing half of upstream parity. A callable tool and
chat approval card remain Gate 5B because they require a caller-independent,
user-owned approval queue. Never expose the Settings receipt-minting method to a
model as a substitute for that boundary. Focused M4 validation passed 13 tests in
one suite with isolated storage. The final app compiled and linked for x86_64 with
minimum macOS 13.0; the known `swift-secp256k1` stale-output copy-denial prebuild
noise remains visible and tracked. Rosy Ventura acceptance remains pending.

## 2026-09-11 — Bounded Intel Orchestrator Gate 4

Gate 4 is implemented as the smallest user-facing text path. The manual sheet
requires explicit admission for both the custom-agent target and its remote model,
rechecks availability before dispatch, and persists the exact target-pair
permission choice. It supports Ask, Deny, and Always Allow, with Ask producing a
per-run approval. The runtime creates one fresh child request, suppresses child
tools and nested spawning, permits one active child globally, enforces input,
token, output, and timeout limits, handles cancellation, and displays a bounded
inline result.

This is Partial product parity until Rosy Ventura validates the built UI and live
behavior. No durable child session, filesystem artifact, queue, background
continuation, or model-owned spawn is claimed. Child tools and model-owned
autonomous delegation stay in the later dependency/backlog because Intel cloud
tool-loop limits are not request-scoped.

---

## Rosy titlebar-control report (2026-09-11)

A screenshot appeared to show missing close, minimize, and zoom controls on Rosy.
The first M4 reproduction attempt was invalid: macOS placed its screen-sharing
indicator directly over the traffic-light area, and the app under inspection was
initially a current upstream build rather than the Intel fork. Accessibility still
reported all three standard controls in the isolated Intel build, but that does
not prove their appearance on Ventura. Do not infer a titlebar regression or land
a speculative fix from a captured screenshot. Validate directly on Rosy with
screen sharing stopped, then record the Ventura result and any confirmed cause.

---

## Post-sync restoration: Knowledge and the full Project page (2026-09-08)

The two deferrals recorded below are now resolved. Intel Knowledge is a real,
local collection registry and encrypted semantic index, backed by the same
pure-Swift embedding path already proven by Memory. Projects now expose the
upstream-style split page with shared instructions, selectable Knowledge
collections, a default agent, shared memory preview/deep-link, and a working
folder inherited by new chats.

Working folders are owned by each chat, persisted in its session JSON, and
resolved through a task-local root during tool execution. This matters for
multi-window safety: choosing a folder in one chat cannot silently redirect
another chat's file tools. Claude Code also receives the active chat folder as
its process working directory. Project recall is additive to agent-scoped
personal recall; project transcripts and distilled episodes continue to build
when personal memory is disabled for that agent.

Validation at this checkpoint: the package build passed, and **793 tests in
120 suites** passed, including concurrent working-folder isolation and legacy
project/session decoding. The signed canonical x86_64 Rosy workspace build also
passed and produced the deployable app.

---

## Sync 0.24.3 → 0.24.7 (2026-09-07)

**Range:** `4528b56f..7e109ade` — **53 commits**. Deterministic exclusion triage produced
33 review candidates, 8 new-subsystem-only commits, 5 infrastructure-only commits,
5 release/docs-only commits, and 2 excluded-only commits. The 33 survivors were read
individually; the complete ledger is
[`UPSTREAM_TRIAGE_0.24.7.md`](UPSTREAM_TRIAGE_0.24.7.md).

**Ported:** the Full Disk Access system-TCC/SQLite-header probe pair; Claude split-export
index and batch-ZIP import guidance; project-aware New Chat; ⌘B sidebar and next-agent
shortcuts; folder-chip accessibility; metadata-only session hydration; UTF-8 token
estimation; and the lock-backed tool-configuration quit drain. The CLI launch fallback
also now waits for the application process instead of mistaking cold server startup for
a failed launch.

**Deferred at this checkpoint (subsequently resolved above):** project folders needed
per-chat folder ownership before they could be safe on Intel, and clickable Knowledge
links waited for the local-first Knowledge milestone. The browser-tab/history shell is a
larger reconciliation with the Intel Projects and toolbar structure. Local vMLX/MTP,
local-model residency, upstream
agent-loop/delegation, sandbox, skill mutation, and upstream appcast changes remain skips.

As in the previous sync, every useful change was hand-ported. No upstream commit was
cherry-picked wholesale.

**Validation:** `swift test --no-parallel` passed **715 tests in 107 suites**;
`swift build --arch x86_64` passed; and the unsigned x86_64 workspace build passed
with deployment target macOS 13.

---

## Completed sync: 0.20.3 → 0.24.3 (triaged 2026-09-02, implemented 2026-09-02/03)

**Range:** `9124d696..4528b56f` — **783 commits**, upstream `0.20.3` → `0.24.3` (+17 untagged).
**Status: Waves A–E are ported and committed on `sync/0.24.3` / `intel-fork`; nothing is released
yet.** See *Sync execution log* at the end of this section. The triage below is what the work was
planned from; the staged execution plan lives in
[`SYNC_0.24.3_PLAN.md`](SYNC_0.24.3_PLAN.md), and the full per-commit verdict table (all 476
reviewed commits) is in [`UPSTREAM_TRIAGE_0.24.3.md`](UPSTREAM_TRIAGE_0.24.3.md).

**Shape of the work (decided 2026-09-02): three releases.**

| Release | Contents |
|---|---|
| `1.0.32` Stabilize | keychain + Router hotfixes, then the Sentry crash/hang set |
| `1.0.33` Modernize | fast-forward the 52 PORT-touched pristine files, then proxy + MCP |
| `1.0.34` **Projects** | `8a9d32ea` rebuilt against the Intel mirrors, then the rest of chat QoL |

Backlogged: `311d9095` (storage encryption — gated on root-causing Rosy's `hmac` decrypt error)
and the 61-commit deferred shelf (re-triage after 1.0.34).

### How this triage was produced

A deterministic classifier (not judgment) first eliminated **307 of 783** by parsing the
164-path `exclude:` list straight out of `Packages/OsaurusCore/Package.swift` and intersecting
it with each commit's touched files:

| Auto-bucket | Count | Rule |
|---|---:|---|
| IGNORE | 92 | docs / `.github` / appcast / `.xcstrings` / evals only |
| NEW-SUBSYSTEM | 90 | touches **only files absent from the fork** — brand-new upstream subsystems |
| INFRA-ONLY | 76 | only `Package.resolved` / `Package.swift` / xcworkspace — vmlx repin churn |
| SKIP | 49 | every touched file is on the `exclude:` list |
| **REVIEW** | **476** | touches ≥1 file the Intel target actually compiles |

The 476 survivors were then split into 5 chronological windows and judged individually.

### Verdict totals (476 reviewed)

| Verdict | Count |
|---|---:|
| ✅ PORT | **211** |
| ⛔️ SKIP | 204 |
| ⏸️ DEFER | 61 |

| Window | Upstream range | Tags | PORT | SKIP | DEFER |
|---|---|---|---:|---:|---:|
| W1 | `b8ef10aa..3bee1703` | 0.20.3 → 0.21.0 | 52 | 32 | 12 |
| W2 | `f09b2123..a15efa73` | 0.21.0 → 0.21.13 | 40 | 45 | 11 |
| W3 | `93e6394e..5bb946f7` | 0.21.13 → 0.22.9 | 26 | 61 | 9 |
| W4 | `d417cdf9..c4d9d140` | 0.22.9 → 0.22.20 | 57 | 29 | 10 |
| W5 | `4e2bcb03..e03127e7` | 0.22.20 → 0.24.3 | 36 | 37 | 19 |

> ⚠️ **Confidence caveat.** The per-commit verdicts are a **first-pass triage by small models**,
> not a review. They are a map of where to dig, not an authorization to cherry-pick. Verify each
> commit against fork reality before it lands. Known first-pass errors already corrected:
> Product Hunt marketing dialogs (`f8b1c02e`, `67eeaf0b`) were mislabelled PORT; the
> swap-pressure banner series (`a9d2a150`, `29fedb38`, `1b58dcf9`) warns about *local model*
> RAM pressure and is meaningless on a cloud-only fork.

### Why 783 collapses to 211

Upstream spent this era building an **agent-orchestration platform**: Orchestrator + delegation,
Agent Channels (Telegram/iMessage), subagent batching, Computer Use + AppleScript, Skills,
Knowledge base, Browser Use, image/video generation, and a community model-compat leaderboard.
The fork amputates every one of those. This is not drift — it is a divergence of *purpose*.
Upstream went agentic-multiplayer; the Intel fork is sovereign cloud inference on old metal.

### The five PORT clusters

1. **Cloud provider & Router hardening** — the fork's lifeline.
   `5f12d260` (remote-provider crashes/hangs, endpoint trust, **Router spend safety**, streaming) ·
   `563f9174` (Router 409 idempotency on refunded iterations) · `6ecd2133` (credits UI dollars→credits) ·
   `89ccb249` + `757807f9` (redeemable credit codes) · `0a8c5008` (providers stuck disconnected after
   relaunch) · `577a3eee` (honor custom-provider context windows) · `4137884f` (media rejection recovery
   + OpenAI hardening) · `f9478c0f` (lenient decode for nonstandard streaming chunks during tool calls) ·
   `f01e5d44` (xAI OAuth stale catalog) · `bbad6ed9` (Fireworks only showing 6 models)
2. **Keychain & identity** — `984debe2` (harden keychain on relaunch + identity restore from recovery
   phrase) · `e06996e3` (specific keychain errors, recover ACL-denied credential saves). Directly on top
   of the fork's stable-signing-identity scar tissue.
3. **Crashes & main-thread hangs** — Sentry-triaged, generic AppKit/SwiftUI: `03ea4c93`, `c8be96cc`,
   `99537680`, `6daf54cb`, `dfd412f6`, `0d07b052` (notch display-reconfig + TextKit), `3ba84c38`,
   `2eac8d32`, `286c4a9a`, `cc6732d7`, `161e6ca5`.
4. **Chat QoL** — full-text search + ⌘F (`5ada76dc`) · Projects/chat grouping (`8a9d32ea`) · pinned chats
   (`6ae20356`) · multi-select delete/archive (`479133ba`) · auto chat titles (`5bb946f7`) + `/title`
   (`3580502c`) · import from ChatGPT/Claude/Grok (`311f327c`, `48c6d197`) · delete individual messages
   (`c4d9d140`) · ⌘N (`e0eeba12`) · ⌘± zoom (`1b955c2b`) · resizable sidebar (`035ed272`) · inline +
   display LaTeX (`f3608d88`, `8a8f01ec`) · escape-eats-your-prompt fix (`08eb8bd8`) · LLM context
   compaction (`ce414b3f`) · `96b05d20` (hide local-memory warnings for cloud models).
5. **Storage, proxy, MCP** — `311d9095` (storage encryption opt-in, 50 files — SQLCipher, handle with
   tongs) · `9ddb49b0` (migration hardening) · `304ad2bb` + `0ba6a01a` + `52d4aa9b` (global proxy) ·
   `774aa836` (MCP session recovery + OAuth single-flight) · `3f4791e7` (paginated tool discovery) ·
   `12ff17c7` (bearer 401 classification) · `f5009855` (MCP URL detection in provider form).

### Blanket SKIP (do not revisit)

Orchestrator / delegation (`8d7c3dd4` alone is a 195-file refactor), Agent Channels + Telegram +
iMessage, Computer Use + AppleScript, Skills, Browser Use, image/video generation,
every MTP / speculative-decoding / vMLX repin, the entire evals harness + community leaderboard,
Sandbox, and upstream's own marketing modals (Product Hunt, "what's new" for amputated features).

> **Not blanket-SKIP: the Knowledge base.** It was previously written off as permanently
> amputated because it needs embeddings. That is obsolete — the fork's pure-Swift model2vec
> `potion-base-8M` static embedder already runs acceptably on Rosy (it powers local semantic
> memory). Knowledge is therefore **viable on Intel and wanted**, just not in this sync. See
> the backlog in [`SYNC_0.24.3_PLAN.md`](SYNC_0.24.3_PLAN.md) §10.

### Sync execution log (2026-09-02/03)

| Commit | Wave | Result |
|---|---|---|
| `9ca6c90f` | A — keychain / Router / provider | 7 candidates → 4 partial ports, 3 dissolved to SKIP |
| `56e3a422..0680502c` | B — crashes & hangs | 11 candidates → 8 hand-ported, 3 SKIP |
| `1c84bf11` | build | `swift-secp256k1` → 0.23.2 (Swift 6.4; see the pin note above) |
| `52cf68ce` | C — pristine fast-forward | 50 selected → 33 landed, 17 reverted as coupled |
| `7b816ca5` | E′ — proxy & MCP | 8 candidates → 5 ported/partial, 3 SKIP |
| `c53a84f0` | D₀ — **Projects** + math | rebuilt against Intel mirrors; knowledge dimension dropped |
| `b1c68b3b` | D₁a — search, pinned chats, multi-select | salvaged after a rate-limit interruption |
| `2d6ee24d` | D₁b — titles, import, delete, resize, shortcuts | 9 ported, 1 declined, 1 SKIP |

**Two numbers worth carrying into the next sync:** **zero** upstream commits applied as a clean
cherry-pick — every single one needed hand-porting or reverting. And **~31%** of first-pass PORT
verdicts dissolved once checked against what the fork actually compiles. Budget for verification,
not transcription.

**Not ported, deliberately:** `ce414b3f` (LLM context compaction — ~3800 lines tied to local
warm-up and KV-cache machinery this fork lacks) and `96b05d20` (hides local RAM/swap warnings that
do not exist here). Both belong to the backlog, not to a future retry-as-is.

---

## Sync 0.20.3 → `9124d696` — global-proxy batch (2026-06-17, Session 10)

12 commits in `7901ec42..9124d696`, all the upstream "Route X through global proxy" series
(threading network calls through `GlobalProxySettings`) plus a couple of fixes. **Ported (4):**

| Upstream | Intel action |
|---|---|
| `23aaa5cc` | router API → global proxy — our `OsaurusRouterAPIClient` (uses `makeSession(base:)` verbatim) |
| `572273a8` | theme API → global proxy — `ThemesAPIClient` (`makeSession(base:)` verbatim) |
| `62755e65` | markdown image downloads → proxy — `MarkdownImageView` + `NativeMarkdownView`; mapped upstream's `sharedSession()` → our `makeSession()` |
| `17f27b4f` | sandbox-plugin manifest fetch → proxy — `SandboxPlugin.fromURL`; `sharedSession()` → `makeSession()` |

> **Proxy-API note:** Intel's `GlobalProxySettings` exposes only `makeSession()` (fresh per
> call), not upstream's cached `sharedSession()`/`currentProxyCacheKey()`. Every upstream
> `sharedSession()` consumer maps to `makeSession()` — functionally equivalent (always honors the
> current proxy), just uncached. Do NOT port `currentProxyCacheKey()` for those consumers. **Update 2026-10-07:** `GlobalProxySettings.currentProxyCacheKey()` now exists on Intel for one caller, `MCPOAuthHTTPTransport.noRedirectSession()` (upstream #1276/#2990): that session carries a delegate, so building one per call would leak; it is cached per proxy key like upstream.

**SKIP (excluded/absent/divergent):** `07ba93e1` (MCP OAuth → proxy — our MCP OAuth is divergent;
`MCPOAuthHTTPTransport`/`noRedirectSession` absent, no valid target), `6e47dfe9` (`SandboxManager`
excluded), `7dc814bf` (`RelayTunnelManager` excluded), `5621ef11` (`RemoteAgentManager` excluded),
`217c8c7d` (`PrivacyFilterModelDownloader` absent — model-download subsystem), `8247f63a`
(`GitHubSkillService` excluded), `9124d696` (`ShareArtifactTool` excluded).
**DEFER:** `395fe51e` (allow manual provider models during connection tests — needs a `manualModelIds:`
param threaded through the excluded/mirrored `IntelStubConformers.testConnection` for a niche
Azure-deployment onboarding flow; ~zero value for Intel's cloud-DeepSeek path).

## Sync 0.20.0 → 0.20.3 (2026-06-14, Session 9)

21 commits in `24924e6f..7901ec42`. **Ported (7):**

| Upstream | Intel action |
|---|---|
| `8dd49a65` | Codex OAuth diagnostic context (`ProviderNetworkDiagnostics`) |
| `4569b76f` | OAuth → global proxy — adapted `GlobalProxySettings.sharedSession()` (unported) → `makeSession()` |
| `13bb8b47` | configurable Hugging Face cache path (down-leveled the new `onChange`) |
| `ef180dd8` | local access-key lifecycle — `AccessKeyLifecycleService`; ServerView adapted (`ServerController` excluded → server is loopback-only) |
| `7901ec42` | **partial** — ChatView static `ISO8601DateFormatter` cache (main-thread alloc); `PluginRepositoryService` part skipped (excluded) |
| `6c18cb91` | **partial** — `ToolConfigurationStore` only; the ToolsManagerView tools-section hang fix needs the **unported `37a2291b` `ToolAvailability`** + a card refactor that would lose the M16 blank-gap fix |
| `bd0e196d`+`54d650ba` | `Localizable.xcstrings` full-file from upstream |

**SKIP (excluded/divergent):** `b768bbcb` (RemoteProviderService — Intel uses CloudChatEngine),
`9e390950` (PluginHostAPI), `33c41661`/`8ff06de3` (host stdio MCP → excluded `SandboxStdioRunner`),
`dee498b8` (ToolIndexService/CapabilityTools), `e5419a3b` (MLX kv-cache), `5b3c2fa6` (paste-URL — a
*fix* to a feature Intel's divergent `RemoteProviderEditSheet` never had). **DEFER:** `e8bcba8a`
(onboarding model-selection — mixed with excluded RemoteProviderManager/ToolIndexService).
**IGNORE:** 3 appcasts, `44bc8ae6` (whats-new), `ae34ca6a` (legacy storage marker).

> **Versioning note:** the fork keeps its **own** version line (`1.0.x`) — we do
> NOT peg it to upstream's number (the fork amputates whole subsystems, so a
> pegged number would imply false parity). The upstream correspondence is shown
> as *metadata* in the About panel + release notes, sourced from a single
> constant: `IntelBuildInfo.upstreamBase` / `upstreamCommit`. Keep that constant
> in lockstep with the two values above.
> 2026-12-24: now 0.25.34 / `4a79f1ef`, the last Classic release. Nothing to
> port: after `29367dda` it only changes upstream's CI cache (#3674).

## Sync 0.19.15 → 0.20.0 (2026-06-14, Session 6)

95 commits in `d132b728..24924e6f`. The exclude-list amputates MLX/memory/skills/
slash-registry/sandbox/p2p, so most were SKIP. **Ported (15 substantive):**

| Area | Upstream | Notes |
|---|---|---|
| tok/s accuracy | `26573b24` | new `RollingTokenRate` (shared) |
| image context tokens | `0da56927` | `Attachment` resolution-based estimate |
| theme button colors | `0c5b4bf0` | `ThemeEditorView` |
| raw JSON theme editor | `15df6096` | new `ThemeJSONEditorCodec` + editor; resolved union with the bg-decode hang fix |
| theme-editor + watcher hang | `76a07e24` | bg image decode off-main (`decodeThemeBackgroundImage`) |
| fatal crashes | `62191278` | only `ModelMediaCapabilities` applies — PrivacyFilter is DU (Intel lacks it); `osaurusApp` kept ours |
| quit/plugin-teardown crash | `0168ff40` | `ExternalPlugin`/`DebugLog`; `AppDelegate` kept ours (excluded teardown deps), `TelemetryService` DU |
| ClipboardService main-thread hang | `f1b069de` `374e3190` `1bb474c1` | pasteboard XPC moved off-main (recurring fix; `ModelDetailView`/`ManagementBadgeStore` kept ours) |
| tool-envelope hang | `69753ad8` | `ToolEnvelope` shared; `ToolRegistry` excluded (took theirs, dead code) |
| chat-jump-on-completion | `2c4d6089` | **merged** into our Intel `handlePostSnapshotScroll` — kept our `isNewTurn`/`wasPinnedToBottom` structure, added the `isStreaming` gate |
| sidebar rename | `24a5e3e9` | sidebar UI auto-merged; the view-model sync (`session.title`/`archived`) hand-ported into Intel `ChatContentView` callbacks (chat layout is extracted on Intel) |
| visual/interaction polish | `3a4edaae` | theme polish (CustomTheme/Theme/AgentInlineBlocks) only; `FloatingInputCard` budget-tint kept ours (needs excluded `ContextBudgetManager`), `ShimmerLabel` DU dropped |
| localization | `392954aa` … `e6894ce5` | full-file `Localizable.xcstrings` from upstream (both Intel strings present) |

**SKIP (bulk):** all vMLX pins + Gemma/DiffusionGemma/MLX runtime + memory/episodes +
skills/slash-registry + WindowManager/ModelManager hang fixes (excluded) + appcasts/CI.

**DEFER (revisit in a focused session):**
- `58aab452` **hosted inference** (0.20.0 marquee) — `ContentBlock`/`ChatTurn`/`OpenAIAPI`/
  `RemoteProviderManager` mirrored/excluded; conflicts with `CloudChatEngine`.
- `a39b2d89` **p2p e2e encryption** — isolated `Identity/*` pairing; not exposed on Intel.
- `7068b131` **sandbox-by-default** — `BuiltinSandboxTools`/`SandboxToolRegistrar` excluded.
- `2a58c239` + `ae4541d4` **model-picker UX** — Intel's `ModelPickerView` diverged
  (`cachedGroupedOptions`/`groupedBySource()` vs upstream's `rebuildTabs()` tabs); reconcile later.
- `c2231910` slash command (excluded registry), `4a9a23f0` system prompts (excluded composer),
  `37a2291b`/`be43da1a` tool/MCP diagnostics (excluded deps), `3a743373` external-model-mgmt
  (Intel-kept `ModelDetailView`/`AppDelegate`), `e6b78e36` onboarding polish, `fc1626c6` whats-new.

### Deferred-shelf deep dive (2026-06-14, Session 7)

Re-examined the deferral list for faithful portability. Outcome:

**✅ Ported faithfully:**
- `c2231910` **`/agent` slash command** — `SlashCommand` + picker UI (`SharedHeaderComponents`)
  applied verbatim; `chatToolbarOpenAgentPicker` was added only to `ChatWindowManager`'s
  `#if !OSAURUS_INTEL` branch, so it was **mirrored into `IntelDataConformers`** and the listener
  bridged into the Intel `IntelToolbarAgentView` (`openPickerTrigger` + `.onReceive`) so the command
  actually opens the picker. (3× two-param `onChange` down-leveled for Ventura.)
- `3a743373` **prune-deleted external models** — `ExternalModelLocator` +`pruneMissing()` call in
  `ModelPickerView`. The reveal-in-Finder **UI** lives in the divergent `ModelDetailView` → kept ours.

**🧱 Architecturally incompatible (NOT faithfully portable — rooted in amputated subsystems):**
- `a39b2d89` **p2p e2e** — crypto is self-contained but its transport (`BonjourBrowser`/
  `RelayTunnelManager`) is excluded; encrypting a channel Intel never opens = dead code. *(still blocked)*
- `be43da1a` **local MCP probe** — `MCPProviderProbeService` hard-needs excluded `SandboxStdioRunner`. *(still blocked)*

**🔧 Ported as Intel glue (Session 8, 2026-06-14 — `dfcc19cc`):**
- `58aab452` **hosted inference / "Osaurus Router"** — initially called incompatible, but
  `CloudChatEngine` already routes to any OpenAI-compatible provider via the stubbed
  `RemoteProviderManager`, so it WAS doable as a glue port. The "wallet" is the user's
  existing Osaurus identity (EIP-191 `deriveOsaurusId`→EVM address), not a separate wallet.
  Added `.osaurusRouter` provider type, the self-contained Router/credits files, a managed
  provider registration + signed catalog fetch in the stub, request signing in
  `CloudChatEngine` (stream+complete), and a `ManagementTab.credits` entry. Dropped the
  redundant `OpenAICompatibleStreamParser` (CloudChatEngine streams natively) and decoupled
  `StorageMutationGate`/`FeatureTelemetry`/insights cross-refs. **Compiles app-wide; live use
  needs a funded router account (untested).** Composer credits-chip deferred.
- `a39b2d89` **p2p e2e** — crypto is self-contained but its transport (`BonjourBrowser`/
  `RelayTunnelManager`) is excluded; encrypting a channel Intel never opens = dead code.
- `be43da1a` **local MCP probe** — `MCPProviderProbeService` hard-needs excluded `SandboxStdioRunner`.

**⏭ Skipped / needs-rewrite:** `2a58c239`+`ae4541d4` model-picker (Intel's grouping model would need
re-architecting to upstream's tabs — not a faithful diff), `7068b131` sandbox-default (enforcement in
excluded `BuiltinSandboxTools`), `fc1626c6` whats-new (keyed on excluded sandbox/pairing), `e6b78e36`
onboarding polish (low value).

## Sync workflow (monthly)

```bash
git fetch upstream
# Only NEW commits since last sync — never reparse old ones
git log d132b728..upstream/main --oneline
# Classify → PORT/SKIP/MIRROR → cherry-pick/ignore → update this ledger
# Then check nothing new slipped past the gap scripts (both must exit 0):
python3 scripts/upstream/classify_gap.py
python3 scripts/upstream/classify_gated.py
# And that every upstream commit touching a file Intel compiles was examined
# (ends with "UNTRIAGED 0"; verdicts in docs/COV_REAUDIT.md):
python3 scripts/upstream/cov_reaudit.py upstream/main
# When done:
#   1. update the "Last synced upstream commit" hash + "Upstream version era" above
#   2. update IntelBuildInfo.swift (upstreamBase + upstreamCommit) to match
#      — that constant feeds the About panel and the release-notes footer.
```  

---

## Triage Rubric

```
For each upstream commit:
  git show --stat <commit>

  IF all files in Package.resolved + Package.swift
    → SKIP "vMLX version pin"

  IF all files in exclude: list AND no Intel mirror exists
    → SKIP "amputated subsystem"

  IF all files in test directories
    → IGNORE "test-only"

  IF any file in exclude: list WITH an Intel conformer mirror
    → MIRROR "re-implement in <conformer file>"

  IF all files in shared (non-excluded, non-test) code
    → PORT — cherry-pick

  IF mixed (some shared, some excluded)
    → EVALUATE — port shared subset, skip excluded
```

## Perpetual Conflict Files (always `--ours`)

- `Package.swift` — different dependencies, exclude list, OSAURUS_INTEL flag
- `Package.resolved` — different dependency graph

> **Deliberate pin divergence (2026-09-02): `swift-secp256k1` is `exact: "0.23.2"` here,
> while upstream stays on `exact: "0.21.1"`.** 0.21.1 does not compile under Swift 6.4:
> `UInt256` declares both `SIMDWordsInteger` and `UnsignedInteger`, both of which require
> `words`, and the newer compiler rejects `for word in words` as ambiguous
> (`P256K/UInt256.swift:215`) — even though the package already declares
> `swiftLanguageModes: [.v5]`. This breaks **every** commit including untouched baselines, in
> both architectures, so it is not sync damage. Upstream has not hit it because they are not on
> 6.4 yet. 0.23.2 builds clean with no source changes on our side. When upstream eventually
> bumps their pin, drop this divergence and follow them.
>
> **Knock-on effect — build-tool plugin validation.** 0.23.2 ships a
> `SharedSourcesPlugin` build-tool plugin that 0.21.1 did not. Xcode refuses to run an
> unvalidated package plugin from the command line, so `xcodebuild` dies at
> *"Validate plug-in SharedSourcesPlugin"* **before compiling a single file**, while
> `swift build` is unaffected — which makes it invisible to the usual Ventura build check.
> `scripts/build/build_rosy.sh` (the release path, called from `cut_intel_release.sh`) and
> `scripts/build/build_arm64.sh` therefore pass `-skipPackagePluginValidation
> -skipMacroValidation`. Without them the release ceremony fails with three lines of output
> and no obvious cause. Remove these flags if the secp256k1 pin is ever reverted.
- `RuntimePolicySourceTests.swift` — vMLX source-policy tests

---

## Sync Log

> **vMLX pins (~97 commits):** Batch-classified SKIP based on 30-commit sample analysis (63% ratio).  
> These touch only `Package.resolved` + `Package.swift` for vmlx-swift version bumps.  
> Intel uses `IntelStubs` — all harmless noise. Not individually listed; covered by the hash  
> range `d0782cbb..109e0306`. Individual hashes can be retrieved with:  
> `git log d0782cbb..109e0306 --oneline -- Packages/Package.resolved Packages/OsaurusCore/Package.swift`  
>  
> Commits below are the **substantive** upstream changes that required Intel action.

| # | Upstream Hash | Class | Intel Action | Files | Result |
|---|---|---|---|---|---|---|
| 1 | `61245f1a` | PORT | cherry-pick | IdentityView.swift | ✅ Clean — auto-merged |
| 2 | `5a9207c1` | PORT | deferred | RemoteProviderEditSheet.swift | ⚠️ Deferred — upstream file diverged too far; Intel version kept. URL-split feature to be manually ported later. |
| 3 | `4fc80157` | PORT | cherry-pick (skip xcstrings, keep test deleted) | AgentStarterTemplate.swift, AgentAvatarView.swift, OnboardingProgress.swift, +6 guarded files | ✅ Conflicts resolved; guards re-added |
| 4 | `95ad4ef3` | PORT | cherry-pick (skip ModelManager, OnboardingConsent, xcstrings) | +11 guarded onboarding files | ✅ Conflicts resolved; guards re-added |
| 5 | `a0ebae22` | PORT | cherry-pick (skip test file, keep guarded file) | ProviderPresets.swift, ProviderCredentialInstructions.swift, OnboardingConfigureAIView.swift | ✅ AtlasCloud provider preset — pre-req for Grok OAuth |
| 6 | `d9fd0db1` | PORT | cherry-pick (skip RemoteProviderService, xcstrings) | ProviderPresets.swift, ProviderCredentialInstructions.swift, +5 files | ✅ MiniMax provider preset — pre-req for Grok OAuth |
| 7 | `806de1a0` | PORT | created XAIOAuthService.swift + cherry-pick (discard excluded/guarded files) | ProviderPresets, RemoteProviderConfiguration, OAuthLoopbackServer, OAuthSignInCoordinator, ProviderCredentialInstructions, RemoteProviderEditSheet (reverted), XAIOAuthService | ✅ Core shared files ported; RemoteProviderEditSheet kept Intel version; RemoteProviderService/RemoteProviderManager changes discarded (excluded/irrelevant) |
| 8 | xcstrings sync | SYNC | `git checkout upstream/main` — full-file replacement | Localizable.xcstrings (38 commits worth of localization changes) | ✅ 2761 strings; both Intel strings already present upstream |
| 9 | `aa444a5a` | PORT | cherry-pick | MCPProviderManager.swift, ModelPickerItemCache.swift | ✅ Clean auto-merge — MCP hangs fix |
| 10 | `3ff495ef` | PORT | cherry-pick (manual conflict resolution) | ChatWindowManager.swift, NativeToolCallGroupView.swift, SystemPermissionService.swift | ✅ Resolved: VLMDetection excluded, SystemPermissionService took upstream, ChatWindowManager kept Intel, NativeToolCallGroupView manually patched |
| 11 | `c43cf17e` | PORT | cherry-pick | ChatSessionSidebar.swift | ✅ Clean auto-merge — chat rename guard |
| 12 | `9b79161b` | PORT | selective shared-file port (DIFF application, NOT whole-file replacement) | ChatToolChoicePolicy (NEW), FloatingInputCard, ToolsManagerView, ModelFamilyNames, ModelFamilyGuidance, ModelOptions, ModelOptionsStore, ModelMediaCapabilities, ModelMetadataParser, SystemPromptTemplates, ToolEnvelope, OsaurusPaths, FolderTools, StorageKeyManager, KeychainQueryHelpers, ToolSecretsKeychain, MCPProviderKeychain, RemoteProviderKeychain, DocumentChip (onInline param) | ✅ Partial — shared files only. HTTPHandler, Router, AppDelegate, CacheSection, ConcurrencySection, ChatView kept Intel versions (upstream too divergent). Intel conformers: added .required to ToolChoiceOption; Phase B ToolRegistry upgrades (folderToolNames, runtimeManagedToolNames, builtInSandboxToolNamesSnapshot, invalidToolArgumentsEnvelope).
| 13 | `1dbe7ed3` | PORT | selective diff (3 shared, 3 skipped) | OsaurusPaths, FloatingInputCard, SystemMonitorService | ✅ Free-space query swap, paste monitor crash fix, doc. AppDelegate/HTTPHandler/OsaurusServer skipped (MLX-specific). |
| 14 | `a213f3ce` | SKIP | MLX-only load policy | AppDelegate.swift | ⏭ Intel AppDelegate doesn't use ToolIndexService. |
| 15 | `f59a6cf0` | SKIP | MLX-only telemetry | HTTPHandler.swift | ⏭ Telemetry field in MLX orchestration path. |
| 16 | `c46c0682` | SKIP | MLX-only cold-tier pin | OsaurusServer.swift | ⏭ Intel OsaurusServer already minimal (no IdleStateHandler). |
| 17 | `8e1b42ba` | PORT | cherry-pick (resolved: re-added guard) | Localizable.xcstrings, 2 Onboarding views | ✅ OnboardingCreateAgentView + OnboardingWelcomeView guards re-added. |
| 18 | `a8d336ec` | PORT | cherry-pick (resolved: re-added guard) | xcstrings, 8 Onboarding files | ✅ Guards re-added; 2 excluded files kept deleted. |
| 19 | `edadc1f2` | PORT | cherry-pick (kept Intel ChatView/PluginsView) | xcstrings + 28 files | ✅ Chinese translations; Intel views preserved. |
| 20 | `396abe4f` | PORT | cherry-pick (gated new codex file) | PDFPPTXWorkflowService (NEW) | ✅ Gated behind #if !OSAURUS_INTEL. |
| 21 | `5145c37a` | PORT | cherry-pick (reverted FolderTools) | WorkspaceWriteSafety (NEW) | ✅ New file kept; FolderTools reverted (sandbox deps). |
| 22 | `8d94f864` | PORT | cherry-pick (reverted ProvidersView/RemoteProvidersView, gated diagnostics) | ProviderNetworkDiagnostics (NEW), ProviderDiagnosticsRowsView (NEW) | ✅ New files gated; Intel views preserved. |
| 23 | `d132b728` | PORT | cherry-pick (clean auto-merge) | ManagementBadgeStore, ServerView | ✅ Main thread hang fix — key gen off main actor. |
| 24 | `63bf3a3c` | PORT | cherry-pick (resolved: took upstream OAuth) | RelayTunnelManager, MCPOAuthService, XAIOAuthService, OpenAICodexOAuthService, NativeBlockViews, NSWorkspaceAsyncOpen (NEW) | ✅ Streaming/OAuth/relay hang fixes. |
| 25 | `dfca2325` | PORT | cherry-pick (gated WatcherManager, kept Intel ModelDownloadService) | WatcherManager, FloatingInputCard, DirectoryFingerprint, CustomTheme | ✅ Unresolved app hangs fix; Agent.rejectBuiltInForExternalSurface gated. |
| 26 | `bfa4aa01` | PORT | cherry-pick (clean auto-merge into AS branch) | PluginManager.swift | ✅ Keychain reads off main thread; Intel branch unaffected. |
| 27–36 | vMLX pins (4) + CI/appcast (6) | SKIP/IGNORE | — | Package.resolved, Package.swift, CI workflows, appcast XML | ⏭ Batch-skipped. |
| 37 | `0c494229` | PORT | cherry-pick -X ours + gating | 90 files, ChatView kept Intel | ✅ Capabilities refactor; 6 new files gated, 3 shared views reverted. |
| 38 | `6df10354` | PORT | cherry-pick (kept Intel ChatView) | 14 files | ✅ Capabilities persistence fix. |
| 39 | `5737790a` | PORT | cherry-pick (gated RemoteProviderReorderSheet) | RemoteProviderManager, RemoteProvidersView, RemoteProviderReorderSheet | ✅ Provider reorder; new sheet gated. |
| 40 | `f694bbaa` | PORT | cherry-pick (took ours for shared views, gated 3 files) | ExternalModelLocator, ModelCompatibilityDiagnostics, ExternalModelsSettingsView, ModelDetailView | ✅ Model diagnostics; 3 files gated, ModelDetailView reverted. |
| 41 | `522b8a69` | PORT | cherry-pick (removed App/AppIntents — no OSAURUS_INTEL in App target) | AppDelegate (ours), HTTPHandler (ours), ServerController, App/AppIntents | ✅ App Intents removed from Intel App target. |
| 42 | `2f7ff107` | PORT | cherry-pick (resolved test conflicts) | DocumentFormatRegistry, BusinessDocumentSummary (NEW) | ✅ Business document attachment summaries. |
| 43 | `e361e78b` | PORT | cherry-pick (kept Intel PluginsView, gated Claude files) | ClaudePlugin* (NEW, gated), PluginsView (ours) | ✅ Claude plugin marketplace; 7 files gated. |
| 44 | `62c66db5` | SKIP | MLX infrastructure | RuntimeProofValidation, tests | ⏭ ModelRuntime subsystem. |

### Intel-Specific Fixups (commit `8f86d6d5`)

| Fix | Reason |
|---|---|
| RemoteProviderEditSheet.swift reverted to Intel version | Upstream file depends on unported types (ProviderTextField, ProviderSecureField, OpenAICodexOAuthService, disableTimeout) |
| Package.swift: exclude RemoteReasoningPolicy.swift | Depends on excluded ThinkingConfig / RemoteProviderService |
| Stripped `public` from OAuthSignInCoordinator + ProviderCredentialInstructions | Intel module is internal; upstream uses library visibility |
| Re-added `#if !OSAURUS_INTEL` guards to 5 onboarding files | Lost during `--theirs` conflict resolution |
| Removed duplicate ProviderInputFields.swift | Intel defines ProviderTextField/ProviderSecureField inline in RemoteProviderEditSheet |

---

## Stats

- **Total upstream commits processed:** 44 substantive + ~97 vMLX pins + ~38 xcstrings
- **Sessions:** 5 (2026-06-07/2026-06-08) | **Fully caught up to upstream/main** ✅

---

## Deferred / watch-list

- **Chat "bubble" rendering for thoughts + tool-calls.** The Apple-Silicon
  Osaurus renders reasoning/tool-call blocks in a newer "bubble" style; Intel
  renders the 0.19.15 "card" style. The `Native*` chat views
  (`NativeThinkingView`, `NativeToolCallGroupView`, `NativeMessageCellView`,
  `NativeBlockViews` — ~5.3k lines of hand-tuned AppKit) are SHARED, not
  Intel-divergent, so this is **not** an Intel reimplementation — it's a newer
  upstream redesign. It is NOT in the 41 commits after `d132b728` (by subject).
  **Decision (Renée, 2026-06-11): do NOT reinvent it.** If a future upstream
  sync brings the redesign as a real commit, port it then. Otherwise leave the
  card style as-is.

---

## ⚠️ Intel-owned files & post-sync verification (GUARDRAIL)

The `9b79161b` / App-Intents syncs silently **reverted** Intel customizations by
taking "theirs" on cherry-picks (found + fixed in 1.0.15): the README was
replaced with upstream's, and `RemoteProviderKeychain` lost its Intel isolation.
These compile fine reverted, so they slip through. **After EVERY sync, verify
these Intel-owned customizations survived:**

| File | Must contain (Intel) | Not (upstream) |
|---|---|---|
| `README.md` | `🦕 Osaurus (Intel)` header, "Run a model locally" | `Own your AI`, `brew install --cask osaurus` |
| `Packages/OsaurusCore/Services/Provider/RemoteProviderKeychain.swift` | `ai.osaurus.remote.intel` (`#if OSAURUS_INTEL`) | bare `ai.osaurus.remote` only |
| `Packages/OsaurusCore/Services/MCP/MCPProviderKeychain.swift` | `ai.osaurus.mcp.intel` | bare `ai.osaurus.mcp` only |
| `App/osaurus/Info.plist` | `SUFeedURL` → `reneezmp/osaurus-intel`, `SUPublicEDKey` `bYYJJqFx…` (was `7Nh8jSxF…` until 1.0.36) | `osaurus-ai` / missing |
| `scripts/release/cut_intel_release.sh` | `REPO="reneezmp/osaurus-intel"` | upstream repo |
| `scripts/build/build_rosy.sh` | bakes `OsaurusCanonicalData` | — |
| `App/osaurus/osaurusApp.swift` | `About Osaurus (Intel)` + `OsaurusBuildInfo.upstreamShortLabel`; "Report an Issue…" opens `reneezmp/osaurus-intel` (2026-12-26); no Discord in Help | `.applicationName: "Osaurus"`, `discord.gg`, `osaurus-ai/osaurus/issues/new` |
| `.github/ISSUE_TEMPLATE/*.yml` | Intel fork wording, build number and macOS version asked (2026-12-26). GitHub only uses the forms on the repo's **default branch**: `intel-fork` since 2026-12-26 (before, `main`, an old upstream copy). Keep it there; `gh` lists no `issueTemplates` for YAML forms, so check them in a signed-in browser | upstream's contact links |
| `AgentManager.lockedModel`, Lock Model in `AgentsView` | The switch stays (Renée, 2026-12-26) | upstream #3882, which removes it |
| `App/osaurus/AppIntents/AgentEntity.swift` | `AgentManager.shared.agents` (2026-10-10) | `AgentStore.loadAll()` (not compiled on Intel) |
| `Packages/OsaurusCore/AppIntents/OsaurusLocalClient.swift` | Intel `#else` body: in-process `TaskDispatcher` client | upstream's HTTP client only |
| `App/osaurus/Acknowledgements.json` | generated from Intel's own `Package.resolved` (30 packages on 2026-10-10; no vMLX, Containerization, FluidAudio) — rerun `scripts/release/generate_acknowledgements.py` when dependencies change | upstream's list |
| `Packages/OsaurusCore/Identity/MasterKey.swift` (DO NOT isolate) | `com.osaurus.account`, synchronizable — **shared identity, leave as-is** | a `.intel` variant (would fracture identity) |

**Revert-detector** (run after each sync — lists Swift files that lost ALL their
Intel guards vs the last known-good tag):

```bash
comm -23 \
  <(git grep -l OSAURUS_INTEL <good-tag> -- '*.swift' | sed 's/^[^:]*://' | sort -u) \
  <(git grep -l OSAURUS_INTEL HEAD       -- '*.swift' | sed 's/^[^:]*://' | sort -u)
```

**Rule:** the README, the two provider/MCP keychain service names, the updater
config (Info.plist), and the release/build scripts are Intel-owned — on a
cherry-pick conflict, ALWAYS keep ours. The Master Key (`com.osaurus.account`)
is the opposite: shared + iCloud-synced identity, never give it an Intel variant.

---

## ⚠️ Ventura (macOS 13) backport maintenance (Phase B, 2026-06-12)

The deployment target is **macOS 13**, enforced by the compiler. After every
upstream sync, the build will fail on any new API that requires 14+. Recurring
categories to watch for:

| Pattern | Fix |
|---|---|
| `@Observable` macro | Convert to `ObservableObject` + `@Published` |
| `.onChange(of:){ _, v in }` | Down-level to `{ v in }` (bulk Perl regex available) |
| `.onChange(of:){ named, v in }` | Manual: `@State` prev-value var |
| `.symbolEffect` | Remove or `.contentTransition(.opacity)` |
| `.activateAllWindows` | Use `.activateIgnoringOtherApps` |
| new 14+ decorative APIs | ~~Plain 13-compatible replacement (no `#available` gates)~~ superseded 2026-10-11, see below |

**Universal rule (Renée, 2026-10-11): `if macOS 14 => use it`.** When
upstream code needs a macOS 14+ (or 15+) API and a runtime branch is
possible, branch with `#available(macOS 14, *)`: the real upstream API on
14+, a Ventura fallback below. Don't drop the feature or flatten it to the
13 behaviour for everyone. This applies to capabilities as much as to
cosmetics.

- **Capabilities this unlocks:**
  - per-agent browser profiles (`WKWebsiteDataStore(forIdentifier:)`, Browser
    Use);
  - `SCScreenshotManager` (Computer Use; Ventura falls back to
    `CGWindowListCreateImage`);
  - `.symbolEffect` transitions, `scrollBounceBehavior` (13.3) and
    `safeAreaRegions` (13.3), as `intelScrollBounceBasedOnSize` already does.
- **What stays compile-time:**
  - `@Observable`, which can't be branched at runtime (keep
    `ObservableObject`);
  - two-value `onChange`, where the single-value form works on every
    version.
- **Retrofit:** earlier Intel edits that removed a 14+ API outright (for
  example `ComposerWalletViews`' dropped `.symbolEffect(.replace)`) should
  get the branch when that file is next touched.

**Post-sync Ventura build check:**
```bash
cd Packages/OsaurusCore && swift build --arch x86_64
```
Fix every "only available in macOS 14/15" error, rebuild, repeat until clean.

---

## 2026-09-08 — Claude Code Intel hand-port and deferred-verdict correction

- Ported the useful core of upstream `eca456c3` without the excluded MLX service registry or MCP bridge: executable discovery, CLI-owned authentication, safe text-only streaming, Claude model aliases, settings setup/status, cancellation, and child-process teardown.
- The CLI receives prompts on stdin, runs statelessly, ignores user MCP servers, and has every built-in tool disabled in this first slice. Osaurus does not read or store Claude credentials.
- Verified current Anthropic requirements support macOS 13 and x64. The setup screen uses the current native installer and discovers its `~/.local/bin/claude` launcher.
- Re-audited all 73 historical `DEFER` rows. The authoritative correction is `docs/DEFER_FEASIBILITY_AUDIT_2026-09-08.md`: 58 are feasible Intel work (1 landed, 28 port-next, 29 roadmap); 15 are product/runtime skips. Difficulty and mixed-file scope are no longer accepted as incompatibility reasons.
- Validation at this checkpoint: package build passes; 730 tests / 108 suites pass, including 21 Claude configuration/streaming tests. x86_64 and workspace gates follow after commit-ready review.

## 2026-09-09 — Codex catalog and Responses Lite follow-up

Rosy acceptance exposed the exact failure fixed upstream by `7d7df287` and
`7bdb440f`: querying ChatGPT's generic model catalog admits unusable `*-wm`
experiments, while current GPT-5.6 Codex models may require the catalog-driven
Responses Lite contract. The Intel engine now carries both fixes without
un-excluding the Apple-Silicon service cone: Codex catalog URL/client identity,
CLI User-Agent, `use_responses_lite` capability tracking, UUIDv7 affinity,
required Lite headers, and the Lite input-item rewrite live in the Intel OAuth,
adapter, and cloud-engine files.

This checkpoint also restores upstream's provider-qualified model identity.
Bare ids remain a compatibility input only when one provider owns them; the
wire request always receives the owner's bare model id. Do not reintroduce
global bare-id deduplication in future sync conflict resolution—it hides Router
models and breaks persisted per-agent defaults.

## 2026-09-09 — Agent settings General and Abilities mirror

Ported the upstream 0.25.0 grouped Agent-detail navigation while preserving the
fork's working Intel managers. General now exposes Configure and Appearance;
Abilities exposes Overview, Tools, Subagents, and Sandbox. Keep the Intel
availability decisions during future conflict resolution: Tools, Knowledge,
Memory, schedules/watchers, custom avatars, per-agent themes, and Claude Code
folder permissions are live; native container sandbox, native subagents,
per-agent structured databases, and the Claude-to-Osaurus MCP bridge are shown
as unavailable until their real backends land.

Agent JSON now accepts upstream `toolsEnabled` / `memoryEnabled` keys and stores
per-agent `claudeCode` settings. Intel still writes its legacy
`disableTools` / `disableMemory` keys, so the custom decoder is the compatibility
boundary and positive upstream keys take precedence when both forms are
present. Preserve `bonjourEnabled`, `order`, and `claudeCode` whenever the
editor reconstructs an Agent value.


## 2026-09-09 — Remaining Agent settings groups and route compatibility

Connections now mirrors upstream with Network, Remote Connections, and Channels nested routes. Automation and conversational Memory keep their working Intel managers, while Database has the upstream nested route shape with dependency-aware content. Preserve `AgentDetailTabRoute.swift`: it converts legacy Home/Schema/Data/Views/Activity deep links into the consolidated Database sections.

The dependency contract is `docs/INTEL_AGENT_SETTINGS_BACKLOG.md`. Bonjour, schedules/watchers, history, pinned facts, and episodes are live. Relay/workspace sharing, peer grants, Channels/outbox, and private Agent Database remain backlog items until their full Intel backends are restored.

## 2026-09-10 — Native Web Search Intel hand-port

Upstream's free/custom Web Search stack was rebuilt through the Intel-compiled
registry and prompt composer: provider catalog and ordering, built-in
fallbacks, declarative providers, Keychain credentials, test search,
Readability extraction, Settings navigation, and per-agent opt-in gating. The
legacy `search-intel` dylib is retired to prevent duplicate tool registration.
The baseline schema also includes upstream's immutable-category fix so provider
changes cannot alter the prompt prefix. Osaurus Premium routing is deferred as
an explicit Credits/Router dependency. Automated and Rosy acceptance evidence
are tracked separately in `WEB_SEARCH_TEST_PLAN.md`.

## 2026-09-10 — Agent Settings Rosy acceptance correction

The first Rosy pass disproved the automated-only classification recorded by
the Agent Settings revamp. Existing-agent model migration, runtime capability
gating, custom avatars and themes, Bonjour state, schedule/watcher management,
and memory data projection all had material failures. Ventura also exposed an
app-wide native-control rendering regression: insertion carets, switch tint,
button content, menu content, and hover feedback could be absent until
interaction.

Future settings ports must keep the feature **Partial** until the exact Intel
build has passed Rosy acceptance. Codable round trips and route tests prove the
data shape and navigation only. They do not prove migration from Renée's live
store, the model/tool set sent by an existing chat, AppKit rendering on
Ventura, or manager actions reached through the rebuilt screen. Any sentence
that says manual acceptance is pending is incompatible with **Working and
tested** status.

Intel's compiled `CloudChatEngine` also bypassed upstream `ChatEngine`'s
Insights logging because the latter is excluded from the Intel target. The
replacement engine now records streamed Chat UI success, failure, response,
usage, and tool-call data in `InsightsService`. This remains Partial until the
new Rosy retest confirms the Insights list and detail panes render the records.
The per-message diagnostic controls seen in current upstream remain part of the
separately backlogged chat-interface revamp.

## 2026-09-12 — Intel Orchestrator Gate 5B approval boundary

Added the built-in-only `orchestrator_config` tool for the bounded Gate 5A JSON
domains. The model can inspect the schema, plan changed paths, and request apply;
it cannot export current private values or mint its own approval. Apply suspends
on a caller-independent in-chat queue and proceeds only after the visible exact
plan is accepted. Denial, timeout, cancellation, missing UI, stale plans, and
replay fail closed. Generic Always Allow prompts are bypassed for this dedicated
review, while an explicit tool-policy Deny still blocks execution.

Approval requests and mounted cards are keyed to the originating chat session.
This prevents one chat window from displaying or approving another window's
pending plan. The first implementation used SwiftUI's two-value `onChange`, which
is unavailable on the macOS 13 deployment target; the Ventura-safe implementation
remounts the approval surface when its session identity changes.

Validation must quote the executed test count. During this gate, `swift test`
first returned success with zero matching tests because the new test files were
wrapped in `#if OSAURUS_INTEL` while only the production target defines that flag.
This is now a permanent test-manual rule: a successful build is not evidence that
a filtered test ran.

## 2026-09-14 — Rosy post-QA repair batch

Direct Rosy Ventura testing, rather than commit review, exposed defects at four
boundaries: SwiftUI state looked correct while AppKit controls rendered blank;
stored ability choices looked correct while an open chat retained stale tools;
background requests carried a folder path while the created session did not
mount it; and Orchestrator code existed while its model never received the tools.

The repair follows each feature end to end. Native appearance and window chrome
are synchronized at the AppKit boundary; live dispatch rechecks the current
seeded allowlist; background execution mounts the request folder;
Router-qualified Memory models survive cold discovery and Qwen text parts decode;
and the built-in Orchestrator receives its fixed role, identity, configuration,
and bounded delegation tools. Source presence, persisted state, and a passing
build remain insufficient without runtime exposure and Rosy UI evidence.

Focused tests must run as named suites and report nonzero counts. The repair
checklist is [`ROSY_2026-09-14_FIX_RETEST.md`](ROSY_2026-09-14_FIX_RETEST.md).
Feature rows remain Partial until that candidate passes on Ventura. The owner
declined the complex optional section 14 field matrix; it remains future-user
coverage and must not silently reappear as a release blocker.

During validation, the first automation regression test itself violated the
storage contract and wrote 12 synthetic chats into the live sessions directory.
They were moved intact to a dated quarantine, the cross-runner isolation helper
was enabled for SwiftPM, and the focused rerun used a temporary root. This is a
failed validation incident even though the original focused assertions passed;
see `TEST_STORAGE_SAFETY.md`.

Final M4 validation ran serially with an isolated `OSAURUS_TEST_ROOT`: **982
tests in 149 suites passed**. The canonical Rosy build then completed with
`BUILD SUCCEEDED`; the app is a thin x86_64 Mach-O, declares macOS 13.0 minimum,
contains `OsaurusCanonicalData = true`, and is signed by `Osaurus Intel Code
Signing`. Its manual promotion gate is the focused checklist linked above.

## 2026-09-19 — Rosy disproved the first Ventura rendering repair

The `f38bfecf1` candidate restored chat chrome but did not repair Settings on
Ventura. Rosy showed that the standard close button still worked at its expected
coordinate while all three traffic-light images were invisible. Opening a modal
sheet made them reappear in grey. Settings text editors still hid insertion
carets and untouched native controls could remain white on white, while the chat
window rendered the same classes correctly. This is direct machine evidence that
the failure belongs to the manually-created Settings window's appearance and
full-size titlebar composition; it is not evidence that AppKit failed to install
the controls.

Do not treat a programmatic `standardWindowButton` presence check, clickable hit
region, or successful SwiftUI snapshot as visual acceptance. For manually-created
Ventura windows, test the actual non-modal window before and after focus, theme
changes, sheet presentation/dismissal, and full relaunch. Keep Settings native
controls independent of per-agent chat appearance unless the complete Settings
surface is intentionally themed to match.

The same pass found two parity gaps hidden by the earlier repair: the Intel Add
Knowledge sheet had retained a reduced three-field form despite upstream's local
form exposing labels, format help, and include/exclude globs; and completed-message
metrics could disappear when a restored turn retained token count without TTFT or
tok/s. Future ports must compare the whole user workflow and persisted/relaunched
shape, not merely the presence of a sheet or footer block.

The focused second-pass checklist is
[`ROSY_2026-09-19_VENTURA_RETEST.md`](ROSY_2026-09-19_VENTURA_RETEST.md).

## 2026-09-19 — Rosy second-pass evidence and Knowledge parity follow-up

Rosy's direct test of `944887838` confirmed that Settings now paints working
traffic lights, text fields show their carets, the complete Knowledge creation
form works with persisted include/exclude filters, and completed messages show
TTFT, throughput, and token count. Preserve the tester's annotations in
[`ROSY_2026-09-19_VENTURA_RETEST.md`](ROSY_2026-09-19_VENTURA_RETEST.md); they
are product evidence, not disposable working-tree changes.

The same run found two remaining gaps. Settings used a conspicuous dark native
titlebar strip, and the Ventura rendering bridge applied the active accent to
every `NSButton`, turning labels in switches, selectors, normal buttons, and
disabled controls white on the light Settings surface. The follow-up keeps a
real AppKit titlebar but makes it transparent over the Settings background, and
leaves text-bearing controls to Aqua plus their explicit SwiftUI styles.

Rosy also showed that Intel's Knowledge detail sheet and cards lagged upstream.
The follow-up ports the parts backed by Intel's real data: editable metadata and
globs, collection dates, document/chunk status, project usage, persisted custom
agent grants, and indexed documents with relative paths and categories. The
document list comes from the encrypted derived Knowledge index; it does not
invent an upstream-only service or expose a dead action.

Permanent lesson: native window hit regions, a successful M4 build, and an
AppKit control's post-click appearance are not evidence of its untouched
Ventura rendering. Check the actual Settings window before interaction, and
compare management surfaces against current upstream behavior while preserving
Intel's compiled dependency boundary.

The exact post-fix Rosy gate is
[`ROSY_2026-09-19_KNOWLEDGE_CONTROLS_RETEST.md`](ROSY_2026-09-19_KNOWLEDGE_CONTROLS_RETEST.md),
pinned to code commit `5419bf4cb`.

Rosy's result for that candidate is Partial. Themes and the previously broken
Ventura controls now render correctly. Settings has a readable light native
titlebar, although it does not yet use chat's integrated full-size chrome.
Knowledge details now expose the real location, dates, counts, agents, and
indexed documents, but clicking an Agents with Access switch does not update
the visible or global grant state. Collection cards also still lack upstream's
inline Edit action and categorized/uncategorized badge. These are release-known
gaps, not accepted parity.
M4 validation for that candidate ran **983 tests in 149 suites** against an
isolated filesystem root. The first attempted full run also disabled the test
Keychain and correctly broke OAuth-header tests; filesystem isolation is required,
but the suite's in-memory Keychain substitute must remain enabled.

## 2026-09-21 — Knowledge grant observability gate

The remaining Knowledge defect has a concrete Intel-side diagnosis. The
per-agent grant is intentionally kept in `AgentManager`'s private
`knowledgeGrants` sidecar and written atomically to
`OsaurusPaths.knowledgeAgentGrantsFile()` (`knowledge/agent-grants.json`).
`updateKnowledgeSettings` updates that dictionary, bumps the capability
revision, and posts `.agentUpdated`, but the `AgentManager` observed object was
not otherwise invalidated. `KnowledgeCollectionDetailSheet.accessSection` and
`KnowledgeCollectionCard` read grant state through SwiftUI bindings/body
derivations on `AgentManager.shared`; without an observed-object publication,
Rosy can show an unchanged switch/count even though the sidecar write and
runtime ledger have changed. Treat the observed-state repair and the runtime
boundary as separate gates.

The implementation lane now includes
`IntelAgentRuntimeLaneTests.knowledgeGrantPublishesPersistsAndRevokesRuntimeAccess`.
It proves observed-object publication, sidecar-file writes, capability revision
advancement, positive direct dispatch, and revocation denial. The existing
`IntelAgentRuntimeLaneTests.dispatchRejectsWebSearchAndKnowledgeWithoutTheirGrants`
continues to prove denial when an agent has no Knowledge grant. Neither test
yet proves persistence across a manager reload/relaunch boundary or access
from fresh and restored chats; those remain required before the Rosy checklist
is rerun. Any test that changes `OsaurusPaths.overrideRoot` or the storage key
must use `StoragePathsTestLock` across the entire critical section, as required
by [`TEST_STORAGE_SAFETY.md`](TEST_STORAGE_SAFETY.md).

This entry records source/test-contract evidence only. It does not promote
Knowledge beyond **Partial**, and the Rosy manual result remains pending.

The same repair ports the two card affordances identified in Rosy's partial
result without importing upstream-only services: inline Edit reuses Intel's
existing editor sheet, while the categorized/uncategorized badge reads the
derived Intel Knowledge document index and refreshes after indexing. Both are
implemented source state, not manual acceptance evidence.

Focused validation on 2026-09-21 passed **9 tests in 1 suite** for
`IntelAgentRuntimeLaneTests` under an isolated filesystem root. Because this
host's Swift test runner still identified its target as ARM under an
`arch -x86_64` wrapper, the separate explicit gate
`swift build --package-path Packages/OsaurusCore --arch x86_64` was run and
passed. Existing package warnings remain; no new compile error was accepted as
evidence.

The restored build host exposed Apple LibreSSL rather than OpenSSL 3. The
stable-signing bootstrap previously passed OpenSSL 3's `pkcs12 -legacy` flag
unconditionally, so identity creation stopped before Keychain import. The
script now detects LibreSSL (whose default PKCS#12 output is already compatible)
and reserves `-legacy` for OpenSSL implementations that support and require it.

The Rosy test candidate was then built successfully as version `1.0.37` build
`38`: a thin `x86_64` app with macOS 13.0 minimum deployment, canonical
`~/.osaurus` storage, and the stable self-signed `Osaurus Intel Code Signing`
identity. As expected for that sovereign identity, strict trust evaluation on
the M4 reports `CSSMERR_TP_NOT_TRUSTED`; first-open Gatekeeper behavior remains
a Rosy manual gate. The metadata-preserving transfer archive and focused test
steps are recorded in
[`ROSY_2026-09-21_KNOWLEDGE_PARITY_RETEST.md`](ROSY_2026-09-21_KNOWLEDGE_PARITY_RETEST.md).

Rosy's 2026-09-22 run passed installation, immediate grant visibility, and
grant persistence across relaunch, but disproved runtime access. In real agents
whose Tools page had already seeded `manualToolNames`, prompt composition first
recognized the Knowledge grant and then removed all three Knowledge schemas
because they were absent from that separate discretionary allowlist. Dispatch
could reject the same calls before reaching the Knowledge-specific grant gate.
The repair makes Knowledge assignment/project scope authoritative at both
boundaries: a live non-empty scope adds `list_knowledge`, `read_knowledge`, and
`search_knowledge` regardless of the seeded Tools list, while revocation removes
their schemas and execution permission. Focused coverage now composes the tool
list for a seeded manual agent before and after revocation instead of testing
registry execution alone.

Replacement Rosy candidate `1.0.38` build `39` was built as thin `x86_64`,
signed with the stable Intel identity, and packaged with metadata preservation
as `Osaurus-Intel-Knowledge-Runtime-2026-09-22.zip` (SHA-256
`a72a79cfdee9c376911fae419d85b420b1e5938527f59ac7f035446161186f14`).
The archive passed `unzip -t`; runtime acceptance remains pending on Rosy.

Rosy completed the replacement checklist: fresh and restored chats received
Knowledge tools, open-chat revocation removed access on the next turn, fresh
chats remained denied, re-grant restored access, and the new card affordances
worked. Runtime acceptance therefore passed on `1.0.38` build `39`.

The same run found three UI defects. The card rubbish-bin deletes immediately
because only the detail sheet owns a confirmation dialog; card and detail
deletion must converge on one confirmation path. When Settings resigns key to
another Osaurus window, its AppKit-backed controls enter an inactive rendering
state that washes buttons, toggles, and some labels toward white on the light
paper theme. Finally, Settings still uses a separate non-full-size native
titlebar, producing a white top band. Chat avoids that band with
`.fullSizeContentView` plus a real unified `NSToolbar`; merely restoring the
full-size style without the toolbar previously allowed SwiftUI content to paint
over Ventura's traffic-light images. Any Settings unification must port the
complete chat chrome lifecycle—toolbar attachment and post-attachment traffic-
light restoration—not only the style-mask flag.

The follow-up implements that complete contract for Settings: the window now
uses `.fullSizeContentView`, a real unified `NSToolbar`, transparent titlebar,
and post-attachment native traffic-light restoration. The Settings root forces
SwiftUI's control-active environment to remain active while another Osaurus
window is key, and Knowledge's Add Collection action uses explicit theme-owned
foreground/background rendering rather than AppKit's inactive bordered-button
palette. Both the card rubbish-bin and detail-sheet Delete now enter one themed
management-window confirmation; deletion occurs only from its destructive
action.

Focused validation passed **14 tests in 2 suites** for Intel Ventura rendering
and the agent runtime lane; the expanded rendering suite then passed **6 tests**
including unified chrome and deferred deletion. Rosy candidate `1.0.39` build
`40` is packaged as `Osaurus-Intel-Window-Safety-2026-09-22.zip` (SHA-256
`79a9e5423a9d4142465b1b59ff5b7f6dc614a9c1b01180b5c11867605fda9efe`).
Manual acceptance is tracked in
[`ROSY_2026-09-22_WINDOW_SAFETY_RETEST.md`](ROSY_2026-09-22_WINDOW_SAFETY_RETEST.md).

Rosy immediately disproved the first unified-chrome candidate: `1.0.39` removed
the white titlebar band and preserved active control colors, but the traffic
lights disappeared. The `NSToolbar` object existed, and the standard buttons
reported `isHidden == false`; that was insufficient evidence. With no retained
delegate and no default item, Ventura collapsed the toolbar's native chrome
region and painted those logically-present buttons outside the visible area.
The repair explicitly inserts a flexible-space item after attaching the toolbar,
and the focused contract now asserts materialized toolbar content. AppKit clears
the delegate for this standard-item-only toolbar, so delegate retention is not
used as a false proxy for visible chrome.

The corrected Rosy candidate is `1.0.40` build `41`, packaged as
`Osaurus-Intel-Traffic-Lights-2026-09-22.zip` with SHA-256
`f351769946f9414b8962f1f85ce9771a585f463a4165a8be508be06f57509f26`.
The focused materialized-toolbar contract passed and the archive passed
integrity validation; visible traffic lights remain a Rosy-only acceptance
observation.

Rosy disproved that repair too: `1.0.40` still had no visible traffic lights,
and its Core Model picker rendered an empty selected title. A standard flexible
space does not reproduce chat's actual toolbar contract. Settings now retains a
real `NSToolbarDelegate` for the window lifetime and that delegate supplies a
non-zero-height custom anchor item. The global forced-active control environment
was removed because it affected every AppKit-backed control, and Core Model now
uses a theme-owned menu with an explicit visible label for default, available,
and unavailable selections. The strengthened rendering suite passes 7 tests;
the combined rendering/runtime gate passes 16 tests. Rosy candidate `1.0.41`
build `42` is packaged as `Osaurus-Intel-Settings-Chrome-2026-09-22.zip`
(SHA-256 `518db96b34b6f1da4fe23c8de2f4cea5b662ce92f7b1ce6686f24ccdc224198d`).
The extracted archive remains a thin x86_64 app with macOS 13.0 minimum,
canonical `~/.osaurus`, and intact framework symlinks.

Rosy then showed that `1.0.41` build `42` still could not depend on Ventura's
standard button drawing underneath full-size SwiftUI content: Settings had no
traffic lights, and an inactive chat window hid its traffic lights rather than
showing the normal grey state. The Core Model text was fixed, but the borderless
custom `Menu` label lost its border and disclosure affordance. The shared Intel
window repair now deliberately hides AppKit's unreliable copies and installs
one topmost three-button strip into both Settings and chat content. It preserves
close/minimize/zoom actions, uses red/yellow/green while key, and muted grey
while inactive. Core Model now uses AppKit's standard button-menu style.
Candidate `1.0.42` build `43` is the next Rosy acceptance target.

The signed candidate is packaged as
`Osaurus-Intel-Shared-Traffic-Lights-2026-09-22.zip` (SHA-256
`b29a60c275b9964d888b73aef07a1114495f21904604546e2c884f3afe22cc79`).
The combined rendering/runtime gate passes 16 tests. Archive extraction
preserves all six framework symlinks and confirms thin x86_64, macOS 13.0
minimum, version `1.0.42` build `43`, and canonical `~/.osaurus`.

Rosy exposed a placement error in that candidate: `1.0.42` hid the standard
buttons, but its replacement strip was a child of the full-size content view.
Ventura's titlebar is a separate frame layer above that content, so both
Settings and chat showed no controls at all. The strip now uses a real
`NSTitlebarAccessoryViewController`. Focused coverage requires the accessory
controller and explicitly rejects the failed content-overlay arrangement.
Candidate `1.0.43` build `44` is the next Rosy target.

The signed candidate is packaged as
`Osaurus-Intel-Titlebar-Accessory-2026-09-22.zip` (SHA-256
`303b5aeaf7c7df8c668631dae4001799283d0b038ff230846db6be1bb870486f`).
The extracted archive confirms thin x86_64, macOS 13.0 minimum, canonical
`~/.osaurus`, version `1.0.43` build `44`, and all six framework symlinks.

Rosy showed `1.0.43`'s titlebar accessory in chat, proving the custom controls
and grey inactive state, but AppKit positioned it in toolbar flow rather than at
the traffic-light coordinates; Settings displayed no accessory. Its standard
button-style Core Model `Menu` also kept the box but lost the selected text.
The strip is now installed directly beside the hidden native close button in
that button's real titlebar superview, with its origin derived from the native
close frame. Core Model now avoids both failing native selection controls: a
plain themed SwiftUI button owns its text/border/chevron and opens a SwiftUI
popover. Candidate `1.0.44` build `45` is the next Rosy target.

The signed candidate is packaged as
`Osaurus-Intel-Native-Frame-Lights-2026-09-22.zip` (SHA-256
`b26cc8a5520b9f990a368b58e71775e2ac1a868f8b2fcbe43127b198fe8d8e23`).
Archive extraction confirms thin x86_64, version `1.0.44` build `45`, canonical
`~/.osaurus`, and all six framework symlinks.

Rosy narrowed `1.0.44` to a Settings-only lifecycle defect. The chat traffic
lights are now correctly positioned and switch between colored/key and
grey/inactive states, and the Core Model button/popover works. Settings still
shows no traffic lights. The shared renderer is therefore not the remaining
failure: Settings installs the strip into the native close button's private
superview before order-front/key finalization, has no retained `NSWindowDelegate`
to repair it afterwards, and does not repair on the existing-window reuse path.
Ventura may replace or retire that titlebar container after the installation.
The focused test currently checks only an off-screen window immediately after
configuration, so it cannot catch loss during the real window lifecycle. Keep
the working chat and picker unchanged; the next candidate must own a
Settings-specific post-key/post-layout repair lifecycle and test survival, not
merely initial strip installation.

Candidate `1.0.45` build `46` implements that Settings-specific lifecycle
owner. It repairs immediately after initial presentation, on `didBecomeKey`,
after resize and visibility changes, and whenever an existing Settings window
is brought forward. Each repair forces titlebar layout and logs a
`[SettingsChrome]` diagnostic containing the close-button parent identity,
frames, visibility, and strip attachment. Chat and Core Model rendering are
unchanged. The focused regression suite now deliberately removes the first
strip and requires the lifecycle owner to recreate it; 8 rendering tests and 9
agent-runtime tests pass.

The signed candidate is packaged as
`Osaurus-Intel-Settings-Lifecycle-2026-09-22.zip` (SHA-256
`e3cbb9c5e33d75302d9b75b73e111f2141d52523ab405ef506ccf0cd7f7db4be`).
Archive validation confirms thin x86_64, macOS 13.0 minimum, version `1.0.45`
build `46`, canonical `~/.osaurus`, six preserved framework symlinks, and no
compressed-data errors.

Rosy's `1.0.45` diagnostics disproved the stale-container hypothesis. Across
`did-become-key`, reuse, settled, and visibility callbacks, the window was key
and visible, the native parent identity remained stable and visible, and the
strip remained attached with canonical frames. Since no pixels appeared, the
native-button plane itself is below a later Settings composition/clipping layer.
The next implementation leaves chat untouched and installs only Settings'
strip in the persistent window frame root (`contentView.superview`), converting
the native close position through window coordinates and ordering the strip
above all frame children. Local diagnostics place it at `{{19, 615}, {52, 18}}`
for a 650-point test window, and all 8 focused rendering tests pass with explicit
frame-root ownership and forced-loss recovery coverage.

Candidate `1.0.46` build `47` is packaged as
`Osaurus-Intel-Settings-Frame-Root-2026-09-22.zip` (SHA-256
`0a4803abe815984b41121e9b533baf2c9d252a25566ef09c0a88a6eb1982958a`).
Archive validation confirms thin x86_64, macOS 13.0 minimum, canonical
`~/.osaurus`, six preserved framework symlinks, and no compressed-data errors.

**Rosy acceptance — 2026-09-22:** Renée confirmed that `1.0.46` build `47`
finally renders the Settings traffic lights correctly. The chat window remains
normal and its inactive controls remain grey; the Core Model picker remains
functional. This phase is complete with success. Preserve the deliberate split
between the two windows: chat installs in the native close-button parent, while
Settings installs in the persistent frame root and uses the native button only
to derive system coordinates. Reusing chat's native-parent installation for
Settings will recreate the invisible-but-attached Ventura failure.

### Agent General and Appearance acceptance start — 2026-09-22

The next main-acceptance slice is Agent Settings — General and Appearance. A
source audit confirmed that the accepted `1.0.46` build `47` already contains
the intended repairs: chat model selection is session-local, Claude Code and
Agent Data controls are directly discoverable, Delete Data preserves the agent
configuration while removing its chats and memory, and custom-avatar views
observe avatar revisions. No replacement build is required for this manual
pass by itself; the later Abilities/Tools repair below supersedes the candidate.

Focused automated evidence is green: `IntelAgentRuntimeLaneTests` passes 10/10
(including the new chat-local model isolation regression),
`IntelClaudeCodeTests` passes 10/10, and
`IntelAgentPresentationPersistenceTests` passes 1/1. The remaining gate is live
Rosy behavior across navigation and relaunch. Use
`ROSY_2026-09-22_AGENT_GENERAL_RETEST.md`; do not promote the feature from
Partial until its sections 1–4 pass.

### Abilities and Tools acceptance start — 2026-09-22

The cumulative Rosy checklist now continues with Agent Settings — Abilities
and Tools in section 6. The source audit confirmed live dispatch enforcement
for the Tools master switch, Auto and Manual allowlists, Web Search, Knowledge,
and Self-scheduling, plus truthful Intel-unavailable rows for Database,
Autonomous Execution, native subagents, and Sandbox.

The audit also found and repaired an offer/dispatch mismatch: Manual tool-
selection mode could retain `schedule_next_run`, `cancel_next_run`, and `notify`
in the composed schema while Self-scheduling was off, although dispatch would
deny every call. `SystemPromptComposer` now treats Self-scheduling as a master
ability gate in every selection mode and never lets capability loading override
an explicit denial. The new regression passes in `IntelAgentRuntimeLaneTests`,
which is green 11/11; `WebSearchToolTests` is green 11/11. Positive scheduler
schema restoration still requires the real registered runtime and remains an
explicit Rosy integration check.

Memory remains a separate later acceptance slice because its outstanding
distillation failures are independent. Unavailable Intel features pass this
slice only when their explanations are readable and non-actionable; this work
does not claim their missing backends exist.

Candidate `1.0.47` build `48` packages this repair as
`Osaurus-Intel-Abilities-Tools-2026-09-22.zip` (SHA-256
`1d7e80b40aec915fc66ed0ed1546bad6a535c9310f622bccf2606a6a765876d0`).
Archive and bundle validation confirm thin x86_64, macOS 13.0 minimum,
canonical `~/.osaurus`, six preserved framework symlinks, valid signing, and no
compressed-data errors. It supersedes `1.0.46` build `47` for the cumulative
Agent General/Appearance plus Abilities/Tools Rosy checklist.

### Automation acceptance start — 2026-09-23

The cumulative Rosy checklist now includes section 7 for conventional schedules
and watchers. Source audit confirms folder/bookmark propagation from both
managers through `BackgroundTaskManager` into fresh and reattached execution
contexts, plus Ventura-safe watcher responsiveness controls. Focused validation
passes 16/16 tests across `IntelAgentRuntimeLaneTests`,
`ScheduleExecutionAnchorTests`, and `ExecutionContextFolderActivationTests`.
Those tests use model/folder fakes and do not establish live FSEvents, provider
completion, CRUD persistence, or real file access; Automation remains Partial.

The per-agent Automation cards still used the original borderless ellipsis
menus despite the 2026-09-13 Ventura failure. They now expose four direct themed
buttons—Edit, Run Now, Pause/Resume, and Delete—with tooltips, accessibility
labels, running-state disablement, and destructive confirmation. Rosy must test
the complete schedule and watcher lifecycles before promotion.

The audit also corrected an overclaim in Abilities/Tools: the Intel registry
does not register `schedule_next_run`, `cancel_next_run`, or `notify`, and the
upstream scheduler implementations are excluded from the Intel target. The
off-state gate is real and tested; positive model-callable Self-scheduling is a
declared dependency blocker. Conventional schedules and watchers use separate
manager paths and remain testable in this Automation slice.

Candidate `1.0.48` build `49` packages the direct Automation actions as
`Osaurus-Intel-Automation-2026-09-23.zip` (SHA-256
`65cf38ec3cd1c9e6e8ddfde927272258ef4b92481b74f5f0d7960a51363435b1`).
Archive and bundle validation confirm thin x86_64, macOS 13.0 minimum,
canonical `~/.osaurus`, six preserved framework symlinks, valid signing, and no
compressed-data errors. It supersedes `1.0.47` build `48` for the cumulative
General/Appearance, Abilities/Tools, and Automation Rosy pass.

### Pre-Rosy release-candidate review — 2026-09-23

The mandatory accumulated-diff review placed `1.0.48` build `49` on **HOLD**.
Although the artifact validates, Intel exposes Self-scheduling as an enabled
ability without registering `schedule_next_run`, `cancel_next_run`, or `notify`;
the off-state policy test does not prove the missing positive runtime. The
review also flags unsafe implicit `1.0`/`1` defaults in `build_rosy.sh` and the
expected limitation that local Automation tests do not exercise Rosy's
x86_64/FSEvents/provider stack. Full findings and the replacement-build gate are
in `RC_CODE_REVIEW_2026-09-23.md`.

### Release-review resolution — 2026-09-23

Build `1.0.49` (`50`) resolves both code findings without expanding the release
into a scheduler-backend port. Self-scheduling is explicitly unavailable in
Abilities and General/Scheduling, exposes no mutating control, and resolves
false at runtime even for legacy enabled records; conventional schedules and
watchers remain supported. `build_rosy.sh` now requires and validates explicit
version/build metadata.

The replacement artifact is
`Osaurus-Intel-Reviewed-Automation-2026-09-23.zip` (SHA-256
`c052d760f7d92f3f7926192098fa44952ed3833229373639b74d262f6a1e2861`).
Validation passes 38/38 focused General/Abilities/Automation tests and 8/8
Ventura rendering tests. The bundle is thin x86_64, targets macOS 13.0, uses the
canonical data root, preserves six framework symlinks, has a valid signature,
and passes ZIP integrity. The code-review hold is lifted; manual Rosy gates
remain. Build `49` is superseded.

### Memory acceptance resumed — 2026-09-23

Memory is the next cumulative Rosy slice. Build `1.0.49` (`50`) already contains
the reviewed Qwen content-array and managed-Router cold-discovery repairs, so no
new archive was produced for this documentation-only phase. The exact Memory
gate adds 10/10 passing tests (five distillation regressions and five pinned-
identity override tests), bringing the cumulative focused evidence to 56/56.

The authoritative manual steps are section 8 of
`ROSY_2026-09-22_AGENT_GENERAL_RETEST.md`. They deliberately exercise explicit
distillation before ordinary chat warms discovery, then cover facts, episodes,
empty state, Memory off/on, paid-operation consent, retry preservation,
persistence, and scoped deletion. Keep the feature at **Partial** until those
checks pass on Rosy.

### Memory completion build — 2026-09-23

The implementation audit found and closed the missing Intel historical-chat
backfill path. Unlike upstream's SQLite chat-history adapter, Intel reads its
persisted JSON `ChatSessionsManager` records, but retains the same turn pairing,
idempotency, original-date, cancellation, progress, and pending-work recovery
contract. Intel additionally enforces its deliberate per-agent paid-cloud
distillation consent and project-only namespace exception.

The review resolved cancellation and failed-insert accounting findings, re-
enabled the Memory implementation/database/backfill tests, and passed 1,054/1,054
package tests plus the 74/74 enumerated Memory gate. Candidate `1.0.50` (`51`) is
`Osaurus-Intel-Memory-2026-09-23.zip`, SHA-256
`40609fb2cf505d6bd4b6e23c1cb1b93fd2f5a71e93840ad3f398a431e0fcc930`.
It is thin x86_64, macOS 13.0 minimum, canonical-root enabled, strictly signed,
ZIP-valid, and retains six framework symlinks. It supersedes build `50` for Rosy.

### Rosy cumulative findings and RC repair — 2026-09-24

The completed Rosy pass for build `51` is preserved in Renée's execution copy;
the repository's focused repair/retest is
`docs/ROSY_2026-09-24_RC_RETEST.md`. Durable findings: deleted Intel JSON chats
need process-local tombstones because an open chat can save after deletion;
custom-avatar replacements need revisioned filenames to invalidate live image
caches; Router non-streaming responses may still arrive as SSE; standalone
Automation cards need the same direct actions as per-agent cards; Memory's
native pickers are not reliable under the themed Ventura Settings host; and the
built-in Orchestrator needs a private admitted-target roster in its fixed prompt.

`search_memory` in that pass is owned by the personal `renee.rag` Obsidian-vault
plugin, not upstream Osaurus Memory. Its stale post-disable invocation is a
revocation/UI-completion regression and must remain rejected. Do not add the
excluded upstream `SearchMemoryTool` to make that test pass.

Candidate `1.0.51` (`52`) packages these cumulative repairs as
`Osaurus-Intel-RC-2026-09-24.zip`, SHA-256
`30b7e1f397faf70123f532d047908a17b3f11c42ab543a0791b2595cefdb791c`.
The final package gate passes 1,060 tests in 159 suites and `git diff --check`.
The archive round-trip is ZIP-valid, thin x86_64, macOS 13.0 minimum,
canonical-root enabled, strictly signed, and retains six framework symlinks.
The remaining manual scope is exactly `ROSY_2026-09-24_RC_RETEST.md`.

### DeepSeek refresh candidate — 2026-09-25

Candidate `1.0.52` (`53`) adds the selective upstream DeepSeek hosted-model
refresh described above and supersedes build `52`. The transfer archive is
`build/rosy-deploy/Osaurus-Intel-RC-DeepSeek-2026-09-25.zip`, SHA-256
`3fbb3fb456c76d6adf4a805780a9c372691fe7f2b8110c9dcfa6f37ba99cbc79`.

The DeepSeek delta passes 2/2 focused tests and explicit arm64 and x86_64
package builds; the preceding cumulative candidate passed 1,060 tests in 159
suites. ZIP integrity and round-trip extraction pass. The extracted app is thin
x86_64, targets macOS 13.0, uses canonical `~/.osaurus`, preserves six framework
symlinks, and carries the stable Intel certificate designated requirement. The
M4 host reports the expected `CSSMERR_TP_NOT_TRUSTED` because that sovereign
self-signed certificate is not installed as a system trust anchor here.

### Public release 1.0.55 — 2026-09-25

The accumulated RC work (candidates `1.0.37`–`1.0.54`, shipped to Rosy only as
transfer ZIPs) is being released through Sparkle as `1.0.55` build `56`. Two release-
path facts: `cut_intel_release.sh` must pass `VERSION`/`BUILD_NUMBER` to
`build_rosy.sh` (which now refuses implicit defaults), and Rosy candidates
consume build numbers the appcast never sees. Auto-incrementing from the
appcast (last public build `37`) would have produced build `38`, below Rosy's
installed candidate `55`, so Sparkle would never offer it. Set `BUILD_NUMBER`
past the newest installed candidate when cutting a release after a candidate
series. The Qwen 4,096-token distillation retest in
`ROSY_2026-09-24_RC_RETEST.md` remains an open manual check.

**Sparkle key loss (2026-09-25).** The EdDSA private key behind public key
`7Nh8jSxFmE2DGw3BGQ9YdIpM115AU743EXUuMA9fN3c=` (every release through `1.0.36`)
was destroyed when the release Mac was formatted; no backup exists. Sparkle only
allows key rotation for Apple Developer ID–signed apps, and the Intel fork uses a
self-signed identity, so installed copies can never accept an update signed by a
new key. Recovery: generate a new key (`generate_keys`), replace `SUPublicEDKey`
in `App/osaurus/Info.plist`, cut the release, and install that build **manually**
once on Rosy; Sparkle updates resume from it. New public key (from `1.0.55`):
`bYYJJqFxkzbL190wyzy+wAvnkvmJFyEwf1CUH5WRljg=`. The self-signed code-signing
identity was also recreated, so expect one more Keychain "Always Allow" prompt.

**Back up the key immediately after creating it:** `generate_keys -x <file>`
and store the file in a password manager, then delete the file. A formatted or
erased keychain erases the key (Sparkle warns about this). Restore on a new Mac
with `generate_keys -f <file>`, or pass it to `cut_intel_release.sh` via
`SPARKLE_PRIVATE_KEY`.

### Upstream quick correctness batch — 2026-09-25

Ported the audit's quick correctness batch (see
[`UPSTREAM_AUDIT_2026-09-25.md`](UPSTREAM_AUDIT_2026-09-25.md) row notes):
MCP 0/1 integer bridging, missing-`properties` schemas, non-container
argument validation, canonical MCP names with naming hints, theme hex/picker
fixes, attachment text types, off-main link opening, schedule consumed-slot
anchor and overlap guard, a Core Model breaker, write-only EventKit, and an
Intel chat-store stale-write fix. Gate: 1,108 tests in 164 suites, isolated
root, no live-data writes.

Durable lessons from this batch:

- **Check the exclude list before cherry-picking.** `OpenAIAPI.swift`,
  `RemoteProviderService.swift`, `RemoteToolDetection.swift`,
  `ToolRegistry.swift`, `ChatEngine.swift`, `CoreModelService.swift`,
  `HostAPIBridgeServer.swift` and `SandboxPluginTool.swift` are not compiled
  on Intel. Their Intel seams are `CloudChatEngine` (tool encoding and
  dispatch), `IntelStubConformers.ToolRegistry`, `IntelAgentConformers.JSONValue`,
  and `IntelMemoryService`. A clean cherry-pick into an excluded file is dead
  code. The abandoned raw cherry-pick of `ff92720ee`/`19c6786e7`/`ffbd07bf6`
  is kept as a git stash for reference only.
- **Intel's offered-tool check is the security boundary.** Any tool-name
  rewriting (e.g. canonical MCP names) must happen before it and resolve only
  to a tool offered in this turn, so approval and policy run on the real name.
- **macOS 13 target:** upstream's two-value `onChange(of:) { old, new in }`
  does not compile; use the single-value form and track the previous value.
  The compiler reports these, so build before trusting a clean apply.
- **No automatic paid retries** extends to fallbacks: only a failure that
  cannot have been billed (no endpoint, HTTP 404) may be retried immediately.
- **`Localizable.xcstrings` merges:** keep Intel's file and insert only the
  commit's new keys; preserve Xcode's key order and the missing final newline,
  or the diff rewrites the whole catalog. **Since 2026-11-11** run
  `scripts/i18n/fill-upstream-translations.py` after each sync so shared
  keys pick up upstream's newer locales and wording, and
  `scripts/i18n/merge-upstream-keys.py <ported paths>` for keys the port
  brings; `check.sh` requires de, zh-Hans, ko and ru (as upstream). Rules
  and house style: `LOCALIZATION.md`, "Intel fork". Layout rules for narrow
  windows and longer languages: `INTEL_NARROW_WINDOW.md`.

### Upstream provider/chat batch — 2026-09-25

Row-level outcomes are in `UPSTREAM_AUDIT_2026-09-25.md`. Gate: 1,141 tests in
171 suites (isolated root, no live-data or defaults writes) plus an explicit
x86_64 package build.

Durable facts from this batch:

- ~~**Intel chat windows hold one session; there are no tabs.**~~
  **Superseded 2026-10-01:** Intel has chat tabs
  ([`CHAT_TABS_INTEL.md`](CHAT_TABS_INTEL.md)). Single-owner routing now
  checks every tab; `IntelLastChatStore` is only read once as a migration
  into `ChatTabLayoutStore`.
- **Intel's composer keeps keystrokes in `localText`**; the draft mirror
  hooks (`onDraftChange`, `onWillRehydrate`) live on `FloatingInputCard`
  and are wired in `ChatContentView`.
- **Intel chat is text-only.** Anything that would carry media to the model
  must become text; raw MCP image/audio base64 was being billed as text.
- **The Router's per-reply billing frame is not surfaced in Intel chat**
  (`CloudChatEngine` logs it). Cache telemetry therefore appears in the
  Credits usage center and ledger, not on a reply chip.
- **Router billing ledger is now SQLite v3** (additive cache columns; v2
  rows read as zero). `RouterBillingSummary` decodes legacy payloads.
- **Intel's local HTTP server has no access-key authentication.** Do not add
  account-bearing routes (e.g. `/credits/balance`) until it does.
- **Intel already sends the Codex CLI user agent**, so Codex models gated on
  it (e.g. `gpt-5.6-luna`) are usable.

### Upstream smaller-fixes batch — 2026-09-25

Row outcomes are in `UPSTREAM_AUDIT_2026-09-25.md`. Gate: 1,159 tests in 178
suites, isolated root, no live-data writes, x86_64 package build.

Durable facts from this batch:

- **Several Intel files keep upstream code in `#if !OSAURUS_INTEL` blocks**
  (`ModelPickerView`, `ChatWindowState`, `ChatWindowManager`,
  `ChatView`, `AgentsView`). A clean `git apply` can land in the dead
  branch; always confirm the hunk is in the Intel `#else` section.
- **Intel's compiled model picker is the non-table variant** and its add
  action is *Add Provider* (Providers tab), not *Add Model*.
- **Intel's Settings window is built in `AppDelegate`**, not
  `WindowManager`; window-level fixes go there.
- **Update checks**: before this batch Intel only checked for updates when
  Settings opened, so Sparkle's 24 h cycle never armed in chat-only use. The
  check now starts from launch once a chat window is shown.
- **Tool approval prompts are FIFO** (`ToolPermissionPromptService`); the
  single panel/key-monitor slots previously let one Enter approve two
  concurrent prompts.
- **Watcher framing strings are shared constants** on `WatcherManager`;
  changing that text requires `DispatchEnvelope`'s watcher parser (display
  strip, formerly `IntelDispatchEnvelope`) to keep matching, which the tests
  enforce.
- **Do not memoize `ModelProfileRegistry.profile(for:)`** while
  `AutoThinkingProfile` depends on runtime capability data.
- New per-user settings live in `UserDefaults`: `RecentWorkingFolders`,
  `chatComposerSpellCheckEnabled`, `intelLastOpenChat.v1`. Tests use private
  suites and never the live domain.

**Manual acceptance for all three 2026-09-25 batches:**
[`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`](ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md).
Record the candidate build there when it is cut.

Candidate `1.0.56` (`57`) packages all three batches from `e8c5a6bd4` as
`build/rosy-deploy/Osaurus-Intel-RC-UpstreamBatches-2026-09-26.zip`, SHA-256
`e8e39c78a7159560557d6f0a564eeea68eedcd8b45374102a8a7b212dd3745ef`. The
round-trip is ZIP-valid, thin x86_64, macOS 13.0 minimum, canonical-root
enabled, strictly signed, and keeps six framework symlinks. Because Rosy will
then hold build `57`, the next public release needs `BUILD_NUMBER` ≥ 58.

### Ventura themed-control sweep — 2026-09-26

Rosy's pass on `1.0.56` (`57`) accepted every batch behaviour but found blank or
white-on-white controls (results in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`).
The earlier repairs (Aqua pinning, `IntelControlRendering` re-application,
accent-tint clearing) reduce but do not remove the failure. Ventura still paints
some **native** SwiftUI controls with dark-appearance glyphs on the light
Settings paper. The durable rule for Intel is now **don't use these native
styles in compiled views**. Use the explicitly themed replacements in
`Views/Common/IntelThemedControls.swift`:

| Native (fails on Ventura) | Intel replacement |
| --- | --- |
| `Picker` + `.pickerStyle(.segmented)` | `ThemedSegmentedPicker` |
| `.buttonStyle(.bordered)` / `.borderedProminent` (+ `.tint(.red)`) | `ThemedBorderedButtonStyle(prominent:destructive:)` |
| menu-style `Picker` | `ThemedMenuPicker` (the Memory console `Menu` pattern already accepted on Rosy) |
| checkbox `Toggle` with an unstyled label | `.toggleStyle(ThemedCheckboxToggleStyle())` |
| `.toggleStyle(.switch)` (fades when the window is inactive) | `ThemedSwitchToggleStyle` (used by `SettingsToggle` and the theme editor) |

All 15 segmented pickers and 37 bordered buttons in compiled sources were
converted. `IntelVenturaControlGuardTests` parses `Package.swift`'s exclude list
and fails if either native style returns. The ~57 other `.switch` toggles and the
implicit menu `Picker`s outside the theme editor were **not** swept. Convert them
when Rosy reports one, or as a dedicated pass.

Sheets are separate windows: a sheet must inject `.environment(\.theme, …)`
itself, or themed controls fall back to `LightTheme`. It also needs
`.intelControlRendering(theme:)`, or Ventura hides the text caret. The theme
editor lacked both.

**SF Symbols are now machine-checked.** macOS ships the symbol availability
table at
`/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist`
(`symbols` maps name → year, `year_to_release` maps year → OS). The same guard
suite fails on any compiled symbol literal newer than macOS 13. It checks
dotted literals, plus bare words after `systemName:` / `systemImage:` /
`systemSymbolName:` / `icon:`. It skips when the table is absent. Bare words
returned from switch statements are not caught (that is how `accessibility`
slipped in). The first run replaced 16 symbols, including `text.document` (the
blank document chip), `sparkles.2` (macOS 26), and the `gauge.with.*`,
`*.badge.key`, `photo.badge.*` families. This supersedes the "visually check
every new icon" warning in `SYNC_0.24.3_PLAN.md` for literal names.

**Codex Thinking.** Intel deliberately never synthesizes profile defaults into
`modelOptions`, and the Codex adapter only sends `reasoning` (with
`summary: "auto"`) when an effort is present. So a model whose picker was never
touched, such as GPT-6, streamed no reasoning summary at all.
`ChatEngine.codexReasoningEffort` now sends the profile default the picker
already displays (`medium`) for Codex reasoning models; an explicit choice,
including "off", still wins. This exception is Codex-only; local and other
remote providers keep the no-synthesized-defaults rule.

**Sparkle key follow-up.** `~/Desktop/sparkle_sig.txt` turned out to be the
`sparkle:edSignature` line of the `1.0.1` ZIP (it matches that appcast entry),
not the lost private key. A signature cannot sign new updates or yield the key.
The rotation to `bYYJJqFx…` stands. Future sessions: identify such a file by
its `edSignature=` prefix and appcast match without printing secrets.

Candidate `1.0.57` (`58`) packages this sweep from `5132047c8` as
`build/rosy-deploy/Osaurus-Intel-RC-VenturaControls-2026-09-26.zip`, SHA-256
`6a89f273ec28135bf05bae3cc6a4deda3219a782fc42f0ef9250621a2fdc27b4`. Its manual
scope is the "Follow-up retest" section of
`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`. The next public release needs
`BUILD_NUMBER` ≥ 59.

### Private agent database, Release 1 — 2026-09-28

B4/B5 Release 1 landed per `AGENT_DATABASE_INTEL_PLAN.md` (Phase 0 and Phase 1
status sections hold the full list of adaptations). Durable lessons for future
database or upstream work:

- **Port the database subsystem from `upstream/main`.** The excluded on-disk
  copies were thousands of lines stale. The same held for
  `Tests/Storage/AgentDatabaseTests.swift`, which sat in the test-target
  exclude list as an amputated-subsystem suite. It now runs; upstream
  `DatabaseToolsTests.swift` is excluded until Release 2 (import/export).
- **Every Intel database registers an `OsaurusDatabaseHandle`**, otherwise
  storage-key rotation cannot quiesce it. Per-agent databases use
  `agent-db-<uuid>`.
- **`sqlite3_prepare_v2`'s tail pointer is only valid inside
  `withCString`.** Passing a Swift `String` straight to the C call creates a
  temporary buffer that is gone by the next line.
- **Static helpers on SwiftUI views are MainActor-isolated.** Calling them from
  a nonisolated test traps at runtime (signal 5, no message) rather than
  failing to compile. Mark pure helpers `nonisolated`.
- **Upstream privacy copy assumes local models.** On Intel every model is
  remote and tool results travel to the provider; review any "stays on this
  Mac" / "is not sent" wording when porting.
- **Localization merge:** copy upstream catalog entries for every string
  literal in newly ported files that upstream already translates, not only the
  keys the checker reports. `check-swift-catalog-keys.py` does not see
  `LocalizedStringKey` parameters or `Text(_:bundle:)` calls with extra
  arguments.
- Rosy acceptance: the "Private agent database" section of
  `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Private agent database, Release 2 — 2026-09-28

CSV/TSV/JSON/JSONL **and xlsx** import/export landed (`AGENT_DATABASE_INTEL_PLAN.md`
Phase 2). Lessons:

- **`FolderToolHelpers.resolvePath` did not follow symlinks.** It stopped `../`
  and absolute paths outside the root, but a symlink inside the working folder
  could point anywhere. The Intel `DatabaseFilePathResolver` checks containment
  on symlink-resolved paths. The folder tools now do too; see "Folder tools
  symlink containment" below.
- **Check what Intel already compiles before scheduling a backport.** The
  planned xlsx phase needed only three small members because `XLSXAdapter`
  and `XLSXEmitter` were already in the target.
- **Trimmed ports must say so.** `Folder/FileWriteDocumentRouting.swift` is
  the workbook half of upstream's file; its header says to replace it
  wholesale with the #91 port.

### Private agent database, Release 3 — 2026-09-28

Encrypted `.osaurus-agent` bundles landed; the Intel database port is now
complete apart from self-scheduling (out of scope). Lessons:

- **Treat every imported archive as hostile.** `tar -x` happily recreates
  symlinks; anything moved from a staging tree into `~/.osaurus` must first be
  checked for links and special files (`AgentBundleService.validateStagingTree`).
- **`sqlcipher_export` is the Intel way to re-encrypt a database copy.** It
  replaces upstream's storage-format converter and never modifies the source.
- **Bundle sheets are windows too:** themed controls plus
  `.environment(\.theme)` and `.intelControlRendering` (the same rule as the
  theme editor).

### Folder tools symlink containment — 2026-09-28

Follow-up from Release 2. A link inside the chat's working folder
(`link -> /etc`, `notes.txt -> ~/.ssh/id_rsa`) no longer lets the folder tools
reach outside it. Package gate: 1,252 tests in 186 suites, serial, isolated
`OSAURUS_TEST_ROOT`, live storage unchanged.

- **What changed.** `FolderToolHelpers.resolvePath` keeps its lexical check and
  error types, then compares symlink-resolved paths
  (`symlinkResolvedPath`). The resolver walks one component at a time with
  `lstat`/`readlink`, accepts a tail that doesn't exist yet, follows dangling
  links to their target text, and refuses loops. It still returns the
  lexical URL, as upstream does, so display paths and the operation log are
  unchanged. `file_search` now prints root-relative paths through
  `displayPath` (upstream #1819 behaviour).
- **Why not `URL.resolvingSymlinksInPath()`.** It strips `/private` from
  existing paths (the root `/var/folders/...` stays `/var/...`) but not from
  a path whose tail doesn't exist, and it leaves a dangling link unresolved.
  Mixing the two sides produces false refusals under `/var` and `/tmp`, or a
  dangling link that passes. Resolve both sides with the same walker.
  Absolute paths may use either spelling of the root (`/private/var/...`).
- **Audit of paths that bypass the resolver.** `file_tree` and `file_search`
  walk with `contentsOfDirectory`/`enumerator`; resource values describe a
  link itself (`isDirectory`/`isRegularFile` false), so neither descends into
  or reads through a link. Keep it that way: `fileExists(isDirectory:)`
  follows links and would reopen the hole. The enumerators return
  `/private/var/...` paths for a `/var/...` root. `FolderContextService` read
  `AGENTS.md`/`CLAUDE.md`/the manifest straight into the prompt; those reads
  now go through `resolvePath` too. `git_diff` refused nothing on `commit`;
  a value like `--output=/path` made git write any file without approval, so
  a leading dash is now rejected, and `git_commit` stages with `git add --`.
  `shell_run` is not a containment boundary (its cwd is the root and its
  command is arbitrary, behind approval). `FileOperationLog` undo joins paths
  onto a root that production never sets (`setRootPath` has no caller), so
  undo is inert on Intel.
- **Upstream already has the core fix; the sync missed it.** Upstream added
  symlink containment to `resolvePath` in #1298 (`7c9b14e0c`, sandbox reads of
  the host workspace) and `displayPath` in #1819 (`79171ecb`, recorded as SKIP in
  `UPSTREAM_TRIAGE_0.24.3.md` because it was a local-model harness batch).
  Security hardening folded into skipped commits is easy to lose. When a
  triage verdict is SKIP or Omit, grep the diff for `resolvePath`,
  `symlink`, and path checks before closing it.
- **Offer upstream:** the `git_diff` `commit` option injection and the linked
  context-file/manifest reads are still present on `upstream/main`
  (`0a114acdb`) and worth a small upstream PR. Upstream's resolver treats a
  dangling link as a new file; Foundation's atomic writes replace the link
  rather than follow it, and `createDirectory` through a dangling folder link
  fails, so this is defence in depth, not a live escape. Offer it with the
  PR, but it doesn't need its own.
  **Status 2026-10-26:** both were still on `upstream/main` (`fc75a1e06`).
  Upstream's `docs/SECURITY.md` asks for private reports, but its GitHub
  private vulnerability reporting is off and no security email is listed,
  so Renée is contacting the maintainers directly. The upstream-shaped
  fix is the local branch `fix/folder-tools-git-options-context-symlinks`
  (`b935eac30`, one commit on `fc75a1e06` with
  `GitArgumentAndContextLinkTests`). It is not pushed. What happens next is
  upstream's call; drop this item once they ship a fix or decline.
- **Building upstream on the dev Mac needs Xcode's Metal Toolchain**
  (`xcodebuild -downloadComponent MetalToolchain`, about 840 MB, installed
  2026-10-26). Without it, vmlx-swift's `.metal` kernels fail with
  "missing Metal Toolchain" before any Osaurus code compiles. The Intel
  build never needs it. Upstream's focused test lane, run natively on arm64
  (no `arch -x86_64`), uses their isolation variables:
  `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1 OSAURUS_TEST_ROOT=<tmp>/root
  OSU_MODELS_DIR=<tmp>/models swift test --package-path Packages/OsaurusCore
  --scratch-path <tmp>/build --no-parallel --disable-xctest --filter ...`.
  A separate `--scratch-path` keeps the Intel `.build` cache intact.
- Tests: `Tests/Folder/FolderToolsSymlinkContainmentTests.swift` (linked
  folder, linked file, relative `../` link, dangling link, loop, new file under
  a linked parent, for read, write, edit, search, tree, git and context files;
  in-folder links and the `/private/var` spelling still resolve). With the
  symlink check disabled, 7 of its 8 tests fail and files appear outside the
  fixture root.

### Settings search (upstream #49) — 2026-09-28

- **The search index is Intel-authored, not ported.** Upstream's 163 entries
  describe upstream pages (a separate Chat tab, Channels, Workspaces, local
  models). `Models/Configuration/SettingsSearchIndex.swift` lists only Intel
  settings. `SettingsSearchIndexTests` fails when a title isn't a string in
  Intel's views, when a tab is hidden or unavailable, or when a General entry
  can't resolve its anchor. When a setting is renamed or moved, update the
  index in the same change.
- **Anchors are automatic.** `SettingsSection` publishes its title through the
  environment; `SettingsField`/`Subsection`/`Toggle`/`StepperField`/
  `SliderField`/`StyledSettingsTextField` look up (section, label) in the
  index (`anchorLabel` when the host control's label differs from the entry
  title). New General-page settings built from these primitives only need an
  index entry.
- The glow (`settingsSearchHighlight`) was down-levelled for macOS 13 (no
  animation completion handler, single-value `onChange`).
- Still staged from #49: Orchestrator grounding via an `osaurus_help`-style
  settings finder.

### Agent descriptions (upstream #157/#158) — 2026-09-28

- **Port the latest upstream shape, not the audited commit.** #157 made
  descriptions mandatory, but upstream/main later made them optional, never
  blocking saves or delegation. Intel follows upstream/main.
- **No automatic generation on Intel.** Upstream's `AgentDescriptionBackfill`
  quietly summarizes prompts with a local model. On Intel that would be
  unrequested paid cloud calls, so `IntelAgentDescriptionGenerator` runs only
  from the "Suggest from instructions" button, and the result is ordinary
  editable user text (no `generatedDescription` field).
- **Purposes are data.** `AgentDescriptionPolicy.quoted` JSON-escapes each
  purpose in the Orchestrator roster, and the prompt tells the model to treat
  it as data, never as instructions.

### Audit leftovers — 2026-09-29

- #49 remainder: `orchestrator_config` `find_setting` (read-only) returns
  paths from `SettingsSearchIndex`; the Orchestrator prompt requires it for
  "where is…" questions.
- #68: the config approval card is centered and modal (dim, blocked chat,
  Esc/Return).
- #25: agent default working folder, explicit on Intel (see audit row).
  **Rebuilding an `Agent(...)` must pass `workingFolderBookmark`/
  `workingFolderPath`** or the next editor save wipes them.
- **Found in passing:** Agents › Duplicate called the no-op Intel
  `AgentStore.save` stub and reported success without saving. It now uses
  `AgentManager.add`. Check any other compiled caller of `AgentStore.*`,
  which is a stub on Intel.
- #86 N/A and #131 still staged; reasons in the audit rows.

### Context compaction (upstream #136) — 2026-09-29

- **Intel previously sent the entire chat history on every request, with no
  trimming.** Long chats simply grew until the provider refused them.
  `IntelContextCompaction` plus `ConversationSummary` is the first mechanism
  that shrinks them.
- **On request only.** Upstream compacts automatically; on Intel that is an
  unrequested paid call, so the composer shows a notice at 80% of the window
  and the user presses Compact (or uses `/compact` / the token counter menu).
- **The window is often unknown for cloud models.** The suggestion uses the
  model catalog's context length, else Settings › General › Chat › Context
  Length (default 128k).
- The summary is keyed by covered turn ids (turn ids survive save/load), so
  edits, regenerations or deletions of covered turns silently retire it.
- `ChatSessionData` has explicit `CodingKeys`: **a new field needs a case
  there**, or it is never written.

### Rich folder formats (upstream #91) — 2026-09-29

- **Intel's FolderTools.swift is an old, trimmed snapshot** (about 3k lines
  short of upstream's pre-#91 file), so #91 was hand-ported onto it rather
  than 3-way merged. Upstream's later edits to the same files (#2894, #2907,
  #2914) belong to the next upstream-commit pass.
- Ported standalone from upstream/main: `WorkspaceFileFormatPolicy` (own file;
  upstream keeps it inside WorkspaceWriteSafety.swift), `MarkdownRichTextRenderer`,
  `DOCXEmitter`, `PDFEmitter`, `RichTextPDFRenderer`, `RichTextSourceDocument`,
  `CSVRowParser`, `WorkbookWorkflowService`, `DocumentTextExtractionCache`,
  `FileReadImageSupport`, the full `FileWriteDocumentRouting` (replacing the
  Release-2 trimmed copy), and an image-helpers-only `RemoteImagePayloadPolicy`.
- **PowerPoint writing is not in #91.** It arrived later with
  `PPTXEmitter`/`OOXMLText`/an OOXML DOM and a ZIP writer Intel's older
  reader-only `ZipArchive.swift` lacks. `target(forExtension:)` never returns
  `.pptx` on Intel, and file_write refuses it with a pivot.
- **Binary-safe undo fixed a real data-loss path:** overwriting a binary file
  with `file_write` logged no previous content, so undo *deleted* the file.
  `FileOperation.previousContentEncoding` (upstream) now stores base64 for
  non-UTF-8 bytes, and undo writes bytes.
- Intel chat is text-only, so images and scanned PDFs are OCR'd (Vision) in
  `file_read`; upstream's vision `ToolResultMediaBridge` is not ported.
- `file_copy` stays removed on Intel (design choice: `shell_run cp`).

### Native Apple apps, Release 1 (upstream #134 / `348bc70cb`) — 2026-09-29

- Staged by app (Renée): Calendar, Reminders, Contacts, Notes, Shortcuts now;
  Mail/Maps/Music next; Messages last. Full plan and file map:
  [`APPLE_APPS_INTEL_PLAN.md`](APPLE_APPS_INTEL_PLAN.md).
- Copied from upstream/main: `AppleApps/` minus Mail/Messages/Maps/Music,
  `AppleScriptExecutor`, `AppleScriptAccessibility`, and `AppleScriptLanguage`
  (extracted from upstream's AppleScriptAction.swift). `ToolEnvelope` gained
  `not_found` and `permission_denied` kinds.
- **EventKit `.fullAccess` is macOS 14.** The services accept `.authorized` on
  Ventura. Keep this edit when re-syncing those files.
- **Intel had no per-call approval.** Ported `PerCallApprovalTool`: deletes
  always show the card without Always Allow, and a stored Auto is clamped to
  Ask. Mail's argument-aware variant is needed for Release 2.
- Intel has no `get_current_time`, schema validator or registry permission
  pre-check; the plan doc records how each is covered.
- Migration markers are per app so later releases migrate their own plugins;
  only shipped apps' `osaurus.*` plugins are superseded.

### Native Apple apps, Release 2 (Mail, Maps, Music) — 2026-09-29

- Copied upstream `AppleApps/Mail`, `Maps`, `Music`; details in
  [`APPLE_APPS_INTEL_PLAN.md`](APPLE_APPS_INTEL_PLAN.md).
- **Approval rule:** every approval site must use
  `ToolRegistry.effectivePolicy(for:argumentsJSON:)`, which folds in
  per-call and argument-aware per-call tools (Mail `send: true`).
- **Ventura gaps covered:** `MKLocalSearch.Request.regionPriority` is
  macOS 15+ (Intel filters far results instead), and Intel's older
  `SystemPermissionService` gained upstream's awaited Location request and
  a Music automation permission.
- The plugin migration now scans every installed Apple plugin so names a
  still-loading plugin serves (Messages' `search_messages`) are not stripped.

### Native Apple apps, Release 3 (Messages) — 2026-09-29

- Copied upstream `AppleApps/Messages`; all nine apps now ship. Details in
  [`APPLE_APPS_INTEL_PLAN.md`](APPLE_APPS_INTEL_PLAN.md).
- **Re-sync note:** `MessagesService.swift` imports `OsaurusSQLCipher`, not
  `SQLite3`, and uses `MessagesHandle.normalizedId` instead of upstream's
  `IMessageConnectionConfiguration` (Channels). Keep both edits.
- Added `SystemPermission.automationMessages`; the Messages/Music automation
  request is one helper, `requestAppAutomationPermission(_:appName:)`.

### Upstream batch `a4daf94c4..3dad2dad4` — 2026-09-29

- 33 commits classified in [`UPSTREAM_AUDIT_2026-09-29.md`](UPSTREAM_AUDIT_2026-09-29.md);
  the next review starts after `3dad2dad4`.
- Shipped: logical line numbers (#2894), integer settings fields (#2893
  slice), scroll-anchor jump fix (#2909), tolerant `file_edit` with
  `replace_all` (#2914 text slice, upstream `FileEditMatcher.swift`
  unchanged), `prompt_working_folder` (#2918, per-chat only on Intel),
  "Worked for" in the stats row (#2916, derived from existing timestamps),
  collapsed-minimap packing (#2912, simplified).
- Staged: #2907 as three features (file change history, in-place document
  editing with the #2914 document slice, chat window IA); mobile/iOS
  (#2875, #2930, #2931) with B1; workspace pool billing (#2915) with B7.
- **Re-sync notes:** Intel's `FolderTools.swift`, `ScrollAnchorManager.swift`,
  `MessageTableRepresentable.swift` and `ChatMinimap.swift` diverge from
  upstream; these ports were hand-applied and must not be overwritten by a
  file copy. Static helpers on SwiftUI views that tests call need
  `nonisolated` (signal 5 otherwise).
- **Approval/attended-chat rule:** a tool that needs a person at the window
  (`prompt_working_folder`) gets the session only through
  `ChatExecutionContext.currentChatSessionBox`, which only an attended,
  window-backed, non-dispatch `ChatSession` binds.

### Verdict rule: "doesn't apply" is not a verdict — 2026-09-29

Renée: the fork ports everything it can, even when it takes work. In
upstream audits, **Omit/N/A is only for commits that are truly incompatible**
(need Apple Silicon hardware — MLX/Metal local inference — or are
upstream-only artifacts such as their appcast or tests of code Intel cannot
run) or that carry nothing for users (upstream marketing, stated as such).
"Intel doesn't have X yet" means **Needs work**, with X named and put on the
backlog; a policy conflict (for example, automatic paid calls) means
**Needs work + decision**. The 2026-09-29 audit was corrected to this rule
(its first draft omitted tab, selection, export and backfill commits).

Earlier Omit verdicts in `UPSTREAM_AUDIT_2026-09-25.md` are mostly MLX pins,
local-model runtime and appcasts (legitimately incompatible). Re-check these
under the rule before calling that audit clean:

- #65 `6e67eec21` local embeddings endpoint — Intel does ship a local
  embedder (memory recall); an endpoint may be portable.
- #107 `97a390380` tool-stream cancellation — "Intel cloud stream
  cancellation needs separate audit" is an open task, not an Omit.
- #127 `289a52272` and #163 `2fecfc883` — native-only as written; confirm
  no cloud-engine equivalent bug.
- #103 `61ba32da8` / #128 `f1ad85c42` telemetry — a product/privacy
  decision, not an incompatibility.

### Full missing-features sweep — 2026-09-29

Every upstream feature Intel lacks is now in
[`INTEL_MISSING_FEATURES_BACKLOG.md`](INTEL_MISSING_FEATURES_BACKLOG.md), with
the per-file map in
[`INTEL_MISSING_FEATURES_APPENDIX.md`](INTEL_MISSING_FEATURES_APPENDIX.md).
Re-run `python3 scripts/upstream/classify_gap.py` after each upstream fetch: it
lists every upstream source file Intel does not compile and fails on any file
no feature claims. Add new files to a feature (or a new feature row) before
calling a sync complete.

### Agent-loop tools (`W-agent-loop-tools`, core) — 2026-09-29

- **Architecture fact:** Intel's `CloudChatEngine` executes tool calls
  **inside its own stream loop** and only reports finished calls to the chat
  (`StreamingToolHint.encodeDone`); it never throws `ServiceToolInvocations`.
  So `ChatSession`'s invocation-path intercepts (upstream shape) do not run on
  Intel. A tool that must end the run or change chat state is handled in two
  places: `AgentLoopRunEnd` (the engine stops after that round, both the
  Responses and chat-completions loops) and
  `ChatSession.handleRunEndingToolResult` (reacts to the result card). Task
  locals a tool needs (`currentChatSessionBox`, `agentTodoRunScope`) must be
  bound around `engine.streamChat`, which the stream task inherits.
- This fixed `prompt_working_folder` (shipped earlier the same day), which
  always refused in a real chat because the session was never passed to the
  engine's tool calls; its unit tests had called the tool directly.
- Ported upstream `AgentLoopTools` (`todo`, `complete`, `clarify`; `speak`
  arrived with Voice the same day), `CurrentTimeTool`, `AgentTodoRunScope`, the newer
  `AgentTodoStore`, and switched on the real `PromptQueue`,
  `ClarifyPromptOverlay` and `SecretPromptOverlay` (they had Intel stubs, the
  overlays labelled "Apple Silicon only"). The four tools bypass the Tools-tab
  allowlist like upstream's baseline and follow the agent's tools switch.
- **Canonical JSON now uses `.withoutEscapingSlashes`** (upstream): Intel had
  been sending every tool result to models with `\/` in paths and ratios.
- Upstream `Tests/Tool/AgentLoopToolsTests.swift` is enabled (minus `speak`);
  Intel tests in `Tests/Chat/IntelAgentLoopToolsTests.swift` drive the real
  engine against an HTTP fixture (clarify ends after one request).

### Self-scheduling (`W-self-scheduling`) — 2026-09-29

- The scheduler side already ran on Intel (`NextRunScheduler` started at
  launch, `LocalAgentBridge.scheduleNextRun`, the next-run table and
  `NextRunPanelView`); only the tools, the switch and the UI were missing.
  (Correction 2026-10-28: `NextRunPanelView` was still an empty Intel stub;
  it was un-stubbed with `W-agent-detail-redesign`.)
  `effectiveSelfSchedulingEnabled` had been hard-coded to `false`.
- Ported upstream `Tools/Database/SchedulerTools.swift` unchanged and
  `AgentSettings.selfSchedulingEnabled` (default off). Enabled only for custom
  agents with tools on; the switch is the grant (bypasses the Tools-tab
  allowlist in the prompt and at dispatch). Turning it on from the "manual"
  preset picks Ambient; turning it off cancels a pending wake.
- **Intel notification service:** upstream's `NotificationService.swift` is
  excluded (model/plugin notifications), so
  `Services/IntelNotificationService.swift` provides `postAgentEvent` for
  `notify`. It becomes the delegate at launch but **asks for notification
  permission only when self-scheduling is switched on or an agent notifies**
  (upstream asks at launch). Clicking opens the agent in Agents.
- **2026-10-06:** wakes now use upstream's `makeDispatchRequest`: a fresh
  chat per wake with a timestamped title and upstream's preamble (scheduled
  by / previous run / instructions), also for Next Run › Run now. The
  preamble feeds the "Self-scheduled" badge row
  ([`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md)).

### Agent description backfill, opt-in (`W-description-backfill`) — 2026-09-29

- Upstream #2892/#2897/#2901/#2898 on Intel as
  `Services/Agent/AgentDescriptionBackfill.swift`: same queue, coalescing,
  retry and "your text wins" re-checks as upstream, but it runs **only while
  Settings › Chat › "Fill in missing agent descriptions" is on (default off)**,
  one request at a time with each agent's own cloud model (upstream uses a
  free local core model Intel does not have).
- `Agent.generatedDescription` / `generatedDescriptionPromptHash` (upstream
  keys) with `routingDescription` (roster) and `displayDescription` (lists);
  `AgentDescriptionPolicy.promptHash` (SHA-256 of the normalized prompt).
  **The agent editor's save rebuild passes both fields through** — keep them
  in that `Agent(...)` call or the next save wipes them.
- Triggers: agent add/update, a clean chat run, and saving Settings (so
  turning the switch on fills existing agents).

### Chat export (`W-chat-export`) — 2026-09-29

- Upstream `ChatSessionExporter`, `ChatSessionExportCoordinator`,
  `ChatExportOptions` and `ExportChooserSheet` (was an Intel stub) compile on
  Intel; "Export…" is back in the right-click menu and the "…" popover
  (1.0.34 had removed it because it could never work).
- Intel adaptations: sessions load from `ChatSessionsManager.session(for:)`
  (Intel's JSON history; upstream's `ChatSessionStore` is excluded);
  `createdAt`/`agentId` are non-optional in Intel's chat data; zip bundles use
  `/usr/bin/ditto` (Intel's `ZipArchive` only reads); the save panel uses the
  callback `begin`; per-call tool durations are not recorded on Intel;
  repeated-call detection uses a local sorted-key JSON canonicalizer until
  `AgentTaskState` is ported.

### `file_copy` — 2026-09-29

- Intel had removed `file_copy` "by design" (use `shell_run cp`), but a shell
  copy bypasses undo. `Folder/FileCopyTool.swift` is an Intel version of
  upstream's tool (same arguments, 512 MB cap, staged atomic overwrite)
  without upstream's VM-sandbox routing or file-change journal: undo goes
  through `FileOperationLog` (new destination = create, overwrite =
  binary-safe write). The shared prompt template now points copies at
  `file_copy`. Re-sync note: do not overwrite this file with upstream's.

### In-place document editing (#2907 part B + #2914 document slice) — 2026-09-29

- Ported from upstream/main unchanged: `Services/Documents/DocumentEditService`,
  `DocumentOperation`, `OOXML/{OOXMLPackage, OOXMLText, DOCXEditor, XLSXEditor,
  XLSXFormula, PPTXEditor}`, `PDFEditor`, `PPTXEmitter`, `CSVEmitter`,
  `Utils/ZipArchive.swift` (now with `ZipArchiveWriter`/`rewrite`; a superset
  of Intel's reader), `Models/Chat/FileDiff.swift`, and the upstream
  `FileWriteDocumentRouting` / `DocumentAdaptersBootstrap` (PowerPoint and
  CSV/TSV emitters registered again).
- `Services/FileHistory/FileDiffEngine.swift` was **trimmed** here to the
  pure text/document diff; the full upstream file (journal-backed
  `FileDiffContent`, `diff(key:before:after:journal:)`) arrived with
  `W-file-history` on 2026-10-01.
  `FileDiff` inlines the path-key synonyms from `SchemaValidator` (not
  compiled on Intel yet).
- Intel `FolderTools`: `file_edit` gains `operations` (upstream description
  verbatim; free-form item schema on purpose), `dry_run`, and old/new text
  matching across runs for .docx/.pptx; undo is logged through
  `FileOperationLog` (binary-safe) before the staged swap. `file_read` gains
  `mode: "structure"`. `file_write` writes `.pptx` from Markdown and refuses
  `content` that is a `file_edit` operations array. The Intel folder
  directive tells models to edit documents in place.
- **Platform finding:** macOS 27's PDFKit drops a radio group's choice and
  `/NeedAppearances` when it re-saves a filled form (reproduced natively on
  arm64 — not Rosetta, not the port). `PDFEditor` already warns when the flag
  is missing. `DocumentEditTests` marks those four checks as a known issue
  on macOS ≥ 27 and runs them on older systems; Rosy (Ventura) must confirm
  radio filling by hand.
- Tests: upstream `DocumentEditTests` (28 of 32; the 4 dropped need the
  journal, the argument normaliser or `SchemaValidator`) and
  `ZipArchiveWriterTests`; Intel `IntelDocumentEditingTests`.
  `FileWriteDocumentFormatsTests` was not ported (upstream test helpers and
  journal); PowerPoint writing is covered in `IntelRichFolderFormatsTests`.

### Voice (`W-voice`) — 2026-09-29

- Full manual: [`VOICE_INTEL.md`](VOICE_INTEL.md). Engines swapped, UI and
  behaviour upstream's: Apple Speech (`SFSpeechRecognizer`) replaces
  Parakeet + Silero; macOS system voices (`AVSpeechSynthesizer`) replace
  PocketTTS; the OpenAI-compatible TTS client is upstream's (Intel caches one
  `URLSession` per proxy setting: `GlobalProxySettings.sharedSession()` is not
  on Intel).
- Un-excluded: `SpeechService`, `SpeechModelManager`, `TTSService` (Intel
  rewrites of the engine parts), `VADService`, `TranscriptionModeService`,
  `TranscriptionCleanupService` (Intel generator), `TranscriptionHotKeyManager`,
  `AgentNameDetector`, `TranscriptionConfiguration`, `VADConfiguration`; all
  `Views/Voice/*` replaced with upstream/main (the on-disk copies were stale
  and gated out). The voice stubs in `IntelStubConformers` /
  `IntelDataConformers` / `IntelAgentConformers` are gone.
- **Decisions:** recognition on this Mac only unless the user allows Apple's
  servers; VAD Mode never uses them; transcript cleanup off by default (paid
  call to the Core Model provider); `speak` behind a per-agent switch.
- **Info.plist:** `NSSpeechRecognitionUsageDescription` added (app plist and
  build settings). Without it macOS kills the app when it asks for access.
- **Engine fix that other tools benefit from:** `CloudChatEngine` now binds
  `ChatExecutionContext.currentToolCallId` around each tool call, and `ChatView`
  binds `currentAssistantTurnId` around the stream (both were only bound in the
  never-used upstream intercept path).
- `ChatWindowManager` (Intel) now posts `.chatViewClosed` when a window
  closes and pauses VAD when a chat window becomes key (upstream's rule).
- Tests: upstream `OpenAICompatibleTTSTests` (config decoding adapted to the
  system engine), `TTSTextChunkerTests`, `TranscriptionTextNormalizerTests`,
  `LiveVoiceAudioSnapshotTests`, `OpenAICompatibleTTSClientGlobalProxyTests`,
  the `speak` checks in `AgentLoopToolsTests`; Intel `IntelVoiceTests`.
- `LiveVoiceAudioInputRegistry` (direct audio for local omni models) stays
  excluded and is now classified `INC-mlx` in `classify_gap.py`.

### Automatic tool discovery (`W-tool-discovery`) — 2026-09-30

- Manual: [`TOOL_DISCOVERY_INTEL.md`](TOOL_DISCOVERY_INTEL.md). Auto mode now
  follows upstream "Design C": built-ins + the `capabilities` gateway + an
  Enabled capabilities manifest; plugin/MCP tools and skills load on demand.
  The capability picker had promised this all along; Intel sent every tool.
- Intel-specific: live in-memory catalog and ranking (BM25 + the local static
  embedder when on disk) instead of upstream's SQLite/VecturaKit index;
  `CloudChatEngine` adopts loaded tools into the request for the next round
  (per-run `CapabilityLoadBuffer`), so the offered-tool check admits them.
  Loads are authorised against the agent's allowlist.
- **Found and fixed:** skills never reached the model on Intel
  (`SkillManager.skill(for:)` / `buildFullInstructions` were nil stubs, the `/`
  popup listed no skills), and `SkillManager.refresh()` could publish a stale
  list when two refreshes overlapped (now serialised).
- **Test-safety note:** a live-data hit on `~/.osaurus/PluginSpecs` during a
  test run came from the installed upstream `osaurus.app` (4-hour plugin
  catalog refresh), not a test — recorded in
  [`TEST_STORAGE_SAFETY.md`](TEST_STORAGE_SAFETY.md).

### Knowledge writing, part 1 (`W-knowledge-write`) — 2026-09-30

- Manual: [`KNOWLEDGE_WRITE_INTEL.md`](KNOWLEDGE_WRITE_INTEL.md). Ported
  upstream's direct-write design (not the retired proposal queue): write/edit/
  delete tools gated by the collection grant, consent on the approval card with
  a per-document diff (`KnowledgeWritePreviewingTool`, now threaded through
  `CloudChatEngine` → `ToolPermissionPromptService` → `ToolPermissionView`),
  the write log with History/revert, and `KnowledgeFolderWatcher` at launch.
- The write log is primary data: Intel encrypted opener, never quarantined,
  and added to `StorageMigrator.databaseTargets()` for key rotation.
- `KnowledgeWriteArguments.coerce` stands in for upstream's `SchemaValidator`
  coercion in both the tools and the preview.
- Upstream #2950 (Settings UX) and six other commits landed on 09-30 and are
  filed as `W-settings-ux-2950`; audit them with the next batch.

### Knowledge writing, part 2 (`W-knowledge-write`) — 2026-09-30

- Tickets (`flag_knowledge_stale`, `list_knowledge_tickets`,
  `update_knowledge_ticket`) with a Curation list on the Knowledge page; git
  Sync for collections in a repo folder; clickable knowledge paths in chat
  replies; inferred document types.
- **Upstream bug noted:** `update_knowledge_ticket` still checks the retired
  curator flag although the composer offers it to every granted agent; Intel
  gates on the grant only. Re-check when syncing that file.
- Intel knowledge index schema is now v3 (v2 tickets, v3 `inferred_type` with a
  backfill for existing rows). Upstream numbers its schema differently; an
  upstream-created index is still quarantined and rebuilt on Intel.

### Upstream batch `3dad2dad4..b023f2c1e` — 2026-09-30

- 13 commits classified in [`UPSTREAM_AUDIT_2026-09-30.md`](UPSTREAM_AUDIT_2026-09-30.md);
  the next review starts after `b023f2c1e`.
- Shipped: Claude Code pipe drain (#2937, upstream patch unchanged), decimal
  settings editing (#2939, latent on Intel), and four #2936 slices mapped onto
  Intel's own Orchestrator: relaxed `find_setting`, "Add all agents" for an
  empty delegation list (with an actionable `orchestrator_targets` message and
  a settings-search entry), high-risk warning on plans that empty the list
  (`IntelDeclarativeConfigurationPlan.warnings`), and `new_chat_agent`
  (`DefaultAgentConfiguration.newChatAgentId`; `ChatWindowManager` opens new
  windows on `AgentManager.newChatAgentId` instead of `activeAgentId`).
- Staged: #2950 Settings redesign as `W-settings-ux-2950` (five-step plan in
  the audit); "Auto-Allow All Tool Calls" (#2241, never ported) needs Renée's
  decision. Needs work: #2935 (B1), #2936 spawn slices (`W-subagents`).
- **Intel design note:** Intel's Orchestrator keeps its full folder tool
  surface because its delegates are tool-free; upstream narrowed its
  Orchestrator to `file_read`/`file_search`. Revisit with `W-subagents`.
- `classify_gap.py`: #2950's new files (`ChatSettingsView`,
  `MCPProviderDirectoryView`, `TranscriptionSettingsTab`,
  `ToolAutoAllowToggle`) now belong to `W-settings-ux-2950`; the rule sits
  before `COV-intel-own` so it wins.

### Settings redesign, step 1 (`W-settings-ux-2950`) — 2026-09-30

- Manual: [`SETTINGS_REDESIGN_INTEL.md`](SETTINGS_REDESIGN_INTEL.md). Ported
  `SettingsKit.swift` (grouped form) with `_VariadicView` in place of the
  macOS 15 `Group(subviews:)`, restyled `SettingsSection` /
  `SettingsSubsection` / `SettingsToggle` onto it, and the `ManagerHeader`
  look. The kit reads `ThemeManager.shared`, not `@Environment(\.theme)`
  (light default in un-injected sheets).

### Settings redesign, step 2 (`W-settings-ux-2950`) — 2026-09-30

- General rebuilt on `SettingsPage` with auto-save; new Conversation tab
  (Intel's own `ChatSettingsView`); Storage folded into General → Advanced;
  CLI card moved to Server → Overview. Inert Intel controls dropped (Work
  generation, Capability Search) — see
  [`SETTINGS_REDESIGN_INTEL.md`](SETTINGS_REDESIGN_INTEL.md#step-2--general--conversation-split-2026-09-30).
  **Re-sync note:** Intel's `ConfigurationView.swift` and
  `ChatSettingsView.swift` are Intel files; never overwrite them with
  upstream's.

### Settings redesign, step 4 (`W-settings-ux-2950`) — 2026-09-30

- Voice tabs moved to upstream's layout (Chat Voice, Transcription, Wake Word;
  engine under TTS → Advanced) on top of the Intel voice port; Intel edits
  re-applied and listed in [`VOICE_INTEL.md`](VOICE_INTEL.md). Step 3 (Tools &
  MCP) waits for `W-tool-catalog-ui` and the Auto-Allow decision.

### Settings redesign, step 5 (`W-settings-ux-2950`) — 2026-09-30

- Found and fixed a silent gap: the slash-command editor on Intel was the M11
  "Apple Silicon only" placeholder. Upstream's `SlashCommandEditorSheet.swift`
  is now compiled. Themes and cloud-provider sheet edits in #2950 wait for
  `W-ui-misc` / `W-providers-ux`.
- **Flaky test seen (fixed 2026-10-01):**
  `LiveExecRegistryTests.entriesPublisherEmitsOnRegister` (upstream test; 50 ms
  sleep while unordered `Task`s append snapshots) failed once in a full run
  and passed 3/3 alone and on the rerun. Not caused by Settings work. Seen
  again 2026-10-01 during the file history port and once more in the
  cross-selection full run (green on both reruns). **Fixed** by taking
  upstream's version of the test from #1480 (`8c40df602`, "Stabilize
  CI-sensitive tests", never ported before): instead of one sleep and
  `history.last`, it polls the collected snapshots every 10 ms for up to 2 s
  until one holds both `live-1` and `live-2`, then checks that snapshot. The
  file now matches upstream main exactly. The rest of #1480 (agent loop,
  model manager, xAI OAuth and skill search tests) was not checked here.

### Settings redesign step 3 + tool catalog (`W-settings-ux-2950`, `W-tool-catalog-ui`) — 2026-09-30

- Tools → **Tools & MCP** with Services / All Tools / Plugins; upstream's
  catalog files compiled; Intel `ToolIndexService` stand-in; Auto-Allow
  (`ToolApprovalSettings`, engine check keeps per-call tools asking, as
  upstream); MCP Directory on Services; friendly tool names in chat rows.
  Details: [`SETTINGS_REDESIGN_INTEL.md`](SETTINGS_REDESIGN_INTEL.md#step-3--tools--mcp-and-the-tool-catalog-2026-09-30).
- **Re-sync notes:** `ToolsManagerView.swift` is upstream's file with the
  `VStack` change; `ProvidersView.swift` stays Intel's (older than upstream's
  hub, `W-mcp-providers`); `IntelToolIndexService.swift` must stay in sync with
  upstream `ToolIndexService.exposureDiagnostic` row semantics.

### Chat tabs, stage 1 (`W-chat-tabs`) — 2026-10-01

- Ported upstream #2630 (tab half), #2721, #2740, #2781, #2802 and #2911
  onto Intel's window: per-agent tab strip after the agent pill, right-click
  menu, ⌘T / ⇧⌘T / ⌃Tab / ⇧⌘[ ], ⌘W closes a tab, remembered tabs,
  hibernation, per-tab scroll. Details and the Intel differences:
  [`CHAT_TABS_INTEL.md`](CHAT_TABS_INTEL.md).
- **New Intel piece:** `DetachedChatRunRegistry` keeps a closed tab's (or
  window's) still-running chat reachable, so reopening it attaches the live
  instance. (Replaced 2026-11-06 by upstream's `adoptSession`, "Background
  runs, stage 2-2".) Before this, a window closed mid-reply finished headless and
  reopening it loaded a stale copy that could race its final save.
- **Re-sync notes:** `ChatTabStripView.swift` is upstream's file with
  Intel edits (leading accessory, no inspector inset or tour, single-value
  `onChange`, `ChatTabActivity`); `ChatTabLayoutStore.swift` and
  `ThreadScrollPositionStore.swift` are verbatim. The #2911 hunks in
  `MessageTableRepresentable.handlePostSnapshotScroll` /
  `reportMeasuredHeight` were merged by hand into Intel's own scroll fixes.
- Stage 2 (agents sidebar, history inspector, layout tour, #2910,
  background runs as tabs) changes the chat window's layout; it waits for
  Renée's decision.
- Upstream moved on during this work (`b023f2c1e` #2952, `b3b9091c7`
  #2926 and others after `64b0d6a4b`); they belong to the next audit.

### Chat window layout, steps 1–3 (`W-chat-tabs` stage 2, #2907 part C) — 2026-10-01

- Renée's rule from here on: **when in doubt, follow upstream**; adapt only
  what Intel or Ventura forces.
- Upstream's navigator (Agents | Projects), History inspector, toolbar
  (inspector toggle, Pin Window) and #2910 ported; stage-1 divergences
  (⌘N, `startNewChat(with:)`, tab activity) reverted to upstream. Details
  and Intel adaptations: [`CHAT_WINDOW_LAYOUT_INTEL.md`](CHAT_WINDOW_LAYOUT_INTEL.md).
- **Re-sync notes:** `ChatSessionSidebar.swift`, `ChatHistoryPane.swift`
  and `ChatInspectorPanel.swift` are upstream files with workspace, shared,
  network and File Changes parts removed (each removal says "Intel:").
  `SessionActivityMonitor.swift` and `Localization.swift` are verbatim.
  `ChatContentView.swift` stays Intel's file (Ventura thread-height fix);
  its layout statics mirror upstream `ChatView`'s.
- Intel `AgentManager` now orders agents as upstream (`order`, then name);
  it used creation date before.

### Chat window layout, step 4 (project page) — 2026-10-01

- Upstream `ProjectDetailView` + `ProjectInspectorPanel` replace Intel's
  `ProjectPageView`; the toolbar's right-rail toggle drives Project
  Settings on a project. **Re-sync note:** both files are upstream's with
  small Intel edits, and are mounted with `.id(project.id)` in
  `ChatContentView` (see [`CHAT_WINDOW_LAYOUT_INTEL.md`](CHAT_WINDOW_LAYOUT_INTEL.md#step-4-notes-project-page)).

### Chat window layout, step 5 (runs as tabs) — 2026-10-01

- Upstream's registry-runs-as-tabs path ported (`taskRegistered`,
  `tasksForTabs`, `task(owning:)`, `attachBackgroundTab`, `revealTask`).
  Intel keeps its 15-second auto-finalize and has no retained runs across
  relaunch; see [`CHAT_WINDOW_LAYOUT_INTEL.md`](CHAT_WINDOW_LAYOUT_INTEL.md#step-5-notes-runs-as-tabs).

### Chat window layout, step 6 (tour, window size, full screen) — 2026-10-01

- `ChatLayoutTour` ported with a Help menu entry, #2664's full-screen-size
  windows with frame autosave, and the full-screen themed header. Chat
  window layout (`W-chat-tabs` stage 2, #2907 part C) is complete except
  File Changes (`W-file-history`) and retained runs across relaunch. Notes:
  [`CHAT_WINDOW_LAYOUT_INTEL.md`](CHAT_WINDOW_LAYOUT_INTEL.md#step-6-notes-tour-window-size-full-screen).

### Per-chat file history, stage 1 (`W-file-history`, #2907 part A) — 2026-10-01

- Ported from upstream/main: `Services/FileHistory/*` (journal, revert,
  capture, object store, summary store, full diff engine),
  `SandboxWorkspaceChange.swift` (root kinds), `ShellMutationPlanner`,
  `FileChangesPanel`, `FileHistoryRetentionSection`, `file_undo` and
  `file_operation_history`, the four `OsaurusTool` capture hooks,
  `currentChangeSetId`, the History-row badge, the tool-row and
  end-of-turn links, the File Changes lens in `ChatInspectorPanel` (now
  identical to upstream), and the layout tour's upstream third-stop copy.
- Intel adaptations (full table in
  [`FILE_HISTORY_INTEL.md`](FILE_HISTORY_INTEL.md#intel-differences-keep-on-re-sync)):
  rows in a new encrypted `Storage/FileHistoryDatabase.swift` (upstream:
  chat-history DB v20), opened lazily by the shared journal and enrolled in
  `StorageMigrator` key rotation; no sandbox roots, legacy import or
  ownership repair; untracked-call prompt through Intel's approval card
  (`perCallApprovalOnly` added) with a test seam instead of headless lanes;
  capture in Intel's `ToolRegistry.execute`; `FileOperationLog` and
  `FileOperation` removed, as upstream; `themedAlert(accessory:width:)`
  added. Re-sync the journal files by diffing against upstream and keeping
  the "Intel:" edits.

### Per-chat file history, stage 2: inline diff cards (#1683, #2907 part A) — 2026-10-01

- Ported: `NativeFileDiffView` (verbatim), `FileDiffStreamingPreviewTests`,
  `highlightCode`, `ChatTurn.pendingToolArgFull`, the `.fileDiff` block and
  its cell. The 2026-09-08 triage DEFER of `3bdbebd9` ("file diff cards",
  #1683) is resolved by this port.
- Intel: cards are emitted by Intel's `BlockMemoizer`; `file_write` /
  `file_edit` gained upstream's diff payload and text `dry_run` (Intel used
  to ignore `dry_run` for text and write anyway); `WorkspaceWriteSafety`
  took only `overwritesExistingFile` and the empty-side diff fix. Details:
  [`FILE_HISTORY_INTEL.md`](FILE_HISTORY_INTEL.md#stage-2-inline-diff-cards-shipped-2026-10-01).

### Cross-block chat selection (#2247, #2899) — 2026-10-01

- `ChatCrossSelection.swift` verbatim plus an Intel test seam
  (`dragForTesting`); upstream's additions to `SelectableNSTextView`,
  `CodeNSTextView`, `CellTextView`, `ChatView`'s ⌘C monitor and the RGBA
  `Color(hex:)` fix in `Theme.swift`. Notes and the tracking-loop finding:
  [`CROSS_SELECTION_INTEL.md`](CROSS_SELECTION_INTEL.md).

### Upstream batch `b023f2c1e..fec69aa53` — 2026-10-01

- 16 commits classified in [`UPSTREAM_AUDIT_2026-10-01.md`](UPSTREAM_AUDIT_2026-10-01.md);
  the next review starts after `fec69aa53`.
- Shipped: #2954 NUL-safe process launch, #2961 Notes −1708 fix, #2963 tab
  strip follows the live sidebar width (and no rail-width reset on tab
  switch), #2960 code-block copy fixes and tiled-width rendering (with
  upstream's `lastFittedContentWidth` gate), #2959 response metrics in
  Inspect response.
- Staged: `W-model-picker-2947` (#2947, #2958) and `W-insights-sync`
  (#2926 with #1595/#1350; the log redactor hardening first). Covered:
  #2955, #2921. Needs work: #2965 (`W-channels`). Five MLX pins and the
  appcast are incompatible.

### Context budget indicator (upstream ring + popover) — 2026-10-01

- Renée asked to match upstream's context budget icon and popover. Ported
  upstream's `FloatingContextChip` (ring in the button bar),
  `ContextBreakdownPopover` (header, usable-budget bar, composition, grouped
  sources, messages, compaction, settings link) and `PopoverCardModifier`;
  Intel budget math in `IntelContextBudget` (upstream `assess` rules, window
  from the model catalog or the Context Length setting). The red state never
  blocks Send on Intel. Details: [`CONTEXT_BUDGET_INTEL.md`](CONTEXT_BUDGET_INTEL.md).


### Insights activity log (upstream #2964) — 2026-10-01

- Renée picked the Insights catch-up first. Upstream merged #2964 (persisted,
  hash-chained activity log + Insights redesign, absorbing #2926/#1595/#1350)
  the same afternoon, so Intel ported that instead of the staged plan.
- Stage A `4ffa176fb`: redactor table verbatim (bare `sk-`, unquoted header
  credentials, attestation / wallet-signature fields).
- Stage B: `ActivityLogStore` (encrypted with the storage key, enrolled in
  `StorageMigrator`), upstream `InsightsService` / `RequestLog` / views /
  export, the Activity Log card on Data & Storage, `CloudChatEngine` rows
  with turn / agent / chat / endpoint / wire bytes (Intel feeds
  `WireTransportProbe` itself), HTTP errors logged, image redaction,
  Inspect response and Credits links focus their row. Ventura: key monitor
  instead of `onKeyPress`, single-value `onChange`, themed export controls.
- Stage C: rows from web search / page fetch / hosted contents, MCP, Router
  control plane, cloud TTS and the macOS system voice, Apple Speech (cloud
  when not on device), every `completeChat` one-shot as
  `/internal/<purpose>` (System, no turn; compaction in the chat's name),
  delegated helpers as Agent, and the local API's DeepSeek proxy. Table in
  [`INSIGHTS_INTEL.md`](INSIGHTS_INTEL.md).
- Audit `fec69aa53..4064a6fde`: #2969 and #2971 MLX pins (incompatible),
  #2964 port. The next review starts after `4064a6fde`.

### Chat UX batch, part 1 (`W-chat-ux`) — 2026-10-01

- Shipped: composer input history (↑/↓), the "@" file menu,
  `IMEAwareTextField` (now in `SearchField`), and follow-up suggestions (on
  by default, Core Model via `ChatEngine.completeChat`, Insights
  `/internal/follow_up_suggestions`).
- Not applicable: `ChatPersistenceNotice` (upstream SQLite writer) and
  `RecentFoldersPanel` (no callers upstream).
- Paused for Renée's weekly usage budget, with the remaining order in
  [`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md). Next release: `1.0.58` (59).

### Public release 1.0.58 (build 59) — 2026-10-01

Cut with `BUILD_NUMBER=59 scripts/release/cut_intel_release.sh 1.0.58` from
`7518d09a2`. Contents:

- Insights activity log.
- Context budget ring.
- Per-chat file history.
- Cross-block selection.
- The 2026-10-01 upstream batch.
- Composer history and the "@" file menu.
- Follow-up suggestions.

Signed with the `bYYJJqFx…` Sparkle key. The appcast commit is `2053ce24b`
and the asset is `Osaurus-Intel-1.0.58.zip` (72,290,042 bytes). Rosy
validation is still pending: the checklist sections from "Per-chat file
history" through "Chat UX batch". The next release needs a build number
above 59.

### Chat UX batch, part 2: compaction marker and model (`W-chat-ux`) — 2026-10-06

- Ported upstream's `NativeCompactionMarkerView`, `CompactionDialogView`,
  the compaction-model setting and the `ContextCompactionPhase` /
  `ContextCompactionUIState` session state. Details and Intel differences:
  [`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md).
- Compaction stays **on request only** (#136 decision); the dialog appears
  only when no model is known.
- `scripts/i18n/merge-upstream-keys.py` replaces the session-only merge
  script used for the Insights and Chat UX ports. **The catalog isn't
  strictly sorted**: re-sorting it rewrites thousands of lines, so the
  script inserts new keys beside their neighbours.

### Chat UX batch, part 3: activity roll-up, expand thinking (`W-chat-ux`) — 2026-10-06

- Upstream `NativeActivityGroupView`, `ShimmerLabel`, the roll-up pass and
  setting, and Expand Thinking While Streaming. Details:
  [`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md).
- **Behaviour change:** speed/TTFT stats now appear only under a reply's
  last turn, as upstream. Intel had shown one per intermediate
  tool-calling turn.
- Intel keeps no per-step durations, so roll-ups say "Worked" without a
  time.

### Chat UX batch, part 4: smooth streaming (`W-chat-ux`) — 2026-10-06

- `Utils/StreamingDeltaProcessor.swift` un-excluded and used as upstream's
  (Intel's pass-through removed). **`finalize()` is now async**: every
  caller awaits it. A stopped run passes `immediately: true`.
- **`isolated deinit` isn't usable on Intel**: it needs a newer Swift
  runtime than macOS 13 provides. Use a plain `deinit` with the touched
  state marked `nonisolated(unsafe)`.
- `scripts/i18n/add-translations.py` adds hand-written de/zh-Hans entries
  for Intel strings upstream's catalog lacks.

### Chat UX batch, part 5: `/screenshot` (`W-chat-ux`) — 2026-10-06

- First shared-artifact feature on Intel: turns now persist
  `sharedArtifacts` and render artifact cards. Anything else that produces
  upstream artifacts (share_artifact, generated media) can build on it.
- **`SCScreenshotManager` is macOS 14+** and `SCContentFilter.includeMenuBar`
  is 14.2+: Ventura captures with `CGDisplayCreateImage`.

### Chat UX batch, part 6: dispatch rows (`W-chat-ux`) — 2026-10-06

- Upstream `DispatchEnvelope` / `NativeDispatchBadgeRow` for self-scheduled
  and watcher runs; self-scheduled wakes adopt upstream's preamble and fresh
  sessions. Details and staging: [`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md).
- `SymbolImageCache` replaced with upstream's (adds `pointSize`/`weight`
  and `rotatedDownChevron`); ported AppKit views no longer need symbol
  workarounds.

### Chat UX batch, part 7: built-in agent guard (`W-chat-ux`) — 2026-10-06

- Upstream `BuiltInAgentGuard` on background dispatch, schedules, watchers
  and self-scheduled wakes. **Plugin dispatch is exempt** on Intel (the
  bridge has no active agent and always uses the Default agent): open
  decision recorded in [`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md).
- Context attribution reclassified to `N-dev-tooling`; `AgentDetailChrome`
  split into the new `W-agent-detail-redesign` (unaudited #1656/#2052/#2072).

### Model picker (`W-model-picker-2947`: #2947, #2958, #3017) — 2026-10-06

- Ported upstream/main's current files rather than the three commits.
  Details, Intel differences and staging: [`MODEL_PICKER_INTEL.md`](MODEL_PICKER_INTEL.md).
- **Ventura keyboard rule for picker cards:** no SwiftUI focus
  (`.focusable()`, `focusEffectDisabled`, `onKeyPress`, `onMoveCommand`,
  `FocusState` navigation). `PickerCardKeyMonitor` (in
  `ChatModelPickerCard.swift`) drives arrows and Return inside the card's
  panel; Escape belongs to `AnchoredCardPresenter`.
- `scrollBounceBehavior` is macOS 13.3+: use `intelScrollBounceBasedOnSize()`.
- The separate Thinking and model-options chips are gone (upstream #2958):
  every option lives in the picker's third column.

### Upstream batch `4064a6fde..66ea7ebc4` — 2026-10-07

Audit and port of 40 commits:
[`UPSTREAM_AUDIT_2026-10-07.md`](UPSTREAM_AUDIT_2026-10-07.md). The next
review starts after `66ea7ebc4`.

- Shipped (Rosy section "Upstream audit 2026-10-07"):
  - #2977, #3003, #3007, #2999 (part), #3018 (part), #2922 (part):
    hang fixes, busy-port retry, incremental chat table, cleaned replies.
  - #2998 avatars plus a `MemoryPressureResponder`; #2995 + #3017
    Safari-style tab track.
  - #2976 / #2983 PDF reading order, page markers, `file_read` `pages`.
  - #2982 (part) Router polling cuts.
  - #2990 MCP robustness, elicitation and the connector catalog. This also
    brings two older upstream MCP OAuth commits Intel never had (#1276
    redirect hardening, #1284 HubSpot confidential client).
  - Found while porting: #2239 server hardening (shared event loop group,
    connection registry and cap).
- Needs work, on the backlog: #2979 (`W-privacy-filter`), #2980 / #2982
  workspaces / #3018 pairing (`W-workspaces-sharing` / `W-identity-mobile`), #3008 / #3010
  (`W-channels`), the #2922 Seatbelt check (`W-tools-misc`). Also new:
  `W-router-billing`, file tool parity from #2791, the external-caller tool
  policy (`W-server-api`) and the `existsCached()` identity memo.
- Decided and shipped: upstream's Router announcements (#2982), labelled as
  upstream's with warnings and an opt-out
  ([`ROUTER_ANNOUNCEMENTS_INTEL.md`](ROUTER_ANNOUNCEMENTS_INTEL.md)); plugin
  dispatch follows upstream's built-in agent guard (`CHAT_UX_INTEL.md`).
- **Incident:** nine test runs used a one-line `export` gate that left
  `OSAURUS_TEST_ROOT` empty and wrote the live `~/.osaurus`. Three real agents
  were rewritten without their upstream-only settings; Renée restored them
  from the running upstream app. Record, gate fix and code guards:
  [`TEST_STORAGE_SAFETY.md`](TEST_STORAGE_SAFETY.md#2026-10-07-live-data-incident-unsafe-export-gate).

### Public release 1.0.59 (build 60) — 2026-10-07

Cut with `scripts/release/cut_intel_release.sh 1.0.59` from `9cc7dffc1`
(build 60, the appcast's 59 + 1; no Rosy candidates in between). Contents:

- The model picker (stages A–E).
- The rest of the Chat UX batch.
- The 2026-10-07 upstream audit: hang fixes, tab track, avatars, PDF
  reading, Router polling cuts, MCP robustness and connector catalog.
- Upstream announcements, labelled as upstream's.
- The plugin dispatch guard.

Verified after publishing: x86_64, `codesign --verify --deep --strict`
passes with the `Osaurus Intel Code Signing` identity, version 1.0.59 / 60,
`SUPublicEDKey` `bYYJJqFx…`, minimum macOS 13.0. The asset is
`Osaurus-Intel-1.0.59.zip` (74,216,981 bytes), matching the appcast
`length`, and the live feed (raw `intel-fork/docs/appcast.xml`) serves it.
The appcast commit is `1c313d959`. Rosy validation is pending: every
checklist section from "Per-chat file history" through "Upstream audit
2026-10-07" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`. The next release
needs a build number above 60.

### Upstream batch `66ea7ebc4..02604ca60` — 2026-10-08

Audit and port of 14 commits (upstream 0.25.20):
[`UPSTREAM_AUDIT_2026-10-08.md`](UPSTREAM_AUDIT_2026-10-08.md). Shipped:
code fences (#3034), login-shell PATH for stdio MCP servers plus upstream's
current stdio transport and spawn limiter (#3038), per-host "reasoning off"
and truncation-safe compaction (#3042), the image-paste notice and focused
paste monitor (#3040), and the `calculate` tool (#3039). Needs work: #3033
(`W-agent-loop-tools`), #3044 (`W-identity-mobile`), the channel
half of #3034 (`W-channels`). Also shipped the same day: `W-router-billing`
(see the 2026-10-07 audit). The next review starts after `02604ca60`.

### File tool parity (#2791 gap) — 2026-10-09

Intel's `file_read` and `file_search` were older hand ports; they are now
upstream's current `FileReadTool`, `FileSearchTool`, `FileTreeTool`,
`FolderToolError` and `FolderToolHelpers`, plus `ToolOutputCaps`,
`ShellSandboxProfile`, upstream's `ToolEnvelope.listing` / `search` and its
`binaryContent` error mapping, `DocumentParser` (adapter timeout) and
`RichDocumentAdapter` (`.rtfd` packages). What Intel gains:

- `file_read`: `tail_lines`, `max_chars` (up to 60,000 characters in one
  call), workbook previews (`sheet_name`, `max_rows`, `max_columns`),
  directory reads (`max_depth`), `format` / `source` on every read, upstream's
  gutter (`N|text`, was `     N| text`) and continuation hints.
- `file_search`: paging (`offset`, `total`, `next_offset`), files mode, the
  skipped-files note (`ContentSearchSkipTally`), search budgets.
- Upstream's `FileReadDocumentFormatsTests` and full `FileSearchDocumentsTests`
  replace Intel's partial copies (`IntelFileReadPDFPagesTests` removed).

**Intel differences:**

- `FolderToolHelpers.resolvePath` stays Intel's: every component is checked
  with `lstat`, so a dangling in-folder symlink pointing outside is refused.
  Upstream's `resolvingSymlinksInPath` check skips components that don't
  exist yet (`FolderToolsSymlinkContainmentTests`).
- Upstream's `/workspace` sandbox routes (`combinedFileRoute`, the sandbox
  read/list/search bridges, the VirtioFS share reader) are removed:
  `INC-containers`. Subagent spawn members removed (`W-subagents`).
- `ChatExecutionContext.toolResultImagesEnabled` exists but nothing sets it:
  Intel's chat sends tool results as text, so images are always read by OCR.
  `hostReadOnlyScope` / `allowHostSecretReads` exist with upstream's
  defaults, so the secret-file refusal stays inactive (it belongs to the
  sandbox mode).
- The continuation hint offers only tools this build registers (no
  `redact_file` yet) instead of upstream's per-request tool scope.
- Intel's own write / edit / shell / git tools keep `requireRoot` /
  `withOperationId` in an Intel extension. Git commits don't use the new
  Seatbelt confinement yet (`W-tools-misc`).
- `ToolEnvelope.fromError` maps `binaryContent` like upstream (no more
  "file_read only supports text").

**Flaky test crash seen once (2026-10-09):** a full run died with SIGSEGV in
`ChatSession.deinit` (releasing a `@Published` value) during
`IntelChatTabsTests.adjacentAndMoveStayInsideTheActiveAgent`. Five repeats of
the tab suites and two further full runs passed. Likely a teardown race in
test-created sessions; if it recurs, start from the crash report under
`~/Library/Logs/DiagnosticReports/swiftpm-testing-helper-*.ips`.

**`SettingsSearchTypingTests` crash (2026-12-25), solved:** runs died with signal 5
or 6 in `searchKeepsFocusWhileTypingFromTheFirstCharacter`, always when
`FileHistory`/`Knowledge` tests ran in the same process, with or without local
changes. All four crash reports (`~/Library/Logs/DiagnosticReports/swiftpm-testing-helper-*.ips`)
show `NSRemoteView.SPCompletionListServiceViewController`: typing starts macOS's
AutoFill list, and in a test process, which has no AppKit run loop, its XPC reply
reaches AppKit off the main thread ("already on an AppKit thread"). The test now
registers `NSAutoFillHeuristicsEnabled = false` (in memory; the similar `NSAutoFillHeuristicControllerEnabled` does nothing here). Do the same
in any new hosted test that types into a real text field. macOS does write a
report; it can appear a minute late.

### Identity existence memo (upstream #1523) — 2026-10-09

`MasterKey.existsCached()` / `OsaurusIdentity.existsCached()` (upstream
verbatim): an eventually-consistent memo of "does an identity exist", seeded
off the main thread at launch (`warmExistsCacheInBackground`), refreshed in
the background at most every 10 s, and updated in-process on install and
delete. Hot UI and Router reads use it: Credits, Search settings, the Cloud
browser, the search provider manager, the Router account service's balance
gate, web settings, auto-pay and web usage. Signing, identity setup and
recovery, storage keys, the server, agent keys and the usage / transactions /
checkout requests keep the real `exists()`, as upstream.

Found while doing it: Intel's `MasterKey` ignored the keychain-disable test
flag and `MasterKeyExistsGuardTests` rewrote the real identity slot on every
full run. See the 2026-10-09 keychain incident in
[`TEST_STORAGE_SAFETY.md`](TEST_STORAGE_SAFETY.md).

### Upstream batch `02604ca60..ec654e8c5` — 2026-10-09

Audit and port of 5 commits:
[`UPSTREAM_AUDIT_2026-10-09.md`](UPSTREAM_AUDIT_2026-10-09.md). Shipped:
OpenRouter's upstream reason and error codes in cloud error messages (#3055),
the App struct no longer observes `ThemeManager` (#3052, `ZoomMenuItems`),
off-main plugin secret checks so the Plugins tab no longer freezes on scroll
(#3057). Covered: the forced `tool_choice` downgrade (Intel always sends
`auto`). New backlog items: `W-app-menus` (upstream menus Intel's menu bar
lacks, home of #3052/#3054's remaining parts) and `W-plugin-reliability`
(upstream #2061 and later plugin-stack drift in files Intel compiles but never
refreshed). **Method gap found:** the 2026-09-29 sweep lists only files Intel
does not compile; a compiled file can still be months behind. When an audit
touches a compiled file, diff the whole file against upstream before calling
it current. The next review starts after `ec654e8c5`.

### App menu bar (`W-app-menus`) — 2026-10-10

`App/osaurus/osaurusApp.swift` is now upstream's (at `24f4c416a`), replacing
Intel's trimmed entry point. What Intel gains:

- **Entry point:** `OsaurusMain` ignores SIGPIPE, so a write to a closed
  socket or pipe (an HTTP client disconnecting mid-response, a plugin that
  exits with stdio open) fails with EPIPE instead of killing the app. Also
  `OSAURUS_SPAWN_CHECK=1` (prints `OSAURUS_SPAWN_OK` and exits; Intel has no
  `verify_launch.sh` yet, so nothing calls it).
- **File:** New Window with Agent; Voice Detection toggle (⇧⌘V,
  `VADToggleMenuItem`); Schedules, Watchers and Agents submenus.
- **View:** Toggle Sidebar, Next Agent, the Theme submenu (System / Light /
  Dark, installed themes, Manage Themes…) and zoom, all in the system View
  menu (`CommandGroup(after: .sidebar)`). Intel's separate
  `CommandMenu("View")` is gone. It probably showed up as a second "View"
  menu next to the system one.
- **Window:** Models, Tools, Server.
- **Help:** Osaurus Help (⌘?), Documentation, Keyboard Shortcuts, Chat
  Layout Tour, Acknowledgements… (new `AppDelegate.showAcknowledgements`).
- ⌘N defaults to "new chat in the current window" (upstream #2517), in the
  menu and in Settings › Chat. ⇧⌘N opens a new window.

**Theme model (upstream #1931, July):** built-in Dark and Light are
appearance modes, not pinned custom themes.
`ThemeManager.appearanceMode(forBuiltInTheme:)`,
`setAppearanceMode(_:clearActiveTheme:persist:)` (persists through the new
`ServerConfigurationStore.updateAppearanceMode`) and `startupSelection`
(a saved built-in Dark / Light becomes that mode at launch, so existing
choices carry over). The Themes page applies built-ins as modes, and Reset
to Default goes back to System. Upstream's `ThemeAppearanceModeTests` and
`updateAppearanceMode_preservesOtherServerSettings` pass. Not ported here:
#1776's deferred theme loading and #2115's system-accent following
(`W-ui-misc`).

**Intel differences (keep on re-sync):** the About panel names the Intel
build and its upstream base. Help leaves out upstream's Discord and "Report
an Issue…": they are upstream's support channels, and this fork's repository
has no issue tracker. An Intel "Report an Issue…" pointing at the fork is
queued last on the backlog (`W-report-issue`, Renée 2026-10-10). `Acknowledgements.json` is regenerated from Intel's
own dependencies with upstream's script (30 packages; 19 Intel doesn't ship
are gone).

**i18n:** the App target's `L()` keys aren't scanned by
`merge-upstream-keys.py` (it only reads `Packages/OsaurusCore`). All 33 menu
keys were checked by hand: 30 were already translated, and "Zoom In" / "Zoom
Out" / "Actual Size" (untranslated upstream too) got de / zh-Hans.

### Plugin secrets and load checks (`W-plugin-reliability` stage 1) — 2026-10-10

Intel's plugin host is M9's slim `IntelPluginExecution` (x86_64 dylibs),
not upstream's `ExternalPlugin` / `PluginHostAPI`, which are compiled out.
Its config and key handling now follows upstream:

- **Storage:** plugin config values live in `ToolSecretsKeychain`, per
  agent. Until now they sat in a plaintext, agent-less JSON file
  (`Tools/.intel-plugin-config.json`). `IntelPluginConfigMigration` moves
  them into the Default agent's namespace at plugin load, and deletes the
  file only after every value reads back.
- **Resolution (upstream #2061):** `resolvedSecret` / `hasResolvedSecret`
  (calling agent, then the Default agent's globals). Required-key checks
  use them, with the #3057 memo.
- **Host callbacks:** `config_get/set/delete` act on the calling chat's
  agent. Without one they refuse (no Default-agent fallback), warn once,
  and cap values at 1 MiB.
- **Tool calls:** `_secrets` (not for the Default agent or anonymous calls)
  and `_context.working_directory`, as in upstream's `ExternalTool`.
- **UI:** upstream's `ToolSecretsSheet`, verbatim, replaces an "Apple
  Silicon only" stub. Intel's Plugin Settings sheet now writes the same
  Default-agent Keychain namespace, so both sheets and the "missing keys"
  badge agree.
- **Load checks (upstream #2061):** missing ABI functions are refused
  before `init`. The manifest's `plugin_id` must match the install folder
  (all five Intel registry plugins do), and tool ids must be non-empty and
  unique.
- **Agent delete** sweeps the agent's plugin keys (upstream). Intel serves
  no plugin routes, so there is no webhook teardown to run first.

Tests: `IntelPluginSecretsTests` (in-memory secret store; never the
Keychain). Stage 2, `W-keychain-layer` and `W-gated-sweep` are on the
backlog.

**Found while doing it:**

- **Intel's data root is `~/.osaurus`.** The `~/.osaurus-intel` split was
  dropped by the 2026-06-08 sync `109d1e3e0`. See the correction in
  `TEST_STORAGE_SAFETY.md`.
- **86 wholly `#if !OSAURUS_INTEL` files and 48 `AppleSiliconOnlyTab`
  placeholders** were never classified (`W-gated-sweep`).

### Gated files sweep (`W-gated-sweep`) — 2026-10-10

The 2026-09-29 sweep (`classify_gap.py`) only lists upstream files Intel
doesn't compile. It cannot see three things, now covered by
`scripts/upstream/classify_gated.py` (shared table:
`scripts/upstream/gap_features.py`):

- compiled files that are wholly `#if !OSAURUS_INTEL`;
- files that render `AppleSiliconOnlyTab` placeholders;
- upstream App-target files (`App/osaurus/…`) Intel lacks.

87 entries, all assigned:

| Group | Count |
|---|---|
| Intel's own replacement | 13 |
| Apple Silicon only (MLX, containers) | 25 |
| Needs work (existing or new backlog items) | 30 |
| Deleted upstream in redesigns; Intel leftovers | 18 |
| Dev tooling | 1 |

**Wrong placeholders fixed, with upstream's files:**

- **Agent reorder sheet:** Intel's `AgentManager` already had `reorder`.
- **`MarkdownImageView`:** images in Markdown, as rendered in plugin
  READMEs. Its `ImageFullScreenView` replaces an empty Intel stub, so
  clicking an attached image in chat opened a blank sheet until now.
  `presentationSizing` is guarded for macOS 13.
- **`GlobalProxySettings.sharedSession()`:** upstream's leak-free one-shot
  session. So far only image loading uses it on Intel.
- **Tests:** upstream's `MarkdownRemoteImageGlobalProxyTests`.
- **Ventura adaptations** (caught by `IntelVenturaControlGuardTests`): the
  reorder sheet's Done button uses `ThemedBorderedButtonStyle`, and the image
  error icon is `exclamationmark.triangle` (`photo.badge.exclamationmark` is
  macOS 14+).

**New gaps:**

- `W-app-intents`: Shortcuts and Siri, removed in sync row 41 and never
  tracked.
- Inline `shell_run` terminal (`W-chat-ux`).
- Theme sharing and import by id (`W-ui-misc`).
- Next Run panel (`W-agent-detail-redesign`).
- Default-agent addendum (`W-declarative-config`).

The gap script also caught three new upstream files: channel activity
logging, SSD model residency and picker previews.

### Shortcuts and Siri (`W-app-intents`) — 2026-10-10

Upstream's App Intents are back: "Ask Osaurus" (asks the new-chat agent and
returns its reply), "Run Osaurus Agent" (starts a custom agent in the
background) and the two automatic App Shortcuts. `App/osaurus/AppIntents/`
is upstream's except `AgentEntity`, which reads `AgentManager` because
`AgentStore` isn't compiled. The built app's `Metadata.appintents` lists
both intents and both shortcuts. They were dropped in sync row 41 (no
`OSAURUS_INTEL` define in the App target) and never tracked.

**Intel difference:** upstream's `OsaurusLocalClient` is an HTTP client of
`/agents/{id}/run` and `/agents/{id}/dispatch`. Intel's server has neither
route (`W-server-api`), so Intel's client (the `#else` body) hands the same
request to `TaskDispatcher` in process. That is the path HTTP dispatch and
plugin `dispatch` use.

- "Run Agent" behaves like upstream: custom agents only, a toast when done.
- "Ask Osaurus" runs the agent's full tool loop headlessly and returns the
  last assistant message. It may target the built-in Default agent through
  `DispatchRequest.allowsBuiltInAgent`, which mirrors upstream's relaxed
  guard for loopback `/run` callers and is set by nothing else.
- Unlike upstream's connection-bound `/run`, the ask is saved as a chat
  (source "HTTP").

Tests: `IntelAppIntentsClientTests` (only the checks before dispatch; no
real run).

### Upstream batch `ec654e8c5..24f4c416a` — 2026-10-10

Audit of 2 commits: [`UPSTREAM_AUDIT_2026-10-10.md`](UPSTREAM_AUDIT_2026-10-10.md).
Shipped #3056: `shell_run` gets the login-shell PATH. #3059 (Qwen-Image-2.1
Turbo) is MLX-only. The next review starts after `24f4c416a`.

### Inline `shell_run` terminal (`W-chat-ux`) — 2026-10-10

Tool cards for `shell_run` now show upstream's inline terminal: live output
while the command runs (from `LiveExecRegistry`, which Intel's `shell_run`
already fed), then the finished stdout / stderr, command and exit code in
the same terminal chrome. `TerminalDisplayView` and `TerminalSnapshot` are
upstream's verbatim. The `#if !OSAURUS_INTEL` gates around the terminal in
`NativeToolCallGroupView` are gone, and upstream's
`TerminalDisplayViewTests` run again. Upstream's subagent activity feed in
the same card (`SubagentFeedRegistry`) stays out (`W-subagents`).

### Tool execution boundary (`W-agent-loop-tools`) — 2026-10-10

Intel's `ToolRegistry.execute` (in `IntelStubConformers`) ran a tool and
returned whatever came back: no argument checks, no timeout, no output cap.
It now goes through upstream's boundary, copied verbatim into
`Tools/IntelToolRegistryBoundary.swift` (upstream's `ToolRegistry.swift` is
excluded on Intel; keep the two in step):

1. **Preflight.** The tool's `normalizeArgumentsBeforeValidation`, then
   `SchemaValidator` coercion and validation. `SchemaValidator.swift` is no
   longer excluded and is upstream's current version. Invalid arguments
   return an `invalid_args` envelope with the tool's `argumentHint`.
   `preservedEmptyStringArguments` keeps `file_edit`'s `new_string: ""` (the
   #3048 trap). The cloud engine asks `preflightRejection` before the
   approval card, so a call that cannot run is never put in front of you
   (upstream validates before its permission gate). Difference: the card
   shows the original arguments, not the coerced ones.
2. **Timeout.** Each body races a 120 s wall clock (`runToolBody`, GCD
   timer, 5 s grace for late writes inside the file-history capture).
   Tools with `bypassRegistryTimeout` (`shell_run`, the orchestrator tool)
   run untimed. A timeout returns a retryable `timeout` envelope.
3. **Normalization.** Lossless `ToolOutputCompressor` (JSON whitespace,
   trailing spaces). Plain text is wrapped in a success envelope. The
   universal 100,000-byte cap truncates head and tail with a recovery hint.
   **Intel had no cap at all before**, so one huge shell or MCP result went
   to the model whole.

Also from upstream: `OsaurusTool.swift` (protocol hooks: `parameterOrder`,
`preservedEmptyStringArguments`, `argumentHint`,
`normalizeArgumentsBeforeValidation`), and `ToolWirePropertyOrder`, which
the registry records and the cloud engine applies to the encoded body
before Router signing. `file_edit` sends `old_string` before `new_string`
to constrained decoders (xAI, JSON-schema grammars). `file_write` and
`file_edit` got upstream's orders, and `file_edit` its operation-key hints.
Intel's order omits `edits` (no batch edits yet, `W-doc-editing`).
`ToolEnvelope.swift` is upstream's: missing files and folders are
`not_found` with recovery hints, and MCP errors map to `timeout` /
`unavailable` / `execution_error`. Its sandbox mapping is gated
(`INC-containers`).

Tests: upstream's `SchemaCoercionTests`, the three `SchemaValidator*` suites,
`PreflightTestHelper`, `ToolRegistryTimeoutTests`, `ToolOutputCompressorTests`,
`ToolResultNormalizationTests` (minus three sandbox-error cases),
`ToolWirePropertyOrderTests` (Intel's `file_edit` order) and
`ToolEnvelopeTests`.

### Run progress chip (`W-agent-loop-tools`) — 2026-10-10

While a reply runs, upstream's `RunProgressMonitor` watches for progress
and the composer shows "Still working — waiting on the model or a tool…"
after 30 s of silence. After 120 s it shows "No response for a while — this
run may be stuck." with a Stop button. A burst of streamed text clears it.
`RunProgressEvaluator` (and its upstream tests) and `RunProgressMonitor` are
upstream's, with Intel differences:

- **Sources:** text deltas count as stream progress, and tool hints (call
  start / finish) and live `shell_run` output as discrete progress. Subagent
  feeds, local model load / prefill / warmup and the container sandbox
  don't exist on Intel, so `RunProgressLoadingPhase.current` is always
  `.none`.
- **Log:** a stall goes to the log, not a crash-report breadcrumb.
- **Placement:** the chip overlays the bottom of the thread instead of
  sitting in the composer stack, because Intel gives the thread an explicit
  Ventura height that an extra row would push.

### Images reach cloud models — 2026-10-10

**Found while porting tool-result images:** Intel never sent an image to
any cloud model. Intel's `ChatMessage` (in `Networking/HTTPHandler.swift`)
was text-only, and its image initializers in `IntelDataConformers` threw the
image data away. So a picture attached in chat, pasted or dropped, reached
no model. The local server couldn't decode an OpenAI vision request either
(array `content`).

Now, as upstream:

- `ChatMessage` carries `contentParts` (upstream's `MessageContentPart`,
  verbatim, in `Models/API/IntelMessageContent.swift`). It decodes string
  or parts content, and encodes parts when they hold media.
- The image initializers keep images as `data:` URLs. Intel sniffs the
  type; upstream always says `image/png`.
- The cloud engine sends OpenAI parts arrays.
- The Codex translator sends `input_text` / `input_image`.

**Text-only models (Intel safeguard).** Upstream treats every cloud model
as image-capable, and for the Router only, remembers a model that rejected
images (#2559). Intel applies that memory to every provider
(`IntelImageInputFallback`). Existing DeepSeek chats may already contain
image attachments that were never sent, so without it they would start
failing. When a provider's 400 says it refused image content (upstream's
"user message content must be a string", DeepSeek's "unknown variant
`image_url`", or "image … not supported"):

- the engine remembers that provider + model for the session;
- it replaces each image with "[image not sent: this model does not accept
  images]" and retries the round once;
- later requests to that model are flattened before sending.

Upstream's friendlier rejection message is in `extractAPIErrorMessage`.

**Still broken (`W-provider-wire-formats`, new):** the Anthropic, Google
Gemini and OpenAI presets use native API types the engine cannot speak.

### Native provider formats (`W-provider-wire-formats`) — 2026-10-10

**Found:** Intel's cloud engine sent a chat-completions body to every
provider. The OpenAI (`.openResponses` → `/v1/responses`), Anthropic
(`/v1/messages`) and Google (`/v1beta/models`) presets listed their models,
but every chat with them failed: their native APIs reject that body.
Upstream builds each format in `RemoteProviderService`, which Intel excludes.

Intel now translates at the edges, so the engine's one tool loop (approvals,
preflight, timeouts, billing, Insights) serves every provider:

- **OpenAI (API key).** `endpoint.usesResponsesWire` covers Codex and
  `.openResponses`. Both use `IntelCodexResponsesAdapter` and its SSE
  decoder. ChatGPT headers and Responses-Lite stay Codex-only.
- **Anthropic.** `IntelAnthropicMessagesAdapter` (request, following
  upstream `toAnthropicRequest`) and `IntelAnthropicSSETranslator` (events →
  OpenAI chunk lines).
  - Request: `system`; tool results batched into one user message;
    `tool_use` / `tool_result`, with an empty result as "(no output)";
    base64 / URL image blocks; `max_tokens` 4096; no sampler knobs for the
    Claude generations that reject them; top-level `cache_control` (1 h
    after a human turn, 5 m after a tool result); `eager_input_streaming`.
  - Stream: thinking → `reasoning_content`; usage counts cached tokens.
- **Gemini.** `IntelGeminiAdapter` and `IntelGeminiSSETranslator`, at
  `models/<model>:streamGenerateContent?alt=sse` (a `models/` prefix is
  stripped).
  - Request: `systemInstruction`; `inlineData` images; `functionCall`
    parts carrying the call's `thoughtSignature`; batched
    `functionResponse` parts; upstream's schema clean-up; `toolConfig`.
  - Signatures: the engine keeps the signature on the echoed assistant
    tool call (`gemini_thought_signature` on Intel's wire dicts), so Gemini
    gets it back within the run.
  - Stream: thought parts are skipped (as upstream); a `SAFETY` finish
    fails.
  - **Intel difference:** `functionResponse.name` is the function's name.
    Upstream sends the `tool_call_id` (a random `gemini-…` id) there, which
    looks like an upstream bug.
- **One-shots** (titles, memory, compaction) on these wires collect the
  stream, as Codex already did.
- **Insights** records the raw provider bytes; the engine parses the
  translated lines.

Tests: `IntelAnthropicMessagesAdapterTests`, `IntelGeminiAdapterTests`, and
`IntelCodexEngineTests` end to end through `ChatEngine` with an HTTP
fixture (OpenAI Responses, Anthropic stream / one-shot / error event,
Gemini). None of it has met the real APIs yet; that's Rosy's checklist.

### Tool-result images (`W-agent-loop-tools`) — 2026-10-10

With a vision model, `file_read` on a picture (and MCP image content) now
reaches the model as an image, not only as text. `ChatView` sets
`toolResultImagesEnabled` from `selectedModelSupportsImages` around the
engine call (upstream), so `file_read` stages the image.
`ToolResultMediaBridge` is upstream's verbatim. Intel's engine keeps its
running conversation as wire dicts, so `IntelToolImageWire` applies
upstream's rules there:

- The tool message carries `[envelope text, image_url…]`.
- Only the two newest tool images stay live; older ones collapse with
  upstream's note.
- For wires with a text-only tool role (OpenAI-compatible, Gemini), the
  images are hoisted into one user message after the run of tool results,
  with upstream's intro. Anthropic keeps them in `tool_result`.
- The Responses path (Codex, OpenAI) appends a user item with
  `input_image` parts after the round's outputs.

**Intel differences:** the images last for the run. Upstream also turns
them into turn attachments, so later turns replay them and the tool card
shows the picture. Intel's turns keep the text envelope only. Upstream's
`FileReadImageAndFormatContractTests` runs, minus three cases that need
upstream-only chat machinery.

### Schedule run history (`W-self-scheduling`) — 2026-10-10

Upstream #1583 (June, "Add schedule automation history") never reached
Intel. Now:

- `ScheduleRunHistory` and `ScheduleHistoryService` are upstream's.
- `Schedule.runHistory`, recorded by `ScheduleStore.save` from trigger and
  finish transitions (upstream's store, verbatim).
- The Schedules screen is upstream's current file: run summaries on each
  card, a history sheet (recent runs, metrics, errors) and Markdown export.

Upstream's screen is built on dispatch targets, so `Schedule` also gained
upstream's `target: AgentDispatchTarget?` (`agentId` is now a computed
local view). It encodes the legacy `agentId` too, so older builds still
read it. `AgentDispatchTarget.swift`, `WorkspaceAgentPickerOption.swift`
and `FittedSheetFrame.swift` are upstream's.

**Intel differences:**

- The workspace roster is a stub that is always empty
  (`IntelWorkspaceRosterStub.swift`: `WorkspaceRosterStore`,
  `OsaurusRouterWorkspacePerson.shortWallet`, and a
  `RemoteAgentManager.remoteAgent(forAddress:workspaceId:)` stub). Only
  local agents can be picked until `W-workspaces-sharing`.
- The screen's 19 two-argument `onChange` calls use the macOS 13
  single-value form.
- Watchers did not get `target` (upstream did).

Tests: upstream's `ScheduleHistoryServiceTests`,
`ScheduleRunHistoryStoreTests` and `AgentDispatchTargetTests` (minus the
watcher and channel-route cases).

### Document services and adapters (`W-doc-editing`) — 2026-10-10

Intel's document layer was frozen at upstream's May versions. Now
upstream's current files:

- **Taken whole (no Intel commits):** `PPTXAdapter` (slide tables #1307,
  hidden slides, run metadata), `CSVAdapter`, `PresentationDocument`
  (`PresentationTable`, `isHidden`).
- **New:** `CSVTableWorkflowService`, `BusinessDocumentStudioService`.
  Upstream has no caller for these yet; they are its library for attachment
  and plugin surfaces.
- **Ungated:** `PDFPPTXWorkflowService`. Its only Intel change was the
  `#if !OSAURUS_INTEL`.
- **Three-way merged:** `XLSXEmitter`, from its last common upstream base
  (`fafb6a84f`). Intel's agent-database `packageBytes(for:)` already exists
  upstream in identical form, so one copy remains.

`BusinessDocumentSummary` stays Intel's: upstream differs only by a symbol
that draws blank on Ventura.

**Lesson:** a three-way merge needs a real base. Before taking a drifted
file, find its last upstream ancestor (`git log HEAD -- <file>`, first
commit that `git merge-base --is-ancestor`s into upstream). With no base,
`git merge-file` silently undid the Ventura fix above.

Tests: upstream's `BusinessDocumentStudioServiceTests`,
`CSVTableWorkflowServiceTests`, current `CSVAdapterTests` and
`PPTXAdapterTests`; `PDFPPTXWorkflowServiceTests` re-enabled.

### `file_edit` / `file_write` at upstream (`W-doc-editing`) — 2026-10-10

Intel's two write tools were hand ports from late September (465 / 227
lines). They are now upstream's current structs (917 / 499).

- **`file_edit`:** atomic `edits` batches (all or nothing). Upstream's
  shape repair (`normalizeArgumentsBeforeValidation`): string-encoded
  arrays, a shared `path` hoisted from entries, document ops moved from
  `edits` to `operations`. Its wire order now includes `edits`.
- **`file_write`:** writes documents through `file_edit` operation
  payloads. Upstream's mutation results add `content_sha256`,
  `content_write_complete`, a truncation note and "verification: not_run"
  for runnable files (`annotateMutationResult`).

Supporting changes:

- **`WorkspaceWriteSafety`:** three-way merged from upstream's original
  #1366 (`5145c37aa`). Intel's copy was a cherry-pick with a different hash,
  so no common commit existed. Intel keeps its own
  `WorkspaceFileFormatPolicy.swift` (upstream defines it inline) and the
  `overwritesExistingFile = true` default. Two duplicate helpers were
  removed.
- **`AgentTaskState.swift`:** upstream's, added for `canonicalPath` /
  `sharedEntryPath`. The harness itself isn't wired yet (`W-agent-loop-tools`
  reopened).
- **Removed (`INC-containers`):** the `/workspace` sandbox routes and
  share-document helpers.

**Visible differences:** result text is upstream's. `file_edit` says
"Updated notes.txt (…)" instead of Intel's "Edited …". Upstream counts the
line after a trailing newline ("one\ntwo\n" = 3 lines).

Tests: upstream's `FileEditBatchTests`, `FileWriteDocumentFormatsTests`,
current `DocumentEditTests` and `ToolWirePropertyOrderTests`.
`pdfFillFormResolvesNamesSetsRadiosAndSurvivesReopen` runs its radio /
`/NeedAppearances` checks as a known issue: PDFKit on the x86_64 test runner
doesn't keep them across save and reopen, while `PDFEditor` is upstream's
verbatim and warns when the flag is missing. Rosy checks it on real Intel
hardware.

### Loop harness (`W-agent-loop-tools`) — 2026-10-10

Intel's engine now drives upstream's `AgentTaskState` (upstream's file,
verbatim) the way upstream's `AgentToolLoop` does, on both the
chat-completions and the Responses tool paths:

- **Before a call:** `guardedResult` (refuse a known-bad repeat), then
  `heldResult` (replay an identical earlier read or search instead of
  running it). A replay skips approval and execution, and stages upstream's
  dedupe notice or the state's escalation.
- **After a call:** `record(name:argsJSON:result:)`. Writes and shell runs
  invalidate held reads.
- **After a round:** `nextStepBias()` stages the bias first (invalid
  arguments, listing nudges, not-found steering).

Notices are transient: they ride on the next request only and are never
stored in the conversation.

**Intel difference:** notices are appended to the trailing tool result's
text (Responses: a user input item). Upstream adds a second tool message
with the same `tool_call_id`, which strict OpenAI-compatible hosts such as
DeepSeek can reject.

**Correction to the earlier entry:** grounded claim checks are not all
eval tooling. Upstream's loop runs `GroundedFileSideEffectCheck`,
`GroundedKnowledgeClaimCheck` and `GroundedConfigClaimCheck` at runtime;
they are next. Only `CapabilityClaimsEvaluator` (#3033) is eval-only.

Tests: upstream's `AgentTaskStateTests` (80 cases; three web-search cases
dropped, as Intel lacks `SearchAndExtractTool.extractionEnvelope`) and
`IntelLoopHarnessTests`. Upstream's `HarnessStabilityFixesTests` waits on
`shell_run`'s idle timeout.

### Grounded-claim checks (`W-agent-loop-tools`) — 2026-10-10

Upstream's three runtime checks, taken verbatim
(`GroundedFileSideEffectCheck`, `GroundedKnowledgeClaimCheck`,
`GroundedConfigClaimCheck`), now run in Intel's engine. The run state and
upstream's bounds live in `Services/Chat/IntelGroundedClaimGuard.swift`.

- **Tool-calling turn:** narration that claims a file write which no
  successful file-writing tool made gets upstream's advisory notice on the
  next request. At most 2 per run; the run never stops.
- **Final answer:** an answer that claims a file write, knowledge-collection
  contents after only failed knowledge reads, or (when `osaurus_config` is
  offered) a config change or a fabricated tool envelope is regenerated once
  with the factual notice. At most 2 per run.
  - The ungrounded answer stays visible.
  - The engine yields `StreamingGroundedRetryHint`. `ChatView` marks the
    turn `modelContextExcluded` and opens a fresh assistant turn, which is
    upstream's `prepareGroundedClaimRetry`.
  - `modelContextExcluded` is persisted in the turn JSON (key written only
    when true). `buildMessages` skips such turns, as upstream's
    `modelVisibleAssistantMessage` does.
- **Scope:** only surfaces that bind
  `ChatExecutionContext.interactiveChatRun` run the checks; chat
  binds it around both `engine.streamChat` calls. Other callers (the HTTP
  API, schedules) are unaffected, as upstream leaves their hooks nil.
- **Intel differences:**
  - Upstream gets the visible text through hooks; Intel reads the round's
    streamed text inside the engine.
  - `osaurus_config` is not on Intel yet (`W-declarative-config`), so the
    config check is dormant.
- **Fixed in passing:** the image-fallback retry used to drop the round's
  harness notices. It now restores them.

Tests: upstream's predicate tests (their `AgentToolLoop` driver sections
are cut, with a note) and `IntelGroundedClaimGuardTests`. The latter covers
upstream's driver scenarios against the guard, plus engine runs against an
in-process fixture: an ungrounded final is regenerated with the notice and
without the answer, and surfaces that don't opt in are unaffected.

### `shell_run` at upstream, history trim (`W-agent-loop-tools` complete) — 2026-10-10

**`shell_run` at upstream.** `ShellRunTool` and `ShellRunOutputCollector`
are upstream's, minus two VM-only pieces (`INC-containers`): the
`sandbox_exec` bridge and `background` jobs. Changes on Intel:

- **Seatbelt confinement.** Writes outside the selected folder and the temp
  folders are denied by the kernel, for every child process. If
  `sandbox-exec` is missing, the call fails closed.
  - `git_commit` is confined the same way.
  - Intel keeps `git add --`.
- **Timeout.** `timeout` is clamped to 1–3600 s; 0 or a negative value means
  none. `ChatExecutionContext.defaultShellIdleTimeout` exists for headless
  drivers (none on Intel).
- **Idle kill is reported:** `killed_by: idle_timeout` plus a warning.
- **Results** carry `working_directory`.
- **Output** keeps head + tail: 10k characters, 40% head.
- **Diagnostics.** Upstream's warnings now run: empty piped output, SIGPIPE,
  inline-code / heredoc / quote / install-failure hints, and a leading
  `cd` out of the folder. They are copied verbatim into
  `Tools/IntelShellDiagnostics.swift`, because `BuiltinSandboxTools` is VM
  code. Intel's old `diagnosticWarnings` stub returned nothing.

**History trim.** Intel never trimmed history; long chats grew until the
provider refused them. Chat runs now get upstream's per-round trim:

- **What it does.** Once the conversation exceeds the history budget, old
  tool results become one-line `[Compressed: …]` summaries. If it is still
  over, the oldest middle messages are dropped in whole assistant+tool
  units.
- **What is protected:** the system prompt, the first message and the
  recent pairs. Decisions are sticky within a run (`CompactionWatermark`).
- **The budget:**
  - window × 0.85, minus the system prompt, the tool schema and the
    response reservation;
  - the window comes from the model catalog, else Settings' Context
    Length, else upstream's 128k fallback.
- **Near-limit notice.** At 90% of the budget with a tool result last,
  upstream's once-per-run "Context is nearly full" notice rides along.
- **Files:**
  - `IntelContextBudgetManager.swift` is upstream's manager verbatim. It
    replaces Intel's static-only class; its two Intel-only estimators
    remain as an extension.
  - `CompactionWatermark.swift` is verbatim.
  - `IntelWireHistoryTrim.swift` applies the trim to the engine's wire
    dictionaries by replaying the watermark's decisions, as upstream's
    `render()` does, so image parts and Gemini signatures survive on kept
    messages.
- **Intel differences:**
  - Only chat runs are trimmed. `interactiveChatRun`, renamed from
    `groundedClaimChecksEnabled`, also gates the grounded checks; the HTTP
    API and schedules are unchanged.
  - The watermark lives per run, not per chat session.
  - On the Responses wire (Codex, OpenAI Responses), only the history part
    is trimmed; in-run replay items are not. Those models have 400k
    windows.
  - Remote models without a catalog entry use the Context Length setting
    or 128k. Upstream reads provider metadata from its picker cache.

Tests:

- upstream's `HarnessStabilityFixesTests` (now complete),
  `ShellSandboxProfileTests` and `CompactionWatermarkTests`;
- `IntelWireHistoryTrimTests`. It checks that the adapter renders what
  upstream's `ChatMessage` trim renders at three window sizes, that no
  tool result is orphaned, that provider fields are kept and that
  decisions are sticky.

Upstream's Seatbelt end-to-end test tries to write a uniquely named dotfile
in the home folder and expects the write to be denied. The file is removed
in a `defer` either way. That is the only test write outside the temporary
root, and no file is left behind.

### Web search at upstream (`W-web-search-sync`) — 2026-10-10

Intel's search stack was upstream's #1944 snapshot (2026-07-08) plus Intel's
Premium gate (`67b518e48`). Each drifted file was three-way merged against
the upstream revision Intel had imported (`801394afc` or `70346b6f4`; find
the base by diffing Intel's file against each upstream revision).

**Now upstream's verbatim:**

- `SearchReadability`: HTTP 4xx other than 408/425/429 is `blocked`, not a
  retryable `fetch_failed`; CSV/TSV/JSON responses are kept raw.
- `SearchProviderCatalog`: current Tavily, Kagi and You.com APIs (#1978);
  localized strings.
- `SearchStructuredDataStore`: new, in memory only.
- `SearchView`: the Premium strip with a Credits link.
- Upstream's search tests.

**Upstream with Intel edits:**

- `WebSearchTools`:
  - immutable `web_search` schema;
  - `search_and_extract` takes `url` / `urls` (up to 5);
  - `extractionEnvelope` (all-failed extraction is an honest tool failure);
  - structured-data URLs stay local;
  - no-results is `not_found`. Intel's `execution_error` there predated
    upstream's `ToolEnvelope`, which the harness's not-found steering
    reads.
- `SearchProviderManager`: custom definitions classified as `custom`, plus
  the keychain and hang fixes.

**Intel edits to keep on re-sync:**

- **Premium stays consent-only.** `hostedSearchEnabled ?? false`, and
  upstream's `resolveHostedSearchDefaultIfNeeded` (which turns Premium on
  for free-only setups) is left out. `SearchProviderConfiguration` stays
  Intel's ("absent means off").
- **Private targets stay local.** Direct URLs that fail
  `SearchHTML.resolvedUnsafeExtractionURLReason` are never sent to the
  hosted extractor, and replayed hosted responses are ignored.
- **Ventura.** `SearchView`'s Credits button uses `ThemedBorderedButtonStyle`.
- **Intel's tests.** Intel's Premium-gate tests moved to
  `IntelPremiumSearchGateTests`. In `WebSearchToolTests`, the
  registry/composer cases stay Intel's: `ToolRegistry.swift`,
  `SystemPromptComposer.swift` and `toTokenizerToolSpec` are excluded on
  Intel.

**Also:** the three `webSearchLoop_*` cases in `AgentTaskStateTests` are
back (the file is upstream's verbatim). The i18n missing-key count drops
from 154 to 125, because upstream's keys for these files were merged.
`CreditsView` drift is a separate item (`W-credits-ui-sync`).

### Credits at upstream (`W-credits-ui-sync`) — 2026-10-10

Intel's Credits page was upstream's June version plus hand-ported gates
(C1–C3). It and the Router services are now upstream's, file by file.

**Upstream verbatim:**

- **Services:** `OsaurusRouterAuthSigner`, `RouterBillingLedger`,
  `RedeemCodeService`, `RouterAccountUsageCenter`, `OsaurusRouterSearchBackend`.
- **Views:** `CreditsRedeemCodeCard` (themed button), `RedeemRetryCountdownHint`,
  `Views/Router/RouterAccountUsageCenterView` (single-value `onChange`, themed
  buttons) and its view model.
- **New files:** `WelcomeCreditDeviceID`, `RouterCreditAcquisitionCoordinator`,
  `LocalCreditsBalance`, `WalletActivityProjector`, `OsaurusRouterIDTypes`,
  `OsaurusRouterWorkspaceTypes`.
- **Removed:** Intel's own `Views/Credits/RouterAccountUsageCenterView` and
  `OsaurusRouterRedeemTests`; upstream's view and `RedeemCodeServiceTests`
  replace them.

**Upstream with Intel edits (keep on re-sync):**

- `OsaurusRouterAPIClient`:
  - the idempotency key is sent as a header on `/v1/search` and
    `/v1/contents`;
  - no Osaurus ID session store yet;
  - workspace sync, attestation and cloud media sit under
    `#if !OSAURUS_INTEL`.
- `OsaurusRouterTypes`: upstream's file plus an Intel extension at the end:
  - an injectable Router switch for tests;
  - `parseMicroUSD` with the 2^63 fix;
  - the `OsaurusRouterModel` picker helpers.
- `OsaurusRouterAccountService`:
  - only `paid` web charges lower the balance;
  - no synthesized settings with auto-pay on.
- `CreditsTopUpSheet`: `<`, not `<=`. `Double(Int.max)` is 2^63, which traps
  in `Int(_:)`.
- `CreditsView`:
  - single-value `onChange`, themed buttons and the `stethoscope` symbol;
  - a click-only `CreditsWelcomeClaimCard`;
  - `localAPISpendFooter` restored 2026-10-30 (`W-server-api` stage 5b: the
    local API reaches the Router since stage 2, and the engine's spend gate
    reads this opt-in);
  - chats open through `ChatSessionsManager` + `openSessionAsTab`.
- `WelcomeCreditService`: `observesNotifications` defaults to false.
- `AnnouncementsService` keeps Intel's labelled feed.
- `StorageKeyManager.isStorageReadyForWrites` is `hasCachedKey` (Intel is
  always encrypted).
- Stubs:
  - `FeatureTelemetry`: no-op (`W-diagnostics-telemetry`);
  - `WorkspacesService.noteWorkspaceBilled`;
  - `WorkspacesDeepLinkRouter.normalized`.
- The Settings search titles "Wallet" and "Web search" follow upstream's
  cards.

**Found in passing:** upstream's top-up amount guard (`<=
Double(Int.max)`) admits exactly 2^63 micro-USD and then crashes on
`Int(_:)`. Intel's own `parseMicroUSD` had the same bug. Both now use `<`,
and a test pins the 2^63 case.

Tests:

- **Upstream's:** Router, credits, ledger and billing-database tests, the
  welcome / coordinator / redeem services, and the activity and wallet
  projectors.
- **Kept as Intel's:** `AnnouncementsServiceTests` (Intel sends no app
  version) and `RouterCacheTelemetryDecodingTests` (it uses excluded engine
  types). Intel's cached-input check now reads upstream's `creditsSummary`.
- **Cut:** `LocalCreditsBalanceTests` drops its two key-scoping cases
  (`W-server-api`).

i18n: upstream keys merged, plus hand translations for the welcome card. The
missing-key count is 115.

### Retained run tabs (`W-chat-tabs` complete) — 2026-10-11

Finished scheduled, watcher and API runs now stay as tabs until the user
closes them, across relaunch, as upstream's retained Activity tabs do.

- **Manager.** `RetainedActivityTabRecord`, `restoreRetainedTabs`,
  `persistRetainedTabs` and `dehydrateTerminalTask` are upstream's, built
  into Intel's `BackgroundTaskManager`. Intel's status enum maps onto the
  record's completed / failed / cancelled. Records persist at every terminal
  transition, so quitting inside the 15 s still keeps the tab.
- **Window.** `attachRetainedTab` adds the run as a hibernated tab; window
  open and `revealTask` both use it. The remembered-tabs snapshot already
  skipped registry-owned runs, so nothing is restored twice.
- **Fix.** Completed runs now get upstream's 15 s release. Before, only
  cancelled runs did, and a finished run held its live session until its
  tab closed.
- **Test isolation.** Test processes never persist (`OsaurusPaths.isTestProcess`).
  Tests use `makeForTestingRetaining(defaults:)` with a throwaway suite.
- **Not ported:** `contextPreview`, quick-reply rehydration and the
  inbound-run flag (`W-channels`, `W-workspaces-sharing`).

Upstream's manager has moved much further: the status reshape, admission
queue and power assertion are now `W-background-runs-sync`. The Help menu
was already upstream's (`W-app-menus`).

Tests: `IntelRetainedRunTabsTests` covers:

- restore across a manager relaunch;
- running and headless runs are never retained;
- a hibernated tab comes back and closing it dismisses the run;
- the remembered-tabs record skips it.

### Approval card at upstream (`W-tool-catalog-ui` complete) — 2026-10-11

`ToolPermissionPromptService`, `ToolPermissionView` and `ToolExecutionSurface`
are upstream's (Intel's card was nine upstream commits behind). What changes:

- **One queue.** Concurrent prompts are entries in one queue, presented one
  at a time with a "more waiting" count (#2720). Before, a second prompt
  could overwrite the first panel and leave dead buttons.
- **Readable card.** It sizes to its content and scrolls long descriptions
  (#2241, #2244, #2575).
- **Allow for This Task** (run lease): grants the tool until the next user
  message. Never offered for per-call tools.
- **Run location** (#2734). On Intel the card shows "Native · this Mac", or
  "Remote MCP server" for HTTP MCP tools. There is no VM
  (`INC-containers`).

**Intel edits:**

- **Lease scope.** The engine owns one `ToolPermissionRunScope` per
  `streamChat` run; upstream binds it in `AgentToolLoop`. The engine calls
  `requestApprovalOutcome` at both tool paths.
- **Run-location resolver.** `ToolRegistry.executionSurface` lives in
  `IntelStubConformers`: workspace tools are this Mac, and MCP tools follow
  their provider.
- **Ventura.** `safeAreaRegions` is behind `#available(macOS 13.3, *)`, as
  in Intel's MCP prompt.
- **Paired phone.** `ChatExecutionContext.hasRemoteReviewer` exists but is
  never bound (`W-identity-mobile`).
- **File-history prompt.** It keeps using the compatible `requestApproval`
  (per-call only).

Tests:

- **Taken from upstream:** `ToolPermissionPromptServiceTests` and
  `ToolPermissionHeadlessGuardTests`.
- **Surface tests.** `ToolExecutionSurfaceTests` keeps upstream's pure
  resolver suite; its VM registry and gate suites are replaced by
  `IntelToolExecutionSurfaceTests`.
- **Removed.** Intel's `ToolPermissionPromptQueueTests` tested the old slot
  API.

`AgentCapabilityReadiness` (upstream model, ported the same day): its
subagent factory is behind `#if !OSAURUS_INTEL` until `W-subagents`, and its
subagent test cases are cut with a note. Intel's agent page has no ability
cards to show its notes yet (`W-agent-detail-redesign`).

### Keychain layer at upstream (`W-keychain-layer` complete) — 2026-10-11

**Now upstream's verbatim:** `Keychain.swift`, `SecretSaveOutcome`,
`SecretAvailability`, `OsaurusKeychainServices`, `ToolSecretsKeychain`,
`AgentSecretsKeychain` and `MainThreadOperationLedger` (the hang ledger
`Keychain` reports into).

- **Central test gate.** `Keychain` itself now refuses every operation
  under `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`, returning typed `.disabled`
  outcomes. Before, Intel relied on each caller to check the flag first.
  Tests that need storage install a fake backend (`_setBackendForTesting`)
  or use the wrappers' in-memory stores.
- **Typed outcomes.** Reads and writes distinguish not-found, unavailable
  (locked keychain) and access-denied, so a locked keychain is never cached
  as "no secret".
- **Agent secrets now persist.** `AgentSecretsKeychain` was an Intel stub
  that discarded every save, so the agent page's Secrets section stored
  nothing. It is upstream's real store now (un-excluded).
- **Legacy plugin secrets.** Old `{pluginId}.{key}` items migrate on first
  read (read-through).

**Rosy signing note (keep):** upstream's reads attach a non-interactive
`LAContext`. In June (`fd0c70781`), that made every read return nil on
**ad-hoc-signed** builds. Current Rosy builds carry a stable signing identity
(strict codesign passes), and Intel's provider keychain has read this way
since September with Rosy's keys working. If Rosy ever reports keys
"missing" after saving, check the build's signature first.

Tests: upstream's `KeychainTests` (fake backend) and
`ToolSecretsLegacyMigrationTests` (in-memory store). `OsaurusKeychainGroup`
and its tests come with `W-identity-mobile`.

### Storage health (`W-storage-health` complete) — 2026-10-11

**Taken verbatim:** `PersistenceHealth`, `FileVaultStatus` and
`ConfigDiskWriter`.

- **Off-main config writes** (an upstream hang fix):
  `RemoteProviderConfiguration`, `ServerConfigurationStore` and
  `MemoryConfiguration` write through it.
  - Intel writes synchronously in any test process (`OsaurusPaths.isTestProcess`),
    not only with `overrideRoot`, because Intel's tests use
    `OSAURUS_TEST_ROOT`.
  - `DefaultAgentConfigurationStore.saveChecked` stays synchronous: its
    callers need the error.
- **Flushes at quit.** `applicationWillTerminate` now flushes
  `ToolConfigurationStore`, `ConfigDiskWriter` and `Keychain` pending
  writes, as upstream does. Intel flushed nothing before.
- **Recovery.** `IntelStorageRecovery` is upstream's
  `StorageRecoveryService` over Intel's own stores. Retry records and clears
  `PersistenceHealth` issues; Reset quiesces through
  `OsaurusDatabaseHandle.withAllHandlesQuiesced` (the key-rotation path),
  quarantines and reopens. Intel differences:
  - upstream's store list is mostly databases Intel doesn't compile;
  - upstream's reset uses `StorageMutationGate` / `StorageFile`.
- **Storage page.** It probes on open and shows "Stores needing attention"
  with Retry / Reset… (never Reset for a newer-version store), plus a
  FileVault line in Intel wording. Intel always encrypts; upstream defaults
  to plaintext and leans on FileVault.

Details: `docs/STORAGE.md`, "Stores needing attention".

Tests: upstream's `ConfigDiskWriterFlushTests` and
`IntelStorageRecoveryTests`. The latter writes a non-database file at the
knowledge write log's path under the test root, then checks that Retry
records the issue, and that Reset quarantines the file and opens a fresh
store.

### Composer credits chip (`W-model-picker-2947` complete) — 2026-10-11

Upstream's `FloatingCreditsChip` and `WalletPopover` are verbatim in
`Views/Chat/ComposerWalletViews.swift`. Intel's composer is its own file.
They show the Router balance (or this session's Router spend and cache
savings on a Router-billed chat), and hovering opens the wallet panel:
recent activity, web usage, Add credits.

- **Placement.** The chip sits left of the context ring in the button bar,
  where Intel's context indicator lives. Upstream's selector-row
  `metaCluster` is not ported.
- **Session totals.** `ChatSession` gains upstream's `sessionRouterSpendMicro`,
  `sessionRouterCacheStats` (summed from each turn's `routerBilling`) and
  `isOsaurusRouterSession`.
- **Add credits** opens `CreditsTopUpSheet` from `ChatContentView`.
- **Intel edits:**
  - single-value `onChange`;
  - `intelScrollBounceBasedOnSize` (13.3+);
  - no `.symbolEffect(.replace)` icon transition (macOS 14);
  - `SelectorChip` made internal so the chip can use it;
  - no offline gate (Intel has no offline flag; the chip stays hidden until
    a balance was fetched).

### Output tools (`W-tools-misc` complete) — 2026-10-11

Intel had never registered upstream's `render_chart`, `share_artifact` or
`search_memory`, though the transcript already rendered their results. Their
four files are now upstream's and un-excluded: the three tools and
`SharedArtifact`, which replaces Intel's stand-in struct.

- **Registration.** `registerOutputTools()` adds them as built-ins. Upstream's
  per-agent switches `AgentSettings.renderChartEnabled` and
  `searchMemoryEnabled` (default off) gate the last two at composition and
  grant them in Manual mode. `share_artifact` is baseline, as upstream.
- **Agent page.** Toggles: "Charts" under Output, and a "Memory & Recall"
  section, for custom agents (the Speak Tool pattern).
- **`share_artifact` in cloud chats.** Intel's engine runs tools itself, so
  `CloudChatEngine.processedShareArtifactResult` applies upstream's chat-loop
  post-processing: copy the file into the chat's artifact folder, enrich the
  result for the file card, notify artifact plugins.
  - It uses `ChatSession.processShareArtifactResult` (now also static).
  - It reads the new `ChatExecutionContext.currentExecutionMode`, which chat
    binds around `streamChat`.
- **Intel edit.** `ShareArtifactTool`'s AppleScript working-document guard
  is behind `#if !OSAURUS_INTEL` until `W-applescript-agent`.

Tests: upstream's `RenderChartToolTests`, `ShareArtifactToolTests`,
`SearchMemoryToolTests` and `SharedArtifact*Tests` (three un-excluded), plus
`IntelOutputToolsTests`.

**Found:** upstream's sandbox tools have a Seatbelt host fallback for Macs
without the VM. That is the new `W-seatbelt-sandbox`.

### Keep Mac awake while agents run (`W-ui-misc`, part) — 2026-10-11

Upstream's `AgentRunPowerManager` holds a `.idleSystemSleepDisabled`
activity while background runs are running. Display sleep, lid close and
an explicit Sleep still win. The preference
`agentRunsKeepMacAwake` defaults to on.

- **Run manager.** `BackgroundTaskManager.refreshPowerAssertion()` runs on
  register, completion, cancel, finalize and the throttled view-update tick.
  Test processes get no power manager.
- **Settings.** Settings › Chat › **Agent Sessions** has the switch and a
  live status line; it is also in the Settings search index.
- **Intel difference (until 2026-11-06).** No `.queued` /
  `.waitingForInput` statuses yet (`W-background-runs-sync`). `.running`
  holds power; clarify-paused, completed and cancelled runs don't. Since
  `W-background-runs-sync` stage 1 the statuses and the power manager are
  upstream's, and so are its tests.

### Public release 1.0.60 (build 61) — 2026-10-11

Cut with `scripts/release/cut_intel_release.sh 1.0.60` from `fc926b4f9`
(build 61, the appcast's 60 + 1; no Rosy candidates in between). Contents:
everything from 2026-10-08 to 10-11 in this ledger:

- the agent loop harness, grounded checks, history trim and `shell_run` at
  upstream;
- the approval card with run lease and run location;
- images to vision models and native OpenAI / Anthropic / Gemini presets;
- web search, Credits and the composer wallet chip at upstream;
- retained run tabs;
- the keychain layer and storage recovery;
- output tools, keep-awake, Schedules, and document editing.

Released at Renée's request with the backlog not yet cleared (paused for
usage limits); "Where things stand" in `INTEL_MISSING_FEATURES_BACKLOG.md`
lists what is left.

Verified after publishing: x86_64, `codesign --verify --deep --strict`
passes, version 1.0.60 / 61, `SUPublicEDKey` `bYYJJqFx…`, minimum macOS
13.0. The asset is `Osaurus-Intel-1.0.60.zip` (78,536,642 bytes), matching
the appcast `length`, and the live feed (raw `intel-fork/docs/appcast.xml`)
serves it. The appcast commit is `98d25c4c8`. Rosy validation is pending:
every checklist section from "Loop harness" through "Keep Mac awake while
agents run" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`. The next
release needs a build number above 61.

### Upstream audit through `fc75a1e06` — 2026-10-26

102 commits (upstream 0.25.21–0.25.26 era) classified in
[`UPSTREAM_AUDIT_2026-10-26.md`](UPSTREAM_AUDIT_2026-10-26.md): Port 25,
Split 6, Needs work 15, Deferred 6, Covered 4, Incompatible 46. 23 Port commits
and the Port parts of five Splits shipped (hang and crash fixes, `file_write`
without a cap plus `source_path`, workbook preservation, model-picker and
restored-model fixes, MCP progress, the grounded-check fix); #3080, #3115 and
#3203's other slices were open Port verdicts, all done 2026-10-27. New backlog rows:
`W-harness-runtimes`, `W-agent-templates`, `W-osaurus-bundles`,
`W-memory-db-sync`. Package gate: 3,238 tests in 401 suites (6 known issues); Rosy section
"Upstream audit 2026-10-26" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

Lessons for the next audit:

- **A title is not a verdict.** Three commits were first guessed wrong
  (#3060 needs a service Intel lacks, #3130 applies to Intel's own Settings
  window, #3143 was already true on Intel). Read Intel's equivalent code
  before writing the verdict.
- **Test-apply each commit** (`git apply --check` of the diff limited to
  compiled files) to separate clean ports from hand ports, then
  `git apply --3way` for the hand ports. When a 3-way merge pulls in large
  unrelated upstream blocks, the Intel file has diverged; restore it and port
  the fix by hand (#3171's strings, #3080's table, #3060's theme view).
- **String catalog conflicts:** merge the keys a commit adds as JSON, in
  upstream's position. The catalog is written with `indent=2`, `" : "`
  separators, no key sorting and no trailing newline; a round trip through
  those settings is byte-identical.
- **SKIP commits hide fixes** again: upstream's OR-prefix memory recall
  (#1815, triaged SKIP with knowledge collections) was missing. Grep SKIP
  commits for files Intel compiles.
- **Combine on `RunLoop.main` in SwiftPM tests:** the helper's main run loop
  may have no sources, and an unshown `NSWindow` collapses to 1x1 once the
  loop turns, so window-geometry assertions after a run-loop drain are
  unreliable there (`ManagementWindowFloorTests`).

### Memory database at upstream's schema (`W-memory-db-sync`) — 2026-10-27

Intel's `MemoryDatabase` now matches upstream's schema v10 and refuses a file
written by a newer build. Ported from #1323 / #1635 (forward-version refusal,
`pending_signals.attempts`, D1 dead-letter cap, D2 id-scoped marking), #1444
(a failed migration closes the connection; rename-free `pending_signals`
rebuild at v9) and #1452 (v5 defers foreign keys), plus the diagnostics
accessors (`lastOpenErrorDescription`, `schemaUserVersion()`,
`expectedSchemaVersion`). The refusal is a `ForwardVersionStoreError`, so
`StorageOpenIssueKind.classify` reports `.forwardVersion` and Storage settings
show "NEWER VERSION" with no Reset.

**Found: the version numbers collided.** Intel's v8 and v9 were its own
migrations (embedding columns on `transcript`, then `episodes` and
`pinned_facts`), while upstream's v8 and v9 re-run the orphan `signal_type`
drop and its v10 adds `attempts`. A `memory.sqlite` the upstream app had
stamped v9 or v10 (the dev Mac shares `~/.osaurus` with the installed upstream
app; a Migration Assistant copy would too) skipped Intel's embedding steps, so
embedding writes failed and recall fell back to text search. Porting only the
refusal would have been worse: Intel at v9 would have refused its own memory
on any file upstream had already moved to v10. Now:

- the version chain is upstream's, step for step, and `latestSchemaVersion`
  is 10;
- Intel's embedding columns are `ensureIntelEmbeddingColumns()`, idempotent
  and run on every open, never a version (upstream keeps its own side tables
  out of the chain for the same reason);
- **rule:** an Intel-only schema change is an ensure step, never a version
  bump; bump `latestSchemaVersion` only when porting upstream's next step;
- upstream always names its columns, so the extra nullable columns are
  invisible to it.

`IntelMemoryService.performDistillSession` follows upstream's outcome rules:
a terminal "no episode" or "empty summary" marks the snapshotted signals
processed (they were retried on every launch before); failures, timeouts and
hung models count toward `MemoryConfiguration.distillMaxAttempts` (3) and
then dead-letter; an unreachable model (Intel's `.unavailable`, upstream's
`.modelUnavailable`) and cancellation stay pending and don't count. The
diagnostics counted a `'dead'` status nothing wrote; they now count
upstream's `'dead_letter'`.

Not ported: #1635's ingest idempotency deletes (I1) and `DistillOutcome`
returns, which serve upstream's `/memory/ingest`; #3210's
`delegated_conversations` side table and loose-term recall (after
`fc75a1e06`; the next mini-audit).

Tests: `MemoryIngestRobustnessTests` (upstream's, minus I1, plus the
dead-letter diagnostics count) and `MemoryDatabaseSharedFileTests` (a newer
file is refused, closed and classified as a downgrade; an upstream-stamped
v10 file gets the embedding columns and accepts embedding writes; an older
Intel v9 file moves to v10 with its rows). Package gate: 3,251 tests in 403
suites (6 known issues), `~/.osaurus` and the identity key untouched. Rosy
section "Memory database sync" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Upstream audit through `bce907045` — 2026-10-27

11 commits classified in
[`UPSTREAM_AUDIT_2026-10-27.md`](UPSTREAM_AUDIT_2026-10-27.md): two Splits
ported, nine Incompatible (DeepSeek-V4.1 local bundles, `vmlx` pins, allocator
and GPU diagnostics, the appcast). Shipped:

- **#3210 memory quality:** the distillate screen (a verbatim one-off
  instruction is never pinned; "not specified" identity facts are dropped),
  the distiller prompt's rules, function words dropped from Memory and
  Knowledge FTS queries (`FTSQueryTerms`), and delegated-session provenance
  (`delegated_conversations`, `bufferTurn(provenance:)`; nothing on Intel
  passes `.delegated` until `W-subagents`). Expanded tool rows keep watching
  for a late live-exec entry.
- **#3217 free space:** the purgeable-inclusive volume figure
  (`VolumeAvailableCapacityCache`), used by the menu-bar panel's storage
  reading.

Found while porting, all ported:

- **#1967** (SKIP-triaged evals commit) held the loose-term recall fallback
  for pinned facts and episodes and the gate's possessive signal.
- **#1815's knowledge half:** Intel's `KnowledgeDatabase.ftsQuery`
  AND-joined unquoted terms; it is now upstream's `ftsMatchQuery`.
- **#1635 I4:** the distill prompt's 80-turn / 2,000-character caps.

Lesson: test paths in `Package.swift`'s test-target `exclude:` are relative to
`Tests/`; strip the prefix before checking a commit's test files. Package
gate: 3,268 tests in 406 suites (6 known issues). Rosy section "Upstream audit
2026-10-27".

### Chat table height-note batching (#3080) — 2026-10-27

Upstream #3080 (`bd5b5b1a5`), the last open Port verdict in the chat
transcript, hand-ported into Intel's `MessageTableRepresentable` (a 3-way
merge pulls in upstream's find bar and anchor code). Every nested child view
(thinking segment, each tool-call row, the markdown view's `layout()`)
reported its height while its cell was being configured, and each report
called `noteHeightOfRows` synchronously: a row-span recompute, a table
`setFrameSize` and a scroll-view `tile()` per child. The coordinator now
batches:

- `withHeightNoteBatch` wraps `applyBlocks`, `configureCell`, both
  reconfigure loops, the hover reconfigure and the post-streaming fix;
  inside it `reportMeasuredHeight` and `noteRowHeightsChanged` only record
  block ids, and the outermost scope issues one `noteHeightOfRows`;
- `applyFullSnapshot` flushes before saving the anchor and before `tile()`,
  so the scroll handlers read the geometry the synchronous notes gave them;
- pending notes are keyed by block id and resolved at flush time;
- row lookups use `rowIndexByBlockId`, rebuilt when `blockIds` changes,
  instead of `firstIndex(of:)` per report.

Intel kept two things of its own: the measured-height comparison is against
`lastNotedHeight` (what AppKit laid out), not the cache, in both the batched
and the direct path; and `noteRowHeightsChanged` has no `animated` variant,
so every note inside a batch is deferred. The other half of #3080 (dropping
`String.count` from `ContentBlockKind ==`) was already true: Intel's equality
in `IntelDataConformers` never had the length check.

Measured with upstream's `MessageTableHeightNoteCascadeTests` (12 expanded
activity groups of thinking + 8 tool calls, offscreen window), on Intel's
previous code and after the port:

| Phase | `noteHeightOfRows` before → after | table `tile()` before → after |
|---|---|---|
| Initial apply | 134 → 9 | 133 → 13 |
| New exchange (path 3) | 26 → 3 | 29 → 6 |
| Streaming thinking, 40 tokens (path 2) | 5 → 5 | 10 → 10 |

The after figures equal upstream's. `ContentBlockEqualityCostTests` (Intel's
equality, 200 unchanged 168 KB blocks ×50) runs in 2.3 ms, the same as short
blocks. Package gate: 3,273 tests in 408 suites (6 known issues). Rosy:
"Chat table height-note batching" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Gemini reasoning effort (#3115) — 2026-10-27

Upstream #3115 (`fc7ef8184`) ported onto Intel's own paths.
`GeminiReasoningContract` is upstream's file: per-model level sets from
Google's thinking docs, with 3 Pro offering only low/high, 3.6 Flash adding
minimal, and 2.5 models taking a token budget. Image, TTS, embedding, live
and unlisted Gemini models get no control. Two Intel adaptations: the
capabilities come back as plain level ids, and `thinkingConfig` is a
dictionary. Where Intel differs from upstream:

- **Picker:** upstream attaches `ModelReasoningCapabilities` to picker items
  in `ModelPickerItemCache`; Intel has no live reasoning catalog. The new
  `GeminiReasoningProfile` in `ModelOptions.swift` builds the levels per
  model. For that, `ModelProfile` gained `options(forModelId:)` /
  `defaults(forModelId:)`, which default to the static values; the registry
  reads only these. The default level is display-only.
- **Route scoping:** upstream offers the control only where the provider
  forwards the effort (native Gemini, Google's OpenAI-compatible endpoint,
  OpenRouter). Intel's profiles see only the model id, so the composer asks
  `IntelGeminiReasoningRoute.offersEffort`, which resolves the owning
  provider from the provider-qualified id the way
  `CloudChatEngine.resolveEndpoint` does. An unqualified id is treated as
  not forwarding.
- **Wire:** `CloudChatEngine.applyReasoningMode` sends a Gemini model's
  `reasoning_effort` only when `GeminiReasoningContract.wireAccepts` (a
  forwarding route and a documented level). `IntelGeminiAdapter.makeRequest`
  turns it into `generationConfig.thinkingConfig`: `thinkingLevel` on
  Gemini 3, a `thinkingBudget` (1024 / 8192 / 24576) on 2.5. "Off" still
  sends nothing to Gemini, as before.

Tests: `GeminiReasoningContractTests` (upstream's) and
`IntelGeminiReasoningTests`. The latter covers the per-model profile, the
display-only default, the composer route check, the engine gate, and
upstream's two `toGeminiRequest` cases against `IntelGeminiAdapter`. Package
gate: 3,282 tests in 410 suites (6 known issues). Rosy: "Gemini reasoning
effort" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.


### Chat engine slices (#3203, the rest) — 2026-10-27

The open slices of upstream #3203 (`fc75a1e06`), each checked against
Intel's own `CloudChatEngine` (the grounded-check slice shipped with the
2026-10-26 audit). This closes #3203.

**Ported:**

- **`StreamingDeltaProcessor`:** a reasoning delta first flushes visible
  text still waiting in the smooth-reveal buffer, so a later reasoning phase
  can't be closed by older commentary. Upstream's `finishImmediately()` is
  in as well. Intel's `finalize(immediately: true)` (stop, cancel, inactive
  run) now goes through it: before, it drained the text but never resumed a
  smooth `finalize()` already waiting on the paced tail, which stayed
  suspended.
- **`WireTransportProbe`:** upstream's file as is (sanitized endpoint with
  the first-built request; bounded receipts of each HTTP response head with
  body size and SHA-256; the accepted body replaces the first-built one in
  `snapshot()`). `CloudChatEngine` feeds it: the endpoint with the first
  request, and a receipt per response head. Because one Insights row covers
  a whole run, only the first accepted round is recorded as accepted, so
  the row keeps showing round one. After the image fallback that is now the
  image-free retry the provider accepted, not the refused first attempt.
  The row's endpoint and path come from the probe (upstream's
  `inferenceLogDestination`, now on Intel's `ChatEngine`), except
  `/internal/…` one-shot purposes, which keep their path. Native Gemini rows
  now name the real `models/{model}:streamGenerateContent` URL without its
  query.
- **Tool cards (`NativeToolCallGroupView`):** a running call's pretty-printed
  arguments are rebuilt when its arguments change, instead of being cached
  from the first configure.

**Not ported:**

- **`ChatToolChoicePolicy.resolve(taskIntent:)` / `ChatTaskIntent`:**
  Covered. Intel always sends `tool_choice: "auto"` and never calls the
  policy (same as 2026-09-25 #110), so app-added delivery text can't force a
  tool call.
- **Typing indicator scoped to its own request (`NativeBlockViews`):**
  Incompatible (MLX). It covers local prefill and model-load phases; nothing
  on Intel calls `modelLoadWillStartAsync`, and Intel's indicator keeps its
  own "Searching capabilities..." preflight label.
- **`RemoteImagePayloadPolicy` keeping `anthropic_thinking_blocks`:** Needs
  work (`W-anthropic-thinking-replay`). Intel's `ChatMessage` has no such
  field, and `IntelAnthropicMessagesAdapter` neither keeps nor replays
  signed thinking blocks (`signature_delta`), which upstream's new
  `RemoteAnthropicNativeStream` does.
- **"Result not received" tool rows (`unobservedResult`,
  `RemoteToolStreamEnd`):** Needs work with `W-workspaces-sharing` (remote
  shared-agent runs; Intel has no remote tool activity).
- **Anthropic terminal usage:** Needs work with `W-server-api`. It is
  upstream's `AnthropicSSEResponseWriter` (excluded `ResponseWriters`) for
  Osaurus's own Anthropic-style `/messages` server, which Intel's
  `HTTPHandler` doesn't serve: counts stay absent until known instead of
  being estimated.

Tests: upstream's `WireTransportProbeTests`, which Intel never had, plus
attempt receipts and a Gemini endpoint case. Two `StreamingDeltaProcessorTests`
cases (immediate finish resumes a waiting finalizer; reasoning flushes
buffered text). An `IntelInsightsTests` case checks that a refused-then-accepted
image fallback logs the accepted body. Package gate: 3,297 tests in 411 suites
(6 known issues). Rosy: "Chat engine slices (#3203)" in
`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### System accent colour (#2115, `W-ui-misc`) — 2026-10-27

Upstream `402060bce` (#2115), finishing a port that was half in. Intel's
shared `CustomTheme` already had `followsSystemAccent` (true on the
canonical Dark/Light), `ThemeColors.applyingAccent` and the editor's "Follow
System Accent" toggle, but nothing read the Mac's accent, so the toggle did
nothing and Dark/Light always showed blue. Now as upstream:

- `Models/Theme/SystemAccentColor.swift` (upstream's file) resolves
  `controlAccentColor` under the theme's own appearance.
- `CustomizableTheme.init` substitutes it for opted-in themes, which covers
  every construction site (startup, appearance switches, custom apply,
  per-agent chat themes, font-scale rebuilds).
- `ThemeManager` observes `NSColor.systemColorsDidChangeNotification` and
  `AppleColorPreferencesChangedNotification` and re-applies the theme, so an
  accent change in System Settings shows at once. Per-agent chat windows
  rebuild through `.globalThemeChanged`.
- The theme editor's preview shows the substituted accent.
- **Built-in theme schema 5 → 6** (`ThemeConfigurationStore`). Intel
  fast-forwarded the native palettes on 2026-09-02 without upstream's bump,
  so installs older than that kept the previous Dark/Light files on disk,
  without the flag. The bump rewrites the built-in presets (fixed ids) once
  on next launch, as upstream does; user themes are untouched.

Tests: upstream's `ThemeSystemAccentTests`. Package gate: 3,303 tests in 412
suites (6 known issues). Rosy: "System accent colour" in
`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Theme library and sharing (`W-ui-misc`) — 2026-10-27

Upstream's theme stack, which Intel had compiled only in part: #1587's
library management centre, theme sharing and import by link or ID, the
`osaurus://themes-install` link, #1776's deferred theme loading and #3060's
off-main fingerprinting. Most of the files were already identical to
upstream (`CustomTheme`, `ThemesAPIClient`, `ThemesDeepLinkRouter`,
`ThemePreviewImageCache`, `FittedSheetFrame`); the rest were older copies.

- **Taken from upstream as is:** `ThemeLibraryManagementService` (new:
  validation reports, duplicate groups by visual fingerprint, library
  summary, import-input diagnostics), `ThemeConfigurationStore` (import and
  duplicate record `library` provenance, `markThemeShared`,
  `rollbackActiveThemeToDefault`, provenance normalised on save), and
  `Theme.swift`. The latter brings #1776: built-in install and the theme
  directory decode no longer run while `ThemeManager.shared` is constructed;
  the compiled-in Dark/Light seeds the first frame and the disk built-in
  swaps in when the deferred load finishes. It also brings upstream's
  main-actor hop in `systemAppearanceChanged` (Intel mutated `@Published`
  theme state on the distributed-notification thread).
- **Sharing is live.** `ThemeShareService` and `ThemesDeepLinkRouter` are no
  longer excluded. Sharing signs with the identity master key, which Intel
  compiles (`MasterKey`, `OsaurusIdentityContext`); the old reason for the
  "Apple Silicon only" placeholder sheets no longer held. Intel's duplicate
  `ThemeShareOutcome` in `IntelDataConformers` is gone.
- **`ThemesView`:** upstream's page (filters with counts, search, Library
  Health panel with preview-cache health and rollback, System card,
  first-theme prompt, community banner, source and validation badges), with
  Intel's macOS 13 conventions: single-value `onChange`, themed bordered
  buttons, and the share and import sheets given the theme and
  `intelControlRendering` where they are presented. The Library Health
  switch sits in a menu, where it renders as a native checkmark item.
- **Shared UI:** `AnimatedTabSelector` and `HeaderTabsRow` gained upstream's
  `tabs:` subset. Upstream's width-measured stacked header layout is not
  ported.
- **Deep links (new on Intel):** `AppDelegate.application(_:open:)` handles
  `osaurus://themes-install?hash=` (opens Themes and the import sheet) and
  `osaurus://settings?tab=` (`ManagementTab.resolved(from:)`). Intel had
  registered the `osaurus` scheme in `Info.plist` with no handler, so every
  link was dropped. Still unhandled, each with its feature:
  `plugins-install`, pairing invites (`W-identity-mobile`),
  `workspaces/*` (deferred) and `open_from_hf` (MLX). Intel's announcements
  still drop deep-link buttons (`AnnouncementsService.intelCTAs`); they can
  follow these hosts if wanted.
- `docs/THEMES.md` is upstream's (accent flag and `library` section).

Tests: upstream's `ThemeLibraryManagementServiceTests`, `ThemeFilterTests`,
`ThemeShareServiceTests` and `ThemePreviewImageCacheTests`. Package gate:
3,323 tests in 416 suites (6 known issues). Rosy: "Theme library and
sharing" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Onboarding (`W-ui-misc`) — 2026-10-27

Upstream's current three-step onboarding (Welcome → Create your Dino →
brain) and its design system, replacing Intel's dead, fully gated older
generation. Details and the Intel differences table:
[`ONBOARDING_INTEL.md`](ONBOARDING_INTEL.md).

- **The brain step without MLX:** the local-model card, chooser, downloads
  and bundled-Raptor skip are removed; an "Osaurus Cloud" card (the managed
  Router) takes the card's place above upstream's provider chips, Claude
  Code and Custom. Claude Code pins Intel's `claude-code/sonnet` model
  rather than upstream's harness runtime.
- **Copy:** Welcome drops "No account or cloud required." and the
  usage-data checkbox; the brain step no longer promises a model that runs
  on the Mac.
- **Existing installs:** no Intel build ever recorded
  `hasCompletedOnboarding`, which also kept upstream announcements blocked
  forever ("onboarding pending"). `OnboardingService.reconcileExistingInstall`
  marks an install with user data complete once, at the very start of
  launch (`StorageMigrator.isPristineInstall()`, now `nonisolated`).
- **App wiring:** launch, reopen and the status item show onboarding while
  it is pending; completion opens chat, then the one-time chat-history
  import prompt (now wired, `CHAT_UX_INTEL.md`) and any deferred
  announcement, with the layout tour held until they are queued.
- **Shared files taken from upstream:** `ProviderCatalog` (new),
  `ProviderPresets` (Fireworks, Mistral; Intel's credential-mode enums
  kept), `ProviderCredentialInstructions`, `AgentStarterTemplate`;
  `PastedProviderEndpoint.swift` holds upstream's endpoint-paste parser
  until `RemoteProviderEditSheet` is ported (`W-providers-ux`).
- **Not ported:** the What's New hero (Renée, 2026-10-27: skipped; Intel's
  What's New never shows and upstream's pages announce upstream features).

Tests: `IntelOnboardingExistingInstallTests`, and upstream's
`CustomProviderFormParseTests`, `ProviderCatalogTests`,
`ProviderPresetsTests`, `AgentStarterTemplateTests` and
`RemoteProviderEndpointPasteTests`. Package gate: 3,366 tests in 421 suites
(6 known issues). Rosy: "Onboarding" in
`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md` (on a separate macOS user).

### In-app guide (`osaurus_help`, `W-ui-misc`) — 2026-10-27

Upstream's guide loader (`OsaurusGuide`) and the Orchestrator's
`osaurus_help` tool (`topics`, `read`, `find`), with a 22-topic guide written
for this Intel build. Upstream's topics were checked one by one; seven are
left out (features Intel lacks), one is new ("What runs on this Intel Mac"),
and the rest are rewritten or edited to match Intel. Details, the facts found
and the corpus checker: [`GUIDE_INTEL.md`](GUIDE_INTEL.md).

Found while checking, recorded on `W-server-api`: Intel's `osaurus mcp` CLI
calls `/mcp/tools` and `/mcp/call`, which Intel's server doesn't serve; the
Server tab's endpoint list shows about 25 upstream routes Intel doesn't
have; `/chat/completions` reads its DeepSeek key only from the
`DEEPSEEK_API_KEY` environment variable; `/mcp` offers demo tools only.

Tests: `OsaurusHelpToolTests` (upstream's loader and tool cases, plus Intel
corpus pins). Package gate: 3,382 tests in 423 suites (6 known issues). Rosy:
"In-app guide" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Provider discovery: Fireworks catalog and MCP URLs (`W-providers-ux`, part) — 2026-10-27

Two refinements upstream keeps in the excluded `RemoteProviderService`,
added to Intel's own discovery (`RemoteProviderManager.probeModelsDiscovery`
and `testConnection`) through `Services/Provider/IntelProviderDiscoveryExtras.swift`:

- **Fireworks:** `/inference/v1/models` lists only the account's own
  deployments, so the serverless gateway catalog
  (`/v1/accounts/fireworks/models`, `FireworksAPI.swift`) is merged after
  them; a catalog failure keeps the `/models` list.
- **MCP URL pasted as a provider:** after `/models` fails with an HTTP error
  on an OpenAI-compatible provider, an MCP `initialize` handshake at the base
  URL (`RemoteProviderMCPDetection`, upstream's file) replaces the error with
  "add it under Tools & MCP > Services". Intel previously showed such a
  provider as connected with no models. Other HTTP errors keep Intel's
  behaviour (connected, empty list), since some providers lack `/models`.

Re-scope of the row (`gap_features.py`): upstream's typed Responses streams
and capability fallback are covered by Intel's engine; the native Anthropic
stream is `W-anthropic-thinking-replay`; `ProviderCredentialPromptService` /
`Sheet` / `ProviderInputFields` serve only the declarative config applier
(`W-declarative-config`); `CodexCLIConfiguration` needs a local
`/v1/responses` (`W-server-api`); `ProviderReplayDiagnostics` is used only by
upstream tests. `classify_gap.py` now prints an id with several pattern rows
once.

Tests: upstream's `FireworksModelDiscoveryTests` (against Intel's helper)
and `RemoteProviderMCPDetectionTests`, plus stub-transport cases for the
catalog fallback and the handshake. Package gate: 3,398 tests in 425 suites
(6 known issues). Rosy: "Provider discovery" in
`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Cloud Models dashboard and Add Provider sheet (`W-providers-ux`, part) — 2026-10-27

Upstream's provider screens on Intel's own provider manager.

- **Taken from upstream:** `RemoteProvidersView` (provider list with
  connectivity status, issue badges and per-provider Reconnect; the
  connectivity centre summary rides the sidebar's Developer Tools switch,
  as upstream), `RemoteProviderEditSheet` (the catalog-driven Add Provider
  flow: sign-in rows for ChatGPT, OpenRouter and Grok, then the grouped API
  key list; paste a full endpoint URL into Host; test with manual model ids;
  Disable Timeout), `ProviderRowCard`, `ProviderInputFields`,
  `ProviderConnectivityCenter`, `ProviderNetworkDiagnostics` (was wholly
  gated) with `ProviderDiagnosticsRowsView`, and `ProviderReplayDiagnostics`
  (its `ProviderDiagnosticRedactor`). `RemoteProviderConfiguration` gained
  upstream's `disableTimeout`, the cookie headers in the redactor, and the
  state's `lastReplayDiagnostics` / `lastFailureWasTransient` /
  `requiresAuth`; Intel's Codex OAuth headers and test-process saves stay.
  `PastedProviderEndpoint.swift` is gone (the sheet has the parser again).
- **Intel adaptations:** the Claude Code card stays at the top of Cloud
  Models, and opening the tab re-probes providers. `reconnect` / `connect`
  on Intel's `RemoteProviderManager` were empty; they now run discovery with
  `isConnecting` set. Header checks and the manual-model fallback live in
  `IntelProviderDiscoveryExtras`; `RemoteProviderKeychain` gained
  `apiKeyAvailability` / `oauthTokensAvailability` (present / absent on
  Intel's keychain). Two-value `onChange` became single-value, or
  `onChangeWithPrevious` (`Views/Common/OnChangeWithPrevious.swift`, new)
  where the host fields need the old value to detect a paste. The Codex
  discovery diagnostics row keeps the pre-first-fetch text (Intel's Codex
  catalog records no upstream summary). The sidebar now posts
  `SidebarSectionExpansion.changed`. Intel's three credential-mode enums are
  removed (the catalog replaced them).
- **Timeouts:** Disable Timeout is honoured (24 h ceiling). The per-provider
  Timeout slider is still not: Intel's engine keeps a fixed 300 s between
  bytes (true before this change too; recorded on `W-providers-ux`).

Tests: upstream's `ProviderNetworkDiagnosticsTests` (un-excluded; the two
Codex summary cases are dropped). Package gate: 3,406 tests in 426 suites (6
known issues), including the Ventura control guards. Rosy: "Cloud Models and
Add Provider" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### MCP Services probe and health (`W-providers-ux` complete) — 2026-10-27

Upstream's Tools & MCP › Services page (`ProvidersView`): the hub summary
(`MCPServerHub`: connected · needs attention · tools), the provider filter,
the ⋯ menu with Reconnect All, Test Connections and Copy Diagnostics, and a
per-service probe with its last result (`MCPProviderProbeService`, stable
reason codes; `MCPProviderHealthSnapshotStore`, `providers/mcp-health.json`).
`MCPLocalProviderDiagnostics` adds the local-probe and capture-policy rows;
`MCPCaptureCapabilityPolicy` is upstream's gate definition only (nothing on
Intel registers a capture tool). These two were filed under `W-server-api`
but serve this page.

Intel edits: a sandboxed stdio probe reports sandbox-unavailable (no
container on Intel), and the editor's Sandbox warning always shows; themed
segmented pickers and single-value `onChange` (the page's 2026-09-26 Ventura
conversions, re-applied); `MCPProviderKeychain` gained `tokenAvailability` /
`oauthTokensAvailability`. `ExternalMCPToolPolicy` (external callers) stays
with `W-server-api`.

Tests: upstream's `MCPProviderProbeServiceTests` and `MCPServerHubTests`.
Package gate: 3,415 tests in 428 suites (6 known issues). Rosy: "MCP
Services probe and health" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Media generation core (`W-media-generation`, part) — 2026-10-28

Upstream's cloud media layer on Intel: `Services/MediaGeneration/` (types,
coordinator, durable video jobs, quote receipts, file validation, the
Osaurus Cloud and Venice clients), the Foundation-only image request types
(`ImageGenerationTypes`, `ImageEffectiveParameters`), `InterruptToken` and
`SubagentApprovalArguments`. The Router client's cloud media endpoints are
no longer gated.

Intel edits: the coordinator's local (MLX) branches throw "needs an Apple
Silicon Mac"; the Venice client uses `IntelProviderDiscoveryExtras` for the
host check and header filter; Intel's provider discovery asks Venice for
`/models?type=all` and files image/video models in a separate media catalog
(chat lists unchanged; any failure falls back to plain `/models`); launch
refreshes the Cloud media catalog and resumes paid video jobs.
`LocalVideoRequestPolicy` is re-scoped to `INC-mlx`. No UI yet: the chat
composer, agent tools and Images panel follow. Manual:
`docs/MEDIA_GENERATION_INTEL.md`.

Tests: upstream's `MediaGenerationContractTests` (minus the
`SubagentConfiguration` and two HTTP cases) and `IntelMediaGenerationTests`.
Package gate: 3,432 tests in 430 suites (6 known issues).

### Images and video in chat (`W-media-generation`, part) — 2026-10-28

Media models in the chat picker and composer, on Intel's own picker, cache
and `ChatSession`:

- `ModelPickerItem` gained upstream's `mediaModel`, `fromMediaModel` and
  the image/video candidate filters; media rows are never chat-capable.
  Intel's `ModelPickerItemCache` lists Venice media (per connected provider)
  and the Osaurus Cloud media catalog; `ChatSession` re-lists on
  `.cloudMediaCatalogChanged`. `CloudModelCategory` is upstream's again.
- Composer: `MediaComposerChips` (upstream's catalog chips as one view;
  negative prompt in a popover) replaces the selector row's chips for a
  media model; media placeholders; an image-to-video model accepts one
  image. `ImageComposerSettings` resets to the model's defaults on every
  selection.
- Send: upstream's `runRemoteImageGeneration` / `runVideoGeneration` /
  `attachGeneratedMedia` (Intel `ChatSession` extension) replace the chat
  engine for a media model. Intel guard: `auxiliaryChatModel` keeps media ids
  out of title, follow-up and greeting calls.
- Found and fixed: Intel's picker cache wrote `items` off the main actor;
  the list is now built and published in one main-actor block (a concurrent
  rebuild test crashed with signal 11 when run alone).

Tests: upstream's `CloudModelCategoryTests` (Intel's media-less rewrite
retired) and `IntelMediaChatTests`. Package gate: 3,438 tests in 431 suites
(6 known issues), including the Ventura control guards. Rosy: "Images and
video in chat" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Image and video agent tools (`W-media-generation` complete) — 2026-10-28

Upstream's `image` and `video` tools without its subagent framework:
`ImageTool` (`Tools/IntelImageTool.swift`, cloud generation only) and
`VideoTool` (`Tools/VideoTool.swift`), with `IntelMediaToolSupport` for the
agent's switch, model and policy. `AgentSettings` gained upstream's
`imageEnabled` / `videoEnabled` / targets and Intel's per-tool
`MediaToolPermission`; custom agents only, switched on under Abilities →
Overview → Images & Video. The switches are the grants in tool resolution
and `runtimeCapabilityDenial`. Results promote the file into the chat's
artifacts and carry the card text, so `ContentBlock` shows `image` /
`video` like `share_artifact`. #3104's grounded-write rule is in, also
accepting Intel's cloud image kind. Upstream's Images panel is not ported
(its defaults only reach the Orchestrator, which never has the tools; the
rest is MLX). New guide topic: "Images and Video" (`guide-images.md`).

The item is complete: the `/v1/images` and `/v1/videos` routes moved to
`W-server-api` (billable, and Intel's server never checks its
`APIKeyValidator`), with `Models/API/ImageAPI.swift` classified there.

Tests: `IntelMediaToolsTests`, upstream's media case in
`GroundedFileSideEffectCheckTests`, `OsaurusHelpToolTests` (images topic
now required). Package gate: 3,446 tests in 432 suites (6 known issues).
Manual: `docs/MEDIA_GENERATION_INTEL.md`. Rosy: "Image and
video agent tools" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

### Subagent base, layer 1: host and feed (`W-applescript-agent` prerequisite) — 2026-10-28

Renée chose to build the shared subagent base before AppleScript
(`docs/SUBAGENTS_INTEL.md`, new). Layer 1 takes upstream's subagent host,
feed, capability registry and configuration, with the host cut to its
remote path (no GPU admission or residency: every Intel subagent is a
cloud model), `IntelSubagentResidency.swift` in place of upstream's two
residency files, spawn-only code fenced, upstream's subagent fields on
`AgentSettings`, and the live feed pane back in `NativeToolCallGroupView`.
No tool uses it yet. Details and the left-out pieces are in the manual.

### Subagent base, layer 2: confirmations and the model step — 2026-10-28

The desktop-subagent pieces AppleScript needs: upstream's confirmation
queue and overlay (mounted in the chat's prompt layer), autonomy policy,
app recipes, trace log, `ActionPreview`, `RunLimits`, and Intel's
`AgentLoopBudget` on its own budget manager. The model step keeps
upstream's `DesktopResponsesModelStep` API on Intel's engine through a new
`stopAtToolCalls` request flag: the round that proposes tool calls hands
them back (`StreamingToolHint.encodeProposed`) instead of running them, on
both engine paths. Computer Use's action model, gate and classifier wait
for `W-computer-use`. Details: `docs/SUBAGENTS_INTEL.md`.

### Mac Automation with AppleScript (`W-applescript-agent` complete) — 2026-10-28

Layer 3 of the subagent base (`docs/SUBAGENTS_INTEL.md`): upstream's
AppleScript loop, app knowledge, `applescript` / `mac_query` tools and
`AppleScriptKind`, on Intel's host, confirmation queue and model step. The
kind runs on a cloud model (the agent's AppleScript model when listed, else
the chat's model, else the agent's default) instead of upstream's on-device
model; an assignment that can't run here is reported, never replaced. The
engine binds the parent model and the user's visible request around tool
calls. Per-agent Mac Automation switch, execution mode and model under
Abilities; guidance rendered when the tools are in the schema; guide topics
updated.

### Browser Use (`W-browser-use` complete) — 2026-10-28

Upstream's native Browser Use on the subagent base: the WebKit session,
catalog, manager, child tools and executor, `BrowserUseTool` and
`BrowserUseKind`, the Browser Use settings tab, and the one-time plugin
migration. New base piece: Intel's `AgentSubagentRunner` (bounded tool loop
on the desktop model step, upstream's types and signature). Per-agent
WebKit profiles on macOS 14+, one shared profile on Ventura
(`BrowserProfileStore`, Renée's 2026-10-11 decision), said in the settings,
reset confirmations and the agent section; deleting an agent on Ventura
does not wipe the shared data. Details: `docs/SUBAGENTS_INTEL.md`.


### Agent detail redesign (`W-agent-detail-redesign` complete) — 2026-10-28

Audit of the three upstream commits against Intel's agent page:

- **#2052 (Database workspace, grouped tabs):** already on Intel
  (`DatabaseWorkspaceView`, `AgentDetailTabRoute`, `DetailTabGroup`).
- **#1656 (shared chrome):** ported. `Views/Agent/AgentDetailChrome.swift` is
  upstream's file. Intel's agent page now uses it: the header bar, identity
  label, header buttons, agent switcher, section card (replacing Intel's
  private copy) and the grouped tab strip.
  - Intel keeps the custom avatar in the header and has no template status.
  - The switcher lists no remote agents, and the remote detail view stays
    with `W-workspaces-sharing`; Intel's `RemoteAgent` has no `avatar`.
- **#2072 (folder tabs, Tools tab restyle):** ported.
  - The tab strip has folder-style group tabs over a tinted bar of sub-tab
    pills, and remembers the last tab in each group.
  - The Tools tab has a helper line instead of its title, "X of N assigned"
    counts on the summary and filter chips, and context-aware empty states.
  - Group badges count the whole group, matching what the master checkbox
    toggles; there is a new test for this.
- **Ventura fallbacks in the chrome:**
  - The folder tab shape is `UnevenRoundedRectangle` on macOS 14+ and an
    equivalent path on macOS 13.
  - The scroll offset uses `onScrollGeometryChange` on macOS 15+ and a
    named-coordinate preference on macOS 13–14.
  - `onChange` uses the single-value form.
- **Tools tab merge base:** Intel's picker was upstream #1406
  (`0c4942294`) plus header comments, so only #2072 was applied on top,
  three-way. Taking upstream's current file would have dropped per-agent
  skills (see below).
  - Also applied: #1878 (shape-drawn switches; native ones rendered blank
    before the first table layout) and #1358 (per-tool availability badge
    and tooltip).
- **Skills stay per-agent on Intel.** Upstream #2050 (2026-07-16) made skills
  a shared library and the Tools tab tools-only. The 0.24.3 triage skipped
  it when Intel had no skills or agents; that reason no longer holds.
  - Intel's picker keeps skill rows; its counts, chips and empty states
    include them.
  - #2050 and the later picker changes that build on it are tracked as
    `W-tools-tab-sync`: #2089's wording, #2306's selection callback, #2835's
    Apple app groups and #3174's skill allow-list card.
- **Next Run panel:** `NextRunPanelView` was still an empty Intel stub from
  before Intel had a scheduler. It is now upstream's panel, with Ventura's
  symbol and `onChange` fixes.
  - It is shown only when the agent's self-scheduling is on (upstream #1318).
  - Upstream's "Scheduler inactive" warning is back, via
    `NextRunScheduler.isRunning` (from #1855). Intel starts the loop at
    launch unconditionally, so upstream's start-after-storage-unlock is not
    needed.
- **Not ported:** upstream's abilities context readout, which upstream shows
  at the trailing edge of the Abilities sub-tab bar
  (`AgentAbilityContextPreviewBar`, #2306). Intel's Abilities overview is
  its own (`COV-intel-own`); this is noted on `W-cov-reaudit`.

### Local API server (`W-server-api`, complete 2026-11-02) — 2026-10-29

Staged in [`SERVER_API_INTEL.md`](SERVER_API_INTEL.md):
- **Stage 0:** the tampered-key crash (#131) is fixed.
- **Stage 1:** upstream's access-key gate sits in front of Intel's routes.
- **Stage 2a:** the model routes and Server › Models.
- **Stage 2b:** `/chat/completions` on Intel's engine.
- **Stages 2c–2e:** `/messages`, Ollama, `/completions`, embeddings,
  transcription and `/responses`.
- **Stage 3:** `/mcp/*` with upstream's external-caller tool policy.
- **Stage 4a:** agent management routes, owner-only, with upstream's
  `PhoneAgentEditing`. A remote owner key gets 426 until the Secure
  Channel is ported.
- **Stage 4b:** `/agents/{id}/dispatch` and `/tasks/*`. Remote runs are
  external: Intel's engine refuses `.ask` tools for them instead of
  showing a card. `AgentManager.resolveAgentId` is upstream's now.
- **Stage 4c:** `/agents/{id}/run` streams an agent run on Intel's engine
  (the engine runs the tools; a run-only "started" marker gives upstream's
  tool trace its call id). `/runs/{id}/*` answer 404 until phone runs come
  with `W-identity-mobile`.
- **Stage 4d:** the phone's cards: `/approvals`, `/config/approvals`,
  `/secrets/prompts`, `/computer-use/prompts`, and the remote-reviewer
  plumbing (`hasRemoteReviewer` in the engine, registry and config queue).
  Empty until the Secure Channel; upstream's `RemoteSecretPromptQueue` is in.
- **Stage 4e:** `/memory/ingest` on Intel's memory, with upstream's
  re-ingest deletes, `flushSessionAndWait` and the distillation outcome in
  the response. Distillation stays opt-in per agent. Stage 4 is complete.
- **Stage 5a:** the chat history routes (`/sessions*`, `/projects`,
  `/artifacts/*`) on Intel's `ChatSessionsManager`, with upstream's
  `SessionTurnImages`, window sync/delete helpers and Intel's part of
  `RemoteSessionContinuation`.
- **Stage 5b:** `/models/picker`, `/models/options`, `/models/favorites`,
  `/credits/balance`, and upstream's Router spend gate in Intel's engine
  (an unkeyed local caller can't spend Router credits without the Credits
  opt-in, which is back on the Credits page). Stage 5 is complete.
- **Stage 6:** the media routes (`/images/*`, `/videos/*`) on the cloud
  media coordinator, with upstream's `ImageAPI.swift` and the picker's
  cloud image rows. On-device image paths (bare `model`, edits, upscale,
  `/images/models`) answer 501 or empty: they are MLX. The phone's image
  session and detached-job fields wait for `W-identity-mobile`.
  `MediaGenerationContractTests` matches upstream again.
- **Stage 7:** `/admin/cache-stats` (upstream's cold shape with the
  context policy and storage audit), `/admin/generation-settings` (empty),
  `/admin/runtime-settings` (501, vMLX only). "Expose to Network" is
  honoured with upstream's bind and Bonjour rules; a saved "on", never in
  effect before, is turned off once. Upstream's `StorageLocationStandards`
  and `LocalNetworkAddress` are in, and so is the one-shot legacy merge
  marker (#1522, `ae34ca6ac`), which Intel's own `OsaurusPaths` had missed:
  it re-merged the old Application Support root on every launch (see
  `W-cov-reaudit`).
- **Stage 8:** upstream's "Use with Codex CLI" card and
  `CodexCLIConfiguration` (#2850, #2852), offering the cloud models
  `/v1/models` lists instead of on-device ones, with a note when an Osaurus
  Router model would be refused for lack of a key. `W-server-api` is
  complete.

Intel keeps its own request types and copies upstream's wire types
verbatim; the doc explains why. Moved ahead of `W-identity-mobile` by
Renée because the paired phone needs the gate and the routes.


### Paired phone (`W-identity-mobile`, in progress) — 2026-11-02

Staged in [`IDENTITY_MOBILE_INTEL.md`](IDENTITY_MOBILE_INTEL.md):
- **Stage 1:** Settings → Mobile and 6-digit pairing on the LAN (upstream's
  `MobilePairingService`, SPAKE2 v2, `/pair/*`, the connect identity, the
  `_osaurus-mobile._tcp` advertiser). v1 pairing (HPKE) is macOS 14+; no
  relay URLs until the relay is real; `MobileConnectLog` always logs to
  `~/Library/Logs/Osaurus` because Intel ships Debug builds.
- **Stage 2 (2026-11-03):** the Secure Channel (`/secure/session`, the
  `/secure/call` decrypt step before the access gate, the response
  encryptor in the server pipeline). Owner routes open to the paired phone;
  sealed bodies stay out of Insights. The handshake signs with the v1
  `agentIndex` key until stage 7.
- **Stage 3a (2026-11-03):** phone runs (upstream `DetachedPhoneRuns`,
  `VoiceCallReplies`): a run named with `osaurus_run_id` outlives its
  connection and is rejoined (`/runs/{id}/events`) or stopped
  (`/runs/{id}/stop`); voice-call turns ask for a short spoken answer; the
  phone's runs use its picker's model options. The phone's request fields
  are decoded, never encoded. Stage 3 is split in three (3a runs, 3b
  continuing Mac chats, 3c image jobs) because Intel lacks most of the chat
  hooks 3b needs.
- **Stage 3b (2026-11-03):** continuing Mac chats (`osaurus_session_id`,
  `osaurus_create_session`): the rest of upstream's
  `RemoteSessionContinuation` on Intel's `ChatSessionsManager`, the run's
  turns built from its stream (`PhoneRunTranscript`), the Mac's send held
  while the phone replies, `PhoneChatHandoff` and its Settings → Mobile
  switch, the iPhone badge (#3135), the `share_artifact` wording (#3135).
  #3070 holds by construction: the phone's messages are saved as sent.
  Also fixed a race from 3a: a detached run could be marked finished
  before its last queued frames, which a replay then lacked.
- **Stage 3c (2026-11-03):** phone image jobs on `/images/generations`
  (cloud models; on-device ones are 501 on Intel): `osaurus_job_id`
  detaches a streamed job, rejoined at `/images/jobs/{id}/events`, the
  same id again follows the job instead of billing a second one, and only
  the owner on the channel may cancel it; `osaurus_session_id` /
  `osaurus_create_session` append the exchange to a Mac chat
  (`RemoteSessionContinuation.appendImageExchange`). Stage 3 is complete.
- **Stage 4 (2026-11-03):** the real `RelayTunnelManager` (upstream's
  current file replaced the older excluded copy; the stub is gone), signing
  with the v1 agent key until stage 7. The tunnel comes up with the server
  in `AppDelegate` and closes when it stops; a key rotation moves it.
  **Intel differences (Renée's call):** Reach From Anywhere starts off, and
  per-agent tunnels saved by another build are turned off once
  (`IntelNetworkExposure.resetSavedRelaysOnce`). Also upstream's 63-byte
  Bonjour instance names, and `PairingHardeningTests` enabled.
- **Stage 5 (2026-11-03):** owner redeem only (Renée's choice):
  `OwnerDeviceAccessHost` and the owner branch of `POST /pair-invite`, v1
  agent keys, macOS 14+ (HPKE; `501` on Ventura). Mac-to-Mac discovery
  (`BonjourBrowser`), the invite deep link and `/pair` moved to
  `W-workspaces-sharing`; workspace and invite requests on `/pair-invite`
  answer `501`.
- **Stage 6 (2026-11-03):** Osaurus ID: upstream's `OsaurusIDService`,
  `OsaurusIDSessionStore` (Keychain `ai.osaurus.id` / `session-token`) and
  the Identity page's Osaurus ID card. The router client's `/id/*` calls
  use the stored session token (they fell back to wallet signing).
  Upstream's newer action button styles (loading spinner, compact size)
  came with it; the regular size is unchanged. The one-argument
  `onChange` keeps it on macOS 13.
- **Stage 7 (2026-11-03), item complete:** v2 device-scoped agent keys
  (`AgentKeyPath`, `Agent.agentDeviceScope`) for new and rotated agents,
  existing v1 addresses unchanged, every derivation site on the path, the
  lossless scope repair, the bundle import rule; upstream's
  `OsaurusKeychainGroup` and master-key dual-write, dormant (no app declares
  the group, as upstream ships it). The agent editor now keeps the scope on
  save.

### Release 1.0.64 (build 102)

Published 2026-12-26 from `497b76004` (app code of build 101, `cc49a0b04`; full suite 8318). 123,792,268 bytes, SHA-256 `9ee0b7d266a4b46197dd6987ddbbda4f36ad20b31ce3b601ae0ef8904810006c`. Checked after publishing: the download is the signed zip, the EdDSA signature is valid for the app's own public key, strict codesign, x86_64, minos 13.0, feed live. Tested on Sonoma only; the notes say so (`VENTURA_TEST_LIST.md`). Next build must be above 102.

### Rosy candidate 1.0.64 (build 101)

Cut 2026-12-25 from `cc49a0b04` (full suite 8318): build 100 plus cards made from tool results and the one-argument `onChange` fixes. Same checks as build 100, all passed. SHA-256 `2c09c1d9cc575427e409a20471cd6b04362725e3baea0ef105877e0f23c370ab`. Test DI and DJ in `ROSY_BUILD_88_SHORT_LIST.md`.

### Rosy candidate 1.0.64 (build 100)

Cut 2026-12-25 from `79819e64f` (full suite 8306): build 99 plus file cards from the working folder, the "Notifications are off" note, `time-intel` retired, the small fixes (DG) and large folders (#3816). Same checks as build 99, all passed. SHA-256 `f9a02b8bc913572902e951f8f66452c1ba31e2819e82829f621d71a152e1db18`. Test DD-DH in `ROSY_BUILD_88_SHORT_LIST.md`.

### Rosy candidate 1.0.64 (build 99)

Cut 2026-12-25 from `8e18eda95` (full suite 8271): build 98 plus composer messages queued during a run, Allow on approval notifications, the first notification waiting for macOS's permission answer, the Subagents page text and the About label. Same checks as build 98, all passed. SHA-256 `d1cd1c90c9c6192761ef68e28cd47dd57387129b5d87ccd296b5d4aee26bbaf7`. Test from `ROSY_BUILD_88_SHORT_LIST.md`, DA/DB first.

### Rosy candidate 1.0.64 (build 98)

Cut 2026-12-24 from `4bed7958d` (full suite 8270): build 97 plus on-demand built-ins (`add_skill`, `update_skill`) admitted for agents with a saved tool list, and a real Save button in Generation Overrides. Same checks as build 97, all passed. SHA-256 `a1dafad9df8d196feaeea7c7f116671f4176adffe1b5ab76c0ff6378f3a94657`. Test from `ROSY_BUILD_88_SHORT_LIST.md`, CX/CY first.

### Rosy candidate 1.0.64 (build 97)

Cut 2026-12-24 from `8f6223510` (full suite 8268, display on): build 96 plus Open Settings showing the right agent in a reused window (upstream's `pendingAgentDetailId`), declined tool calls drawn as failed, and plugin/MCP tools refused when their name belongs to a built-in (differs from upstream, see `INTEL_PLUGIN_PUBLISHING.md`). Same checks as build 96, all passed. SHA-256 `4d155da83af5fbf4aa4c7842c3520215481d6f14c03323a7f67f5e5211552bca`. Test from `ROSY_BUILD_88_SHORT_LIST.md`, CU/CV/CW first.

### Rosy candidate 1.0.64 (build 96)

Cut 2026-12-24 from `80282f00b` (full suite 8259, hosted scroll tests run with the display on): build 95 plus settings search landing on grouped rows and slow pages, a search-focus safeguard, and built-in tools no longer hidden by a leftover per-tool "off" (as upstream). Same checks as build 95, all passed. SHA-256 `9ccaf615883c3dd7473d4aed5e41d4d05e8e845b57c8470ea7f89ae207ac7116`. Test from `ROSY_BUILD_88_SHORT_LIST.md`, CO/CT/CS first.

### Rosy candidate 1.0.64 (build 95)

Cut 2026-12-24 from `a1f7b647a` (full suite 8243): build 94 plus its Rosy fixes (search landing on the agent page, first typed character, memory-scope ownership check) and the signed skill catalog switched on. Version, x86_64, minos 13.0, Sparkle key, signature before and after unzip, symlinks, bundled CLI and catalog trust file all checked. SHA-256 `3de4efab474ea77bd034049143af37a170eb57afc841f403c4539462c9fd4e55`. Test from `ROSY_BUILD_88_SHORT_LIST.md`, CO–CR first.

### Rosy candidate 1.0.64 (build 94)

Cut 2026-12-17 from `994915f70` (code `1b8c7a0b1`): build 93 plus its Rosy fixes (Osaurus Cloud image refusals by wording, billing card back to upstream's, in-chat prompt cards mounted, Advanced switches, search landing, Lessons Show Me), the default-model fix and the per-agent Memory scope. Archive `Osaurus-Intel-RC-1.0.64-94-2026-12-17.zip`, SHA-256 `b70801b8…c7a366`. Full suite 8233 passed. Test list: `ROSY_BUILD_88_SHORT_LIST.md` items CF–CN first. Next build number > 94.

## Rosy candidate 1.0.64 (build 93)

Cut 2026-12-16 from `73c003b32` (code `23cb06c06`): build 92 plus the fixes from its Rosy run (Advanced-tab saves, Memory switch, search landing, Lessons window, Delete All Data tabs, Osaurus Cloud image refusals, Stop replay, clarify badge, picker, cosmetics, memory backfill and superseded values). Archive `Osaurus-Intel-RC-1.0.64-93-2026-12-16.zip`, SHA-256 `d78a6470…6edfad`. Full suite 8188 passed. Test list: `ROSY_BUILD_88_SHORT_LIST.md` items BS–CE first. Next build number > 93.

## Rosy candidate 1.0.64 (build 92)

Cut 2026-12-16 from `80a378fe6` after round 2 of the optional 1.x picks (#3761 skills catalog, off until a signed index and key are published; #3795; #3697 agent page; Wrapped; trimmed Lessons). Archive `Osaurus-Intel-RC-1.0.64-92-2026-12-16.zip`, SHA-256 `3ae20fe7…4337b1`. Full suite 8133 passed. Test list: `ROSY_BUILD_88_SHORT_LIST.md` items A–BR. Next build number > 92.

## Rosy candidate 1.0.64 (build 91) — 2026-12-16

Built from `dc1fd31ce`: build 90 plus the #3748 picker re-render fix (audit "Batch 9 notes"). Full suite 7952 passed. Archive `Osaurus-Intel-RC-1.0.64-91-2026-12-16.zip` (SHA-256 `857dee5f…087226`). Test list `ROSY_BUILD_88_SHORT_LIST.md` A–BG. Next build number > 91.

### Rosy candidate 1.0.64 (build 90) — 2026-12-16

Built from `6b2218bbe`: build 89 plus batch 8 (#3791 Privacy Filter boundaries, #3792 passive approval panel, #3801 Accessibility grant, #3788 Esc routing (idle Esc no longer closes the chat window), #3790 zh-Hans part; see the audit's "Batch 8" section). Full suite 7949 passed. Archive `Osaurus-Intel-RC-1.0.64-90-2026-12-16.zip` (SHA-256 `3617daaf…378f5c`). Test list `ROSY_BUILD_88_SHORT_LIST.md` A–BF. Next build number > 90.

### Rosy candidate 1.0.64 (build 89) — 2026-12-16

Built from `0fd766400`: build 88 plus the calibrated memory floors (`MEMORY_1X_UPGRADE_PLAN.md`) and Nano Banana 3 (#3703, chat path). Full suite 7936 passed. Archive `Osaurus-Intel-RC-1.0.64-89-2026-12-16.zip` (SHA-256 `053d7e76…ed09fb`) on the build Mac's Desktop; test list `ROSY_BUILD_88_SHORT_LIST.md` items A–BB (the file covers 89). Next build number > 89.

### Rosy candidate 1.0.64 (build 88) — 2026-12-15

Built from `6eec0ddfa` with `scripts/build/build_rosy.sh` (Debug, thin x86_64, macOS 13.0 minimum): release 1.0.63 plus the memory upgrade (#3693), the 2026-12-04 audit leftovers, every Port row of the 2026-12-14 audit (batches 1–4) and Renée's picks (small wins pack, #3707, #3775). Full suite 7932 passed. Archive `Osaurus-Intel-RC-1.0.64-88-2026-12-15.zip` (SHA-256 `1572aa9f…6265cc`) on the build Mac's Desktop; checks and test list in `ROSY_BUILD_88_SHORT_LIST.md` (items A–AZ). Next build number > 88.

### Rosy candidate 1.0.62 (build 66) — 2026-11-03

Built from `5a5789a05` with `scripts/build/build_rosy.sh` (Debug, thin
x86_64, macOS 13.0 minimum, SDK 27.2): everything since 1.0.61, that is
`W-server-api` stages 6–8 and `W-identity-mobile` 1–7. Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-66-2026-11-03.zip` in the main
checkout (87,475,678 bytes, SHA-256 `681db193…64e1`); ZIP valid, six framework
symlinks kept after unpacking, strict codesign, canonical `~/.osaurus`,
Sparkle key `bYYJJqFx…`. Not launched on the build Mac (macOS 27.2 beta
26B5086k). The public release needs build 67 or higher. Rosy steps: "Release
candidate 1.0.62 (build 66)" in the Rosy retest checklist.

### Public release 1.0.62 (build 75) — 2026-11-28

Cut with `BUILD_NUMBER=75 scripts/release/cut_intel_release.sh 1.0.62` from
`f2a4e692a`: Rosy build 74's code plus the About line (upstream 0.25.33);
builds 66–74 were its candidates. Notes: `RELEASE_NOTES_INTEL_1.0.62.md`.
Rosy: build 74 passed (`ROSY_BUILD_74_SHORT_LIST.md`; iPhone pairing not
tested); build 75 itself was not launched. Verified after publishing: release
not draft or prerelease; the downloaded `Osaurus-Intel-1.0.62.zip`
(115,684,497 bytes, SHA-256 `5e2a9cd4…9b9942b`) equals the local zip and the
appcast `length`; strict codesign after unpacking, x86_64, minimum macOS 13.0,
canonical `~/.osaurus`, CLI prints `Osaurus 1.0.62 (75)`; the live feed serves
build 75 and its `edSignature` verifies (CryptoKit, public key only) against
the app's `SUPublicEDKey`, the same key as 1.0.61. Appcast commit `45017f8e1`.
**The next release needs a build number above 75.** Note: the script refuses
untracked files; `.claude/` is now in this clone's `.git/info/exclude`. Open
after it: `W-ventura-polish` (3), `W-1-0-small-fixes` leftovers, the Intel
`ToolRegistry` `@MainActor` follow-up.

### Rosy candidate 1.0.62 (build 74) — 2026-11-28

Built from `82c4f4bc7` with `scripts/build/build_rosy.sh` (Debug, thin x86_64,
macOS 13.0 minimum): build 73 plus the web search grant fix, the chat title
fix, `W-ventura-polish`, `W-1-0-small-fixes` and the loopback-only sign-in
listener. Full suite on that commit: 7,163 passed (6 known issues). Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-74-2026-11-28.zip` (115,648,740
bytes, SHA-256 `d5b716c1…bc3a4b`), copied to the build Mac's Desktop; strict
codesign before and after unpacking, 6 framework symlinks kept, app and CLI
x86_64 minos 13.0, CLI through a `PATH` symlink prints `Osaurus 1.0.62 (74)`,
canonical `~/.osaurus`, Sparkle key matches. Not launched on Ventura. Test from
`ROSY_BUILD_74_SHORT_LIST.md`; it is the intended last candidate before the
public release. Next build number > 74; the release needs >= 75 plus the signed
plugin publish.

### Rosy candidate 1.0.62 (build 73) — 2026-11-28

Built from `83b2cdf94` with `scripts/build/build_rosy.sh` (Debug, thin x86_64,
macOS 13.0 minimum): build 72 plus the Rosy fixes from the same day (readable
pill menus, chat title budget 256, `osaurus` finds its libraries and its
version, the Ventura control sweep, the `ToolRegistry` lock, a Done button on
the Share Agent placeholder). Tests: full suite 7127 on `af0c2068c` with 7
Vision OCR failures that passed on rerun (72 / 72 with the UI guards, after the
Share Agent change); CLI 18 Swift Testing + 24 XCTest. Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-73-2026-11-28.zip` (115,527,163
bytes, SHA-256 `aef64e40…a611ea`), copied to the build Mac's Desktop; strict
codesign before and after unpacking, 6 framework symlinks kept, app and CLI
x86_64 minos 13.0, CLI run through a `PATH` symlink prints `Osaurus 1.0.62
(73)`, canonical `~/.osaurus`, Sparkle key matches. Not launched on Ventura.
Test from `ROSY_BUILD_73_SHORT_LIST.md`. Next build number > 73; a public
release needs >= 74 plus the signed plugin publish.

### Rosy candidate 1.0.62 (build 72) — 2026-11-28

Built from `4b99b2dbc` with `scripts/build/build_rosy.sh` (Debug, thin x86_64,
macOS 13.0 minimum). Everything since build 71 (`94544e537`): harness runtimes
stages 4–6 (complete), privacy filter stages 3–6 and `ForcedToolChoiceGate`
(complete), Computer Use composer chip (complete), image/video subagent kinds
(W-subagents complete), #2835 Apple app groups, `W-tool-list-growth`, the
template setup wizard, and the first Rosy build with the `osaurus` CLI in
`Contents/Helpers`. Full suite on the code tip (`939fcb7da`): 7,111 passed (6
known issues). Archive `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-72-2026-11-28.zip`
in the main checkout (115,493,701 bytes, SHA-256 `b70dd6f6…6e43b46e46`); strict
codesign before and after unpacking, 6 framework symlinks kept, app and CLI
x86_64 with minos 13.0, canonical `~/.osaurus`, Sparkle key matches
`App/osaurus/Info.plist`. Not launched on Ventura. Build 71 was never tested;
this replaces it. Test from `ROSY_BUILD_72_SHORT_LIST.md` first. Next build
number > 72; a public release needs >= 73 plus the signed plugin publish (now
including `osaurus.xlsx` / `osaurus.pptx`).

### Rosy candidate 1.0.62 (build 71) — 2026-11-27

Built from `94544e537` with `scripts/build/build_rosy.sh`: build 70 plus the
six Dev-Mac pass fixes and the launch auto-start of a set-up sandbox. Full
suite on that commit: 6,859 passed (6 known issues). Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-71-2026-11-27.zip` in the main
checkout (100,815,092 bytes, SHA-256 `673fc0c5…eea34c`); strict codesign before
and after unpacking, 6 framework symlinks kept, x86_64, minimum macOS 13.0,
canonical `~/.osaurus`, Sparkle key matches `App/osaurus/Info.plist`. Not
launched on Ventura. Test from `ROSY_BUILD_71_SHORT_LIST.md` first. Next build
number > 71; a public release needs >= 72 plus the signed plugin publish.

**Testing on Ventura (2026-11-27).** The owner tests by hand on Rosy.
- The Claude desktop app's computer use needs macOS 14, so it cannot run on
  Rosy (owner's finding).
- A virtual machine was considered and set aside (29 GB free on the build Mac;
  about 40–60 GB wanted). If revisited: arm64 Ventura only, 13.4 or later on an
  M4 host, with the x86_64 app under the guest's Rosetta (not confirmed for a
  Ventura guest; Ventura's Rosetta is believed to lack AVX).
- **Keep the build Mac on macOS 27.** Apple says that from macOS 28, Rosetta
  is only for certain older games (support.apple.com/102527); our x86_64 test
  gate and dev-app runs depend on it.

### Rosy candidate 1.0.62 (build 70) — 2026-11-26

Built from `d87400b4a` with `scripts/build/build_rosy.sh` (Debug, thin x86_64,
macOS 13.0 minimum). Everything since build 69 (`2710e77fc`): stage 5d
complete (provider slices 5–10), subagents stages 3–6 (`spawn_agent`, UI,
waves, background spawn), stage 6 declined-verdict ports (batches A–D, incl.
agent delete-all-data), settings search entries, harness runtimes stages 1–3
(not wired), Seatbelt sandbox stages 1–5, background runs stage 3
(unattended approvals), Computer Use stages 1–4 (off by default, no UI),
privacy filter stages 1–2 (rules only, not wired), owner decisions 1 and 3
(browser origins refused on local routes, Settings row; stopped workers report
back). Combined suite 6,848 passed on the final code tree. Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-70-2026-11-26.zip` in the main
checkout (100,777,071 bytes, SHA-256 `78865dfe…b4a9e8e8`); strict codesign
before and after unpacking, 6 framework symlinks kept, canonical `~/.osaurus`,
Sparkle key matches `App/osaurus/Info.plist`. Not launched on Ventura. Build 69
was never tested; this replaces it. Rosy steps: every checklist section marked
"Not in candidate 69" plus the build 69 ones (2026-11-18, 2026-11-19), most
important first: Provider slice 3 (Codex GPT-5.6 Lite), Provider slice 1
(Router billing), Local server browser refusal, Stage 6 batches A–B (agent
data deletion, throwaway agents only).

**Stopped 2026-11-26 (break).** Held back, not in this build: harness runtimes
stage 4a (branch `worktree-agent-a80f9307657960243`, local only; its worktree
was removed in the 2026-11-26 cleanup, recreate it with `git worktree add`;
filtered run only; must ship with stage 5's runtime picker because it removes the
`claude-code/*` models). Next: harness 4b–6, Computer Use stages 5–6, privacy
filter stages 3–6, the small leftovers (#2647 items 3/5/6,
`sandbox_secret_set`, Apple app groups, Document Builder, CLI in Rosy builds,
media subagent kinds), then goal 2 (1.x by pick). Next build number > 70.

### Rosy candidate 1.0.62 (build 69) — 2026-11-19

Built from `2710e77fc` with `scripts/build/build_rosy.sh` (Debug, thin x86_64,
macOS 13.0 minimum): everything since candidate 68 (`541cd7a06`): stage 5c
engine slices 2–8 (complete), `W-declarative-config` stages 1–5 (complete,
`osaurus_config` replaces `orchestrator_config`), `W-agent-templates`,
`W-osaurus-bundles`, stage 5d provider slices 1–4 (Router billing, wire
safety, Responses parity including the Codex Lite namespace payload,
discovery and connect), `W-subagents` stages 1–2 (plumbing only, nothing
visible), `W-cli-build` (the CLI is not shipped in Rosy builds). Full suite
5,957 tests passed on the final tree. Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-69-2026-11-19.zip` in the main
checkout (96,964,965 bytes, SHA-256 `b9af67f1…3b270fb2e8`); strict codesign
before and after unpacking, framework symlinks kept, canonical `~/.osaurus`,
Sparkle key `bYYJJqFx…` (matches `App/osaurus/Info.plist`). Not launched on
the build Mac. Rosy steps: the checklist sections dated 2026-11-18 and
2026-11-19 (marked "Not in candidate 68"); start with **Provider slice 3**
(Codex GPT-5.6 Lite) and **Provider slice 1** (Router billing). Candidate 68
was never tested; its sections (2026-11-11 to 2026-11-13) still apply.

**Stopped 2026-11-19 (weekly usage at 60%).** Saved, not in this build:
`W-subagents` stage 3 (`spawn_agent`, `AgentDelegationDispatcher`) on local
branch `wip-stage3-s23` (WIP, never compiled; where it stopped is in
`W_SUBAGENTS_PLAN.md`). Next, in order: finish subagents stage 3; stage 5d
slices 5–10; the other big Classic items (settings redesign, harness
runtimes, background runs stage 3, Seatbelt sandbox, privacy filter, Computer
Use); stage 6. An owner decision on browser access to the local HTTP routes
is pending (asked 2026-11-18; see the session notes before changing it).

### Rosy candidate 1.0.62 (build 68) — 2026-11-13

Built from `541cd7a06` with `scripts/build/build_rosy.sh` (Debug, thin
x86_64, macOS 13.0 minimum): everything since candidate 67 (`5f67afc1d`),
that is `W-cov-reaudit` 4–5b, 5a, 5c's Router `idempotency_key` and slice 1,
the Classic fixes (groups A–D), Anthropic thinking replay, per-agent
generation settings, the shared skills library, skill and Claude plugin
import, and the `file_read` OCR crash fix. Full suite 5,467 tests passed
before the build. Archive
`build/rosy-deploy/Osaurus-Intel-RC-1.0.62-68-2026-11-13.zip` in the main
checkout (93,396,646 bytes, SHA-256 `98d1ce06…16bff7`); ZIP valid, all six
framework symlinks kept after unpacking, strict codesign (before and after
unpacking), canonical `~/.osaurus`, Sparkle key `bYYJJqFx…`. Not launched on
the build Mac. The public release needs build 69 or higher and Renée's
signed plugin publish. Rosy steps: the checklist sections dated 2026-11-11
to 2026-11-13 in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.

**Paused 2026-11-13 (weekly usage limit), saved as WIP commits, not in this
build:** `W-cov-reaudit` 5c slice 2 (branch
`worktree-agent-a1f0309863791d06e`, WIP `d1687dcab`: Deny skips the rest of
the batch, unique call ids, mid-stream errors appended below streamed text;
untested) and `W-declarative-config` stage 1 (branch
`worktree-agent-acf5197986196bd17`, WIP `20e0cb64a`: the
`Configuration/Declarative` model and YAML with secret references; builds,
untested, touches `Package.swift`). Resume both from those branches; then 5c
slices 3+ and 5d.

### Plugin host safety (`W-plugin-reliability` stage 2a) — 2026-11-04

Intel's plugin host (`IntelPluginExecution`) now answers `http_request` and
`file_read` with upstream's code. Before this, Intel's own versions fetched
any address (localhost, the LAN, cloud metadata) and read any file path.

- **`PluginHostContext`** (`Services/Plugin/IntelPluginHostContext.swift`):
  upstream's per-plugin context, copied verbatim from `bce907045` for the
  parts that only need Foundation. That covers the registry and the
  thread-local plugin / agent scope, `http_request`, `file_read`, the rate
  limits, the bounded async bridges and the JSON helpers. Upstream's
  `PluginHostAPI.swift` stays compiled out; its database, inference and
  task-event parts come in later stages.
- **The old stand-in is gone.** `IntelScheduleConformers` had an empty
  `enum PluginHostContext` for background tasks. Its task-event serializers
  are now an extension of the real class, still returning `{}` until 2c.
- **`http_request`:**
  - The URL and every redirect are checked against upstream's SSRF
    blocklist: loopback, RFC 1918, CGN, link-local and cloud metadata,
    multicast, and IPv6 local and IPv4-mapped forms.
  - Redirects are followed by hand: 20 at most, and credentials are dropped
    when the origin changes.
  - 60 requests a minute per plugin and agent. Calls without a chat agent
    share one anonymous bucket, never the Default agent's.
  - 50 MB caps on the request and response, an `Osaurus/<version>
    Plugin/<id>` User-Agent suffix, and the global proxy.
  - Replies match upstream: lower-case header names, `body_encoding`, and
    typed errors (`dns_failure`, `tls_error`, …).
- **`file_read`:** upstream's contract, `{"path": …}` in and
  `{"data", "size", "mime_type"}` out, limited to `~/.osaurus/artifacts/`
  with a 50 MB cap. Intel's took a bare path and answered `{"base64",
  "size"}`. None of the five Intel registry plugins calls `file_read`, and
  `fetch` and `search` (the `http_request` users) only read `status` and
  `body`, so they keep working.
- **Dispatch:** upstream's 10-a-minute limit per plugin and agent.
- **Scope:** `IntelLoadedPlugin` calls `withTLSScope`. Intel's thread-local
  keys are now upstream's (`ai.osaurus.plugin.active` / `.agent`), so
  Intel's config, db and dispatch callbacks and upstream's trampolines read
  one scope. The loader sets `currentContext` during the handshake and
  registers the context once the load succeeds; teardown removes it.
- **Insights:** `http_request` and `file_read` calls are logged as plugin
  calls, as upstream does. Intel's other callbacks still aren't.

Tests:
- Upstream's `SSRFTighteningTests` and `PluginHttpRateLimitTests`, now
  included in the build.
- `IntelPluginHostSafetyTests`: artifact reads, refusals outside the
  artifacts folder (including `..`), the bare-path contract change, SSRF
  and a spent quota answering before any network call, the trampoline
  resolving the scoped plugin, and the shared scope.

Validation: the full interim gate passed 4,471 tests (only the known avatar
cache failure); package and tests also build for `x86_64-apple-macosx13.0`.
Classifiers: UNASSIGNED 0. No live `~/.osaurus` writes, Keychain identity
and `ai.osaurus.id` session-token mdat unchanged.

**Stage 2 plan** (each a short report and push, like `W-identity-mobile`):

| Stage | Scope |
|---|---|
| 2a | Host safety (this section) |
| 2b | Upstream's `PluginDatabase`: SQL guard, 100 MiB cap, teardown gate. Intel's plaintext `Tools/<id>/plugin.db` moves over. |
| 2c | Dispatch and task events: `planDispatch` (requested tools), task events to plugins, `list_active_tasks`, cancel, interrupt, draft, `get_active_agent_id` |
| 2d | Inference: `complete` on upstream's contract, `complete_stream` / `complete_cancel`, `embed`, `list_models` |
| 2e | Load lifecycle, in four steps (2026-11-05; all done 2026-11-06): **2e-1** upstream's `ExternalPlugin` / `ExternalTool` / `PluginManifest` and load checks (compatibility enforcement included); **2e-2** the crash-loop guard, quarantine, superseded-plugin skip and first config delivery (ABI probe, per-agent config, agent add / remove); **2e-3** upstream's per-agent `PluginConfigView`; **2e-4** the out-of-process host (`PluginProcessHost` + `PluginHost/main.swift`, off by default upstream) |
| 2f | Routes, web mounts and the plugin tunnel (done 2026-11-06) |
| 2g | (done 2026-11-06) The repository installer (`OsaurusRepository`: install integrity, TOFU key pinning) against the Intel plugin index. Renée chose upstream's **signed** path (2026-11-06), in three steps: **2g-1** the package at upstream, installing the build's own architecture; **2g-2** a script in `intel-plugins/` that zips, minisign-signs and writes the spec files (Renée holds the key and publishes `reneezmp/osaurus-intel-plugins`); **2g-3** the app on upstream's installer and registry, and existing flat installs moved to `Tools/<id>/<version>/` |

**Found while doing it:** `PluginProcessHost` and `PluginHost/main.swift`
(upstream #2239, the killable out-of-process plugin host) were filed under
`W-skills-plugins-import`. They are plugin-host work, so `gap_features.py`
now files them under `W-plugin-reliability` (stage 2e).

### Plugin database (`W-plugin-reliability` stage 2b) — 2026-11-05

Plugins' `db_exec` / `db_query` now use upstream's `PluginDatabase`
(`Storage/PluginDatabase.swift`, upstream's file) through
`PluginHostContext.dbExec` / `dbQuery`. Before this, Intel's host kept
each plugin's data in a **plaintext** SQLite file,
`~/.osaurus/Tools/<id>/plugin.db`, with no SQL guard and no size cap.

- **Where and how:** `~/.osaurus/Tools/<id>/data/data.db`, encrypted with
  the storage key like every other Intel database. It opens lazily on the
  plugin's first SQL call. `ATTACH`, `DETACH` and `LOAD_EXTENSION` are
  refused, and the file is capped at 100 MiB (`PRAGMA max_page_count`; past
  it, writes fail with "database or disk is full"). Teardown waits for
  in-flight SQL before closing, so a straggling plugin thread can't reopen
  it.
- **Replies are upstream's:**
  - `db_exec` answers `{"changes", "last_insert_rowid"}`. Intel's answered
    `{"ok", "rows_affected", "last_insert_rowid"}`.
  - `db_query` answers `{"columns": [...], "rows": [[...]]}`. Intel's
    answered row objects, capped at 1,000.
  - Parameters are a positional JSON array. Intel also took named objects.
  - The `memo` plugin, the only Intel registry plugin that uses the
    database, passes replies to the model without parsing them, so it keeps
    working.
- **The one-time move** (`Storage/IntelPluginDatabaseMigration.swift`), on
  a plugin's first open:
  1. `sqlcipher_export` of the old file into a temporary encrypted file
     (`StorageMigrator`'s recipe).
  2. Every table's row count compared after reading the copy back with the
     storage key.
  3. A rename into place, then removal of the plaintext file and its
     journal.

  Any failure leaves the plaintext file untouched and fails the open: the
  plugin gets "Database not open" instead of an empty database, and the
  move is retried on its next call. If both files exist, the encrypted one
  wins and the old one is left alone, never merged.
- **Key rotation:** Intel already listed `Tools/<id>/data/data.db` in
  `StorageMigrator.databaseTargets()`, so rotation, the key-mismatch check,
  the orphan cleanup and plaintext export now cover plugin data. Intel has
  no `StorageMutationGate`, so two Intel adaptations replace upstream's
  epoch check:
  - `StorageExportService.performRotation` runs inside
    `PluginDatabase.withStorageMutation`. That closes every open plugin
    database and holds `storageMutationLock` until the new key is
    installed.
  - `PluginDatabase.open()` takes the same lock, so no plugin database
    reopens with the old key while files are rekeyed.
- **Gone from `IntelPluginExecution`:** the plaintext handles and Intel's
  own SQL binding.

Tests:
- Upstream's `PluginDatabaseSizeCapTests` and, from `PluginTests.swift`,
  its `PluginDatabaseTests` suite (in `IntelPluginDatabaseTests.swift`).
  The rest of `PluginTests.swift` is route matching and stays excluded
  until 2f.
- `IntelPluginDatabaseMoveTests`:
  - an old `memo` table moves in, encrypted, and is listed for rotation;
  - the outcome counts;
  - an existing encrypted file wins;
  - a broken old file stays untouched and fails the open;
  - the host context opens lazily and refuses SQL after teardown;
  - rotation's lock closes and the next call reopens.

Validation: the full interim gate passed 4,492 tests (only the known avatar
cache failure); package and tests also build for `x86_64-apple-macosx13.0`.
Classifiers: UNASSIGNED 0. No live `~/.osaurus` writes, Keychain identity
and `ai.osaurus.id` session-token mdat unchanged.

### Plugin dispatch and task events (`W-plugin-reliability` stage 2c) — 2026-11-05

Plugins' background-task callbacks are now upstream's, on
`PluginHostContext`, and Intel plugins receive task events. Before this,
Intel's host had its own minimal `dispatch` and `task_status`. It handed
plugins no-ops for cancel, interrupt, draft and clarify, an empty list for
`list_active_tasks`, and NULL for `get_active_agent_id`. Its task-event
serializers returned `{}`, and nothing delivered them.

- **`dispatch`** (upstream's `planDispatch` / `dispatch`):
  - Runs as the calling chat's agent, never the Default agent, and never a
    caller-supplied `agent_id` (warned once).
  - Empty prompts are refused. It honours an optional request `id`,
    `session_id` and `folder_bookmark`.
  - An optional `tools` list is limited to the plugin's own tools plus
    built-ins (`dispatchToolAllowedSet`; on Intel the plugin's tools come
    from `PluginManager.nativeHandle(for:)`).
  - 10 a minute per plugin and agent. A full queue answers
    `task_limit_reached`.
  - Logged in Insights. Held task events are released once the call
    returns.
  - Intel's own `folder_path` field and `dispatch_rejected` error are gone
    (upstream has neither). No Intel registry plugin calls `dispatch`.
- **`task_status` / `list_active_tasks`:** upstream's
  `serializeTaskState`: title, status, current step, the last 20 activity
  items, partial or final output, draft, summary and session id. Only the
  plugin's own tasks are visible. `taskStateDict` keeps Intel's state
  mapping (Intel has no `.queued`; `.completed(success:)` stands in for
  `.failed`) until `W-background-runs-sync`.
- **Cancel, interrupt, send-draft** act on the plugin's own tasks, as
  upstream. `dispatch_clarify` and `dispatch_add_issue` are upstream's
  reserved slots: logged, and `not_supported` for add-issue.
- **`get_active_agent_id`** returns the calling chat's agent, or NULL
  outside one.
- **Task events:**
  - `BackgroundTaskManager.emitPluginEvent` delivers started, activity,
    progress, clarification, completed, failed, cancelled, output and
    draft events to the plugin's `on_task_event`
    (`IntelLoadedPlugin.notifyTaskEvent`), with the task's agent in scope.
    The payloads are upstream's serializers, verbatim.
  - **Intel difference:** upstream gives each task its own serial queue,
    running alongside tool calls. Intel's host never runs a plugin's code
    concurrently, so events go through the plugin's one serial queue,
    after any tool call in progress. Order within a task is the same, and
    nothing is delivered after teardown.
- **Host table ownership:** the context owns the table again, through
  upstream's `buildHostAPI()` (freed with the context, after the plugin is
  destroyed). `buildIntelHostAPI` builds it.

Tests:
- **Now included:** upstream's `PluginHostAPITests` (SSRF, JSON, dispatch
  requests, task status, event serialization, dispatch rate limit, TLS,
  agent resolution, struct layout), `PluginGetActiveAgentIdTests` and
  `PluginDispatchToolSelectionTests`. Intel's copy of `TaskStateDictTests`
  is gone, since it lives in `PluginHostAPITests`. Intel's
  `appendLoadedTools` gained a default for its extra `fallbackPreflight`
  argument so upstream's calls compile.
- **Two upstream tests disabled** in `PluginDispatchToolSelectionTests`
  (`nonEmptyRequestedToolsLandInSessionStore`,
  `emptyRequestedToolsLeavesStoreUntouched`). They dispatch as
  `Agent.defaultId`, which `dispatchChat` refuses on upstream too
  (`BuiltInAgentGuard`), so they fail on both builds. This is an upstream
  test bug; report it with `W-report-issue`.
- **Still excluded:** `PluginAgentScopingTests` and
  `PluginClarifyEventTests` (they need `ExternalPlugin`, 2e; 2d checked),
  and `BackgroundTaskInterruptTests`
  (`MockChatEngine`, `W-background-runs-sync`).
- **`IntelPluginTaskEventTests`:** events reach `on_task_event` in order
  with the task's agent in scope, none after teardown; the host table
  carries upstream's task control (called through the table); dispatch
  without an agent is refused.

Validation: the full interim gate passed 4,587 tests (only the known avatar
cache failure; the two upstream-bug tests above are disabled, not failing);
package and tests also build for `x86_64-apple-macosx13.0`. Classifiers:
UNASSIGNED 0. No live `~/.osaurus` writes, Keychain identity and
`ai.osaurus.id` session-token mdat unchanged.

### Plugin inference (`W-plugin-reliability` stage 2d) — 2026-11-05

Plugins' model callbacks — `complete`, `complete_stream`, `complete_cancel`,
`embed`, `list_models` — now follow upstream's contract, on
`PluginHostContext` (`Services/Plugin/IntelPluginInference.swift`). Before
this, Intel's `complete` sent the plugin's messages straight to the engine
as a single model call (no agent prompt, no tools, its own `{"ok","content"}`
reply); `complete_stream` and `embed` answered `not_supported`,
`list_models` an empty list, and `complete_cancel` did nothing.

- **What plugins get (upstream's):**
  - `complete` answers a Chat Completions object (`chat.completion`, the
    model, `finish_reason`, `usage` when both counts are known,
    `generation_metrics`), plus `tool_calls_executed` and
    `shared_artifacts` when tools ran.
  - `complete_stream` sends upstream's chunks: `content`,
    `reasoning_content`, a `tool_calls` chunk (finish `tool_calls`) before
    each tool runs, a `role: tool` chunk with its result, `usage`, and a
    final finish chunk; it returns the aggregated result.
  - Endings: `max_iterations_reached` (with what ran), `clarify_requested`
    with the question (`complete`) or finish `clarify` (stream), the
    `complete` tool's summary as the answer, `output_token_limit`,
    `cancelled` (stream, with `stream_id` and `partial_content`), and
    `inference_error`.
  - `complete_cancel(stream_id)` stops a stream that passed that
    `stream_id`, through upstream's registry and cancellation handle.
  - At most two inference calls per plugin at once; the next answers
    `plugin_busy`.
  - The request's `agent_id` / `agent_address` are ignored (warned once);
    the call runs as the calling chat's agent. With an agent, its prompt
    and memory are added, its model, temperature and max tokens fill
    unset values, and `"tools": true` adds its tools (never the Default
    agent's). Without one: no prompt, only the request's own tools.
  - The plugin's instructions (the agent's override, or the manifest's)
    are appended to the system prompt.
  - Calls show in Insights (`/host-api/chat/completions`, `/embeddings`,
    `/models`, `DELETE /host-api/streams/<id>`) and in the notch's plugin
    activity.
  - The conversation is saved as a sidebar chat with the plugin's badge:
    one chat per `session_id`, updated each call; a new chat per call
    without one.
- **Intel differences:**
  - Upstream runs its own agent loop (`AgentToolLoop`) over its Responses
    engine. Intel's `ChatEngine` runs the tool loop itself, so the run
    reads its in-band markers, as `/agents/{id}/run` does. Context
    trimming and upstream's `context_overflow` /
    `empty_tool_task_completion` endings are the engine's; an engine
    failure is `inference_error`.
  - Upstream freezes the composed prompt and tools per `session_id`
    (`SessionToolStateStore`, not on Intel); Intel composes them each call,
    and memory rides the latest user message only.
  - `embed` runs Intel's CPU embedder, `potion-base-8M` (256 dimensions),
    the one the API's `/embeddings` serves. Upstream's is `potion-base-4M`
    (128) on MLX. `list_models` lists that embedder and the exposed remote
    models; Intel has no MLX models.
  - The saved chat is the plugin's messages as sent plus the run's turns,
    so the system prompt and memory block are never saved (upstream strips
    them with `InjectedContextSpans`). A call without a chat agent is saved
    under the Default agent (upstream: no agent). Intel's
    `ChatHistoryWriter` (`Storage/IntelChatHistoryWriter.swift`) writes to
    `ChatSessionsManager`.
  - Streamed tool arguments are not scrubbed: upstream's
    `SecretArgumentScrubber` only changes `sandbox_secret_set`, which
    Intel doesn't have.
- **Intel registry plugins:** `memo`'s `ask_model` tool is the only one
  that calls `complete`. It sends no model, so the call now uses the chat
  agent's model (Intel's old `complete` used `deepseek-v4-pro`) with the
  agent's prompt and memory. memo passes the reply to the model as it is,
  so it now relays upstream's `chat.completion` object instead of Intel's
  `{"ok","content"}`. It sends no `session_id`, so each call adds a sidebar
  chat with the memo badge, as on upstream.
- **Found while doing it (2c gap):** Intel's `PluginInstructionsResolver`
  was a stub that always returned nil, so the chat of a plugin-dispatched
  task never got the plugin's instructions, though `ChatView.send` asks
  for them. It is now upstream's resolver, reading Intel's loaded plugin.
- **Found while doing it (stale test copies):** this repo's copies of
  upstream's `PluginCompleteCancelTests` and
  `PluginDispatchInstructionsInjectionTests` predate `bce907045`; the old
  cancel test expects an unregistered stream id to be marked, which
  upstream's registry no longer does. Both now match `bce907045`. Other
  excluded upstream test files also differ from `bce907045`
  (`PluginAgentScopingTests`, `PluginClarifyEventTests`); refresh them
  from upstream when they are enabled. `PluginHostAPITests` differs on
  purpose (Intel's task states).

Tests:
- **Now included:** upstream's `PluginCompleteCancelTests` and
  `PluginDispatchInstructionsInjectionTests`.
- **`IntelPluginInferenceTests`** (a scripted engine): the `complete`
  object and usage; the engine request (stream, iteration cap of 120,
  tool starts, usage, extension fields stripped, no prompt without an
  agent); tool calls reported with the last text as the answer; the
  iteration cap; `clarify` and `complete` endings; engine failure;
  malformed requests; `plugin_busy`; stream chunk order; cancelling by
  `stream_id`; the stream's iteration cap; one growing sidebar chat per
  `session_id`; `embed` input checks; `list_models`; plugin instructions
  reaching the request.
- **Still excluded:** `PluginAgentScopingTests` and
  `PluginClarifyEventTests` (they need `ExternalPlugin`, 2e). 2e-1
  included `PluginAgentScopingTests`; `PluginClarifyEventTests` waits on
  `W-background-runs-sync` (`MockChatEngine`).

Validation: the full interim gate passed 4,619 tests (only the known avatar
cache failure); package and tests also build for `x86_64-apple-macosx13.0`.
Classifiers: UNASSIGNED 0. Keychain identity and `ai.osaurus.id`
session-token mdat unchanged. The first full run stopped partway (no
summary line, no crash report, in the unrelated `LoginShellPathTests`,
which passed in the 2c gate and on the rerun) and showed writes to
`~/.osaurus/activity/`: the installed Osaurus app was running and is the
only process holding those files, so the writes were its own activity log.
The rerun was complete, with no live writes. When the app is running
during a gate, check `lsof +D ~/.osaurus` before blaming the tests.

### Plugin loading, step 1 (`W-plugin-reliability` stage 2e-1) — 2026-11-05

A loaded plugin on Intel is now upstream's `ExternalPlugin`
(`Models/Plugin/ExternalPlugin.swift`, `bce907045`, no longer compiled out),
its tools are upstream's `ExternalTool`, and `PluginManager` (the `#else`
half of `Managers/Plugin/PluginManager.swift`) holds upstream's
`LoadedPlugin` / `FailedPlugin` / `PluginLoadError` and loads each dylib
with upstream's `loadPluginWithError`. Before this Intel had its own loader
(`IntelPluginLoader`, `IntelLoadedPlugin`, `IntelPluginTool`, its own copy
of the ABI structs and its own config / log callbacks in
`IntelPluginExecution.swift`), and `PluginManager.plugins` was always empty,
so every upstream screen that reads it showed nothing.

- **Load checks (upstream's):** v2 and legacy v1 entry points (v1 through
  the `osr_plugin_api_v1` prefix), the ABI table (required slots, every
  slot inside a loaded image), the manifest's `plugin_id` against the
  folder, empty / duplicate tool and route ids, `min_osaurus` and
  `min_macos` (compatibility enforcement), and routes shadowed by the web
  mount. A failure lands in `failedPlugins` with the decoded manifest, so
  the Plugins tab and the agent page's failed-plugin tab show it (Intel
  only logged it).
- **Load cycle (upstream's):** one reload at a time
  (`activeReloadTask`, `ensurePromptCatalogReady`), scan and `dlopen` off
  the main thread, only new dylibs opened on a plain reload, removed
  folders unloaded (`ExternalPlugin.shutdown()`, context teardown, tools
  and skills unregistered), duplicate ids refused, no `dlclose` (Intel
  used to `dlclose` everything and reload all plugins on every scan).
  Plugin skills (`skills/*SKILL.md`) register through upstream's
  `registerPluginSkill`, added to Intel's `SkillManager` without search
  indexing.
- **Host table:** the last Intel callbacks (`config_get` / `config_set` /
  `config_delete`, `log`, `log_structured`, `free_string`) are upstream's,
  so `PluginHostContext.buildHostAPI()` is upstream's table. Behaviour
  change: a call from a Default-agent chat is now anonymous for config,
  as upstream (`resolvedAgentIdOrNil`): it reads and writes nothing.
  Intel's callback used the Default agent's namespace. Only the retired
  `search-intel` plugin reads config, so no Intel plugin is affected.
- **Tools:** upstream's `ExternalTool` (XLSX overwrite refusal,
  `_secrets` / `_context`, accessibility isolation). Its default policy
  is upstream's: a plugin tool **asks before it runs** unless the manifest
  sets `permission_policy`. None of the Intel registry's manifests does,
  so `time`, `hello`, `fetch` and `memo` tools now show an approval card
  until the user allows them. Intel's `IntelPluginTool` ran them without
  asking.
- **Newly visible upstream UI:** with `plugins` filled, an agent's page
  shows a tab for each plugin with instructions, secrets, config, routes
  or a web app (`memo` has instructions), with upstream's per-agent
  instructions override; the Plugins tab's detail reads the manifest
  (secrets, tools); the chat history filter and `/sessions` list loaded
  plugins. Intel's own system-prompt "Plugin Instructions" block (upstream
  adds plugin instructions only to plugin-started runs) now uses that
  override through `PluginInstructionsResolver`.
- **Unloading on Intel:** upstream never `dlclose`s (stale pointer
  authentication on Apple Silicon when a path is reloaded) and never needs
  to, because each version gets its own folder. Intel's installer rewrites
  `Tools/<id>/plugin.dylib` in place, and dyld returns a still-open image
  instead of reading the new file, so Intel `dlclose`s after
  `shutdown()` on x86_64 only (no pointer authentication there; the
  arm64 test build keeps upstream's behaviour). The installer
  (`PluginRepositoryService`, Intel's) now unloads the plugin
  (`PluginManager.unloadForReinstall`) before writing, and writes the
  dylib and manifest atomically, so nothing runs from a file being
  replaced. Before this the old file was overwritten while still mapped.
- **Intel keeps:** its folder layout (`Tools/<id>/manifest.json` and the
  dylib; upstream's `Tools/<id>/<version>/` with receipt and consent comes
  with the installer, 2g), the Apple Silicon capability check on
  `manifest.json` before any `dlopen`, its capability buckets for the
  Plugins tab, its superseded list, and the `OSAURUS_INTEL_PLUGIN_*`
  launch diagnostics.
- **Shims** (`Services/Plugin/IntelPluginShims.swift`): `ExternalPlugin`
  names `AccessibilityManager.serialQueue` (the Computer Use driver,
  `W-computer-use`) and `CrashReportingService.recordBreadcrumb` (Sentry,
  not shipped on Intel). The shim gives the queue upstream's label and
  drops breadcrumbs. Delete each when its upstream file is ported.
- **`PluginProcessHost.swift`** (upstream's) is compiled now because
  `ExternalPlugin` calls it; it stays off (no helper binary, flag off)
  until 2e-4.
- **`PluginManagerProtocol`** (Intel-only) now takes a `SharedArtifact`,
  and `notifyArtifactHandlers` is upstream's (Intel's was a no-op).

**Found while doing it:**
- Intel's stand-in `SemanticVersion` (`IntelAgentConformers.swift`)
  shadows `OsaurusRepository.SemanticVersion` inside OsaurusCore and had
  no `CustomStringConvertible`, so upstream's `min_osaurus` error printed
  `SemanticVersion(major: 0, …)`. It now has the string form; merging the
  two types is a follow-up (the Intel one also parses `"1"` and `"v1.2"`).
- `ToolsPaths.toolsRootDirectory()` (OsaurusRepository) resolves to the
  live `~/.osaurus/Tools` unless `ToolsPaths.overrideRoot` is set; it
  ignores `OSAURUS_TEST_ROOT`. Upstream's crash-loop guard writes its
  marker and quarantine files through it, so 2e-2 must route them through
  Intel's `OsaurusPaths` (as `PluginManager.toolsRootDirectory()` does
  now) or tests would write to the live folder
  (`TEST_STORAGE_SAFETY.md`).
- Upstream's `PluginClarifyEventTests` needs `MockChatEngine` and the
  `waitingForInput` task status; it stays excluded with
  `BackgroundTaskInterruptTests` (`W-background-runs-sync`).

Tests:
- **Now included:** upstream's `PluginAgentScopingTests` (config dedup,
  TLS scope, secret merging, config cap), `PluginAbiHandshakeTests`,
  `PluginCompatibilityEnforcementTests`, `PluginHostFreeStringTests`,
  `PluginLogStructuredTests`, `PluginShutdownRaceTests`,
  `PluginMainThreadResponsivenessTests`, and upstream's full
  `PluginLoaderAbiValidationTests` (Intel's trimmed copy is gone).
- **Intel tests moved to upstream's types:** `IntelPluginTaskEventTests`
  (an `ExternalPlugin`; a plugin's own tools in its dispatch allowed set),
  `IntelPluginSecretsTests` (config through `PluginHostContext`, the
  Default agent anonymous, injection through a real `ExternalTool`,
  plugin tools ask by default, load checks through `PluginManager`),
  `IntelPluginHostSafetyTests` (config through the host table).
- One-off check (not committed): the real `time`, `hello`, `memo` and
  `fetch` sources built for the build Mac's arch, copied into a test root,
  loaded through `PluginManager.loadAll`: all four loaded with their
  tools, `get_current_time` and `hello` answered through `ToolRegistry`,
  `memo_save` / `memo_list` round-tripped through the plugin database,
  removing a folder unloaded that plugin and its tools; an in-place
  reinstall (`unloadForReinstall`, atomic write, `loadAll`) brought
  `hello` back working; a copy under the wrong folder name failed with
  upstream's identity message and kept its manifest name.

Validation: the full interim gate passed 4,720 tests in 592 suites (only
the known avatar cache failure); package and tests also build for
`x86_64-apple-macosx13.0`. Classifiers: UNASSIGNED 0 (`ExternalPlugin.swift`
dropped from `classify_gated.py`, no longer gated). No live `~/.osaurus`
writes, Keychain identity and `ai.osaurus.id` session-token mdat unchanged.

### Plugin loading, step 2 (`W-plugin-reliability` stage 2e-2) — 2026-11-06

Upstream's crash-loop guard, superseded-plugin skip and first config
delivery, in Intel's `PluginManager` (the `#else` half of
`Managers/Plugin/PluginManager.swift`), copied from `bce907045`.

- **Crash-loop guard (upstream's):** every new dylib is opened inside the
  `Tools/.currently_loading` marker (durable write: tmp, fsync, rename,
  directory fsync), and so is the first-delivery probe below. A marker
  left by a crash is promoted to `Tools/.quarantine` at the next scan; a
  quarantined plugin is not opened and fails with upstream's "Plugin
  quarantined after a crash during load" message. A row records the
  plugin version and host build (`CFBundleVersion`); when either changed,
  the scan releases the row for one try, and a second crash re-quarantines
  with the new stamp. Retry (`removeFromQuarantine`) clears one row.
- **Intel layout:** the version a row is stamped with is upstream's
  version folder when there is one, else `manifest.json`'s `version`
  (`installedVersion(forPluginId:)`), so updating a flat Intel plugin
  releases its row. `extractPluginId` reads both `Tools/<id>/plugin.dylib`
  and `Tools/<id>/<version>/plugin.dylib`. The scan stays Intel's
  (`scanToolsDirectory`: `manifest.json`, capability check, then upstream's
  quarantine check and dylib); `toolsDirectoryURLsWithFailures` is
  upstream's signature over it. Every path goes through
  `PluginManager.toolsRootDirectory()` (`OsaurusPaths`), never
  `ToolsPaths` (`TEST_STORAGE_SAFETY.md` rule 11).
- **Superseded plugins (upstream's):** `excludeSupersededPlugins` drops
  them before any `dlopen`; the list is upstream's (`osaurus.search`,
  `osaurus.browser`, the eight Apple app plugins) plus Intel's retired
  `search-intel`; `nativeSettingsTab` points at the native replacement
  (`search-intel` → Search).
- **First delivery (upstream's `runFirstDeliverySweep`):** off the main
  thread after each load, per plugin: the ABI probe
  (`__osaurus_abi_probe__`) inside the marker, then each agent's config
  (`deliverInitialConfig`: agent value over the Default agent's, then the
  field default, filtered to the manifest's `config` keys). None of the
  Intel registry plugins implements `on_config_changed`, so for them both
  are no-ops.
- **Agent lifecycle:** Intel's `AgentManager` now posts upstream's
  `.agentAdded` (from `add`) and `.agentRemoved` (from `delete`), with
  `userInfo["agentId"]`. `PluginManager` delivers config to every plugin
  for a new agent, and `delete` awaits
  `tearDownPluginsForRemovedAgent` (routed plugins get
  `tunnel_url=""` while the agent's keys still exist) before sweeping the
  agent's plugin keys, as upstream. Intel's `delete` is not main-actor
  isolated, so `.agentRemoved` may arrive off the main thread; upstream's
  observers use the main queue.
- **Plugins tab:** a plugin that failed to load (quarantined included) is
  shown as installed with its error and upstream's Retry / Uninstall
  buttons. Intel's registry list showed any plugin that wasn't loaded as
  not installed.
- **Left for stage 2f:** the relay tunnel half of the sweep and agent
  snapshot (pushing a connected tunnel URL to routed plugins,
  `observeTunnelStatus`, reconnect redelivery). `lastPushedTunnelURL` and
  `pushTunnelURL` are in, for the agent-removed teardown.

Tests:
- **Now included:** upstream's `PluginCrashLoopGuardTests`,
  `PluginQuarantineUpgradeTests`, `PluginSupersededSkipTests`,
  `AgentLifecycleConfigResolutionTests` (teardown before the key sweep,
  resolution policy).
- **Still excluded:** `AgentManagerLifecycleNotificationTests` (it also
  tests restoring a legacy agent backup, which Intel's `AgentManager`
  doesn't have).
- **`IntelPluginCrashLoopTests`:** quarantine and Retry on the flat
  layout, an update releasing a row, `extractPluginId` for both layouts,
  `search-intel` superseded, `.agentAdded` / `.agentRemoved` posted.
- One-off check (not committed): the real Intel plugins built for the
  build Mac in a test root; after a clean load no marker or quarantine
  remained; a stale marker for `time-intel` quarantined it on the next
  load (its tool gone, the other three loaded); Retry brought it back and
  `get_current_time` answered.

Validation: the full interim gate passed 4,755 tests in 598 suites (only
the known avatar cache failure); package and tests also build for
`x86_64-apple-macosx13.0`. Classifiers: UNASSIGNED 0. No live `~/.osaurus`
writes, Keychain identity and `ai.osaurus.id` session-token mdat unchanged.

### Plugin loading, step 3 (`W-plugin-reliability` stage 2e-3) — 2026-11-06

Upstream's per-agent plugin settings screen, `PluginConfigView`
(`Views/Plugin/PluginConfigView.swift`, `bce907045`, verbatim), replaces
the "Apple Silicon only" stub. An agent's page (Settings → Agents →
*agent* → the plugin's tab) shows it for any plugin whose manifest has a
`capabilities.config` spec: text, secret, toggle, select, multiselect,
number, read-only and status fields with upstream's validation, saved
per agent in `ToolSecretsKeychain` and delivered through
`notifyConfigBatch` (deduped), with upstream's disconnect action and
`{{plugin_url}}` / `{{tunnel_url}}` templates. The repo's old copy
predated two upstream fixes (template inputs cached once instead of a
Keychain read per render; no crash on a malformed connect URL).

- **The connect button** (`connect_action.url_route`) opens
  `http://127.0.0.1:<port>/plugins/<id>/<route>` (or the tunnel URL),
  which Intel serves from stage 2f (routes). Until then a plugin's OAuth
  connect flow can't complete.
- **Plugins tab:** Intel's own settings sheet (`IntelPluginConfigView`:
  one sheet listing every plugin's manifest `secrets`, plus a header gear
  button) is gone. A native card's **Settings** and the native detail
  page now open upstream's key sheet (`ToolSecretsSheet`, ported in
  stage 1) for that plugin, as upstream's Plugins tab does. Upstream's
  sheet stores keys without calling `on_config_changed`; Intel's sheet
  called it. Plugins read keys through `config_get` or `_secrets`, so
  nothing depends on the call (no Intel plugin implements it).
  `PluginManager.configurablePlugins()` / `configValue` and
  `IntelPluginConfigField` went with the sheet.
- **Found while doing it (2e-2 gap):** Intel's Installed tab lists only
  loaded plugins (Intel's native cards; upstream's registry grid is
  compiled out there), so a plugin that failed to load or was
  quarantined vanished from Installed; its error and Retry only showed
  under Browse. Installed now also lists failed plugins with upstream's
  registry card (error, Retry, Uninstall), and counts them in the tab
  badge.
- **No Intel registry plugin declares `config`** (`time`, `hello`,
  `fetch`, `memo` declare none; only the retired `search-intel` has
  `secrets`), so on Rosy the per-agent screen and the Settings button
  have nothing to show yet. A test plugin with a config spec in
  `reneezmp/osaurus-intel-plugins` would exercise them.

Tests: upstream has no tests for `PluginConfigView`; per-agent config
resolution and delivery are covered by upstream's
`AgentLifecycleConfigResolutionTests` and `PluginAgentScopingTests`
(config dedup), included in 2e-1 / 2e-2.

Validation: the full interim gate passed 4,755 tests in 598 suites (only
the known avatar cache failure); package and tests also build for
`x86_64-apple-macosx13.0`. Classifiers: UNASSIGNED 0
(`PluginConfigView.swift` dropped from `classify_gated.py`, no longer
gated). No live `~/.osaurus` writes, Keychain identity and
`ai.osaurus.id` session-token mdat unchanged.

### Plugin loading, step 4 (`W-plugin-reliability` stage 2e-4) — 2026-11-06

Upstream's killable out-of-process plugin host (#2239), from `bce907045`:
the `osaurus-plugin-host` helper (`Packages/OsaurusCore/PluginHost/main.swift`,
Foundation only, its own ABI mirror) as an executable product and target
of the OsaurusCore package, and `Services/Plugin/PluginProcessHost.swift`
(compiled since 2e-1, because `ExternalPlugin` calls it).

- **What it does:** with the hidden setting on, an `ExternalPlugin` call
  whose tool requires `accessibility` or `automation` runs in a helper
  process (one per plugin, JSON-RPC over stdin/stdout) instead of on the
  shared accessibility queue. A call that passes its deadline (150 s;
  load 30 s, config 15 s) gets the helper killed (SIGTERM, then SIGKILL)
  and respawned on the next call, instead of wedging the queue until
  Osaurus restarts. The helper's host callbacks (config, db, http, log)
  come back to the app and run on the same `PluginHostContext` under the
  same plugin / agent scope. Config changes are mirrored to a live
  helper; unloading a plugin shuts its helper down.
- **Off by default, as upstream:** `PluginProcessHostMode.isEnabled` reads
  the `pluginProcessHostEnabled` default
  (`defaults write com.dinoki.osaurus pluginProcessHostEnabled -bool YES`)
  or `OSAURUS_PLUGIN_PROCESS_HOST=1`; upstream has no UI for it. Without
  the helper binary (`Contents/Helpers/osaurus-plugin-host`, or
  `OSAURUS_PLUGIN_HOST_PATH`) it stays in-process either way. None of the
  Intel registry plugins declares `accessibility` / `automation`, so they
  never use it.
- **Packaging:** upstream's `make app` builds the `osaurus-plugin-host`
  scheme and copies it into `Contents/Helpers`. Intel's builds go through
  `scripts/build/build_rosy.sh` (also used by `cut_intel_release.sh`),
  which now builds the scheme for x86_64 and embeds it before the
  `codesign --deep` re-sign. A failure there warns and continues (the
  feature is off by default); the script prints `helper:` with the
  binary's arch or "not embedded". `xcodebuild -list` shows the scheme in
  `osaurus.xcworkspace`; the embed step runs for the first time with the
  next Rosy build.
- **Intel note:** Intel's Rosy build doesn't embed the CLI
  (`Contents/Helpers/osaurus`) either; upstream's Makefile does. Out of
  scope here.

Tests:
- **Now included:** upstream's `PluginProcessHostTests` (the test target
  depends on the helper, as upstream): a toy plugin compiled with `clang`
  at test time, loaded by the real helper through the real client; a
  round trip, a wedged call killed on its deadline and the next call
  respawning the helper, and a host callback from inside the helper. No
  helper process is left running after the suite.

Validation: the full interim gate passed 4,760 tests in 599 suites (only
the known avatar cache failure); package, tests and the helper also build
for `x86_64-apple-macosx13.0` (`osaurus-plugin-host`: Mach-O x86_64
executable). Classifiers: UNASSIGNED 0. No live `~/.osaurus` writes,
Keychain identity and `ai.osaurus.id` session-token mdat unchanged. The
in-app guide no longer lists the out-of-process host as missing.

### Plugin routes, web apps and the tunnel (`W-plugin-reliability` stage 2f) — 2026-11-06

Intel's local server now serves `/plugins/<id>/<subpath>` with upstream's
plugin route handler, and routed plugins get each agent's relay tunnel URL,
from `bce907045`. Before this Intel answered `/plugins/…` with 404 and
never told a plugin its tunnel URL.

- **Routes (`Networking/IntelHTTPPlugins.swift`):** upstream's
  `handlePluginRoute` and helpers. An agent is required
  (`X-Osaurus-Agent-Id`, or `osr_agent` in the query for a browser
  page); route matching with `:name` parameters and `/*` wildcards; per
  route `auth` (`owner` needs a valid access key; `none` / `verify` share
  upstream's per-plugin rate limit); the request JSON
  (`OsaurusHTTPRequest`, with `base_url` / `plugin_url` / the agent's
  address) goes to the plugin's `handle_route` on its queue, with
  upstream's 30-second timeout; binary bodies both ways (`body_encoding`
  base64).
- **Web apps:** a manifest `web` spec serves `static_dir` under its mount
  (symlink-safe containment, SPA fallback to `entry`), injects
  `window.__osaurus` (plugin id, base / API URLs, the agent id and a
  fetch wrapper) into HTML, and supports upstream's dev proxy
  (`config/dev-proxy.json`).
- **Access gate (in `HTTPHandler.admit`):** `/plugins/` skips the global
  access-key gate (each route has its own auth, as upstream), and a HEAD
  request reaches the plugin instead of the generic 204. Relay traffic
  (`X-Osaurus-Relay-Origin`) and LAN callers (Expose to Network) are not
  loopback, so they reach only routes and web apps the manifest marks
  `tunnel_exposed`; everything else answers 404, as upstream. Nothing
  here turns the relay or network exposure on.
- **Intel differences:** the request runs in Intel's `runRequestTask` (no
  per-connection task registry, so a client disconnect doesn't cancel
  the plugin call; the route timeout still bounds it), synchronous
  errors go through Intel's `sendResponse` (which adds CORS itself), and
  `executeOnLoop` checks Intel's stored channel context.
  `HTTPHandler.configuration` and `apiKeyValidator` became internal for
  the extension.
- **Tunnel (`PluginManager`, upstream's):** `observeTunnelStatus` watches
  `RelayTunnelManager.agentStatuses`; a connected agent's URL is pushed
  to every plugin with routes as `tunnel_url` (stored in the agent's
  plugin keys, delivered through `on_config_changed`, deduped per plugin
  and agent), `""` when it disconnects, and a reconnect re-delivers the
  agent's whole config. The first-delivery sweep and a new agent push the
  current URL too. Step 2e-2 had left these out.
- **`PluginHTTP.swift`** updated to `bce907045` (the rate limiter now
  sweeps idle buckets).
- **UI:** upstream's plugin detail (Browse → plugin) shows HTTP routes,
  README / changelog and **Open Web App** for a loaded plugin; the
  per-agent settings' connect button now has a route to open. Intel's
  own native detail page (Installed → plugin) has no routes or web app
  section yet; no Intel registry plugin declares routes or a web app.

Tests:
- **Now included:** upstream's `PluginRoutingTests`, `PluginTests`
  (route matching and precedence, query and path parameters, manifest and
  route-auth decoding, MIME types, the rate limiter, static file
  containment, tunnel exposure, the web API mount, and the database suite,
  whose copy in `IntelPluginDatabaseTests` is gone),
  `PluginRouteReliabilityTests`, `PluginManagerTunnelDedupTests`,
  `PluginRelayReconnectRedeliveryTests`.
- **`IntelHTTPPluginRoutesTests`:** a fake plugin served through Intel's
  real `HTTPHandler`: no agent → 401; path parameters and the agent reach
  `handle_route`; an owner route without a key → 401; unknown route or
  plugin → 404; the web app with `window.__osaurus`; relay traffic
  refused on unexposed routes and the web app, allowed on a
  `tunnel_exposed` route.

Validation: the full interim gate passed 4,868 tests in 616 suites (only
the known avatar cache failure); package and tests also build for
`x86_64-apple-macosx13.0`. Classifiers: UNASSIGNED 0. No live `~/.osaurus`
writes, Keychain identity and `ai.osaurus.id` session-token mdat unchanged.

### Plugin installer, step 1 (`W-plugin-reliability` stage 2g-1) — 2026-11-06

`Packages/OsaurusRepository` brought to `bce907045`. Intel's copy dated
from before upstream's installer hardening: no bounded archive extraction,
no TOFU key pinning, `CentralRepositoryManager` without upstream's archive
safety checks and diagnostics, `ToolsPaths` ignoring `OSAURUS_TEST_ROOT`.

- **Verbatim from upstream:** every file, including the new
  `BoundedArchiveExtractor` (zip extraction with size / ratio / entry
  limits, no symlinks or path escapes), `RepositoryGlobalProxySettings`
  (registry downloads through the validated global proxy, over
  `OsaurusNetworking` as Intel already had), `ImportQueue`,
  `OsaurusBundle` and `BundleSettings` (bundle import, used by
  `W-declarative-config` / `W-skills-plugins-import`; compiled, not
  wired), and all of upstream's package tests. The package now links
  `libz`.
- **Intel differences:** the platform floor stays `.macOS(.v13)`
  (Ventura). `CPUArch` gains `x86_64` and `CPUArch.host` (the build's own
  architecture); `PluginInstallManager.install` targets `.host` instead of
  upstream's hard-coded arm64, so the Intel build resolves and installs
  x86_64 artifacts and an arm64 build behaves as upstream.
- **Test safety:** upstream's `ToolsPaths.root()` honours
  `OSAURUS_TEST_ROOT`, which removes the trap noted in 2e-1
  (`TEST_STORAGE_SAFETY.md` rule 11 updated).
- **Upstream example:** `docs/examples/osaurus-bundle-example/` (read by
  `OsaurusBundleTests.testShippedExampleBundleLoads`) copied from
  upstream.
- **No visible change yet:** the app still installs Intel plugins through
  its own `PluginRepositoryService` (2g-3 switches it); upstream's
  registry list (Browse, arm64 only) now refreshes through upstream's
  hardened archive path.
- **Found while doing it:** `Packages/OsaurusCLI` doesn't compile:
  Wave C (`52cf68cea`) fast-forwarded upstream's `Serve.swift` without
  `ServerSupervisor.swift` / `InstallationDiagnostics`. Unrelated to this
  package; offered as a separate task.

Tests:
- **The repository package's own tests** (XCTest, not in the OsaurusCore
  gate), run in a fresh test root:
  `OSAURUS_TEST_ROOT="$TEST_STORAGE_ROOT" OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1
  swift test --package-path Packages/OsaurusRepository --no-parallel`
  (plus the SDK flags), without `--disable-xctest`. 111 tests pass,
  including `PluginInstallIntegrityTests` (checksums, signature
  required, key rotation refused, archive limits),
  `PluginInstallManagerTests`, `CentralRepositoryManagerTests` (network
  stubbed through `downloadFileOverride`) and `BoundedArchiveExtractorTests`.

Validation: the full interim gate passed 4,868 tests in 616 suites (only
the known avatar cache failure); the repository package's 111 tests pass;
package and tests also build for `x86_64-apple-macosx13.0` (which compiles
`OsaurusRepository` at the macOS 13 floor). Classifiers: UNASSIGNED 0. No
live `~/.osaurus` writes, Keychain identity and `ai.osaurus.id`
session-token mdat unchanged.

### Plugin installer, step 2 (`W-plugin-reliability` stage 2g-2) — 2026-11-06

`intel-plugins/publish-signed.sh` publishes the Intel plugins in upstream's
signed registry format; how to set up the key and run it is in
[`INTEL_PLUGIN_PUBLISHING.md`](INTEL_PLUGIN_PUBLISHING.md). Renée holds the
minisign key and pushes `reneezmp/osaurus-intel-plugins`; no session
touches either.

- **What it writes:** per plugin, a zip (`dist/<name>/<id>-<version>.zip`)
  signed with minisign (legacy Ed25519; the script refuses a prehashed
  signature, which `MinisignVerifier` can't check), and the spec's
  `public_keys.minisign` plus one x86_64 artifact with URL, SHA-256, size,
  `min_macos` 13.0 and the signature. It also refreshes the raw
  `dist/<name>/plugin.dylib` and its `plugins.json` checksum for Intel
  builds up to 1.0.62.
- **Found while doing it:** every published Intel plugin dylib is built for
  `minos 26.0` (no deployment target on a macOS 26 SDK), so none can load
  on Rosy's Ventura; the plugin repo's `build.sh` has no
  `-mmacosx-version-min`. The script builds with
  `-mmacosx-version-min=13.0` and checks `vtool`. Until Renée publishes,
  Rosy's Plugins tab shows each plugin's load error (since 2e-1).
- **The plugin repo's `generate-index.sh` must not run again:** it derives
  `plugins.json` from the spec artifact URL, which is now the zip.
- Checked on a scratch copy with a stand-in `minisign` and a throwaway key,
  then with upstream's installer code (details in the publishing doc). No
  app code changed in this step.

### Plugin installer, step 3 (`W-plugin-reliability` stage 2g-3) — 2026-11-06

The app installs, updates and lists plugins with upstream's code: upstream's
`PluginRepositoryService` (`Services/Plugin/PluginRepositoryService.swift`,
`bce907045`, no longer excluded) over `CentralRepositoryManager` and
`PluginInstallManager` (2g-1), and the plugin loader reads upstream's
`Tools/<id>/<version>/` layout. Intel's stand-in service (in
`IntelStubConformers.swift`: a `plugins.json` fetch, a raw dylib download
checked only against a SHA-256, files written in place) and its stand-in
`SemanticVersion` / `RegistryCapabilities` are gone.

- **Registry (`Services/Plugin/IntelPluginRepository.swift`):** the
  service points upstream's manager at
  `https://github.com/reneezmp/osaurus-intel-plugins.git` (branch `main`),
  read through upstream's source-archive refresh, with upstream's
  4-hour background refresh and update notification
  (`postPluginUpdatesAvailable`, added to Intel's `NotificationService`).
  Upstream's `osaurus-ai/osaurus-tools` (arm64 builds only) is no longer
  listed under Browse; a spec with no artifact for this Mac's architecture
  keeps the "Apple Silicon" badge (`PluginState.requiresAppleSilicon`,
  recorded at refresh). Until the first successful refresh, an offline
  launch shows the previous cached spec list, which on an existing install
  is upstream's arm64 catalog.
- **Install:** upstream's: spec resolution for `CPUArch.host`, download
  with size limits through the validated proxy, SHA-256, a **required
  minisign signature**, TOFU key pinning (a changed key is refused until the
  plugin is uninstalled), bounded zip extraction, then
  `Tools/<id>/<version>/` with `receipt.json`, `.user_consent` and an
  atomic `current` link. Uninstall removes `Tools/<id>/` (data included),
  the plugin's keys and skills, as upstream.
- **Layout migration (`PluginManager.migrateFlatInstalls`):** at each
  scan, an old Intel flat install (`Tools/<id>/plugin.dylib` +
  `manifest.json`) moves into `Tools/<id>/<manifest version>/` with a
  receipt (the dylib's SHA-256, no signing key, so the first signed install
  pins one), the consent marker and `current`; `data/` and any old
  `plugin.db` stay put. Idempotent.
- **Scan:** upstream's `toolsDirectoryURLsWithFailures` shape: version
  folder (`current`, else the highest SemVer), the quarantine check, every
  dylib in it through upstream's `verifyDylibBeforeLoadWithError` (receipt
  SHA-256, code signature and consent in Release builds; skipped in Debug,
  which is how Rosy builds are made). Intel keeps its Apple Silicon
  capability check, now on the version folder's `manifest.json` when there
  is one (migrated installs have it; upstream installs ship none). A
  plugin folder with no version folder fails with upstream's "No valid
  version directory found". `findDylib` and `unloadForReinstall` went with
  the flat layout; the x86_64 `dlclose` on unload stays (a same-version
  reinstall reuses the path).
- **Plugins tab:** Intel's cards now get name, version and tools from the
  loaded plugin. Intel keeps its own Plugins tab layout; upstream's has
  since grown Claude plugin import and more (`W-skills-plugins-import`,
  `W-tools-tab-sync`).
- **Release order:** until Renée publishes with
  `intel-plugins/publish-signed.sh` (2g-2), the Intel registry's specs carry
  unsigned raw-dylib artifacts, which upstream's installer refuses
  ("requires a minisign signature"). Publish before shipping a build with
  this change. Plugins already installed keep loading (migrated).

Tests:
- **`IntelPluginCrashLoopTests`** moved to upstream's layout, plus: the
  flat-install migration (version folder, receipt with no key, consent,
  `current`, data left in place, seen by `InstalledPluginsStore`, found by
  the scan, idempotent), an Apple Silicon-only manifest skipped, and the
  registry URL.
- One-off check (not committed), the real plugins built for the build
  Mac in a test root: three flat installs migrated to `Tools/<id>/1.0.0/`
  and loaded (tools answered); `hello` installed through
  `installVerifiedArtifact` from a zip, loaded and answered; the service
  listed all four as installed; uninstalling `hello` through the service
  unloaded it, removed its folder and its tool. (The signed download path
  was checked in 2g-2.)

Validation: the full interim gate passed 4,871 tests in 616 suites (only
the known avatar cache failure); the repository package's 111 tests pass;
package and tests also build for `x86_64-apple-macosx13.0`. Classifiers:
UNASSIGNED 0. No live `~/.osaurus` writes, Keychain identity and
`ai.osaurus.id` session-token mdat unchanged. The in-app guide says
plugins are signed and a key change is refused.

### Background runs, stage 1 (`W-background-runs-sync`) — 2026-11-06

Upstream's run lifecycle states and FIFO admission queue on Intel's
`BackgroundTaskManager`, from `bce907045`. Plan (each a report and push):
**stage 1** statuses and the queue (this section); **stage 2** the rest of
upstream's manager that needs no channels, workspaces or subagents (task
renames, quick replies and steering, window adoption and binding, toast
ordering, a fresh chat per scheduled run #3007, upstream's tests with
`MockChatEngine` adapted). Subagent mirrors (`W-subagents`), inbound shared
runs and workspace dispatch (`W-workspaces-sharing`, deferred) and channel
steering (`W-channels`, deferred) stay with their items.

- **Statuses (`Models/BackgroundTaskModels.swift`, upstream's enum):**
  `queued`, `running`, `waitingForInput`, `completed(summary:)`,
  `failed(summary:)`, `cancelled`, with `consumesExecutionSlot` and
  `isTerminal`. Intel had `awaitingClarification` and
  `completed(success:summary:)`. A status change reports `queued` to the
  sidebar's `SessionActivityMonitor`, as upstream.
- **Admission queue (upstream's):** `dispatchChat` no longer refuses a
  run when the global limit (Settings › Notifications › **Max Concurrent
  Tasks**, `ToastManager.configuration`) or the 5-per-agent limit is full:
  the run registers as `queued` and its start (folder preparation, the
  `agent_runs` row, the task-local bindings, `context.start`) waits in a
  FIFO until `pumpQueue()` promotes it. Promotion happens when a run
  completes, fails, is cancelled or finalized, or pauses for input
  (`waitingForInput` releases its slot and resumes straight to `running`).
  An agent at its cap doesn't block other agents' queued runs.
  `cancelAllTasks` cancels queued runs first, then running ones. Before
  this Intel returned nil, so a schedule, watcher, plugin or HTTP dispatch
  over the limit was dropped.
- **Consumers:** `AgentRunPowerManager` (upstream's: queued runs keep the
  Mac awake, waiting ones don't), the plugin / HTTP task serializer
  (`taskStateDict`, now verbatim: `"queued"`, `"failed"`), the retained
  tab record, Intel's menu-bar card (`IntelTaskBanner` gains `queued`,
  "Queued — waiting for a free slot", promoted to running) and the start
  toast ("queued a task … starts when a run slot frees up"). Upstream's
  notch and toast views stay compiled out on Intel.
- **Found while doing it:** Intel's `resultFromState` matched
  `.completed` for both outcomes, so a failed background run resolved its
  waiters (schedules, `/agents/{id}/run`-style callers, plugins) as
  completed. Now upstream's: `failed` carries its summary.
- **Still Intel's:** the plugin dispatch tool whitelist
  (`requestedToolNames` → `SessionToolStateStore.appendLoadedTools`) stays
  compiled out (Intel's store lacks it); the start closure keeps Intel's
  task-local set (no `isUnattendedDispatch` / `inferenceSourceOverride` /
  `taskIntent` yet, stage 2).

Tests:
- **`IntelBackgroundRunQueueTests`:** upstream's seven queue-scheduling
  tests from `AgentRequestLifecycleTests` (queue instead of reject, FIFO
  promotion, waiting releases the slot, completion promotes, cancelled
  queued work never starts, no head-of-line blocking, shutdown cancels
  both), without the toast-list check (stage 2) and with a minimal engine
  in place of `MockChatEngine`.
- **Now upstream's:** `AgentRunPowerManagerTests` (minus the retained
  record's `contextPreview`) and `PluginHostAPITests` (Intel's copy had
  mapped task states).
- **Updated:** `IntelRetainedRunTabsTests`, `IntelChatWindowLayoutTests`
  for the new statuses.
- **Still excluded:** `BackgroundTaskStreamingObserverTests`,
  `BackgroundTaskInterruptTests`, `PluginClarifyEventTests` (stage 2,
  `MockChatEngine`).

Validation: the full interim gate passed 4,880 tests in 617 suites (only
the known avatar cache failure); package and tests also build for
`x86_64-apple-macosx13.0`. No live `~/.osaurus` writes, Keychain identity
and `ai.osaurus.id` session-token mdat unchanged.

### Background runs, stage 2-1 (`W-background-runs-sync`) — 2026-11-06

The rest of upstream's `BackgroundTaskManager` API that needs no channels,
workspaces or subagents, and upstream's run tests. Stage 2 is split: **2-1**
the manager (this section); **2-2** chat windows on `adoptSession` /
`bindWindow` in place of Intel's `DetachedChatRunRegistry`. #3007 (a fresh
chat per scheduled run) was already in (batch 2026-10-07).

- **Manager (upstream's):** `sortedToastTasks` with `statusSortPriority`
  (waiting, running, queued, then terminal) and `recomputeSortedToastTasks`,
  which every state change now calls (it also refreshes the power
  assertion); `renameTask` (task, live session and chat history);
  `bindWindow` / `unbindWindow` / `isTaskAttachedToWindow` (a stale binding
  to a closed window never hides a run); `adoptSession`, with
  `detachChatWindow` on it, so a chat paused on a clarify question can be
  adopted too, not only a streaming one; `finishChatCancellation`, so the
  chat's own Stop on a registry run (`ChatSession.stopRequested`, now
  readable) reports **cancelled** to waiters, not completed;
  `closeAgentTaskGroup`; `submitQuickReply` with `hydrateRetainedTask` and
  `executionContextForReveal`; `registerTask` clears a reused id's old
  observers and cleanup timer first; the retained record and terminal tabs
  keep a `contextPreview` (last four user/assistant messages). No Intel view
  calls the quick-reply, rename or group-close API yet (upstream calls them
  from channels and its Activity rows).
- **#2232 (`7f39220f6`, never ported before):** `ChatSession.
  applyAgentDefaultModelForDispatch()`, called from `ExecutionContext.
  prepare()` and quick replies: a headless run follows the agent's current
  default model over the model a reattached session saved; window chats are
  untouched. Inert on Intel today: Intel's reattach lookup reads
  `ChatHistoryDatabase.loadSession`, a stub that returns nil, so dispatches
  never reattach. Without the delegated-model admission (`W-subagents`).
- **Found and fixed:**
  - the tool-activity scan (`handleChatTurnCountChange`) could trap when a
    session load replaced a long history with a shorter one (upstream's
    clamp);
  - Intel's menu-bar card (`IntelTaskBanner`) stayed on "Running…" after a
    cancel and during a clarify pause. It now shows **Stopped** and
    **Waiting for your answer**, and goes back to running when the run
    resumes.
- **Intel differences:**
  - Chat history on Intel is `ChatSessionsManager` (per-session JSON, full
    transcripts in memory); `hydrateRetainedTask` reads it instead of
    `ChatSessionStore`. Intel's `ChatHistoryDatabase.loadSession` is a stub.
  - The retained record's `contextPreview` is optional, so records written
    by 1.0.61/1.0.62 (no preview) still decode and their tabs survive the
    update.
  - `ChatWindowManager`'s Intel half gains upstream's `windowExists(id:)`.
  - No subagent-mirror or inbound-run branches (`W-subagents`,
    `W-workspaces-sharing`); no `releaseResidencyAndRearmChatWarmup` and no
    detached local-model checks (`isAnyDetachedTaskStreamingLocalModel`,
    `detachedTaskStreamingLocalModel`, from #1481 / #2363): Intel has no
    local model runtime, so "one local generation at a time" doesn't apply.
  - Left for their items: steering (`steerTask`, `takeRemoteSteers`,
    `runningTaskId`, `replyableTaskId`, `ChatSession.remoteSteers`; only
    channel callers upstream, #3010, `W-channels`);
    `awaitCompletionWithToolFailure` (`DelegatedToolFailure`, `W-subagents`).
  - The start closure keeps Intel's task-locals. Upstream also binds
    `currentSessionSource` (#2190, channel publishing, `W-channels`),
    `isUnattendedDispatch` (#1815: `.ask` auto-approval for unattended
    schedules and watchers), and `inferenceSourceOverride` / `taskIntent`
    (#3203, helper inference). Intel has none of their consumers.

Tests:
- **Now compiled:** upstream's `ChatEngineTestDoubles` (`MockChatEngine`
  builds Intel's `ChatCompletionResponse`; `FakeModelService` left out
  because `ModelService` isn't compiled on Intel),
  `BackgroundTaskStreamingObserverTests` (upstream's again, with the
  cancel/stop and completed-run cleanup tests Intel had cut),
  `BackgroundTaskInterruptTests`, `PluginClarifyEventTests`.
- **New from upstream:** `BackgroundTaskAgentActionsTests` (group close,
  quick replies, rehydration, rename, retained tabs across a relaunch;
  history read through `ChatSessionsManager`),
  `BackgroundTaskRegistrationSignalTests` (without the mirror and inbound
  cases).
- **`IntelBackgroundRunQueueTests`:** gains upstream's toast-ordering and
  stale-window-binding tests and the toast check; batch isolation still
  needs upstream's `AgentLoopHooks`.
- **`IntelDispatchModelTests`:** #2232's dispatch cases. Upstream's
  `ChatSessionDispatchModelTests` also covers window model restore
  (`applyPickerItems`, the channel source), which Intel doesn't have.
- `AgentRunPowerManagerTests` is upstream's verbatim again.
- The test target has no `OSAURUS_INTEL` define: Intel test adaptations are
  written directly, never `#if`-fenced (a fenced Intel branch never
  compiles).

### Coverage re-audit, stage 3f: the rest (`W-cov-reaudit`) — 2026-11-08

The last 47 Check rows ([`COV_REAUDIT.md`](COV_REAUDIT.md)). Many were
already on Intel under other names (Claude export index #2650, phone vision
#3207, memory counters #1834, firmlinked writes #1900, `/completions`
#1247, TTS device changes #2016); line matching undercounts renamed code.

- **Background runs use the agent's folder (#2701):** Intel had the
  explicit Default Working Folder (2026-09-29) but schedules, watchers,
  dispatches and reattached runs ignored it. `resolveDispatchFolder`: the
  request's own folder, else the agent's default (never for the built-in
  agent).
- **MCP images (#2805):** an image result (or an image resource) is
  validated, stored in the attachment blob store, and returned as a typed
  `mcp_content` envelope with an `image_ref`, under the universal cap
  without cutting refs. Intel's media bridge already resolved those, so a
  vision model now sees the picture; undecodable data keeps Intel's
  placeholder, audio stays a placeholder.
- **Factory reset (#2191):** Intel's reset stopped without quitting when a
  folder couldn't be deleted, leaving the "Resetting" overlay up. Upstream's
  service now: a step list in the overlay, rename-then-delete (live writers
  can't fail it), always quits, and a "Factory Reset Incomplete" notice
  naming what was left. Intel keeps its existing-install check and the
  test keychain guard; no crash-reporter pause.
- **Alert center (#2661):** upstream's stacked `ThemedAlertCenter`: a new
  alert resets the presenter it replaces (the "agent deletion stopped
  working" bug; carried follow-up "single-slot clobber"), and a container
  dialog can host nested alerts. Intel's notch scope and the Ventura
  `onChange` form kept. Upstream's `ThemedAlertCenterTests` now run.
- **Smaller ports:** the user turn is saved before streaming in existing
  chats (#1830); key rotation closes per-agent database connections
  (#1615); legacy `Personas/` agent files move to `agents/` at launch
  (#1608); tool cards show folder listings and filename searches as lists,
  not JSON (#1313); continued phone history replays a turn's frozen prefix
  (#3070); adaptive plugin grid (#2220); the Liquid Glass circle on header
  buttons behind `#available(macOS 26)` (#1297; Intel had dropped it).
- **Not ported, with reasons:** offline mode's hiding of cloud models
  (#2170; no local fallback, the picker would go empty); storage
  encryption opt-in (#1600; deferred by Renée 2026-09-02, now
  `W-storage-encryption-optin`); remote-agent and Bonjour hardening
  (#1623, #1636, #1658; `W-identity-mobile`, Intel has no Bonjour browser);
  the default agent's tool surface (#1608, #1756; Orchestrator items).
  Agent backup restore (#1837) and #1961 go to stage 5.

Tests: `IntelStage3fTests` (dispatch folder, MCP image staging through the
bridge, the Personas migration, the continuation prefix), upstream's
`ThemedAlertCenterTests`.
Filtered gate: 137 tests. Full gate: 5,100 tests, only the known avatar-cache
failure; no live writes. x86_64 build clean.

### Coverage re-audit, stage 3e: crashes and hangs (`W-cov-reaudit`) — 2026-11-08

The 16 crash and hang rows ([`COV_REAUDIT.md`](COV_REAUDIT.md)). Many touch
upstream files Intel excludes or compiles as dead code (`#if !OSAURUS_INTEL`:
`MemoryView`, the upstream `ChatWindowState`, part of
`SystemPermissionService`), so each fix was checked against the code Intel
actually runs.

- **Chat saves off the main thread (#1948):** `ChatSession.save()` wrote the
  whole conversation as pretty JSON on the main actor at run teardown. It now
  calls `ChatSessionsManager.saveAsync` (in-memory list at once, the write on
  the existing persist queue with write generations). `refresh()` /
  `loadFromDisk` wait for queued writes first, and quit flushes them
  (`ChatSessionsManager.flushPendingWrites`).
- **Schedule writes queued (#2128):** every create, update, enable, delete,
  trigger and completion applied to disk synchronously and then reloaded all
  schedules. They now apply in memory and queue the write on upstream's
  serial I/O queue. Intel keeps `refresh()` synchronous (callers read
  `schedules` straight after), running the load on that queue so it sees
  queued writes. Quit flushes it.
- **System monitor (#1598, #1337):** Intel's copy sampled CPU, memory and
  disk on the main thread every 2 s and republished every value. Upstream's
  file now: a `ResourceSampler` off the main thread, the storage query in its
  own task, publish only on change, decimal GB for disks. Adapted: no
  `SwapPressureMonitor` / telemetry (local models), and
  `reclaimableMemoryBytes` kept in the sampler.
- **Smaller fixes:** `ToolRegistry.listTools()` is memoized, cleared when
  tools or switches change (#1672); proxy lookups cache the decoded server
  config by mtime (#1920); the delegation target map tolerates duplicate
  agent ids (#1920); long or multi-line messages skip bubble measurement
  (#1754); revocation and whitelist keychain writes run in the background
  (#1781); memory pressure also clears the monogram and theme-preview caches,
  the monogram cache is capped at 256, attachment caches at 2,048 entries,
  and the message table drops heights for blocks that left the thread
  (#1901); `FlowLayout` caches its rows (#1431).
- **Not ported:** the launch prewarms (status panel #1359, chat view #1353)
  and their low-power guard: they run heavy SwiftUI work a second after
  launch, and can't be launch-tested on the build Mac. Agent JSON writes stay
  synchronous (`AgentManager.persist` reads the file first to keep unknown
  fields; stage 5).
- **Found:** Intel has no Bonjour browser (the upstream file and its observer
  are dead code; discovered agents are a stub), which 3f's mobile rows
  cover. Intel's registry never prompts for a plugin's declared system
  permissions (stage 5).

Tests: `IntelHangFixTests` (the tool-list memo, a queued chat save and a
reload, queued schedule writes). Existing proxy, session, schedule and
runtime-lane tests pass unchanged.
Filtered gate: 190 tests. Full gate: 5,090 tests, only the known avatar-cache
failure; no live writes. x86_64 build clean.

### Coverage re-audit, stage 3d: knowledge (`W-cov-reaudit`) — 2026-11-08

The five knowledge rows ([`COV_REAUDIT.md`](COV_REAUDIT.md)). Intel's
knowledge stack was rebuilt on 2026-09-09 (`74f7599c5`), not imported, so it
is compact and differs from upstream by thousands of lines; most of these
commits' behaviour was already there in Intel's own form.

- **Grant to agents (#2117):** creating a collection now opens upstream's
  "Grant "…" to agents" prompt (agents with Knowledge on are preselected;
  "Enables Knowledge" marks the others). Grants go through Intel's
  `AgentManager.updateKnowledgeSettings`; the copy says Abilities →
  Knowledge, where Intel keeps the switch. The card avatars and the detail
  sheet were already in.
- **Categories (#2132):** Intel inferred them (schema v3) but the document
  list ignored the inferred one, so the card counted those documents as
  uncategorized, PDFs and other formats too. `KnowledgeDocument` now carries
  `inferredType` (`effectiveType`, `isTypeInferred`); `getDocument` returns
  the explicit and inferred types separately, as upstream's model does. The
  card chip is upstream's: localized labels, the explanatory tooltip, and a
  tap opens the list of uncategorized documents; only markdown files count,
  never `index.md` / `log.md`. The detail list shows the effective type.
- **Frontmatter (#2338):** non-reserved fields reach `read_knowledge` with
  nested objects (`review: {owner, due}` → `due: …, owner: …`) and lists
  (`[a, b]` → `a, b`), via upstream's `extraFields` / `renderValue` over
  `Skill.parseYamlBlock`; Intel's line parser dropped indented children.
- **Search under indexing (#2383):** a second SQLite connection on its own
  queue serves list, read and search queries (`readSync`), so a search no
  longer waits behind the indexer's writes on the writer's queue. Opened
  lazily with the same storage key; an in-memory database, a failed open or
  a failed read uses the writer. The rest of #2383 (ignore rules, excluded
  build folders, globs, the short-token filter, the "still indexing" reply,
  the headingless-section error) was in.
- **Copy (#2067):** the header says "Folders of documents your agents can
  search and read on demand" and the empty state names the supported
  formats, as upstream.

Tests: `IntelKnowledgeReauditTests` (upstream's two frontmatter cases, the
effective type, the readers through the database);
`IntelKnowledgeWriteTests`' v1-upgrade case reads `effectiveType`.
Filtered gate: 142 knowledge tests. Full gate: 5,087 tests, only the known
avatar-cache failure; no live writes. x86_64 build clean.

### Coverage re-audit, stage 3c-3: the rows the decline filter hid (`W-cov-reaudit`) — 2026-11-08

The 11 loop, capability and prompt rows of "Feasibility rows the decline
filter hid" ([`COV_REAUDIT.md`](COV_REAUDIT.md)).

- **Correction 2026-12-25:** the queue below could not be reached from the
  chat window until the build after 98: `ChatContentView`'s `onSend` called
  `ChatSession.send`, which drops text during a run. It now goes through
  `sendFromComposer`. When porting engine or session behaviour, check that
  the live Intel view (`ChatContentView`) and engine (`CloudChatEngine`)
  call it; tests on the session alone don't show that.
- **Mid-run steering (#1433, with #2653's fixes):** a text-only message
  typed while the agent works used to wait for the run to end. Upstream
  injects it at the next loop iteration; #1433's chat part was marked "eval
  harness" in stage 1 and never ported. Intel's engine runs the tool rounds
  itself, so `CloudChatEngine` asks the chat for the queued text at each
  round boundary (`ChatExecutionContext.midRunSteer`, bound only by the
  chat), adds it to the wire history after the round's tool results (on the
  Responses wire, as a replay item), resets the within-message tracking
  (`AgentTaskState.beginMessage`) and drops the notices staged for the
  previous message except the budget warning
  (`AgentToolLoop.noticesSurvivingNewUserMessage`, #2653). It then yields a
  sentinel (`StreamingSteerHint`, `IntelMidRunSteer.swift`) so the chat
  records the user turn in stream order, before the round's fresh empty
  reply (#2653's `appendMidRunUserTurn`): upstream's bug persisted
  `[assistant(call), user(steer), tool(result)]`. The chat's own loop
  boundary (after a tool it ran itself) injects the same way. Attachments
  and one-off skills stay queued for the run's end or Send Now. Remote
  steers wait for `W-channels`. #2653's empty wrap-up bubble was in since
  3c-1.
- **Tool scope gate (#2018, #2145, #2279, #2309):** a call to a tool the
  request didn't offer ended the whole turn ("The provider requested a tool
  that was not offered"). Upstream answers it with a `tool_not_found`
  envelope and the loop goes on, so the model gets one correction.
  `IntelToolScopeGate` now does that on both wires: folder tools with no
  folder say to attach one (without upstream's Autonomous execution
  option), Apple app tools say where the switch is (Agents › Abilities ›
  Apple Apps), an enabled capability one load away gets the `capabilities`
  load hint, a plugin group id called as a function is redirected to its
  `plugin/<id>` load (#2309), anything else stays opaque. Never run either
  way. #2309's manifest and gateway wording was already in. #2018 and #2149
  were 0.24.3 SKIPs ("skills/agents excluded"), the kind stage 6 re-reads.
- **Thinking frozen per run (#2101):** the tool rounds read the live model
  options, so changing Thinking mid-run changed the next round's request.
  `ChatTurnGenerationControls` captures them at send. Adapted: Intel's
  request has no `enable_thinking` (its engine reads `modelOptions`), so
  only the options are applied. #2105 (agent runs default to thinking off
  for toggleable local templates) and #1950 (the toggle shows the local
  template's default) are local-model only: Intel's `LocalReasoningCapability`
  is a stub that never reports a toggleable template.
- **Memory and time frozen on the user turn (#1798):** Intel put the memory
  block and the `[Current Time]` line on whichever user message was newest,
  every round, so it vanished from the previous turn on the next send and a
  provider's prompt cache lost the last exchange each turn (and the block
  could land on the budget notice). Now, as upstream, they are recorded once
  on the user turn at send (`ChatTurn.injectedContextPrefix`, persisted in
  `ChatTurnData`) and replayed byte for byte; a regenerate keeps the first
  bytes. Intel keeps its difference: an image or audio message gets the
  block as a leading text part. The Conversation budget row leaves out the
  current turn's block (it has the Memory row). The HTTP path still injects
  per request (its messages come from the client). The remote prompt-caching
  half was in (`IntelAnthropicMessagesAdapter`'s `cache_control`); the
  local KV half is MLX.
- **Skills (#2089):** `skill/code-reviewer` (the Agent Skills slug, or the
  skill's folder name) now finds "Code Reviewer" in `capabilities` loads and
  in `SkillManager.skill(named:)`; capability search indexes a skill's
  keywords with its name and description; the skill editor has upstream's
  Keywords field and keeps references, assets, folder and plugin on save;
  SKILL.md imports read top-level `keywords:`; the picker says "Skills come
  from the shared library; limit them below". Docs: `SKILLS.md` keywords,
  `REMOTE_MCP_PROVIDERS.md` "Connected, but the agent doesn't call the
  tools". Found: Intel's built-in skills are still the pre-#2050 set
  (Research Analyst, …) and the editor and Skills page are far behind
  upstream; both go with `W-tools-tab-sync`.
- **Also:** the Codex path logs each tool's wall time (#2656; the rest of
  #2656 was in: the tour window-close crash, the search fetch bound, the
  replay helpers; its announce-only wording waits for the announce-only
  recovery in stage 5). Intel's folder rail in the context popover is now
  upstream's "Working Directory" (`folderContext`); it used the id
  `grounding`, which 3c-2's Grounding section also uses.
- **Covered or not applicable:** #2051 (Intel's HTTP and plugin paths
  already pass the request's model to the composer; Intel never emits the
  trimmed sections; channel tools wait for `W-channels`), #2336 (Intel's
  load result carries no schemas, the loaded tools join the request's tool
  list; Muse Glimmer is MLX), #2250 (the sandbox VM parts are incompatible;
  the file-format policy, HTML source reads and task-state helpers were in;
  the trusted-folder prompt text is Intel's own composer, stage 5).

Tests: `IntelMidRunSteerTests` (steer ordering, eligibility, notices, the
engine round with and without a steer, an un-offered call continuing, the
gate's five cases), `IntelFrozenUserPrefixTests` (prefix order, freeze once,
replay with media, persistence, slug lookups, keyword search, top-level
keywords, the editor parser), upstream's `ChatTurnGenerationControlsTests`
(adapted), `IntelMemoryDistillationRegressionTests` updated for the gate.
Filtered gate: 96 tests passed. Full gate: 5,083 tests, only the known
avatar-cache failure (the office-detector flake did not recur). x86_64 build
clean. One in-window live write, the app's own memory WAL
(`TEST_STORAGE_SAFETY.md`).

### Coverage re-audit, stage 3c-2: the prompt commits (`W-cov-reaudit`) — 2026-11-08

The prompt rows of 3c ([`COV_REAUDIT.md`](COV_REAUDIT.md)).

- **Generative greetings removed (#2278, #1362):** upstream retired the
  model-generated empty state; on Intel it was already dead (the pool and
  service were no-op stubs, the real files excluded), so the Settings ›
  Conversation › Greetings switch, its Personality editor and the agent's
  Empty State AI/Custom picker did nothing. Removed as upstream: the
  Greetings section and its search entry, the AI side of the agent's Empty
  State (the Greeting, Message and Action Bar fields stay, now shown
  directly), the `ChatEmptyState` / `ChatView` / `ChatWindowManager`
  generative path (shimmer, trigger, sleep/wake pool hooks), the greeting
  fields of Intel's `ChatConfiguration` and `AgentSettings`,
  `OsaurusPaths.greetingPoolCacheFile`, the stubs, protocols, model and the
  two test files. Agent files written with `generativeGreetingsEnabled` or
  `greetingPersona` keep them as unknown fields (`preservingUnknownFields`);
  `chat.json` drops them on the next save, as upstream. Seven retired
  strings are marked stale.
- **Static discipline sections (#1430, #1317):** Intel's composer
  (`composeChatContext`, IntelDataConformers) emitted none of upstream's
  static sections; an old comment says only that they lived in excluded
  files. `IntelPromptDiscipline` now appends them with upstream's gates and
  order, before the capabilities manifest: model family guidance (upstream's
  `ModelFamilyGuidance.swift` at `bce907045`; GPT/Codex, Gemini, Gemma,
  GLM/Qwen, DeepSeek, LFM2, default) whenever tools are on, Grounding for
  any tool schema (the base variant: Intel offers the `capabilities` gateway,
  not `capabilities_discover`, as upstream's gateway schemas do), Code style
  with `file_write` / `file_edit`, Risk-aware actions with those or
  `shell_run`, and Agent loop with `todo` / `complete` / `clarify` /
  `share_artifact` (the share bullet only when offered). Texts are
  upstream's at `bce907045`. Intel's own folder tool directive stays (it
  carries the document-tool guidance); its budget row is now "Folder Tool
  Use" so it doesn't clash with upstream's Agent loop. Not ported: the
  sandbox ladder, Secret handling, Self-improvement and plugin recipe
  (sandbox-only), Bulk edits (names `redact_file`, lands with
  `W-privacy-filter`), the compact variants (Intel has no context size
  class). Also from #1430: the Sandbox Plugin Creator skill is gone (Intel
  filtered it out already), `PluginCreatorGate` matches upstream, and the
  folder headings are sentence case (`## Working directory`, `## Project
  context`).
- **Settings shortcut (#2862):** Intel's guides already said Settings…
  (⌘,); the CLI plugin template still said Cmd+Shift+M and now says
  Settings… (⌘,) → Plugins.
- **Judge polarity (#3033):** `CapabilityClaimsEvaluator`'s judge writes its
  reason before the verdict and gets the polarity rule for negative
  conditions.
- **Found — the decline filter hid feasibility rows:** `cov_reaudit.py
  --mentioned` skipped a commit when an old ledger line said DEFER or SKIP,
  but `DEFER_FEASIBILITY_AUDIT_2026-09-08.md` superseded those DEFERs and
  marked many PORT NEXT or ROADMAP. The tool now takes the feasibility
  verdict as final; 32 commits came back mostly absent and have verdicts
  (11 form stage 3c-3: Thinking mode across tool turns #2101 / #2105,
  capability ids #2309, queued steer and the empty wrap-up bubble #2653,
  prompt trims #2051 / #1798, …). The 0.24.3 SKIPs the feasibility audit
  didn't revisit are stage 6.

Tests: `IntelPromptDisciplineTests` (gates, order, gateway grounding, the
share bullet, family by model id); `IntelSettingsRedesignTests` updated;
`FolderContextRenderTests` (excluded on Intel) follows the new headings.
Full gate: 5,059 tests; besides the known avatar-cache test, the four
`ExternalOfficeRuntimeDetector` probe tests failed once (each after 2.0 s, the
fixture's version-probe timeout, on the fake `soffice` scripts); alone they
pass in 0.2 s. A load-dependent flake: rerun the suite before suspecting a
change.

### Coverage re-audit, stage 3c-1: the agent loop and capabilities (`W-cov-reaudit`) — 2026-11-08

3c ([`COV_REAUDIT.md`](COV_REAUDIT.md)) splits in two: **3c-1** the agent
loop, capabilities and the time block (this entry); **3c-2** the prompt
commits (#2278 generative greetings removal, #1430, #1317, #2862, #3033).
Intel's tool loop is its own (`CloudChatEngine`), not upstream's
`AgentToolLoop`, so each commit was checked for behaviour.

- **Terminal recovery (#1681, #2167, #2344):** Intel's engine took any round
  without a tool call as the final answer, so an empty reply, a
  reasoning-only stop ("I have a tool for this. Let me call it.", then
  nothing) and a reply cut at the output limit all ended the run silently.
  `Services/Chat/IntelAgentLoopTerminal.swift` has upstream's
  `AgentLoopModelStep.classifyTerminal` and messages verbatim, and
  `IntelTerminalRecovery` does what upstream's driver does for chat: an empty
  turn is re-asked with `emptyTurnNotice` twice, then gets
  `emptyTurnFallback` (`emptyToolTaskFallback` after tool work); reasoning
  only, after tool work or with tools offered, gets one fresh retry (the
  attempt stays on screen, out of model history, through the grounded-retry
  hint), then `incompleteReasoningFallback`; `finish_reason: length` with no
  tool call gets `lengthExhaustedFallback`. Chat runs only (like the
  grounded checks). The engine passes no visible content, so upstream's
  announce-only and continuation-request recoveries (#2480) stay off — stage
  5, with the API and plugin surfaces.
- **Step limit (#2235):** the chat never passed Settings › Conversation ›
  Max Tool Attempts (default 15) to the engine, which stopped at its own 12
  rounds and threw; the chat then showed "Error: Tool-call limit reached…"
  and its own wrap-up code never ran (the engine never hands tool calls back,
  so the chat's attempt loop runs once). Now `maxToolRounds` is the setting,
  the engine's `ToolRoundLimitReached` leads to upstream's tool-free wrap-up
  with `iterationCapWrapUpNotice` (no tools, honest status), a blank wrap-up
  gets `iterationCapEmptyWrapUpText` and a failed one upstream's message, and
  a todo written this run with unchecked items gets `unfinishedTodoCapFallback`
  instead (#2167, #2175). The wrap-up request sets
  `ChatCompletionRequest.isToolFreeWrapUp`, which turns the engine's terminal
  recovery and grounded checks off (upstream streams it outside its driver),
  and carries the notice in `transientNotices`, so the engine appends it to
  the last tool result like its other notices (upstream's second tool
  message with the same id is what strict hosts such as DeepSeek reject).
  Upstream's chat turns its budget warning off (`budgetWarningThreshold: 0`),
  so Intel adds none.
- **Found:** after tool rounds, an engine error ("Error: …") replaced the
  run's *first* reply (what the model wrote before the tools), and a
  transient retry streamed into it, because `processStreamDeltas` hands the
  newest turn back only on a clean finish. Both now use the run's newest
  reply (`ChatSession.liveAssistantTurn`).
- **Blocked completion (#2171):** the Done banner hard-coded
  `isBlocked: false` (a stale note said the agent loop was missing). It reads
  "Blocked" when `complete`'s result reports `outcome: blocked` (a todo
  written this run still has unchecked items), as upstream's
  `lastCompletionWasBlocked`. The rest of #2171 is retired upstream: its
  three todo rules now return nil ("Todo is advisory UI state"), and the
  frozen tool specs belong to upstream's per-chat prompt freeze, which Intel
  doesn't have (it composes each call) — stage 5 with the prompt composer.
- **Capabilities (#1725, #1679):** Intel's `capabilities` gateway is its own
  (`TOOL_DISCOVERY_INTEL.md`) and already adopts loaded tools on the next
  round (#1725's same-turn activation) and answers a bare call with the
  enabled list (#2393). Missing: upstream's schema check — a plugin or MCP
  tool whose schema is malformed (`validateDynamicToolSchema`, verbatim) is
  skipped with a diagnostic instead of offered, at load and wherever Intel
  offers loaded tools (`CapabilityLoadBuffer.validSpecs`). An id that matches
  nothing now fails as not retryable (closed vocabulary, #1679). #2308 is
  covered by Intel's live catalog (no startup indexing race; built-in
  configuration tools are never in it).
- **Current time (#2173):** Intel sent no date or time except to agents with
  Apple Apps tools (`## Current local time`). Every chat and HTTP agent
  request now carries upstream's `[Current Time]` block
  (`SystemPromptTemplates.timeContext`, minute granularity) last in the
  per-turn prefix on the latest user message; the Apple-only clock is gone.
- **Elsewhere:** #2157 (secret-argument redaction) only covers
  `sandbox_secret_set`, which Intel doesn't compile → `W-seatbelt-sandbox`.
  The 0.24.3 triage skipped #2175 and #2192 as "agent subsystem amputated",
  stale since the loop was ported; their live chat piece is the
  unfinished-todo step-limit message above.

Tests: upstream `ReasoningOnlyTurnClassificationTests` (verbatim);
`IntelAgentLoopTerminalTests` (recovery, the engine on an HTTP fixture,
schema checks, the blocked outcome, upstream's time-block cases);
`IntelAppleAppsTests` updated for the shared time block.

### Coverage re-audit, stage 3b-3: the model pickers (`W-cov-reaudit`) — 2026-11-07

The last 4 rows of 3b ([`COV_REAUDIT.md`](COV_REAUDIT.md)); 3b is complete.

- **Legacy picker (#1467, #1889, #1973):** Intel's SwiftUI `ModelPickerView`
  (agent editor, Chat Settings, compaction, Orchestrator) gains upstream's
  Favorites tab (pinned first, while a favourite is among the options),
  hearts after the name (outline on hover, filled persistent; tapping in
  Favorites removes) and provider labels on rows that mix sources. Intel
  keeps All as its default tab and has no arrow-key tab switching (Ventura
  keyboard rule).
- **Live reasoning catalog (#1991):** `ModelOptions.swift` and
  `ModelFamilyNames.swift` are upstream's. Intel's own copy was missing the
  per-version effort audit (GPT-5.1 vs 5.2+ vs GPT-6, o-series, Mistral,
  DeepSeek-V4.1), so some saved efforts could reach the wire where the API
  rejects them. `RemoteReasoningCapabilityCatalog` is filled by Intel's
  `ModelPickerItemCache` on every rebuild, keyed by picker id:
  - Codex: the live `/models` catalog's levels and descriptions
    (`CodexModelMetadata`, `OpenAICodexOAuthService.lastModelMetadata`);
  - official OpenAI (`openResponses` on `api.openai.com`): the documented
    GPT-5.6 / GPT-6 contracts;
  - Gemini on routes that forward the effort (`routeHonorsContract`),
    replacing Intel's `GeminiReasoningProfile`.
  The picker card shows the catalog default and level descriptions as help.
  `DeclaredReasoningEffort` (local bundle stamps) is an Intel stub;
  `LocalReasoningCapability.Capability` gained `defaultThinkingOn`.
- **Test target:** `Model/ModelProfileRegistryTests.swift` was excluded in
  `Package.swift` (written for an older registry), so neither Intel's nor
  upstream's registry tests ran. It is upstream's now and included (one
  `MLXBatchAdapter` test dropped).

Tests: upstream `ModelProfileRegistryTests`, `GeminiReasoningContractTests`;
`IntelReasoningCatalogTests`; `IntelGeminiReasoningTests` rewritten for the
catalog.
The Ventura symbol guard caught upstream's
`arrow.up.right.and.arrow.down.left` (macOS 14) on the image Resolution
options; Intel keeps `arrow.down.right.and.arrow.up.left`.

### Coverage re-audit, stage 3b-2: the transcript (`W-cov-reaudit`) — 2026-11-07

The 7 transcript rows of 3b ([`COV_REAUDIT.md`](COV_REAUDIT.md)): #1969 and
#2020 (find), #2381 (image preview), #2038 (narrow chips), #1272 and #1283
(streaming scroll, view caches), #1259 (durations).

- **Taken whole from upstream** (Intel's copies were strict subsets):
  `NativeMarkdownView` (23 upstream commits since the fork: per-occurrence
  find highlight and rects, `MarkdownSegmentImageView` with click-to-preview,
  streaming cursor, display math, hang fixes), `SelectableTextView`
  (bold-wrapped inline code, redaction hover tracking), `CodeBlockView`
  (Highlightr behind a lock, off-main prewarm), and `NativeCodeBlockView`
  inside `NativeBlockViews` (no highlighting while a fence streams, a
  throttled live pass, the pause cursor). Intel's typing-indicator labels in
  `NativeBlockViews` stay.
- **Pulled forward from `W-privacy-filter`:** `RedactionHighlighter` and
  `RedactionHoverController` (with upstream `RedactionHighlightTests`). The
  renderer needs them; they stay idle until the privacy filter supplies
  highlights.
- **Targeted ports** (Intel's own code kept): `MessageTableRepresentable`
  keeps its Ventura frame clamp, sizing and non-animated height notes; it
  gains the leading-edge streaming height throttle, the streaming row's
  height kept across reconfigures, no anchor capture around height notes,
  chart / tool-group view caches, and find offsets plus scroll-to-line.
  `NativeMessageCellView` gains the caches, the current-match index, the
  image preview hook and the "Generating image…" shimmer.
- **Find (#1969):** upstream `ChatFindMatcher` and `ChatFindBar`;
  debounced, off-main scan with a spinner; Cmd+F refocuses the field.
  Up/Down step matches only on macOS 14+ (`onKeyPress`); Ventura uses Enter
  and the chevrons.
- **Bug found:** Intel's `scrollToTurn` looked for upstream's `usermsg-`
  block ids, but Intel's user blocks are `user-<id>`, so minimap and find
  jumps fell back to a header that later assistant turns don't have. It now
  tries `user-`, the header, then the turn's first row.
- **Durations (#1259):** `ChatTurn.thinkingDuration` / `toolCallDurations`
  (saved in the chat JSON), `markToolCallStarted` / `setToolResult` in the
  agent loop, "Thought for 12s" and "· 1.2s".
- **Narrow chips (#2038):** the composer's toggle chips collapse to icons by
  measured width; a chosen folder keeps its name.

Tests: upstream `ChatFindMatcherTests`, `SearchOccurrenceIndexTests`,
`RedactionHighlightTests`; `IntelTranscriptSyncTests` (durations, saving,
blocks, searchable text).

### Coverage re-audit, stage 3b-1: composer and message actions (`W-cov-reaudit`) — 2026-11-07

3b compares the chat display and model picker rows (22 with #1991): 3 in,
in Intel's own form; 2 incompatible; 6 ported here (3b-1); 11 left for
3b-2 (the transcript) and 3b-3 (the pickers). Verdicts and notes:
[`COV_REAUDIT.md`](COV_REAUDIT.md).

- **Esc cascade (#1468):** Intel's window-level Esc closed the chat window
  unless voice, the find bar or the slash menu was up, so Esc while editing
  a message or answering a clarify card lost the window. Now upstream's
  order: popover, themed alert (`ThemedAlertCenter.cancelActive`, which
  swallows Esc even without a cancel button), voice overlay, clarify or
  secret prompt (`PromptItem.cancelByUser`; a dismissed clarify question is
  appended to the transcript, `appendClarifyQuestionTrace`), the inline
  editor (`CustomNSTextView.handlesEscapeLocally`, or
  `ChatWindowState.cancelInlineEdit` when it lost focus), the completion
  banner, then close. The composer refocuses when the last prompt resolves.
  Upstream's inline editor (Enter/Esc hint, hover cursor, width
  re-measure), `PromptQueue` and `ClarifyPromptOverlay` (its free-form
  field is an `EditableTextView`, no `@FocusState`) are taken whole.
  Alert buttons carry Return / Esc shortcuts.
- **Message times (#1939, #1655):** `ContentBlockKind.userMessage` carries
  `timestamp` and `responseTurnId` (the next visible assistant turn; Intel's
  memoizer rebuilds every pass, so it never goes stale) and
  `.assistantActions` carries `timestamp`. The user header gets a "…" menu
  (time, Inspect response); the reply's "…" menu starts with its time.
  #1655 was PORT in the 0.24.3 triage and never landed.
- **Chart save (#1352):** upstream's `NativeChartView` (PNG via
  `WKWebView.takeSnapshot`, toast with Reveal in Finder, and #1283's
  `animateInitialDraw`). Intel keeps `chart.bar.xaxis`: the `.ascending`
  symbol is SF Symbols 5 (macOS 14) and draws nothing on Ventura.
- **Input style (#2256):** `CustomTheme.inputStyle` was decoded but unused.
  The composer and the theme preview follow it; Themes › Borders & Effects
  has the Input Box picker.
- **Plural labels (#2074):** applied hunk by hunk; 17 files already had it,
  hunks for text Intel doesn't show were skipped.
- **Window fit (#2730):** added the re-fit on display changes, the
  on-screen origin clamp at creation, and the full-screen / mouse-down
  guards to Intel's `fitToScreen`.
- **Method note:** Intel's transcript files (`NativeMarkdownView`,
  `MessageTableRepresentable`, `NativeMessageCellView`) have 23, 27 and 44
  upstream commits since the fork. 3b-2 syncs them as files (like the model
  picker), not commit by commit.

Tests: `IntelChatDisplayReauditTests` (alert cancel, clarify user-cancel and
trace, block timestamps and reply ids). `IntelVenturaControlGuardTests`
caught two upstream pieces that draw blank on Ventura: the Input Box picker
now uses `ThemedSegmentedPicker`, and the Inspect menu icon is
`waveform.path.ecg` (`waveform.path.ecg.magnifyingglass` is macOS 14).
**Flaky test seen once:** `RelayTunnelSupersededTests.disconnectAll_clearsSupersession`
failed in one full run (the supersession mark was already gone right after
`handleAgentRemoved`; shared `RelayTunnelManager` state with earlier tests'
deferred agent deletes) and passed alone and in the next full run.

### Coverage re-audit, stage 3a: providers (`W-cov-reaudit`) — 2026-11-07

Stage 3 first triaged the 164 examined-but-absent commits
([`COV_REAUDIT.md`](COV_REAUDIT.md), second table), then compares the Check
rows by area. 3a, providers (21 rows): 9 already in, in Intel's own form;
6 ported; 1 not applicable; 1 incompatible; 4 moved (3b, 3c, stage 5).

- **Context windows (#2304, #2416, #2463, #2464):** the chat budget
  (`IntelContextBudget.resolveWindow`, which also drives compaction and the
  history trim) now uses the window the model picker holds for a cloud
  model before falling back to Settings › Context Length or 128k. Before,
  cloud models always used the fallback, even when the provider, the Router
  catalog or `/models` reported the real window. New window sources:
  `ModelPickerItem.officialOpenAIContextWindow` (official `api.openai.com`
  only), the xAI OAuth catalog's documented windows, and the Codex live
  catalog's `context_window` (`OpenAICodexOAuthService.lastContextWindows`).
  The popover labels it "Provider model maximum".
- **xAI catalog:** `XAIOAuthService.swift` is upstream's again (grok-4.6
  default, grok-4.5, the current grok-4.20 ids, localized errors).
  Intel's copy listed `grok-4.20-beta-latest-*` and defaulted to grok-4.3.
- **Output-limited tool calls (#2108):** a streamed round ending on
  `finish_reason=length` with tool calls pending throws upstream's message
  ("Provider reached the output token limit while generating tool call …;
  increase the agent's Max Tokens") instead of running the call with cut
  arguments. Intel's Anthropic adapter now maps `stop_reason=max_tokens`
  to `finish_reason: length`.
- **Providers offline at launch (#2415):** Intel's `/models` discovery
  swallowed transport errors (`try?`) and reported "connected, 0 models",
  and nothing retried. Now the error is thrown (the provider shows it and
  keeps the models it had), classified transient or not, and an
  `NWPathMonitor` sweep re-probes transiently failed providers on the first
  "network up" reading and on each recovery edge (2 s settle).
- New helpers: `scripts/upstream/copy_strings.py` (insert named keys from
  upstream's string catalog, insert-only, Xcode format) and
  `scripts/upstream/set_verdict.py` (update rows in `COV_REAUDIT.md`).

Tests: upstream's `XAIOAuthServiceTests` again; `IntelProviderReauditTests`
(window tables and scoping, the output-limit message and the Anthropic
mapping, transient classification).

### Coverage re-audit, stage 2 (`W-cov-reaudit`) — 2026-11-07

Five of the six gaps the commit audit found
([`COV_REAUDIT.md`](COV_REAUDIT.md)); the Abilities context-impact readout
(#2306) moved to stage 5, where Intel's prompt composer is audited.

- **Skill file containment (#1275, security):** Intel's `SkillStore` wrote
  reference/asset files by name and read/removed by relative path with no
  checks, so `../` or an absolute path reached outside the skill folder.
  Now upstream's: `SkillStoreFileError`, `..`/absolute paths refused,
  parent folders created inside the skill only, symlinks refused; file
  listing walks subfolders and skips symlinks.
- **`tool_choice` (#1940, #3051):** `ChatEngine.sanitizedToolChoice`, after
  the reasoning switch: a forced choice (`required` / a named function) to
  DeepSeek becomes `auto` unless `thinking: disabled` is on the wire
  (DeepSeek returns HTTP 400 otherwise), and newer Claude generations
  (`claude-opus-5-5`, `claude-sonnet-5-5`, `claude-fable-5`,
  `claude-mythos-5`) always get `auto`. Forced choices reach Intel from
  local API clients.
- **Window frames (#2154):** `IntelWindowFrameRecovery` (upstream's
  thresholds: 200×200, 100×50 visible) resets a chat window's restored
  frame, or the reused Settings window, to the default size, centred, when
  it isn't usably on any screen.
- **Cancelled turns (#2388, #2392, #2516):** `ChatTurn.terminalStopReason`
  (saved with the chat); a user Stop stamps the reply to the latest user
  message `cancelled` (Intel guard: never the previous, completed reply); a
  Stop before the reply appears appends an empty cancelled turn; the
  trailing-blank trim keeps a stamped turn; a programmatic stop
  (`interruptTask`, `stop(preservesCancelledMarker: false)`) leaves none;
  an empty cancelled turn renders "Interrupted — stopped before a response
  was produced." (string with upstream's translations). #2388 and #2392
  were marked PORT in the 0.24.3 triage and never landed, which is how
  `cov_reaudit.py --mentioned` came about.
- **Data Visualizer (#2084):** `capabilities_load` of the built-in skill
  also loads `render_chart`.

Tests: upstream's `SkillStoreFileContainmentTests`;
`IntelCovReauditGapTests` (tool-choice rules, frame test, cancelled
marker and its save/render, the chart skill).

**Build-folder note:** macOS deletes files under `/private/tmp` that
haven't been touched for three days. A SwiftPM `--scratch-path` there that
lives longer than that loses pieces (here the copied `Sparkle.framework`'s
module map) and fails with `no such module 'Sparkle'`. Delete the damaged
product (`<scratch>/arm64-apple-macosx/debug/Sparkle.framework`) or the
whole scratch folder and rebuild.

### Background runs, stage 2-2 (`W-background-runs-sync`) — 2026-11-06

Chat windows hand running chats to `BackgroundTaskManager` the way
upstream does, replacing Intel's `DetachedChatRunRegistry` (removed). This
finishes the item's non-deferred work.

- **Tab or window close (`teardownTabSession`):** a chat still replying or
  paused on a clarify question is adopted (`adoptSession`, source `.chat`)
  instead of held by the registry. `.chat` runs aren't surfaced back into
  a tab by `taskRegistered` and raise no menu-bar card.
- **Reopen (`loadSession`, ⇧⌘T):** `liveTask(forSessionId:)` finds the run;
  `attachLive` (upstream `attachSession`) shows the same instance and binds
  the window to the task.
- **Binding follows the visible tab (`adoptTabSession`, upstream):** bound
  while an active registry run is on screen, unbound otherwise; window
  close (`closeWindow`, `windowWillClose`) unbinds.
- **Window manager:** `isAnySessionStreaming` counts the registry's active
  sessions (upstream).
- **Behaviour change, as upstream:** a closed tab's run, once finished,
  stays as a retained run tab. The next window that opens, or the next
  launch, shows it until its tab is closed. The sidebar's Stop on such a
  chat goes through `cancelTask` (it used to stop the session directly).
- **Quit (found while doing it):** Intel's `applicationShouldTerminate`
  never called `ChatWindowManager.stopAllSessions()` or
  `BackgroundTaskManager.cancelAllTasks()`, upstream's first quit step. A
  schedule running at quit left its `agent_runs` row "running", and the
  synchronous tab-layout save at quit (`UPSTREAM_AUDIT_2026-10-07.md`, #3003)
  never ran. Both are now called first, as upstream. Not launch-tested on
  the build Mac (macOS beta); Rosy checks it.
- **Intel difference:** `ChatWindowManager.session(forSessionId:)` still
  falls back to the registry's live run (upstream returns nil), so the
  phone handoff (`RemoteSessionContinuation`) waits for a closed tab's
  reply before appending its turns, as it did with the old registry.

Tests:
- **New from upstream:** `ChatWindowSessionDetachTests` (new chat, loading
  another chat, and switching agent while streaming keep the run in its
  tab; reopening a running chat focuses its tab; closing one window never
  stops another's stream). Intel has no session test-routing overrides,
  and its `ChatTurnData` init takes an id and a date.
- **`IntelChatTabsTests`, `IntelChatWindowLayoutTests`:** the running-tab
  cases check the manager (adopted task, window binding, a registry run
  isn't adopted twice).

### Rosy candidate 1.0.61 (build 62): results and fixes — 2026-11-01

Rosy (Ventura 13.7.8) ran the smoke pass in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`.
Launch, the memory upgrade, the approval card, onboarding, the Credits switch,
the local API and tab restore passed. Chat on two Router models, a Router image
and responsiveness failed; the release was held. Evidence (Insights request
bodies, a screenshot, a 10-second `sample`) and what it showed:

- **`e2ee-qwen3-8-27b` (Router): slow first turn, then "The model returned no
  visible text … 1024 tokens".** Intel's streamed requests never carried
  `max_tokens` (the one-shot path only when the caller set it), so the Router
  applied its own 1,024-token default and a reasoning model spent it all. Every
  streamed Router chat was capped at 1,024 tokens the same way. **Fix:**
  upstream's `remoteChatMaxTokens` as `ChatEngine.streamMaxTokens`: the Router
  and Anthropic get the caller's cap or upstream's implicit 16,384; other
  providers only the caller's. Applied to streamed and one-shot requests (not
  the Codex Responses wire). The Anthropic adapter's 4,096 fallback is no
  longer reached for chats (`IntelCodexEngineTests` now expects 16,384, as
  upstream sends). The reasoning itself was not shown either; whether the
  Router streams it for this model is unconfirmed (no response body captured).
- **`venice-uncensored-1-2` (Router): repeated its previous answer every
  turn.** Intel put the per-turn block (clock, agent database state, recalled
  memory, project instructions) in a separate `system` message just before
  the latest user message; upstream prepends it to that user message as
  `[Memory]…[/Memory]`. A mid-conversation system message is known to break
  some chat templates (Mistral-family, which Venice Uncensored is). **Fix:**
  Intel's `injectMemoryPrefix` now follows upstream, and upstream's
  `MemoryUserPrefixTests` is enabled again (it had been excluded as "only the
  shape differs"). Intel difference: a message with image or audio parts gets
  the block as a leading text part (upstream leaves it without).
- **Venice provider settings (found while checking Venice):** Intel never sent
  upstream's `venice_parameters`, so a Venice AI provider's Web Search,
  Disable Thinking and Venice System Prompt switches did nothing. **Fix:**
  upstream's `buildVeniceParameters` as `ChatEngine.veniceParameters`, sent to
  `venice.ai` only and only when a value differs from Venice's default. Rosy's
  Venice model came through the Router, which this does not touch.
- **Nano Banana 2 Lite: "provider returned invalid image media".** Insights
  shows the Router answered `POST /v1/media/images/generations` with HTTP 502
  (85-byte body) after 8.5 s; the wording is the server's, not Intel's or
  upstream's. Server-side; not an Intel fix.
- **App much slower after these chats.** The `sample` found no Osaurus thread
  busy (main thread idle in the event loop, workers parked, the main-thread
  watchdog waiting) and collected only 722 samples in 10 s, which points at
  the whole Mac being starved (another process, memory pressure or swap);
  footprint 526 MB, peak 1.2 GB, two days since launch. Not yet explained;
  needs Activity Monitor (CPU and memory for Osaurus and WindowServer, memory
  pressure) while it is slow.
- **Not fixed, recorded:** Intel's streamed requests also never send
  `temperature` (only the one-shot path does), so an agent's temperature
  setting doesn't reach chats. Upstream sends it except for reasoning models.
  Left for its own change.

Tests: new `IntelRequestShapeTests`; `MemoryUserPrefixTests` enabled. The next
candidate is build 63; the public release then needs 64 or higher.

Validation: full suite under the interim 27.0-SDK gate: 4,101 tests, all new
and re-enabled tests pass; the only failure is the avatar-cache test that gate
can't run. Package and tests build for `x86_64-apple-macosx13.0`.
`classify_gated` UNASSIGNED 0; `classify_gap` UNASSIGNED 0 against the audited
`bce907045` but 13 against `upstream/main`, because upstream gained 47 commits
since that audit (fetched 2026-11-01, head `17fd36b01`). **The classifiers
default to `upstream/main`, so after any `git fetch upstream` pass the audited
ref (`classify_gap.py bce907045`) to check a change; the 13 new files
(agent generation settings, Anthropic reasoning contract, preview context
cache, knowledge vector indexer, …) belong to the next upstream audit.**

### Rosy candidate 1.0.61 (build 63): results and fixes — 2026-11-01

- **Qwen (`e2ee-qwen3-8-27b`) now answers every turn** with the Router cap.
  It still sits silent while it reasons: no Thinking block appears. Open: the
  raw Router response (Insights → Copy response (server)) will show whether
  reasoning arrives under a key Intel doesn't read or not at all.
- **Venice Uncensored answered old chats.** To "Hello, dearie!" it replied
  about Switch ROM sites, the topic of another chat. Cause: Intel recalled
  memory on every turn, including `### Earlier conversation detail` excerpts,
  because upstream's `MemoryRelevanceGate` is only called from upstream's
  `MemoryContextAssembler`, which Intel doesn't compile. With the block now
  in the user message (build 63), a weak model takes it as the question.
  **Fix (Renée chose to follow upstream):** Intel's `MemorySearchService.recall`
  runs upstream's gate first (`recallSection`, fed recent episode entities
  and identity-override words as upstream's assembler does). No signal → only
  the identity overrides (upstream always includes those); a signal
  (identity question, "remember…", "last week", "my X", a known name) → the
  full layered recall as before. `relevanceGateMode = .off` keeps the old
  every-turn recall. Intel difference: a firing gate runs every layer rather
  than upstream's single chosen slice. Tests: `IntelMemoryRelevanceGateTests`.
- **Traffic lights.** Intel's own strip (`IntelTrafficLightStripView`, since
  the September Ventura work) never drew hover symbols; it now shows ×, − and
  + over the group, and lights an inactive window's buttons while hovered, as
  AppKit does. **Red now closes the chat window** with its tabs (they come
  back with the next window; running ones keep going), still through the
  streaming confirmation; ⌘W keeps closing the active tab (Renée's choice;
  upstream's red button closes a tab, since both use `performClose`). Test:
  `IntelTrafficLightHoverTests`.
- **Conversation › Folder Tool Permissions shows large uneven gaps between
  rows on Rosy.** Already in 1.0.60 (Renée); the page and its rows are
  unchanged since. Not reproducible off Ventura; recorded in the backlog,
  not a 1.0.61 blocker.
- Next candidate: build 64; the public release then needs 65 or higher.

### Rosy candidate 1.0.61 (build 64): results — 2026-11-01

- **Passed:** memory (a greeting no longer brings up old chats; recall
  questions still work), traffic lights (hover symbols; red closes the window,
  tabs come back; ⌘W closes a tab), Qwen answers every turn.
- **Qwen shows no Thinking: Router-side.** The raw response (Insights → Copy
  response (server)) is plain `content` deltas from the first chunk (starting
  with `"\n\n"`, what a model leaves after a hidden thinking block), no
  `reasoning_content` or any other reasoning field, while the Router's
  summary frame bills `output_tokens: 1342` for a visible answer far shorter
  than that. The Router strips this model's reasoning; there is nothing for
  the app to display. Not an Intel bug.
- **Venice Uncensored (via the Router):** answers are now on topic; one
  paragraph repeated once on the second turn, and the model doesn't take on
  the agent's persona. Consistent with Venice's own system prompt outranking
  the agent's; through the Router, Intel can't send `venice_parameters` to
  turn it off. Model/route behaviour, not an Intel bug.
- **Settings › Conversation › Behavior: rows overlap** ("Core Model" and "Fill
  In Missing Agent Descriptions"; "Disable Tools" and "Enable Memory" run into
  each other). Same family as the Folder Tool Permissions gaps: rows sized
  wrongly when their text wraps on Ventura. The page (upstream's layout,
  ported 2026-09-30) and `SettingsGroup`/`SettingsToggle` are unchanged since
  1.0.60. Added to backlog `W-settings-ventura-gaps`; needs Rosy screenshots
  per attempt (not reproducible on the build Mac).

### Public release 1.0.61 (build 65) — 2026-11-01

Cut with `BUILD_NUMBER=65 scripts/release/cut_intel_release.sh 1.0.61` from
`dd941f790` (build 65: Rosy candidates 62–64 consumed 62–64). Contents:
everything from 2026-10-11 to 11-01 in this ledger — the 10-26 / 10-27
upstream audits, the memory database at schema v10, themes, onboarding,
providers and MCP health, image and video, Mac Automation, Browser Use, the
agent page redesign, the local API server (`W-server-api` stages 0–5b, with
the Router spend gate), and the Rosy candidate fixes (Router output cap,
memory on the user message with upstream's relevance gate, Venice provider
settings, traffic-light symbols and red closing the window).

Rosy validation: the candidate smoke pass and both retests
(`ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`, builds 62–64). Known, not
blocking: Qwen's reasoning is stripped by the Router; Venice Uncensored keeps
Venice's own persona via the Router; Settings › Conversation row sizing on
Ventura (`W-settings-ventura-gaps`, also in 1.0.60).

Verified after publishing: x86_64, `codesign --verify --deep --strict`
passes, version 1.0.61 / 65, `SUPublicEDKey` `bYYJJqFx…`, minimum macOS
13.0. The asset is `Osaurus-Intel-1.0.61.zip` (85,919,393 bytes), matching the
appcast `length`; the downloaded asset's SHA-256 matches the local zip, and
the live feed (raw `intel-fork/docs/appcast.xml`) serves build 65. The
appcast commit is `dfda3d5a4`. **The next release needs a build number above
65.** The release was built with Xcode 27.2 against the 27.2 SDK; it was not
launched on the build Mac (macOS beta, `TEST_STORAGE_SAFETY.md`), only on
Rosy (candidate builds from the same commit line).


### CLI `mcp` arguments were dropped, found 2026-12-01 (build 78)

`OsaurusCLI.swift` mapped `osaurus mcp` to `.mcp` and called
`MCPCommand.execute(args: [])`, so `--help`, `--tools` and `--access-key` never
reached the command (running `osaurus mcp --help` started the stdio server).
The unit tests call `MCPCommand` directly, so they could not see it. Fixed:
`.mcp([String])` forwards the arguments. Lesson: the executable target has no
unit tests; the build script's check (`osaurus mcp --help` must print help,
run with `timeout`) is the only guard. Affected builds 76 and 77 (the
`--tools` filter, `--access-key` and `--help` did nothing through the real entry point;
the bridge grant is read from the environment, not from arguments, so it was not affected).


## Guide topics and CLI dispatch test, 2026-12-02

Two small jobs after build 78.

**In-app guide (`osaurus_help`).** Five new topics under
`Packages/OsaurusCore/Resources/Guide/`, written from Intel's code (details in
`GUIDE_INTEL.md`): `approvals` (Approvals page, Approve the Rest, notification
routing), `tasks` (Tasks page, Pause Queue, Max Waiting Tasks, the restart
rule), `spaces` (Dock menu), `read-only-folder`, `model-defaults`. Upstream's
`guide-tasks.md` was not copied: it describes queues, workflows and History
that Intel does not have. Each topic states what the feature does not cover:
Approve the Rest never covers spend, secrets, configuration, network exposure,
Computer Use or anything that asks every time; the read-only folder does not
bind native plugins, MCP, AppleScript, Shortcuts or Computer Use; a restart
never re-runs a queued task. No topic names a user path or secret. The guide
is English only (not in the string catalog), so `scripts/i18n/check.sh` is not
involved. Tests (`OsaurusHelpToolTests`): the required-topic list now includes
the five, `everyGuideFileOnDiskLoads` (every `guide-*.md` in the source tree
parses and is in the bundled index, since a bad front matter drops a topic
silently), `newFeatureTopicsStateTheirLimits`, and `osaurusHelpIndexListsNewFeatureTopics`
(the tool's `topics` action). `guide_check.py` flags only emphasised prose
(button names such as "Approve N Calls"), no missing UI label or code name.

**CLI dispatch is testable.** `CommandType` and `parseCommand` moved out of
the executable target (`OsaurusCLI.swift`, no tests) into
`Packages/OsaurusCLI/Sources/OsaurusCLICore/CLIDispatch.swift`:
`CLIDispatch.parse` returns `.invoke(<CLICommandName>, args)` or `.help`, and
`CLIDispatch.run(_:executors:)` hands the arguments to the command (the real
table is `CLIDispatch.live`; tests pass recorders, so no command, and in
particular no `osaurus mcp` server, ever runs). `main()` is now `parse`, then
`run`, then print usage on help. Behaviour is identical (`show`/`run`/`pull`
still pass only the first word as the model id, and need one; `status`, `stop`,
`list`, `ui`, `version` pass no arguments). `Tests/OsaurusCLITests/CLIDispatchTests.swift`
(10 Swift Testing tests): every argument-taking command (`serve`, `doctor`,
`mcp`, `tools`, `manifest`, `bundle`, `coord`, `import`) forwards its words
unchanged, model ids reach `show`/`run`/`pull`, `--help`/`-h`/`help` and
`version`/`--version`/`-v` map correctly, unknown input is invalid, `run`
reaches the executor with the parsed arguments, and each case word equals the
command type's own `name`. Checked by mutation: making `mcp` drop its arguments
again fails 4 expectations. Still true: the build script's
`osaurus mcp --help` check (with `timeout`) guards the packaged binary.

**Validation (2026-12-02).** Full safe gate (`gate_pty.sh guide`): 7300 tests in
940 suites passed, 6 known issues (as before), `mdat unchanged`. The first run
failed one new test (a wording check on the approvals topic); fixed and rerun.
Live hits were the installed Osaurus 1.x's files (`tasks/tasks.sqlite-wal`,
`activity/*`, `sync/*`, `sync-local/*`, `file-history/shadows/*/manifest.json`,
and in the first run `knowledge/vectura/*`); `lsof` shows pid 38684
(`/Applications/osaurus.app`) holding `tasks.sqlite`, `activity.sqlite` and
`sync.db` open. CLI package, natively (`swift test --scratch-path <temp>
--no-parallel`, temp `OSAURUS_TEST_ROOT`, keychain off, `lockf`, temp dirs
deleted): 106 XCTest and 52 Swift Testing tests passed (10 new). The
`--arch x86_64` XCTest pass: 106 passed; its Swift Testing helper cannot load
the x86_64 bundle on this Mac, as documented in `TEST_STORAGE_SAFETY.md`.
`arch -x86_64 swift build --arch x86_64` of OsaurusCore: Build complete.

## ToolRegistry on the main actor, 2026-12-02

Intel's `ToolRegistry` (`Models/Chat/IntelConformers/IntelStubConformers.swift`;
upstream's `Tools/ToolRegistry.swift` stays excluded) was `@unchecked
Sendable` with only its tool map and `listTools()` memo locked (2026-11-28 race
in `listAllTools()`). It is now `@MainActor` like upstream's, which also covers
the sibling sets that were still unguarded (`disabledToolNames`,
`mcpToolNames`, `builtInToolNames`, `pluginToolGroups`, policies). The storage
lock stays as defence in depth. Behaviour is unchanged: same lists, gates,
approval flow, scope gate and MCP/plugin registration. The compiler flagged
only a handful of sites (the registry's callers were already `async`), so no
broad refactor was needed.

What changed at call sites:

- Added `await` where async callers read the registry: `CloudChatEngine`
  (`effectivePolicy`, `handlesOwnApproval`, `requiresApprovalEveryCall`,
  `openAISpecs`; in the ternary `preflightRejected ? .auto : ...` the whole
  expression is awaited, because `await` cannot sit right of an operator),
  `CapabilityTools` (`openAISpecs(named:)`), `FolderTools` (the "offered
  tools" check for the anti-paging hint now reads four names in one
  `MainActor.run`).
- `SandboxPluginManager` stays nonisolated; its `install`, `uninstall`,
  `removeAgentState(for:)` (now `async`) and `registerTools(for:)` (now
  `async`) hop for their registry calls. Their callers were already async.
- `ChatEngine.resolvedOfferedToolName` was a synchronous nonisolated function
  that read the registry from `map` closures. It now takes an
  `exposedNameIndex` (`ToolRegistry.mcpExposedNameIndex()`, a value snapshot
  with the same rules as `mcpExposedNames(forCanonical:)`) that each round
  fetches once; an `async` overload fetches it for tests.
- Pure constants and helpers are `nonisolated` so off-main code keeps using
  them: `agentHasReadOnlyWorkingFolder` (Intel's `AgentManager` is not
  main-actor), `orchestratorExcludesWhenDelegating`,
  `orchestratorOnlyToolNames`, `secretPromptActionKey`.
- No `MainActor.assumeIsolated` was added. Tool bodies still run in the
  nonisolated `runToolBody` / `runToolBodyUntimed`, so a long tool never holds
  the main thread; `execute`'s synchronous prologue (policy checks, preflight)
  now runs on main, as upstream's does. Nothing blocks main waiting for main:
  the only `DispatchSemaphore`/`assumeIsolated` uses in non-test code do not
  touch the registry (`BackgroundTaskManager` flush runs on a worker).
- Tests: `IntelToolRegistryConcurrencyTests` now awaits every call (it still
  hammers register/list/unregister from several tasks); four other tests got
  `@MainActor` or `await`.

Lesson for next time: a `@MainActor` registry makes every nonisolated reader
`async`; keep new registry predicates either `nonisolated` constants or
`await`ed, and never wrap them in `assumeIsolated` off the main thread.

**Validation (2026-12-02).** Full safe gate (`gate_pty.sh registry`, rebased on
`17afe3f9a`): 7313 tests in 941 suites passed, 6 known issues (as before),
`mdat unchanged`, live hits empty (no `~/.osaurus` file changed in the run
window). `arch -x86_64 swift build --arch x86_64`: Build complete. The
registry changes are compile-checked, not exercised by Rosy: a manual smoke on
Ventura (a tool approval card, an MCP tool call, a plugin tool, a delegated
agent run) is worth one pass in the next candidate.

## Automatic chat compaction (#3258), 2026-12-02

`W-chat-auto-compaction` done as an opt-in. Setting "Compact Long Chats Automatically" (`chat.json` `autoCompactLongChats`, default off, Renée 2026-12-02) because each compaction is an extra, possibly paid, request to the compaction model. Intel's loop is in `CloudChatEngine`, so the engine compacts its own wire history (`IntelRunCompaction`, `ChatExecutionContext.autoCompaction`) and tells the chat by a stream hint; the chat stores a `ConversationSummary` (marker shows) and toasts the model. One attempt per run (upstream may repeat; `IntelRunCompaction.maxAttemptsPerRun`), fail closed. Unlike upstream the wrap-up nudge `contextNearLimitNotice` stays: it is the only protection when the setting is off, and with it on it is not reached after a successful compaction. Pitfall: on Intel's `ContextBudgetManager`, `estimateTokens(for: Array(messageSlice))` picks the `Any?` overload and returns 0; use a typed `[ChatMessage]` local. Tests: `IntelRunCompactionTests` (20); full suite 7333 passed. Rosy: `ROSY_BUILD_80_SHORT_LIST.md` rounds A–E.

## Task queue leftovers: leases, max concurrent, paused banner, 2026-12-02

- **Leases (slice 3).** A running task carries a `TaskLease` (owner `osaurus-app`, 60 s). `TaskStore.heartbeat()` runs every 15 s and renews the lease of running tasks whose run `BackgroundTaskManager` still holds (`isRunAlive`); waiting-on-you tasks have no lease clock. A running task whose lease expired is **Stale**: a flag (`staleIds`), not a `TaskState`, journaled once as `lease_expired`, shown as a badge in list and detail, cleared if the owner renews again. **Mark as Failed** closes the record (`reason: stale_closed`) and only edits the ledger; it never stops, retries or re-queues the run. No schema change (lease lives in the record JSON). Limit: the heartbeat is in-process, so it proves the manager holds the run, not that the model is producing output; quiet long generations are never flagged and a hung-but-registered run is not either. Launch recovery unchanged. Clock injectable (`TaskStore(now:)`), tests `Tests/Task/TaskLeaseTests.swift`.
- **Max Concurrent Tasks** editable in the Tasks tab (stepper 1...50, same stored setting as Settings > Advanced; upstream 1.x allows 0...64 but 0 would stall everything). Raising it lets waiting runs start. Search entry `tasks.maxConcurrent`.
- **Paused queue** still survives restart (as upstream) and shows a "Queue is paused" banner with Resume.
- Validation: full gate 7347 tests passed, mdat unchanged; UI not run on a real Mac yet (`ROSY_BUILD_80_SHORT_LIST.md` Tasks rounds). Possible later: activity-based staleness if Rosy shows stuck runs.

## Keys page, slice 1 (`W-keys-credentials`), 2026-12-02

Settings > General > Keys (after Mobile, `key.fill`, search `keys.overview`) lists every API key and sign-in over Intel's EXISTING stores (`Services/Keychain/KeysInventory.swift`, `KeysLiveStores.swift`, `Views/Settings/KeysView.swift`): cloud model API keys, sign-ins and secret headers, MCP tokens/sign-ins/headers/env, web search keys, TTS server key, GitHub token, plugin secrets, agent secrets. Name, kind, where used, status (set / not set / unknown), never the value. Replace (secure field) and Remove (confirmation) call the same managers/wrappers the owning pages use; sign-ins can be removed but not replaced; Open Settings jumps to the owner. Nothing migrated, no new keychain service. Excluded and never referenced (test scans the source): identity/master key, storage key, access keys, Osaurus ID session, Sparkle, Space wipe. Not listed: Hugging Face (no Intel store), channels (deferred). No last-changed dates (no store records one). Note: the test keychain switch is `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS`. Tests `Tests/Credentials/KeysInventoryTests.swift`; full suite 7361 passed. Rosy: `ROSY_BUILD_81_SHORT_LIST.md`.

### Slice 2 (migration) plan

Upstream's order of work: `CredentialStore` (new service, index.json with metadata, bindings.json), `CredentialRegistry`,
resolver, consumers (MCP env/headers/token, plugin secrets, sandbox, workflows, channels), then `CredentialMigration`.
Recovery plan for Intel:

1. Copy-only, never delete or rewrite legacy items or `mcp.json`/provider configs (upstream's own hard rule), so an older
   build on the same profile keeps working. Rollback is then "stop reading the new store"; keep a kill switch setting.
2. Import at most once per legacy item (flag in the index), resumable, listing-incomplete means retry on unlock.
3. Intel's fork-private services (`ai.osaurus.remote.intel`, `ai.osaurus.mcp.intel`) must be read by the importer, and
   Space scoping (`SpaceKeychainScope`) must apply to the new service and to its wipe list.
4. Back up `credentials/index.json` before every rewrite; rebuild from the Keychain if unreadable (upstream does this).
5. Test only with the temp root and an isolated in-memory store (`_withIsolatedStoreForTesting` equivalent); never the
   live Keychain. Expect Keychain prompts on Ventura for items written by another build: run Rosy with a throwaway profile
   first and screenshot the prompts.
6. Port after `W-attention-center` needs are settled; channels/workflow consumers stay deferred.
7. Never touch the Sparkle or identity keys; add them to a negative test as here.


### Slice 2 landed, 2026-12-03

**Keys slice 2 (2026-12-03).** Step 1: Show / Copy on the Keys page (`Services/Credentials/CredentialReveal.swift`, upstream port incl. #3399 `confirmOwner`, `passcodeNotSet` passes). Timings as upstream: auth window 60 s, re-mask 10 s, clipboard cleared after 60 s only if `changeCount` is unchanged. Replace and Remove ask `confirmOwner` first. Seams: `CredentialPasteboard` (tests use a fake, never `NSPasteboard.general`) and `CredentialReveal.makeContext`; with no stub and `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1` the default context refuses instead of prompting.

Step 2: copy-only unified store (`Models/Credentials/Credential.swift`, `Services/Credentials/{CredentialStore,CredentialBinding,CredentialResolver,CredentialConsumers,CredentialMigration,UnifiedCredentials}.swift`) for **MCP tokens/headers/env, declared plugin secrets and agent secrets** only (the three consumers upstream wires; upstream also keeps provider keys, search, TTS and GitHub in their own stores via `AppKeys`, so those were not moved). Fork-private service `ai.osaurus.credentials.intel` (in `OsaurusKeychainServices.all`, factory reset and the Space wipe list), index in `<root>/credentials-intel/` with `index.previous.json` before every rewrite and rebuild from the Keychain (corrupt file kept as `index.corrupt-<time>.json`). Sources read: `ai.osaurus.mcp.intel`, `ai.osaurus.tools`, `ai.osaurus.agent-secrets`; never deleted or rewritten. Import once per item, retried on unlock when the listing is incomplete. Started from `AppDelegate` and when plugins load.

Kill switch: UserDefaults `osaurus.credentials.useUnifiedStore`, **default ON** (upstream migrates unconditionally), toggle at the top of Settings > Keys. Off = only legacy items are read and written. Values changed while ON live only in the new store, so an older build or the switch turned off sees the import-time value. Test processes always read OFF unless a test binds `UnifiedCredentials.withEnabledForTesting`.

Deviations from upstream: one key per slot (no shared `GITHUB_TOKEN`-style values, no merge of identical values on import), so Replace/Remove on one server or plugin never changes another; no upstream Keys UI/`CredentialRegistry`/sandbox/channels/workflows/sign-in sessions; legacy fallback is not gated on `migrationCompletedAt` (an unimported legacy item written by an older build is still seen); agent secret ids that are not env-var style stay legacy only; removing an MCP provider, plugin or agent also deletes its values in the new store. Known limit: the index backup is one rewrite behind, so a last-moment import flag can be lost; the importer then skips because the slot already has a value. Tests: `CredentialRevealTests`, `KeysRevealViewModelTests`, `UnifiedCredentialsTests` (incl. `sourcesNameNoForbiddenService`, `mcpSlotsOwnTheirKeys`). Full suite 7516, only the Vision OCR machine failures. Rosy: `ROSY_BUILD_83_SHORT_LIST.md`; expect one Ventura Keychain prompt per legacy service on first launch.

## 1.x audit `39dd0c1eb..upstream/main` (196 commits), 2026-12-02

Full table and port batches A–L in [`UPSTREAM_AUDIT_1X_2026-12-02.md`](UPSTREAM_AUDIT_1X_2026-12-02.md): 59 Port, 6 Covered, 35 Deferred, 57 Incompatible, 39 Skip (verdicts from git/grep, UNSURE rows marked). Classic has no new commits since 0.25.33. Security-relevant first (Batch A): Remote Access re-enabled for every agent after config apply / agent edit (#3392, #3551), `file://` read through the image API (#3577), model-supplied Browser Use `ref` run as JavaScript (#3600), window close not classed consequential (#3568). Keys slice 2: exclude the new `com.osaurus.account.archive` service (#3509) and use `CredentialReveal.confirmOwner` (#3399).

## FolderTools offered scope, 2026-12-02

**FolderTools offered scope (2026-12-02).** The `MainActor.run` registry read in `file_read`'s anti-paging hint is replaced by `ChatExecutionContext.offeredToolNames`, Intel's slice of upstream's `toolExecutionScope` (Intel has no `ToolExecutionScope` class). `CloudChatEngine` binds it around each tool call from its active schema, next to `retainsOversizedToolResults`. No scope bound (HTTP bridge, plugins) still falls back to the registry hop, as before. Upstream parity: the hint names offered tools, so a read-only folder no longer suggests `file_edit`/`shell_run`. Tests: `FolderToolsOfferedScopeTests`. Pitfall: `ensureFolderToolsRegistered()` is main-actor, `await` it in nonisolated tests; `Thread.isMainThread` is unavailable in async code, use `pthread_main_np()`.

## 1.x Batch A: security hardening, 2026-12-02

**1.x Batch A (security hardening), 2026-12-02.** Ported from `upstream/main`: #3577 (image decoder refuses
`file://`), #3568 (AXCloseButton presses classified `.edit`: confirm under balanced, deny read-only), #3600
security slice only (Browser Use `ref` must be `E`+digits, every interpolated string is a JSON literal, no
`innerHTML` typing; the 11-tool overhaul stays deferred), #3392 + #3551 (agent edits and config apply never turn
the relay on; `keepTunnelOff` record in relay.json; only newly addressed agents are relayed, and only with a
phone paired and Reach From Anywhere on; duplicate agent addresses repaired at launch; relay.json written off
main). Intel notes: `RelayTunnelControlling` seam for tests, `AgentStore.reservedIdentities` lives on the Intel
stub, no multi-phone adoption path. Tests never open a real tunnel.

Also refused: `http(s)://` image inputs (only `data:` URIs and bare base64). Decided by Renée 2026-12-02: keep upstream behaviour, a brand-new agent that gets an address while a phone is paired and Reach From Anywhere is on joins the relay (Reach From Anywhere, off by default, is the consent). Don't make `relayNewlyAddressedAgents` a no-op. The duplicate-address repair at launch reads the master key non-interactively (`interactionNotAllowed`), only when duplicates exist, and skips if it can't. Full suite 7383 passed. Rosy: `ROSY_BUILD_81_SHORT_LIST.md`.

Toast for new agents (Renée 2026-12-02): `relayNewlyAddressedAgents` calls `announceReachable` with the names it put on the relay; the default shows an info toast "Reach From Anywhere" / "“X” is reachable from your iPhone." (or a count). Nothing is shown for kept-off agents or while Reach From Anywhere is off. Tests: `RelayExposureHardeningTests.newlyAddressedAgentJoinsAndIsAnnounced`, `keptOffOrUnreachableAgentsAreNeverAnnounced`.

## 1.x Batch C1: provider and small fixes, 2026-12-02

Ported from `upstream/main`: #3457 (Anthropic signed thinking blocks replayed only after the last user message; fixes prefix-mismatch 400s), #3438 (Ollama half: thinking off sends `reasoning_effort: "none"`, in `CloudChatEngine.reasoningOffForm` because Intel doesn't compile `RemoteReasoningPolicy`; the Insights half was already covered by `OneShotActivity`), #3439 (Codex `client_version` 0.169.0; row 82 / #3471, the osaurus.ai version fetch, NOT ported: needs owner OK), #3437 (no Cloud media catalog fetch while the Router is off), #3455 (wallet list hides hold/hold_release/settle), #3410 (web search half: Brave `generic-snippet`/`l1`, challenge check only without hits, Bing first-word decoys), #3433 partial (Calculator `angle_unit` text, Browser Use click rule in `BrowserUseKind`, `Utils/MainRunLoopTick.swift` so off-main run-loop timer ticks hop to main: AppleScript runs off main on Intel, so upstream's nested run-loop crash applied). Combined gate with Batch A: 359 tests passed. Full suite: one timing failure under load (`LoginShellPathTests.aHungShellTimesOutInsteadOfBlocking`), passes alone. Rosy: `ROSY_BUILD_81_SHORT_LIST.md`.

## 1.x Batch D+E: chat table and main-thread hangs, 2026-12-02

**1.x Batch D+E (2026-12-02): chat table and main-thread hang fixes.** Ported #3417 (settle-back skip in the height-note flush), #3448 (`CenteredMessageScrollView.tile()` reentrancy guard with one replay), #3429/#3430 (`BlockMemoizer.knownFileContents` caps text at 256 KB before the newline split, skips `file_read` results over 1 MB, writes and appends capped; `FileDiff.inferredEditPath` takes an autoclosure so the index is built lazily), #3530 (`NSHostingView.embedded`, guarded by `#available(macOS 13.3)` because `safeAreaRegions` does not exist on Ventura 13.0-13.2; used at the 4 nested hosting sites Intel has), #3419 (Help links via `NSWorkspace.openAsync`; the other 45 `NSWorkspace.shared.open` sites are left), #3319, #3534 (Intel's `FileChangesPanel` literals moved to `LCached`), #3556, #3446 (`InsightsService.knownHasLog`, used by Credits), #3474 (Insights store opens on a background queue; rows logged during the open are queued in order and a mid-open `clear()` wins; retention prune and timer now start after the open), #3563, #3334 (`effectiveRuntime(for: Agent)`, also used in `IntelSpawnAdmission.resolveTargets`), #3341. Intel's old "sync open, upstream deferral not needed" comment only covered the key-rotation gate; `ActivityLogStore.open()` still waits on `StorageMigrationCoordinator` and runs migrations, so the open belongs off main. `activityStore` is nil until the open finishes (export falls back to hot rows, Verify stays disabled). Not ported: upstream's `ChatThreadSmoothnessTests` (no harness on Intel), window-geometry `EmbeddedHostingViewTests`, `liveAgentSources` test (no such function). Tests: `ChatTableLayoutGuardTests`, `KnownFileContentsCapTests`, `InsightsBackgroundOpenTests`, `InsightsPresenceTests`, additions to `HarnessRuntimeModelTests` and `LocalizationCacheTests`. Gate: filtered 257 tests passed; full 7407 tests passed (6 known issues). Needs Rosy. Rebased gate after Batch A/C1: 155 tests passed. Help-menu change is in the app target (not compiled by `swift build`): checked by the next Rosy build.

Plan after the 1.x audit (Renée, 2026-12-02): finish batches A–E (fixes to code Intel has). Unpicked new 1.x features are not a to-do list; only Batch F (per-agent context cap, Lock Model) was suggested. Chat thread smoothness (#3411, Batch H) only if Rosy shows scrolling is bad, ported in slices behind an off-by-default setting: it is a hand port into Intel's diverged `ChatView`/`MessageTableRepresentable`, the most used screen, and its bugs are visual/timing ones only a real Mac shows.

## 1.x Batch B: per-agent tool approvals, 2026-12-02

**Batch B (1.x, 2026-12-02): per-agent tool approvals.** Ported #3409 (adapted: path block on the existing approval card; no `ToolApprovalPresentation`), #3434 + #3489 (together; Intel has no `shared_tool_approval`, templates additionally never carry `tool_approvals` / `tools.policies`), #3481. Intel limits on top of upstream, owner's standing rule: an agent's Never Ask and per-tool Auto only answer ORDINARY registry tool calls and never cover spend (media, paid), secrets, configuration, network exposure, Computer/Browser Use, delegation, send/delete confirmations, tools with their own review, or destructive MCP tools. The list lives in one place, `ToolApprovalSafety`, built on `AttentionBatch.keptNameFragments` (so it cannot disagree with Approve the Rest) and re-checked when a card choice is committed. Default for every agent is Use Global Setting; Duplicate resets it; osaurus_config `tool_approvals`/`tools.policies` loosening is HIGH RISK and only applies after the user approves the plan; bundle imports and drafts never carry them (`ConfigApplyOptions.appliesToolApprovals`). Intel-vs-upstream difference: MCP tools with no hints stay blanket-exempt (spec default) where upstream treats them as ordinary. Gate points: both `CloudChatEngine` approval gates go through `ToolApprovalGate`; `Tools/ToolRegistry.swift` stays excluded and untouched. Future syncs of `ToolRegistry.runPermissionGate` must be re-applied to those two gates and to `ToolApprovalGate`, not to the excluded file.

Enforcement map (file:line) and 47 tests: see `ToolApprovalSafety.swift`, `AgentToolApproval.swift`, `ToolApprovalGate.swift`; tests named in the commits. Full suite on the rebased tree: 7475 tests, the only new failures were Vision OCR tests that fail the same way on older commits (machine, see `TEST_STORAGE_SAFETY.md` 2026-12-02).

### Choices made (Renée confirmed 2026-12-02: keep 1, Intel's stricter default for MCP tools with no hints, and 3, Never Ask / per-tool Auto also apply to unattended runs, like the global switch)

1. **MCP tools with no hints** (Intel stricter than upstream). Upstream #3481 counts only an explicit `destructiveHint: true` as blanket-exempt, so after it Auto-Allow All Tool Calls covers almost every connector tool. Intel keeps the spec default for no hints (not read-only, destructive): `MCPToolHints.isExemptFromBlanketApproval = !isReadOnly && destructive != false` (`MCPProviderTool.swift:59`). Effect: global Auto-Allow and Never Ask still do not cover an unannotated connector tool (unchanged from today), but the user can now grant the tool itself. If you want upstream's behaviour, change that one line.
2. **A destructive MCP tool may take a per-tool agent Auto** (the grant that names it), per #3481. It never takes Never Ask or the global switch. Everything else excluded (spend, secrets, ...) cannot take even a named grant.
3. **Unattended runs.** Never Ask and a per-tool Auto apply where the global switch already did: the card check runs before the "unattended run has no one to ask" refusal, as with Auto-Allow. So a schedule/watcher run of an agent set to Never Ask runs its ordinary tools. Say so if you want agent approvals limited to attended chats (one `guard` in `ToolApprovalGate`).
4. **Global Auto-Allow switch left as is** (upstream-exact, Renée 2026-09-30), except blanket-exempt tools are excluded from it now.
5. **Duplicate resets approvals** (safety deviation from upstream, which copies settings): `IntelManagerConformers.swift:761`.
6. Name-fragment matching is deliberately wide (`server`, `order`, `pay`, `click`, ...): a false match costs one click. A plugin tool named like a server will keep asking.
7. `ToolAutoAllowToggle` copy is unchanged (it is not an `L()` string upstream either); the chip popover and card list what still asks.
8. Not done: per-tool policy menu is on the Tools tab rows of a saved custom agent only (not on the Create Agent sheet draft); no `ToolApprovalPresentation` redesign (#3409).


## 1.x Batch C2: chat and tools fixes, 2026-12-02

1.x Batch C2: #3501 (plain-word tool names force a call only when invoked), #3300 (`$..$` math), #3480 (one-shot plugin `complete`/`complete_stream` without `session_id` no longer write chats; session-scoped plugin chats kept, unlike upstream which drops them; legacy http/plugin rows without dispatch task or session key hidden from the list, files kept), #3440 (Open in New Window moves the chat), #3467 (deletes from tab strip/History detach every window; pending-deletes/importer halves N/A) ported. #3322 and #3514 N/A: their files (`OpenAIAPI.swift`, `PromptManifest.swift`, `ToolRegistry.swift`) are excluded on Intel. Full-suite OCR failures were the stale e5rt test-helper cache (`TEST_STORAGE_SAFETY.md`). Rebased gate after Batch B: 191 tests passed.


## 1.x Batch F: agent controls, 2026-12-03

**Batch F (1.x, 2026-12-03).** Ported #3550 (per-agent context cap), #3423 (Lock Model), #3355 (reasoning saved per conversation; speculation half N/A).

- #3550: `generation_settings.context_length_cap` per custom agent (ConfigApply plan, range 2048...4194304) and a global **Context Window Cap** in Settings > Conversation > Advanced (`chat.json` `contextLengthCap`). Window = min(agent cap, global cap, model window), never raised. `IntelContextBudget.applyingContextCaps` / `resolveWindow(modelId:agentContextLengthCap:)`, also used by `AgentLoopBudget`, compaction, `CloudChatEngine` trim, subagent/Computer Use/AppleScript loops. Intel deviation: no `chat.context_length_cap` config key (Intel has no `chat` config section since scope reduction 2). Intel's `contextLength` stays the unknown-model fallback, not a cap.
- #3423: `Agent.modelLocked`, `AgentManager.lockedModel(for:)` (custom agent, built-in loop, non-empty model; in `IntelManagerConformers.swift`), editor switch, fixed lock chip, `/model` toast, older chats forced onto the locked model, `agents[].model_locked` in config/templates (`strictness: always`), `osaurus_inspect`. Duplicate keeps it (not a safety setting). Locked model missing: warning chip + composer notice + Send refused with toast; `IntelHTTPAgentRun` refuses a different `model`. Upstream's `ChatEngine.EngineError.agentModelUnavailable` N/A (ChatEngine not compiled).
- Rosy build 84 follow-ups (2026-12-03): the Send toast uses upstream's shorter copy (the model-named Intel copy overflowed the toast's three lines; the notice still names the model). Intel deviation in `ConfigPlanner.diffGenerationSettings`: the plan lists `generation_settings.<key>: old -> new` per key instead of upstream's struct description, which `display` cut at 80 characters before the changed key (`IntelGenerationSettingsPlanTextTests`). Keep it on future planner syncs.
- #3355: Intel's Thinking/effort DID leak across chats (written to `ModelOptionsStore.shared`). Now `ChatSessionData.modelControls` (`Models/Chat/ChatModelControls.swift`, keyed by lowercased model id), frozen into `ChatTurnGenerationControls` at send; tolerant decode. Leftover as upstream: a legacy per-model `disableThinking` stays the baseline.

Tests: `IntelContextWindowCapTests`, `AgentModelLockTests`, `ChatModelControlsTests`; old `agents.json`/`chat.json`/session files decode unchanged. Full suite 7517, only the Vision OCR machine failures. Rosy: `ROSY_BUILD_83_SHORT_LIST.md` G-M.


## 1.x Batch G: working folder, Stop, main-thread cuts, 2026-12-03

**Batch G (1.x, 2026-12-03).** Ported #3572 (`file_search` retries grep syntax as a case-insensitive regex when the literal finds nothing; `scanContent` refactor; `FileSearchRegexRetryTests`). Partial: #3574 + #3590 (one post-edit verification notice per path, spent only when delivered, wired in `CloudChatEngine` because Intel has no `AgentToolLoop`; Stop keeps the tool's own result, `normalizeExecutedToolResult` non-throwing in `IntelToolRegistryBoundary.swift`; `ToolEnvelope.fromError(CancellationError)` is a non-retryable `cancelled`; send waits at most 30 s for the folder restore, then sends without it with a toast). #3431 partial (`TurnAttachmentMessageCache` in `ChatView.turnToMessage`; tool preflight `@concurrent` off main and serialized once; `FileChangeJournal.scanManifest` walks with `fts`, skips unchanged manifest writes). #3562 partial (mic tap in the device's native format mixed to mono; Cmd+Z after a programmatic text reset; NULL-safe `AgentDatabase` reads). #3445 partial (Default agent's Apple-app refusal is a correctable `tool_not_found` steer toward `spawn_agent`; custom agents keep the terminal refusal; lazy permission panel deferred).

Not applicable, and why (don't redo): the lean code-only tool surface and delegation code mode (#3574, #3582, #3590) live in files Intel excludes (`SystemPromptComposer`, `ToolRegistry`, `ComposeRequest`, `SessionToolStateStore`); Intel has no `DelegationWorkspaceMode`, and cloud models keep the full tool list by design (`CONTEXT_BUDGET_INTEL.md`). #3582's folder pass-through fix is already in `TextSubagentKind`. #3565 and the chat-list half of #3431: Intel's chats are an in-memory dictionary with queued JSON writes (`IntelManagerConformers.swift`), no SQLite/`SyncConversationStore` read on main. Rebase conflict in `Localizable.xcstrings` resolved by a 3-way JSON key merge (the file has no trailing newline; `json.dumps(indent=2, separators=(',', ' : '))` reproduces it exactly). Full suite 7512 passed (6 known issues). Rosy: `ROSY_BUILD_83_SHORT_LIST.md` N-V.


## 1.x row 196: export Thinking and Diagnostics, 2026-12-03

Ported #3601: Export Conversation (Markdown / PDF / Zip) has opt-in **Thinking** (saved reasoning quoted above each answer, with its duration when recorded; the toggle is greyed with a note when the chat has none) and **Diagnostics** (tool call ids, "Result for <id>", a line with stop reason, thinking time, first-token time and "excluded from model context"). Both default off; old saved export options decode with them off. Intel deviation: no prompt token counts or model load time (Intel doesn't store them). Privacy: Intel's filter acts on outbound requests, the exporter has no redaction hook; reasoning comes from the same stored turn text as content, so exports have the same trust level as before; diagnostics carry no headers, keys or paths. Tests: `ChatSessionExporterDiagnosticsTests`. Full suite 7579 passed (6 known issues). Rosy: next build's list.


## 1.x row 185: menu bar inbox, 2026-12-03

Ported #3583 (adapted). Status item shows `AttentionCenter.blockingCount` beside the glyph ("99+" cap, tooltip and VoiceOver). `IntelStatusPanelView` (in `AppDelegate.swift`) gains `MenuBarInboxSection` (`Views/MenuBar/MenuBarInboxView.swift`): Needs You cards (same argument/step boxes as Approvals) and Updates (non-blocking notices, not app updates). Shared `Views/Approvals/AttentionAnswerModel.swift` now drives the Approvals rows too. Question replies: `AttentionItem.replyOptions`, `AttentionAction.reply`, `Outcome.replied`, `AttentionLimits` (16,384 chars); `PromptQueue` passes `ClarifyPromptState.submit`, the chat card's own entry. Popover sizing `.preferredContentSize`, stale popover retired, closed popover drops its content. Kept Intel's whole popover (server, URL, task row, gauges, Ask AI / Settings / Docs / Quit); 340 pt wide, dynamic height. `Views/Settings/StatusPanelView.swift` deleted (upstream deleted it; on Intel an unused stub).

**Safety deviation (important for future syncs):** upstream answers from the popover with `.inline`, which Intel's `AttentionCenter.accepts` trusts completely. Intel sends every popover answer as `.center`, so the Approvals tab's checks apply (no Allow where the item doesn't offer it, lease only where offered). `.replied` only from `.center`, only for a `.clarification` offering `.reply`; `AttentionItem.init` strips `.reply` from other kinds. Secrets/forms/plans are Open-only. Re-check this if `AttentionProducers.inline` is synced again.

Also fixed: Intel's `ManagementBadgeStore` stub published nothing, so the Approvals sidebar badge (described in "Attention center") never appeared; it now publishes `.approvals` from `blockingCount`. Tasks tab badge still empty on Intel (open). Not ported: the rest of #3583 (Help toolbar button, page fades, Help redesign). Clarification items carry up to 1,000 characters of the question (was 240). Tests: `AttentionMenuBarInboxTests` (16). Full suite 7587 passed. Rosy: `ROSY_BUILD_84_SHORT_LIST.md` F-N.


## 1.x Batch J row 130: CLI overhaul, 2026-12-03

Ported #3517 (`961e4328b`). `POST /cli/access` (`Networking/IntelHTTPCLIAccess.swift`): the app shows an Allow / Don't Allow alert; Allow mints a fresh `osc_` token (`CLIAccessStore.mint`; only its hash is stored, 0600, in the config dir; the CLI keeps the token in `~/.osaurus/cli/access-token` and sends `X-Osaurus-CLI-Token`). Refused unless physical loopback with no `Origin` and no `Sec-Fetch-Site` (Intel addition) and not over the secure channel or relay. 403 denied, 408 timeout, 429 cooldown after a denial, 409 while a prompt is open. The token counts as loopback trust only for a physical-loopback caller without `Origin` (`HTTPHandler.admit()`, Intel's own handler); a harness agent grant never rides it. Expose to Network never written. Settings > Server > Overview: Command-Line Tool Access row with Revoke. `SingleInstanceGuard` (Utils) called from `osaurusApp.swift` (app target): a second copy of the SAME bundle path hands focus to the first and exits (bundle id + path match, so the 1.x app and the Intel dev build never block each other; skipped under `OSAURUS_TEST_ROOT`). CLI: `osaurus agent`, `osaurus mcp install`, no duplicate app launch.

Kept vs upstream: plugin commands (`Commands/Tools/*`, `Commands/Manifest/*`) NOT removed, the signed plugin installer and Intel docs use them. Deferred: workflow commands, terminal approvals, and row 85 (#3478 Claude Code Osaurus tools / composer sign-in), deferred by Renée 2026-12-03 (she plans to use Claude Code with Osaurus later). Found, not fixed: Intel `Pull.swift` lacks upstream's path-containment hardening and HF-token support; no app observers for `control.serve/stop/ui/toolsReload`. Tests: `CLIAccessStoreTests`, `SingleInstanceGuardTests`, `CLIAccessGateTests` (in `HTTPAuthGateTests.swift`); CLI package `AgentCommandTests`, `LaunchDecisionTests`, `LocalServerClientTests`, `MCPInstallTests`, `ServerSupervisorTests`, `CLIDispatchTests`. Full suite 7618 passed. Live-hit check (2026-12-03 16:55-17:10): only 1.x-only paths changed (`sync/`, `sync-local/`, `container/`, `last-exit.json`); Intel-only `cli/` and `credentials-intel/` absent. Rosy: `ROSY_BUILD_84_SHORT_LIST.md` O-V.


## 1.x row 193: keyboard shortcuts and Chat menu, 2026-12-03

Ported #3597: `AppShortcutCatalog` (single source for every menu key), a Chat menu (between View and Window), Help > Keyboard Shortcuts window (⌘/, also `/help`), Find Next/Previous (⌘G/⇧⌘G), Focus Message Field (⌘L), Stop (⌘.), Search Chats (⌥⌘F, opens History), Toggle Inspector (⌃⌘I), ⌘1–⌘9 tabs. Moved as upstream: Toggle Sidebar ⌘B -> ⌃⌘S (⌘B kept as a hidden alias handled in the chat window), Next Agent ⇧⌘. -> ⌥⌘↓ (+ Previous ⌥⌘↑), Voice Detection ⇧⌘V -> ⌃⌘V (Chat menu). Unchanged: ⌘N, ⌘T, ⇧⌘T, ⌘F, ⌘W. Left out (Intel lacks them): Back, workflow commands, ⌘F on the Settings page; upstream's ⌘⌥; Global Hotkey default not ported (Intel has no default hotkey; `guide-getting-started.md` corrected). Settings search: no entry for the window (entries must land on a control); keywords added to existing entries. App-target edit (compiled OK by `build_rosy.sh` in the worktree 2026-12-03): `App/osaurus/osaurusApp.swift` (menus read `AppShortcut`, `findMenuCommands`, `chatMenuCommands`, `shortcut(_:)`, VAD item moved, Help item calls `appDelegate.showKeyboardShortcuts()`); every `ChatWindowManager` method it calls is checked by a test. Tests: `AppShortcutCatalogTests`, `ChatWindowStateShortcutActionsTests`, `IntelChatTabsTests` (replaced tab-shortcut tests). Full suite: 7618, only `SkillArchiveProcessRunnerTests` timing failures under load (pass alone). Rosy: `ROSY_BUILD_84_SHORT_LIST.md` W-AB.


## 1.x Batch J row 85: Claude Code uses Osaurus tools, 2026-12-03

Ported #3478 (`6311e1b76`), greenlit by Renée 2026-12-03 evening. "Allow Osaurus read tools" became **Use Osaurus Tools**: a Claude Code agent gets its whole Osaurus tool surface (plugins, apps, MCP servers, inspect/help) over the `osaurus mcp` bridge (`--tools a,b,c` names only, no `osh_` token on the command line; `OSU_PORT` in the config env). Switch in Agents > Configure > Claude Code Options and, for the Default agent, in Settings > Orchestrator (`Views/Agent/ClaudeCodeOptionsSection.swift`). Stop / end of turn cancels in-flight bridge calls. Composer picker hides Claude Code runtimes whose CLI is missing and shows "Not signed in"; picking a signed-out row opens sign-in first.

Deviations: **default OFF** (upstream defaults ON; Intel keeps OFF because the surface is now everything the agent has). The legacy `allowOsaurusTools` key is deliberately NOT read, so an old `true` loads OFF (cannot silently widen from inspect/help to all tools). Bridge calls run as an external surface: a tool set to Ask is refused with "needs approval in the Osaurus app ... Set it to Auto"; the external deny list still applies (no shell, file-write or Computer Use tools); `osaurus_config` stays behind "Allow Osaurus configuration changes". Bundle-import note and a declarative-config risk line when the switch is turned on.

**Picker probe decision (Renée, 2026-12-03): keep upstream.** Opening the model picker runs `claude --version` and `claude auth status` per Claude Code runtime, at most every 30 s per runtime (no prompt sent). This relaxes the earlier Intel rule "only the user's own actions start or probe a runtime"; opening the picker counts as the user's action. `HarnessUITests` guard allow-lists the probe file. If ever reverted: drop "hide uninstalled" and "Not signed in". Deferred: `run_workflow` / Architect bridge; tool-card details and tool-call-id header (Intel shows a harness tool call only as a pending name). Tests in the commit; full suite 7643 passed, rebased gate 1012 passed. Tests never start the real `claude`. Rosy: `ROSY_BUILD_84_SHORT_LIST.md` AC-AJ.

Intel addition (Renée, 2026-12-04, after Rosy 84 AE): `OrchestratorSettingsView.runtimeSection`, a Runs on picker for the Default agent through `AgentManager.updateRuntime(_:for: Agent.defaultId)`, mirroring the agent editor. Upstream has no such section (runtime only from the chat picker); keep it on future syncs of that file.

### Retired plugins and the notifications note (Intel) — 2026-12-25

- `time-intel` is retired (Renée): `PluginManager.supersededPluginIds` skips an
  installed copy, and no plugin may take a built-in's name any more
  (`publishedBuiltInReplacements` is gone). Removed from the plugin repo's
  index; see `INTEL_PLUGIN_PUBLISHING.md`.
- **Gap found:** Intel's Installed tab lists only loaded or failed plugins, so an
  installed *retired* plugin vanished with no way to uninstall it (also
  `search-intel` and upstream's Apple app plugins). It now gets upstream's
  registry card with "Built into Osaurus", and Browse hides retired plugins that
  aren't installed, as upstream.
- Approvals shows a note when macOS blocks Osaurus's banners (Intel only).

### Small fixes before build 100 (Intel) — 2026-12-25

- **Colours from names** use `StableHue.hue(for:)`. `hashValue` is seeded per
  launch; a test fails if any file under `Views/` uses `hashValue %` again.
- **Command-line tool → running app.** Intel's `AppDelegate` had none of
  upstream's `com.dinoki.osaurus.control.*` observers. `IntelControlCommands`
  handles `toolsReload` and `ui`. `serve` and `stop` stay unhandled on purpose:
  Intel's server runs as long as the app does, and any program on the Mac can
  post these notifications, so they must not change the port or Expose to
  Network. `osaurus serve --port/--expose` therefore changes nothing in a
  running app, and `osaurus stop` times out: use Settings › Server.
- A plugin removed with `osaurus tools uninstall` now has its tools' saved
  settings forgotten on reload; its Keychain secrets are left alone (the app's
  own Uninstall deletes them).
- **Beware:** `Networking/ServerController.swift` is excluded on Intel. The
  live one is in `Models/Chat/IntelConformers/IntelDataConformers.swift`
  (`startServer()` is a no-op; `restartServer()` applies `configuration`).
- **Pending prompts when a window closes.** Clarify questions already survived
  (adopted by `BackgroundTaskManager`; the card cancels only when it left the
  queue). The secret card still cancelled itself in `onDisappear`; it now asks
  the queue too. Stop and a discarded chat drain the queue, which cancels it.
- **Locked model unavailable:** `send` refused after the composer had cleared
  itself, losing the message. `returnToComposer` puts text and files back.

### Large folders without a prompt per command (upstream #3816) — 2026-12-25

- File history scans skip what `.gitignore` (nested too) and `.git/info/exclude`
  exclude plus more build folders; read-only shell pipelines never ask; a folder
  still over 256 MB offers **Don't ask again for this folder…**. Planner and
  `FileHistoryIgnore` are upstream verbatim.
- Intel differences: the list is under General > Advanced > Data & Storage > File
  History (no Privacy & Security tab); `.unsnapshottedFoldersChanged` replaces
  `.appConfigurationChanged`; `requestPolicyApproval` gained `standingChoice` and
  `commitApproval`; knowledge indexing keeps Intel's shorter default skip list.
- As upstream, the choice is *offered* only for runs answered on this Mac, but once
  given it also skips this one card for phone, scheduled and HTTP runs in that
  folder. Ordinary `shell_run` approvals are unchanged.

### Cards from tool results (Intel gap) — 2026-12-25

- `Models/Chat/ContentBlock.swift` is **excluded on Intel**. The live builder is
  `BlockMemoizer` in `Models/Chat/IntelConformers/IntelDataConformers.swift`. It
  never turned results into cards, so shared files, generated media, `render_chart`
  and ```` ```chart ```` blocks showed only a tool row or code (found on Rosy build
  100). `resultCard` and `replyBlocks` now do it as upstream.
- Intel gives the card the call's id: blocks are rebuilt on every streaming tick,
  and a fresh id each time would redraw it. Parsed results are cached.
- **Lesson:** a tool test that stops at the tool's result doesn't show that the
  person sees anything. Test new block kinds through `BlockMemoizer().blocks(from:)`
  (`Tests/Chat/IntelResultCardTests.swift`).

### One-argument `onChange` reads old values (Ventura) — 2026-12-25

- Upstream's `.onChange(of: x) { _, new in }` becomes `.onChange(of: x) { new in }`
  here (macOS 13). They are **not** equivalent: the one-argument closure belongs to
  the body from before the change. Plain `let` properties, body-local values and
  anything computed from them are still the old ones; `@State`, `@Binding`,
  observed objects and the new value itself are current.
- It made an approval dialog describe the wrong choice (Rosy build 100, DH3). All
  315 sites were read on 2026-12-25; fixed: `ThemedAlertPresenterModifier`, the
  rail widths in `ChatContentView`, `ChatModelPickerCard`, `PinnedFactsPanel`, the
  voice timer in `FloatingInputCard` and the delayed save in `ProjectInspectorPanel`.
- **When porting:** use only the new value and live state inside the closure. To
  publish several values that change together, observe one `Equatable` struct.
- Only the dialog was reproduced (its test fails on the old code). The others come
  from reading the code; the memory list did **not** misbehave on the build Mac.
- Same day: a full suite crashed because a leftover task read
  `OsaurusPaths.overrideRoot` while the next test set it. It and
  `ToolsPaths.overrideRoot` now sit behind a lock.

- Automations on Intel (scope, design, migration rules): [`AUTOMATIONS_INTEL.md`](AUTOMATIONS_INTEL.md).
- Settings → Projects (behaviour, what Delete does, differences): [`PROJECTS_SETTINGS_INTEL.md`](PROJECTS_SETTINGS_INTEL.md).

### Chat look #3962, stages 1 and 3: streaming, motion, long replies — 2026-12-31

Upstream `5b3bc0149`; scope in [`CHAT_LOOK_PORT_3962.md`](CHAT_LOOK_PORT_3962.md).

- **Stage 1:** 50 ms beat, word fade (`TrailingTextFader`), glide at the bottom
  (`ScrollAnchorManager`, driven by a `.common`-mode timer in
  `ChatFrameAnimator`, since `NSView.displayLink` is macOS 14). Reduce Motion
  turns both off. Paced typing is gone; a stopped or failed run calls
  `finishImmediately()`.
- **Stage 3:** `ReplySegmenter` cuts replies over 4,000 bytes into rows. The
  first keeps `assistant-<turn>`, later ones add `-p<n>`.
- **Intel differs:** the block builder is `IntelDataConformers.swift`.
  `BlockMemoizer` keeps the rows above the streaming reply while every turn's
  `ChatTurn.blockRevision` is unchanged, so **a new stored property on
  `ChatTurn` that rows are built from needs `didSet { touch() }`**, or the
  change will not show while a reply streams. `appendContent` /
  `appendThinking` count only what arrived.
- **Intel addition:** Cmd+A in a row of a cut reply selects the whole reply
  (upstream selects one row).
- An unfinished ```` ```chart ```` fence stays in the text around it, as before.
- Not ported: theme inspector scoping, activity row outsets (later stages).
- Tests: `ReplySegmenterTests` (includes work per update against reply
  length), `StreamingTextRevealTests`, `ChatGlideTests`,
  `StreamingDeltaProcessorTests`.

### Public release 1.0.68 (build 118) — 2027-01-01

Cut with `BUILD_NUMBER=118 scripts/release/cut_intel_release.sh 1.0.68 "$(cat docs/RELEASE_NOTES_INTEL_1.0.68.md)"` from `86bc7d13b`, with Renée's
explicit yes. Push `intel-fork` first: the release tag points at GitHub's branch head. Contents: Automations, the chat look (#3962), Theme Designer
(#3843), Server settings (#3846), the green app icon, Projects in Settings, Japanese (beta) and about a thousand missing translations.
Builds 112 to 117 were its candidates; 117 passed on Rosy, and 118 adds only the cancelled-request fix (tested on the M4, full suite of 8,748).
Build 118 itself has not been launched on Rosy yet, and Ventura is untested, as the notes say.

Verified after publishing: not a draft or prerelease; the downloaded zip (84,419,143 bytes, SHA-256 `c6d9e738…6430feb4`) equals the local one and the
appcast `length`; strict codesign with `Osaurus Intel Code Signing`, x86_64, minimum macOS 13.0, CLI prints `Osaurus 1.0.68 (118)`; the live feed serves
118 and its signature verifies against the same `SUPublicEDKey`. Appcast commit `6b0a79e7e`. **The next release needs a build number above 118.**

