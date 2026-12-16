# Upstream 1.x audit, 2026-12-14

**Range:** `34515b436..upstream/main` (`0fc55fc8d`, 2026-12-14), 130 commits. Read-only audit against `intel-fork` at `8fa64b592`, by a Sonnet helper; the lead reviewed it. The previous audit is `UPSTREAM_AUDIT_1X_2026-12-04.md`.

**How it was checked.** `Package.swift` excludes about 120 upstream files from the Intel build. Intel's own classes live in `Models/Chat/IntelConformers/` and `Networking/Intel*`. Every Port row names a file that is actually compiled (for example, Intel's `ToolRegistry`, `SystemPromptComposer` and `ManagementBadgeStore` are the stubs in the conformer files).

**Summary.** Most of the range is 1.x-only product work (Home and Spaces, Lessons, Workflows and Architect, Sync, Channels, NEAR TEE) or Apple-silicon runtime work. The fixes that can reach Intel users, by impact:
- a TextKit crash in code blocks and tables;
- Mail.app freezing, and an AppleScript stack overflow;
- the Action Bar deleting a user's own starters;
- local file links failing with error -50;
- file history cloning large folders;
- `spawn_agent` children cancelled while they wait for an approval;
- Esc closing the chat during IME composition;
- compaction failing on hosted reasoning models.

## Port (ordered by user impact)

Batch 1 notes (2026-12-14):
- **Chat window.** `ChatPanel` in `ChatWindowManager.swift` is inside `#if !OSAURUS_INTEL` and is not compiled. Intel's chat window is `IntelChatWindow`, a plain `NSWindow`, and the IME Esc guard lives in its `performKeyEquivalent`.
- **Themes.** `ThemeProtocol` has no `surface`: use `primaryBackground`. The test themes are `DarkTheme()` and `LightTheme()`.
- **Compaction budget.** The summary budget is `max(1024, min(4096, window/4))`. The 8192 ceiling for models whose reasoning can't be turned off is never reached today, because Intel's summary request always sends `disableThinking`.
- **Table headers.** The table-header half of #3740 is not needed: Intel bolds headers through `NSFontManager` and keeps the monospace face.

Mail and AppleScript notes (#3634, #3712, 2026-12-14):
- **Script thread.** `AppleScriptExecutor` runs scripts on one long-lived `Thread` with an 8 MB stack (`SerialScriptThread`), not a dispatch queue, and drains an autorelease pool per job (an Intel addition). Tests use the `runOnScriptThreadForTesting` seam.
- **Heartbeat.** It now ticks every 10 ms, and `withMainRunLoopHeartbeat` wraps `AppleScriptBridge.run`.
- **Mail lookups.** Mail reads columns in bulk. An id that was never listed is looked up only among the newest 2,000 messages.
- **Left out.** Upstream's `MailAccountCheck` (no-account message) is not on Intel; upstream's #3634 tools already call it, so it could be ported later.
- **Upstream tests.** Intel has no `ToolNodeExecutor` or `JSONSchemaValidator`, so upstream tests that use them need adapting.

Batch 2 small fixes (2026-12-14):
- **Hosted-model errors.** They are `CloudChatError.httpError(provider:status:message:)` on Intel. Upstream's `RemoteProviderServiceError` and `WorkflowFailure` are excluded, so #3713 maps from the former's status and #3627's retryable part is not ported.
- **"Content you read".** The section sits after Risk-Aware Actions on the full prompt path. On the lean path the composer appends it itself; `IntelPromptDiscipline.sections` still returns `[]` there.
- **`shell_run` and Xcode (#3684).** It sets `XCODE_XCCONFIG_FILE` to a generated xcconfig in `$TMPDIR`: `-disable-sandbox` for Swift, user-script sandboxing off, module cache in `$TMPDIR`. This skips only Xcode's own nested sandboxes, which macOS refuses inside the outer profile anyway. The outer Seatbelt profile is unchanged and pinned by tests. `xcodebuild` needs `-derivedDataPath "$TMPDIR/DerivedData"`, and the new hint says so.
- **Token limits (#3526).** The limits go up to 262,144, with matching `default_agent.max_tokens` and manifest text. The agent editor gets a Context Window Cap row (`AgentGenerationSettings.contextLengthCap`). Two limits still stop at 65,536, as upstream: the Intel-only "Max child tokens" in `OrchestratorDelegationSheet`, and the global Max Tokens in `ChatSettingsView`.

Batch 2 links and file history (2026-12-14):
- **Chat links.** `Services/Chat/ChatLinkResolver.swift` resolves chat links against the working folder and the artifacts folder. It refuses `..` and symlink escapes, and a scheme-less URL never reaches `NSWorkspace`. Intel has no VM sandbox mount, so `/workspace/...` paths give File Not Found.
- **Intel addition.** A linked app, installer or script (`.app`, `.command`, `.pkg`, `.dmg`, `.scpt`, `.workflow`, or an executable file without an extension) is revealed in Finder, never opened. Upstream opens it.
- **Ported 2026-12-15.** #3741's prompt line (deliver files with `share_artifact`, not local-path links) is in `SystemPromptTemplates.swift`; Intel's `IntelPromptDiscipline.sections` already drops the bullet when `share_artifact` isn't offered.
- **File history.** It is on by default (`FileHistoryRetention.enabled` decodes `true`). Host folders over 256 MB fall back to per-file capture. Settings has a "Save File History" switch and a "Clear History" button. New anchors inside the Advanced disclosure must be listed in `advancedAnchorIds` (`ConfigurationView.swift`).
- **Full suite.** It passed after these merges: 7865 tests, 6 known issues.

Action Bar note (#3695, done): readers must use `Agent.actionBarQuickActions(defaults:)`, never `chatQuickActions` directly. `chatQuickActionsHidden` and `AgentQuickAction.source` are new keys. An older Intel build ignores them and loses no starters, though it shows a hidden bar. Intel keeps a hidden bar hidden through a re-import; upstream would turn a legacy `[]` back on.

| PR | sha | What breaks for the user | Intel location | Effort |
|---|---|---|---|---|
| #3680 **Done** | `4e1ced214` | Arrow keys in a focused code block, diff or table cell crash the app (TextKit 2 view silently downgraded when `.layoutManager` is read). | Create as TextKit 1 (`usingTextLayoutManager: false`): `Views/Chat/NativeBlockViews.swift` l.1026 `CodeNSTextView()`, l.1533 `CellTextView(frame:)`; `Views/Chat/NativeFileDiffView.swift` l.398; `Views/Common/CodeBlockView.swift` l.270 | S |
| #3634 **Done** | `2dbe27e83` | Mail tools freeze Mail.app up to 2 min on big mailboxes (every `whose`/index lookup reloads the mailbox). AppleScript runs on a 512 KB dispatch stack, which can overflow on long lists and crash; upstream moves it to an 8 MB thread. The heartbeat drops from 0.25 s to 10 ms. | `AppleApps/Mail/MailService.swift` l.224-294 (bulk column reads), `AppleScript/Exec/AppleScriptExecutor.swift` l.98 and l.142, `AppleApps/Mail/MailTools.swift`, `AppleApps/Support/AppleScriptBridge.swift`. Intel's executor path differs from upstream's. | M-L |
| #3695 + #3752 part 4 **Done `083b956cc`** | `d0e616766`, `b244000c5` | Switching the Action Bar off saves `[]` and on saves `nil`: the person's own starters are lost. A template or bundle re-import overwrites them too. | `Views/Agent/AgentsView.swift` l.5144-5152; upstream adds `Agent.chatQuickActionsHidden`, a shared resolver and `source` on `AgentQuickAction` (`Models/Agent/Agent.swift` l.12). Readers: `ChatView.swift` l.5608, `Networking/IntelHTTPAgents.swift` l.96, `IntelManagerConformers.swift` l.741. Import merge: `Services/Import/PendingImportProcessor.swift` | M |
| #3741 **Done** | `dfdaad5e5` | A scheme-less or unresolvable chat link goes straight to `NSWorkspace.open` and fails with Launch Services -50. | `Views/Chat/SelectableTextView.swift` l.1091-1096, l.1127-1249; `Views/Common/CodeBlockView.swift` l.512. Add `ChatLinkResolver`/`ChatLinkHandler`; keep the working-folder part, skip the VM-sandbox part | M |
| #3752 part 8 (#3522) **Done** | `b244000c5` | File history clones a whole large host folder (`~/Downloads`) into `file-history/shadows`, pinning disk and keeping private files in a hidden folder. | `Services/FileHistory/FileChangeJournal.swift` l.134-136, l.748; add `maxHostShadowBytes` (256 MB), the enabled flag, `pruneShadows(dropAllUnused:)`, the toggle and Clear button in `Views/Settings/FileHistoryRetentionSection.swift` | M |
| #3729 (part) **Done** | `cfdeeee7c` | A `spawn_agent` child waiting on an approval card is charged against its run budget and the watchdog, so it can be cancelled while the person decides. | `Services/AgentDelegation/AgentDelegationDispatcher.swift` l.556-585, l.600; `Managers/BackgroundTaskManager.swift` `awaitCompletionWithToolFailure`; needs a `DeadlineClock` (`Utils/AsyncDeadline.swift` lacks one). Workflow parts N/A | M |
| #3719 (#3689) **Done** | `2a763df2d` | Esc to revert an IME conversion (kanji, pinyin) closes the chat window or dismisses cards. | Esc monitor `Views/Chat/ChatView.swift` l.6382; `NSWindow.hasActiveIMEComposition` plus guards in `Views/Chat/EditableTextView.swift`, `Views/Common/IMEAwareTextField.swift`, `Views/Common/AnchoredCardPresenter.swift` l.569 | S-M |
| #3738 **Done (compaction half)** | `f59990af1` | Compaction fails with "truncated summary": Intel caps the summary at 1024 tokens, which a hosted reasoning model can spend on reasoning. Compaction half only. | `Services/Chat/IntelContextCompaction.swift` l.110, l.271: scale with the context window (up to 4096, or 8192 if reasoning can't be off); length guidance in the prompt | S |
| #3752 part 2 (#3740) **Done** | `b244000c5` | CJK text inside inline code shows blank glyphs. | `Views/Chat/SelectableTextView.swift` `applyThemeStyling` l.841-860 (`.inlineCodeSpan` marker, drop `.inlinePresentationIntent`); table headers in `NativeBlockViews.swift` | S |
| #3718 **Done** | `613d21727` | Nano Banana images are stored as multi-MB base64 in the turn text, bloating the chat file and slowing rendering. | `Services/Provider/IntelGeminiAdapter.swift` `imageMarkdown` l.217, inverse l.226 (write to `generated-images/`, link it). The `responseFormat` rename does not apply | M |
| #3753 **Done** | `d94272ef2` | An agent with a locked model can't change reasoning effort or Thinking for the chat. | `Views/Chat/FloatingInputCard.swift` `lockedModelChip` l.2307: open an options-only `ChatModelPickerCard` | M |
| #3766 (#3764) **Done** | `b47de4b2d` | Pasting several Finder files attaches only one (or the icon); pasting a folder blames the model. | `Services/Context/IsolatedPasteboard.swift` (`fileURLs()`), `ClipboardService.swift`, `FloatingInputCard.swift` paste handler and folder toast | M |
| #3709 (part) **Done** | `c17fe70de` | PDF checkboxes and radio buttons filled through PDFKit lose their states; a Markdown task list exported to a document prints "[ ]". | `Services/Documents/PDFEditor.swift` l.188-255 + new `PDFFormStateWriter` (M); `MarkdownRichTextRenderer.swift` `taskBox` (S). The Vision CPU retry is macOS 14 only: N/A | M + S |
| #3679 **Done** | `aaf2b7ce7` | Insights builds a `DateFormatter` per row per render (hang). | `Models/Chat/RequestLog.swift` l.968, `Views/Insights/InsightsView.swift` l.424-438 | S |
| #3660 **Done** | `a074258e3` | A runaway agent-DB query holds the queue and Stop can't interrupt it; `db_*` calls in one batch can run out of order; children may lack DB tools. | `Storage/AgentDatabase.swift` (progress handler, `AgentDatabaseCancellation`), `Tools/Database/DatabaseTools.swift`, `IntelAgentLoopTerminal.swift` (batch key `agent-db`), `TextSubagentKind.swift` | M-L |
| #3710 (Stage 2) **Done** | `abbe85ade` | Nothing tells the model that file, mail, message and shell text is information, not instructions (prompt injection). | Add `untrustedContentGuidance` to `Services/Chat/SystemPromptTemplates.swift`; append it in Intel's composer stub (`IntelDataConformers.swift` l.2811) when those tools are offered | S |
| #3669 (part) **Done (penalties, effort, thinking; format rejected)** | `11e486640` | Local API parity: `/responses` drops frequency/presence penalties; `/messages` ignores `output_config.effort`/`format`; Anthropic thinking budgets need `explicitBudget`. | `Models/API/OpenResponsesAPI.swift` l.1417-1418, `Models/API/AnthropicAPI.swift` l.47-60, `AnthropicReasoningContract.swift`, `ChatTurnGenerationControls.swift` | S-M |
| #3712 (Stage 4, part) **Done (AppleScript hop and `skipped_after_rejection`)** | `e0e8bdd03` | A call skipped because an earlier call in its batch was rejected is itself `rejected` and can end the run as the cause. After AppleScript, the hop to main can stall. | `CloudChatEngine.swift` l.696, `IntelAgentLoopTerminal.swift` l.609, `Tools/ToolEnvelope.swift` (`skipped_after_rejection`); `AppleScriptBridge.swift` l.60-90 (`withMainRunLoopHeartbeat`, with #3634) | S |
| #3659 (part) **Done** | `4c4d98e60` | `osaurus_config` lets the Default agent take another agent's name; its provider-edit error tells the model to remove and re-add the provider, which deletes the key. | `Configuration/Declarative/ConfigPlanner.swift` | S |
| #3752 part 7 (#3684) **Done** | `b244000c5` | `xcodebuild` in `shell_run` fails on macros/SwiftUI (nested `sandbox_apply` refused). | `Folder/FolderTools.swift` `ShellRunTool` l.5136; `Folder/ShellSandboxProfile.swift` (`ensureXcodeSandboxConfigFile`) | S |
| #3713 **Done** | `d95fa4199` | An upstream 4xx from a hosted model reaches an API client as 5xx. | `Networking/IntelHTTPInference.swift` l.611 (`httpStatus < 500`, `upstreamRequestRejection`) | S |
| #3627 **Done** | `b8138aa8c` | A `prompt_cache_key` over 64 characters gets a 400 from OpenAI (possible with a client-supplied `session_id`). | `CloudChatEngine.swift` l.4145, `Services/Provider/IntelCodexResponsesAdapter.swift` l.229: digest when too long or invalid | S |
| #3752 part 9 (#3526) **Done** | `b244000c5` | Orchestrator Max Output Tokens and subagent budget cap at 65,536 (upstream 262,144); the agent editor lacks the Context Window Cap row. | `Models/AgentDelegation/SubagentConfiguration.swift` l.286, `Views/Settings/OrchestratorSettingsView.swift` l.273, `Views/Agent/AgentGenerationSettingsEditor.swift` | S |

## Pick? (features and UX to offer Renée)

- **Done 2026-12-15** #3625 `ee97a5e0c`: Max Tool Attempts ceiling 50 → 200 (Intel clamps 1...50 in `ChatSettingsView` l.366, l.583). S.
- **Done 2026-12-15** #3707 `923ef4d68`: sticky reasoning defaults, portable options across models, levels from the router's `/models`; fixes stale "Thinking Off" next to a chosen effort. M-L.
- **Done 2026-12-16 (performance part only)** #3748 `ffa92c467`: Osaurus Cloud prices, Wallet & Credits redesign; the picker stops re-evaluating the whole composer (may help Rosy's Core m3).
- **Done 2026-12-15** #3778 `951ab9666`: show the router's `display_name`. S.
- **Done 2026-12-15** #3655 `c4395608a`: faster streaming reveal (drains in 240 ms, not about 1 s). Constants in `Utils/StreamingDeltaProcessor.swift`. S.
- **Done 2026-12-16** #3704 `060d66206`: Max Steps per Run for Computer/Browser Use, resumable partial results. L.
- **Done 2026-12-16 (queue + crash reload; window part N/A)** #3737 `c4b90a3d7`: Browser Use window stays open, one run per agent, crash reload. L.
- **Done 2026-12-15** #3769 `f05d533c9`: in-process refusal to touch the real `~/.osaurus` or Keychain in tests; backs the test-gate rule. M.
- #3761 `38ec59c43`: one skills and packs catalog, `add_skill` tool that asks. L.
- **Done 2026-12-15** #3775 `619b58a07`: step through attached images with arrows. S-M.
- **Done 2026-12-16 (chat path)** #3703 `0658b63f6`: Gemini Nano Banana 3. M.
- **Done 2026-12-15** #3777 `bcd3836a5`: tighter `todo`/`complete`/`clarify` descriptions. S.
- **Done 2026-12-15** #3709 (list statements): calculator accepts `a, b` as separate steps. S.
- Bigger surfaces, only if asked: Lessons (#3650/#3668/#3671), Wrapped (#3614/#3633/#3652), agent page reorganised (#3697), symbol picker (#3695).
- UI polish, read at message level only (#3666/#3678/#3688/#3690/#3721/#3747): docked File Changes pane, picker tooltips, approvals shown only in the asking chat's window, scroll-bar theme.

## Defer (prerequisite missing)

- #3626 `22d94204c`, #3661 `db420a094` (NEAR TEE E2EE, encrypted Cloud defaults): `OsaurusTEEFFI` xcframework is arm64 only; needs an x86_64 build or a CryptoKit port.
- Sync and devices (#3706, #3715, #3716, #3724, #3733, #3739, #3749, #3763, #3771, #3779, #3780, #3782): `OsaurusSyncFFI` is arm64 only; Intel pairs phones directly (`Services/MobileConnect`).
- #3711 `f170b4c94` (Computer Use grounding calibration): needs `GroundingProfile` and its store.
- #3691 `fbf15ad76` (Channels): Channels deferred until someone asks.

## Done

- #3676 cron DST (`62e4e337c`, Port #3373). #3667: `MessageTableRepresentable.sizeThatFits` already uses the proposal. #3635: Intel's table re-places cells on every layout (not tested on window activation). #3709 calculator empty lists already refused.
- #3693 memory (stages 0-2 merged, `MEMORY_1X_UPGRADE_PLAN.md`); #3610, #3593, #3621, #3595, #3623 (`1e647e950`..`84a113cd2`); #3752 part 5 (`AgentDataWiper`).

## N/A (code Intel doesn't have)

#3687 (sheet restyle; Intel sets no sheet `styleMask`), #3682 (`DirectoryPickerService`, MLX only), #3631 (Intel's badge store never reads `ToolRegistry`), #3630, #3639, #3683 (Intel uses SwiftUI's lazy `.contextMenu`), #3656/#3665 (local catalog), #3752 parts 1, 3, 6, #3770 (Sync paths), #3756/#3757 (local compaction), #3759 (test-only), Home/Spaces/widgets (#3628, #3637, #3745, #3649), Workflows/Architect/Configurator (#3651, #3670, #3705, #3720, #3723, #3727), Chat Width (#3619 reverted by #3653), VM sandbox subnet (#3672, #3736), #3696, #3641.

## Skipped

Japanese strings (#3617 … #3768, 11 commits), vmlx/MLX pins, local model catalog and runtime, Nightly/Release/appcast, evals, docs only (#3618, #3755).

## Not verified

Nothing was built or run. Open questions: #3660 (do Intel children get `db_*` today?), #3631 (launch cost of Intel's `ToolRegistry.init`), #3635 (cell scramble on activation), #3770 (does the paired-phone API send host paths?), and the UI polish commits above.

## Suggested batches

1. Crash and data loss: #3680, #3695 + #3752 part 4, #3634 + #3712 (AppleScript).
2. Small and medium: #3741, #3719, #3738, #3752 parts 2, 7, 8, #3679, #3710, #3713, #3659, #3627.
3. Rosy: arrow keys in a code block, hide/show the Action Bar, Japanese Esc, long-chat compaction on a hosted reasoning model, a local `file:` link, Mail search on a large mailbox.

## Batch 3 notes (2026-12-15)

Merged at `bcba58af9`; full suite 7888 passed (2 known issues), i18n check OK.

- **#3718 Gemini images.** Images now go to `OsaurusPaths.generatedImages()` and the turn holds a `file://` link; old base64 turns still load. Intel deviation: `inlineImageParts` only reads `file://` links inside `generated-images/` (`SharedArtifact.canonicalizedURL` + `isContained`), because upstream reads any `file://` link, so a model-written link could send an arbitrary local file to Gemini. `generated-images/` is now written by Gemini, Venice and Osaurus Cloud; cleanup must know that. Base64 stays only if the disk write fails.
- **#3709 PDF.** `PDFFormStateWriter.swift` is verbatim upstream; `PDFEditor` appends checkbox/radio states and `/NeedAppearances` as an incremental update. The `withKnownIssue("PDFKit radio state / NeedAppearances under x86_64")` wrapper in `DocumentEditTests` was removed; it passes on the arm64 gate only, so Rosy must confirm (Rosy 88 item AI).
- **#3669 part.** Intel's compiled `ChatCompletionRequest` is in `Networking/HTTPHandler.swift` (`Models/API/OpenAIAPI.swift` is excluded) and has no `reasoning_effort`/`enable_thinking`; `/messages` effort and thinking map to `modelOptions["reasoningEffort"]` / `["disableThinking"]`. `output_config.format` with `json_schema` is rejected with 400 (upstream converts it to `response_format`, which Intel can't carry). `wireControls` has `explicitBudget` but nothing on Intel passes it yet. Ollama, the Qwen `ModelOptions` change and `output_tokens_details` not ported.
- **#3753.** Options-only `ChatModelPickerCard` from `lockedModelChip`. Not ported (absent on Intel): remote-agent pin, `ModelPickerPresentation`, reasoning footer, `SelectorChip` quiet mode, the Guide text.
- **#3766.** `fileURLs()` reads every pasteboard item; folders get their own toast. Upstream's `ClipboardContentDiagnosticsTests` edit skipped (Intel's file lacks that test).

## Batch 4 notes (2026-12-15)

Merged at `391f0d34a`; full suite 7908 passed (2 known issues). CloudChatEngine markers unchanged.

- **#3660.** Answer to the open question: Intel's spawned children already get `db_*`. They run as `.delegation` sessions and Intel's composer (`composeChatContext` in `IntelDataConformers.swift`; upstream `SystemPromptComposer.swift` is excluded) gives them the target agent's `ToolRegistry.databaseToolNames` when Database is on, so upstream's "children may lack DB tools" half doesn't apply. Ported: progress-handler interrupt (`AgentDatabaseCancellation.swift`), `cancelled`/`partiallyCommitted` errors, atomic `isOpen`, and the `agent-db` batch key in `IntelParallelToolBatch.swift` (from `ToolRegistry.databaseToolNames`, not `SystemPromptComposer.agentDBToolNames`). Intel's authorizer guard (`installAgentSQLGuard`, blocks ATTACH and VACUUM INTO) and `prepareSingleReadOnlyStatement` must stay active under the interrupt wrapper in any later upstream change to `query`, `forEachQueryRow`, `execute` or `runMigration`. Not ported (absent on Intel): `TextSubagentKind` child-prompt helpers, `AgentToolLoop`, `SubagentJobEvaluator`, Evals, `workflow-draft` key.
- **#3729 part.** `DeadlineClock` (added by #3729 itself) in `Utils/AsyncDeadline.swift`; the `spawn_agent` watcher pauses its clock while the child is `.waitingForInput`, and `awaitCompletionWithToolFailure(pausedBy:)` re-arms the watchdog for the remainder. `queueGrace` still applies while queued. `ChatExecutionContext.approvalWait` exists but nothing on Intel publishes to it yet; if upstream's approval-card flow is ported later, it should publish there so nested deadlines pause together. Workflow parts and `queueWait` not ported.
- **#3712 Stage 4.** `ToolEnvelope.skippedAfterBatchRejection` marks `skipped_after_rejection: true`; `CloudChatEngine.skippedAfterRejectionResult` uses it (the only edit there) and `IntelAgentLoopTerminal.shouldStopAfterToolOutcome` ignores marked skips, so the earlier call's own failure decides the stop.

## Batch 5 notes (2026-12-15, Renée picked the "small wins pack")

Merged at `4395aa8fc`; full suite 7920 passed (2 known issues). Not picked from this menu: #3707, #3775, #3703, #3748, #3704, #3737, the bigger surfaces and the UI polish.

- **#3769.** New `OsaurusRepository/TestProcessIsolation.swift`. In a test process the Keychain is off even without `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS` (`disablesKeychainForProcess` = env flag OR `TestProcessIsolation.disablesKeychain`); `ConfigDiskWriter.write` and `EncryptedSQLiteOpener.open` refuse the real `~/.osaurus` and `~/.osaurus-spaces`; `ToolsPaths.root()` and `SpaceRegistry.directory()` return a per-process temp path. Intel keeps `OsaurusPaths.root()` as `fatalError` with no root (stricter than upstream, after the 2026-10-07 incident). Opt-outs: `OSAURUS_TESTS_USE_REAL_KEYCHAIN=1`, `OSAURUS_TESTS_USE_REAL_ROOT=1`. Lead check 2026-12-15: every non-test `SecItem*` call sits behind `disablesKeychainForProcess` directly or via its caller (MasterKey writes via `install`, the shared-group migration via `getPrivateKey`). SyncService guards, Makefile/CI/scheme parts N/A.
- **#3625.** `maxToolAttemptsRange = 1...200`. Note: the HTTP agent run (`/agents/{id}/run`, `IntelHTTPAgentRun.swift` l.564) still caps at 120 iterations, as upstream does.
- **#3655** constants only (28 chars per tick, 15 ticks). **#3778** `OsaurusRouterModel.displayName` (optional, `display_name`). **#3777** `complete`/`clarify` text verbatim; Intel keeps its split `TodoTool` (x86_64 type-checker) with the all-done reply added. **#3709 calculator** accepts `a, b`, `(a, b)`, `[a, b]`.

## Batch 6 notes (2026-12-15, Renée picked #3707 then #3775)

Merged at `6eec0ddfa`; full suite 7932 passed (2 known issues), no live hits.

- **#3707.** `ChatTurnGenerationControls.modelOptions(_:shadowedBy:overrides:)` is now the single place that decides which layer owns reasoning on Intel: a reasoning choice from the agent, chat or turn drops the saved model default's `disableThinking`/`reasoningEffort` together (the stale "Thinking Off" fix). Picker footer: "Make default for <agent or model>" / "Restore built-in" (`ModelOptionsSnapshot.saveReasoningDefault`), row tags Default/Agent/Built-in. An agent's model change translates Off, keeps exact matches, otherwise clears to Inherit with a toast (`IntelManagerConformers.reconcileReasoningWithModel`). Not ported (excluded on Intel): router `/models` reasoning contract (`RemoteReasoningPolicy`, `ModelPickerItemCache`), NEAR sealed fields, `ChatEngine` send-time repair (so stale agents are fixed at model switch only), editor caption, tri-state Thinking. Intel facts: `ModelPickerOptionsControl` lives in `Views/Model/ModelPickerOptionsControl.swift`; Intel's `AgentManager` isn't main-actor, `ToastManager` is.
- **#3775.** The full-size image viewer is a gallery over the chat's attachments or the composer's pending images (Previous/Next, ←/→ wrap, "N of M"). Intel's composer had no image preview before; added `PendingImagePreview` and tap-to-preview thumbnails. Keys go through `ImageGalleryKeyHandler` (an `NSEvent` local monitor in `MarkdownImageView.swift`), which passes events through for text fields, IME composition, modifiers and single images; reuse it for Ventura key handling. German "Previous" fixed to "Zurück".

## Batch 7 notes (2026-12-16, Renée picked #3703)

`0fd766400`. Chat path only: `GeminiNanoBanana3ImageProfile` in `ModelOptions.swift` (registered BEFORE `GeminiProImageProfile`, which matches any `nano-banana` id and would shadow it): 14 aspect ratios + Auto, 1K-8K, Background, Mode (generate / upscale / layered SVG), Thinking (minimal / medium / high), Output. `IntelGeminiAdapter` builds upstream's request shape for it: no tools, `toolConfig`, sampling fields, `maxOutputTokens` or JSON mode; `imageConfig.background`/`task`, `imageOutputOptions`; `TRANSPARENT` dropped for `SVG_LAYERING`; `thinkingLevel` uppercase (other Gemini 3 models send lowercase via `GeminiReasoningContract`). Layered SVG output already saves through #3718's `generated-images/` path. Not ported (excluded or absent on Intel): `GeminiAPI.swift` image config, the media pipeline (`GeminiMediaClient`, `MediaSpec`, `MediaNodeExecutor`, `NativeImageTools`, `ImageSubagentKind`, workflow validator), the composer media chips; a Gemini media catalog on Intel would be a new feature needing its own consent and spending design. Nano Banana 3 sends no tools, so agents using it can only do plain image chat.

## Batch 8: commits after this audit (2026-12-16)

`0fc55fc8d..120a5960e`, 16 commits, read at message level by the lead. Most are 1.x-only (Sync, iPhone workflows, vmlx pins, Japanese localisation, Models sharing, Prompt Lab). Ported:

- **#3791** (`c33b243d9`) Privacy Filter: no 8,000-character field cut (an address split at the cut escaped redaction); a skipped URL still gets its nested email reviewed and the leak check sees nested matches; only the exact post-substitution spelling of a skipped URL is exempt; the URL pattern consumes a whole `[EMAIL_1]` placeholder. Adapted by hand onto Intel's older `MessageScrubbing.swift`, `PrivacyFilterEngine.swift`, `PrivacyFilterPipeline.swift`, `RegexEntityDetector.swift`; Intel-specific `MailReadPrivacyTests` (Intel has no mail tool, never-redact list or classifier).
- **#3792** (`222d4d73d`) The tool approval panel is a passive floating panel: no `NSApp.activate`, hides while Osaurus is inactive, takes key focus only after a click or the notification's Open action, Return/Esc need explicit focus plus the 0.8 s arm delay (`shouldAcceptKeyboardShortcut(explicitlyFocused:shownFor:)`), focus returns to the previous app. Desktop notification only while inactive, category `.tool` with an Open action (`AttentionCenter.refreshToolApprovalDesktop`). Intel has no phone notification channel.
- **#3801** (`a7a2cad3d`) Accessibility Grant opens System Settings when the prompt is silent (Ventura URL `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`, unverified on Ventura); reference-counted refresh timer, re-check on app activation, refresh button on ungranted rows.
- **#3788** (`8c98d604a`, Intel part) Esc routing in `ChatView.routeEscape` (testable static): IME, held key and sheets first, then slash popup, popovers, alerts, inline editors, voice overlay, prompts, find bar, single-line fields, then it stops a streaming reply or running tools. **Behaviour change: idle Esc no longer closes the chat window** (upstream's choice; `IntelChatWindow.cancelOperation` is a no-op). Skipped: composer history, follow-up suggestion insertion, focus controller, menu availability, Settings/Insights/sidebar keyboard work. Test panels need `defer: false` or `NSEvent.window` is nil.
- **#3790** (`d3a99a377`, Intel part) zh-Hans: only two keys exist on Intel (plural-suffix placeholders). The privacy usage-description change was not applied: Intel's English `InfoPlist.xcstrings` text is still the older wording, so the zh would disagree with en.
- **W-item, not ported: #3795** (`61b361192`) working folder across restore. Intel's `Folder/ChatFolderState.swift` is a 179-line fork file without `FolderAccessIssue`, `ToolExecutionScope`, `waitForAccess`, `ChatFolderBinding`; a port is a ~20-file rewrite. Intel already waits for the restore on send with a timeout (#3590). Take it only if Rosy shows the folder dropping after a restore.
- Not relevant on Intel: #3762, #3784, #3796, `fa8f5f7b6`, #3785 (vmlx), the Models sharing pass, #3800 (sidebar focus ring, 1.x sidebar), Sync (`67535d822`, `d1cea3cef`), `6c045bbc2` iPhone workflows.

## Batch 9 notes (2026-12-16): #3748 performance part

`dc1fd31ce`. `FloatingInputCard` holds picker state in a `ModelPickerPresentation` (`ObservableObject` with `isPresented`, `cardSize`, `items`) kept in `@State` and NOT observed by the card; a private `ModelPickerObservationScope` observes it and `FavoriteModelsStore` and wraps only the model chip, so opening, resizing or refreshing the picker re-renders the chip, not the composer. The closed card doesn't build the options column. `snapshot()`/`resize()` write only on change; Intel's `ModelPickerItemCache` (in `IntelManagerConformers.swift`; upstream's `Managers/Model/ModelPickerItemCache.swift` is excluded, and editing it breaks the test build) gained `publish(_:)` that skips unchanged lists. Source guard `composerHoldsPickerStateWithoutObservingIt` fails if `showModelPicker`, `cachedPickerItems`, `modelPickerCardSize` or `chatModelFavorites` return as card state. Skipped: Cloud prices, Wallet & Credits, credits chip, encryption links, and upstream's `refreshNativeMTPState` batching (a separate composer re-render saving, worth taking if Rosy still feels slow).

## Batch 10 notes (2026-12-16): UI polish parts of #3721 and #3747

- **#3721 per-chat approvals** (`e894dbf84`). Computer Use confirm and cloud-vision consent cards and the `osaurus_config` plan review carry the asking chat's session id; new `Managers/Chat/PromptHostRouting.swift` picks the one window that shows them: the window holding the owning chat, only while that chat is the active tab (a background tab waits until selected); no owner or chat not open goes to the last focused window. `AttentionProducers` uses the same session lookup. Intel's `ConfigApprovalQueue` has no `importReview`, so only the plan request got a `sessionId`. Skipped: privacy review, toast, Voice, Spaces, Sandbox polish.
- **#3747 copy feedback** (`a269099ed`). `HeaderCircleActionControl.flashConfirmation` shows a checkmark and a "Copied" tooltip for 1.5 s on the user-message and assistant-footer Copy buttons. Skipped: activity indicator (Intel has no `NavigatorActivityIndicator`), scroll bars, settings re-click, minimap. `CopyConfirmationTests` tests only the state, never `NSPasteboard`.

## Batch 11 notes (2026-12-16): Computer Use and Browser Use

- **#3704** (`a6961ef4d`). Max Steps per Run, 10-300, default 50, a ceiling the model's `max_steps` can only lower (before: 24 default, model could ask up to 100). Stored as `maxStepsPerRun` in the Computer Use `AutonomyPolicy` JSON and in `browser.json`; old files decode to 50, out-of-range values clamp. Helper `Subagent/DelegatedStepLimit.swift`. A step-cap or time-limit stop returns `partial: true` (still `success: false`, not a tool error) with `completed`, `current_app`/`current_window` (Computer Use) and a `next` instruction, so the parent can continue; the loop warns the model when 3 or fewer steps remain. Browser Use's wall clock scales with the step cap; a Browser run with no actions still fails. Intel adaptations: `SettingsStepperField` (no `SettingsStepperRow`), a simple `BrowserStepLog` (Intel has no `done` tool or `visited` list), step labels from `AgentAction.feedLabel` (may include up to 40 chars of typed text; they go back only to the parent model). Skipped: workflow continue note, eval fixtures.
- **#3737 + #3722 part** (`ff3e82a54`). `BrowserSessionManager.acquireRun/releaseRun`: one Browser Use run per agent at a time, FIFO; the step clock starts after the wait; the lease pins the session against the idle reaper. Web content process crash: reload once, not again within 30 s (`ProcessRecoveryPolicy`); a pending `navigate` resumes with a reason and `lastDialog` records `web_process_terminated` (Intel's session has no `dialogNotes`). Not applicable: "window stays open" (Intel has no `BrowserPreviewWindow`/`BrowserRunPresence`; its `BrowserWindowController` is only settings), queued-state UI, `queueWait`, `BrowserAnswerer`, HTTP sign-in/popups/downloads/file-picker gate, handoff attention. Intel's `SubagentError` has no `reason:`; `.userDenied` and `.executionFailed(retryable: false)` stand in.

## Batch 12 notes (2026-12-16): #3678 part; #3690 not applicable

- **#3678** (`16aa1428c`, strings `5853b9139`). `ModelOptionDefinition` gained `notice` next to `help`: `help` shows behind an info icon with a hover card beside the section title, `notice` stays an inline footnote. Default effort explanation; help text on Disable Thinking, Gemini image Resolution/Output, Venice Web Search/System Prompt. Section titles semibold. Upstream's six new strings arrived EMPTY in its catalog; the lead translated them (de, ko, ru, zh-Hans, zh-Hant). Lesson: when an agent merges strings from upstream, check the entries aren't `{}`. Skipped: Review menu, Encrypted card, Encrypted / Other models headings, Speculative Decoding tooltip (no such option on Intel), `ModelPickerView` (doesn't render option help).
- **#3690 not ported.** The title-bar back fix and unified empty states depend on 1.x Settings infrastructure Intel lacks (`settingsBackDestination`, `ManagementChildContainer`, `SettingsMainDestination`, `SettingsEmptyState`, `SettingsPage`, design-system files, `KeysView`, `VaultAccountsView`); Intel's `IdentitySetupCard` is the older design.

## Optional features, round 2 (2026-12-16)

Renée asked to finish the remaining optional items (#3761, Lessons, Wrapped, #3697, #3795) and then build. Scoping: `SCOPE_LESSONS_WRAPPED_AGENTPAGE_2026-12-16.md`.

### Round 2, part 1 merged (`575f8ee4c`, full suite 8032 passed)

- **#3761 skills catalog, Intel version** (`6f9852e3a`..`982585b89`). Not upstream's GitHub-snapshot catalog: a **minisign-signed skill index** (`Services/Skill/SkillCatalog.swift`, `SkillCatalogService.swift`). Each entry pins a 40-hex commit and the SHA-256 of `SKILL.md`; downloads only from `raw.githubusercontent.com` over HTTPS, refused on digest mismatch; skills that run code or ship extra files are never added. The cached index is re-verified on every load. `add_skill` (`Tools/SkillAddTool.swift`) is a per-call approval tool (Always Allow, task grants, Never Ask and Auto-Allow can't cover it); the card shows the catalog's facts (new reusable `ApprovalFactsTool` protocol in `ToolPermissionPolicy.swift`). Denied on external/HTTP paths (`externallyDeniedHostToolNames`), for delegated children, unattended, background, headless and subagent runs, and for the Orchestrator. Skills page: off-by-default "Let Agents Suggest Skills", hidden until a key is set. **OFF until Renée publishes** `skills/skill-catalog.json` + `.minisig` to the plugin repo (same minisign key as the plugins, legacy Ed25519, no `-H`; entries need `repo`, `path`, `name`, `summary`, `publisher`, `keywords`, `runsCode`, full `commit`, `sha256`) and pastes the PUBLIC key into `Resources/SkillCatalog/skill-catalog-trust.json`. The signing script has no catalog step yet. Skipped: Installed/Browse tabs, Add from Link, packs, per-agent Skills ability, usage ordering, bundled `SKILL.md` built-ins.
- **#3795 Intel-sized** (`3e56685f1`). `ChatFolderState.isRestoring`; a same-root restore keeps the context; the chip shows `lastKnownPath` with a spinner while restoring; a failed restore clears the kept context. Send path unchanged.
- **#3697 agent page** (`7a0fa17d6`, `dc74b37cd`). Re-implemented on Intel's `AgentsView` (deep fork). New Advanced tab (Generation Overrides, Disable Tools/Memory, Danger Zone), Appearance folded into General (avatar kept: Intel's Identity section has no replacement), header ⋯ menu with Delete All Data… / Delete Agent… (same dialogs, one `presentDeleteAllData` through `AgentDataWiper`). New settings-search landing for `agents.*` anchors (`routeSettingsLanding` + `ScrollViewReader`); route `customization` maps to `configure`, `advanced` is a real tab. Skipped: Shared chip, channel restyle, Voice sub-tab, Response Metrics.
- **i18n** (`575f8ee4c`). "Delete All Data…" had English placeholders in de/ko/ru; Russian "Advanced" was "Передовой" (means cutting-edge), now "Дополнительно".
- **Flaky test seen:** `PluginClarifyEmissionTests.resumeAfterClarify_thenStreamingEnd_emitsCompleted` failed once (10-50 ms sleeps) while agents were compiling and the run took 375 s instead of 200 s; passed on rerun. If it recurs, make it wait on the event instead of sleeping.

### Round 2, part 2: Wrapped merged (`4d5b353bf`, full suite 8047 passed)

- **Stats** (`31aceef0a`, `Services/Wrapped/WrappedStatsService.swift`). Intel's compiled `ChatHistoryDatabase` is a facade over `ChatSessionsManager` (the SQLite store is excluded), so chat stats come from a value copy of `ChatSessionsManager.shared.sessions`. Memory and file-history DBs are opened read-only (`EncryptedSQLiteOpener`, `PRAGMA query_only = ON`), only if the storage key is already cached. Always zero on Intel and hidden in the story: tasks, workflow runs, config changes, input/cached tokens. Local/cloud split is near 0% local (Intel has no local models).
- **Views and entry points** (`c2ad656ec`, `4d5b353bf`). Story window, slides, 10 backdrops (1.4 MB), greeting chip and snow inside `ChatEmptyState` only (`FloatingInputCard`/`ChatView` untouched), and an Intel-only Help item "Your 2026 Wrapped…" in `App/osaurus/osaurusApp.swift` (**app target: not compiled by the gate; build 92 is its first compile**). Upstream's `#if DEBUG` season override removed (Rosy builds are Debug): force with `OSAURUS_WRAPPED_FORCE_SEASON=1` (env or hidden UserDefaults key). Eligibility: 30 active days. Snow only when active, key/main and visible; off in Low Power and Reduce Motion; 30 fps cap. Share sheet and Copy dropped, only "Save Image" (save panel); a source guard forbids `URLSession`, `NSPasteboard`, `NSSharingService` in Wrapped files. The Rive Dino is dropped (needs the Rive runtime). Snow pile on the composer skipped.
- **xcstrings rebase conflicts:** when two branches append catalog entries, resolve by taking the target branch's file and re-adding the other side's new keys with a script that writes Xcode's layout (`json.dumps(..., indent=2, separators=(",", " : "))`, keep the trailing-newline state), as `scripts/i18n/merge-upstream-keys.py` does. `xcstrings_util.save_catalog` writes `": "` and rewrites the whole file: don't use it for this.

### Round 2, part 3: Lessons merged (`80a378fe6`, full suite 8133 passed)

- **Trimmed port** (`cd9765b34`..`80a378fe6`): 4 of 13 lessons (start-a-chat, picking-a-model, choosing-effort, scheduling-work). Dropped for missing Intel surfaces: create-an-agent, workflows, spaces, widgets, Home, calendar, email, connect-to-data, private-cloud-chats. Intel runs no local models, so the "download a local model" step, the `local-model` milestone and the "Where should your AI run?" interview question are removed (the interview has 2 questions). `go: models` lands on Cloud Models (Providers tab).
- **Runner and host**: `Services/Lessons/LessonRunner.swift`, `LessonHost.swift` (`IntelLessonHost` reads `ChatSessionsManager`, `AgentManager`, `ScheduleManager`, `SystemPermissionService`, the focused session's picker; Settings `surface` only while the Settings window is key). Progress in UserDefaults only. No Router/LLM call, no telemetry, no network. `HomeLessons`, Report an Issue, confetti and upstream's launch restore of the window are not ported.
- **UI** (`Views/Lessons/*`, rewritten on Intel's theme): window with a standard title bar, coach ring via `lessonAnchor` (reads `SettingsHighlightCoordinator.held`, works across the picker panel and Settings windows; 0.25 s timer only while a step holds an anchor). Anchors: composer, model chip, picker Provider/Model/Effort, Create Schedule. `.lessonOpenModelPicker` received by a plain `.onReceive` in `FloatingInputCard` (picker observation guard still passes).
- **Entry points**: Help ▸ "Lessons…" (**`App/osaurus/osaurusApp.swift`, app target, first compiled by build 92**), and a dismissible newcomer line in the chat empty state shown only after onboarding completes on a fresh install.
