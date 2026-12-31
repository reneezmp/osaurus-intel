# Upstream 1.x audit, 2026-12-02

**Range:** `39dd0c1eb..upstream/main` (`f058620d8`), 196 commits, all of Osaurus 1.0.2 to 1.0.16 plus the post-1.0.16 fixes. READ-ONLY audit: Intel code was checked with git and grep on branch `intel-fork` at `0fd16c924`; nothing was built or run. "UNSURE" marks rows where the Intel behaviour could not be proven from the source alone. Row format follows `UPSTREAM_AUDIT_2026-11-11.md`.

**Verdicts:** Port 59, Covered 6, Deferred 35, Incompatible 57, Skip 39 (total 196).

**Method notes.** (1) Intel keeps most upstream files, so "file exists" is not evidence; each Port row names the Intel line or symbol that lacks the fix. (2) Intel's HTTP layer is `Networking/IntelHTTP*.swift`, not upstream's `HTTPHandler` routes, so HTTPHandler-only hunks need hand porting. (3) `WalletActivityProjector.swift` and `InlineMathScanner.swift` are byte-identical to the base and take their upstream diffs unchanged. (4) Heavy divergence (do not cherry-pick): `ChatView`, `FloatingInputCard`, `ContentBlock`, `OpenAIAPI`, `MessageTableRepresentable`, `SpeechService`.

## Per-commit table

| # | Commit | Verdict | What and Intel evidence |
|---:|---|---|---|
| 1 | `3644774fa` #3392 | **Port** | Config apply / agent edits no longer turn Remote Access on for every agent; duplicate agent addresses repaired; `keepTunnelOff`. Intel still has the old code: `ConfigApplier.applyRelay` (l.846) lacks the keep-off record, `MobilePairingService` (l.186) calls `syncRelay()` on every `$agents` publish, no `relayNewlyAddressedAgents`/`isTunnelKeptOff` in `RelayTunnelManager`. SECURITY (network exposure). Batch A. |
| 2 | `fcb0d1ed1` #3397 | **Covered** | `capabilities_load` refused `file_read` etc. with "no folder". Intel `Tools/CapabilityTools.swift` has no workspace-tool refusal branch (no `isWorkspaceTool`, no `sandboxNotReadyRefusal`). Verify once on Rosy with a folder attached. |
| 3 | `045416f78` #3398 | **Deferred** | Working Folder picker and Knowledge grants as ability rows in agent settings (`SettingsAbilityRow`, absent). 1.0 settings layout. |
| 4 | `1fc7146b9` #3400 | **Incompatible** | Onboarding offers only Raptor 0.7 and refreshed Models Top Picks: local MLX models (`ModelManager` excluded). |
| 5 | `d4b990b15` #3399 | **Incompatible** | Device Sync hardening (owner checks, removal, pairing, Osaurus servers): closed osaurus-sync core, all `Sync*` files absent. One side effect for Keys: adds `CredentialReveal.confirmOwner` (see Keys notes). |
| 6 | `db8e214da` #3401 | **Deferred** | Design library as single source for spacing/colour (1.0 design system; touches Keys views `DataInk` restyle only, Intel's own Keys page unaffected). |
| 7 | `c63c9223e` #3402 | **Deferred** | Workflow step timing while a person answers: workflows. |
| 8 | `a4a5c1fa2` # | **Skip** | appcast-next 1.0.2. |
| 9 | `c5e959d29` #3406 | **Deferred** | Settings inside the main window (`SettingsMainDestination`, `AppReopenPolicy` absent): 1.0 navigation. |
| 10 | `f8d23b3df` #3407 | **Deferred** | First run polish, team identity (`OnboardingFirstRun`, `Teammate`): 1.0 welcome. |
| 11 | `95aae1598` #3409 | **Port** | Approval sheet shows full paths and where they live (`ToolApprovalPresentation`, new). Intel has `ToolPermissionPromptService.swift`/`ToolPermissionView.swift` without it. Batch B. |
| 12 | `9c4d47194` #3393 | **Skip** | `SystemStatusBar` LCached labels: file absent on Intel. |
| 13 | `6e31f4843` #3403 | **Incompatible** | Sandbox environment disk usage off main: Linux VM sandbox. |
| 14 | `8a6139b61` #3404 | **Incompatible** | Sync pending-status check at launch: `SyncInboundApplier` absent. |
| 15 | `fab661a17` #3405 | **Incompatible** | Model verdicts off main (`LanguageCatalogSource`): local model catalog. |
| 16 | `76defe5bc` #3360 | **Incompatible** | Memoize MLX model badges in `MLXModel.swift`: local catalog. |
| 17 | `af5f2e0cc` #3411 | **Port** | Chat thread follow/resize/disclose smoothness (follow mode state, row heights cached per width, `ChatFrameAnimator`, `RowHeightCache` absent). Intel `ChatView`/`MessageTableRepresentable` diverge a lot (hand port, L, UNSURE value; needs Rosy). Batch H. |
| 18 | `f6df627b0` #3341 | **Port** | `GridDiffAnimation` cache of cell transitions: file in Intel (`Views/Common/GridDiffAnimation.swift`, used by `AgentsView`, `ModelDownloadView`); 3-line diff vs base, apply by hand. Low value. Batch E. |
| 19 | `75d2c4166` #3410 | **Port** | Web search returns junk: Brave `generic-snippet`/`l1` selectors, challenge check only when no hits, Bing first-word-only results. Intel `Services/Search/NativeSearchBackends.swift` l.166 still has the old challenge check and no `generic-snippet`. Onboarding Research Brief half is Deferred. Batch C. |
| 20 | `2242d30c4` #3412 | **Skip** | Main-actor crash/folder picker hang in onboarding / `DiscoveryCenter` / parked workflow watcher: files absent. |
| 21 | `e03e977d7` #3417 | **Port** | Skip height re-notes for rows that settle back on AppKit's height. Intel `MessageTableRepresentable.swift` has `lastNotedHeight` but its flush loop (l.737) has no settle-back skip. Batch D. |
| 22 | `5ff5cf578` #3416 | **Skip** | Guide/docs drift fixes (Intel guides live under its own `GUIDE_INTEL.md`). |
| 23 | `4407889bc` #3414 | **Deferred** | Encryption-at-rest opt-in fix + schema version keep. Opt-in storage encryption is deferred by owner; Intel has no `StorageEncryptionPolicy`/`StorageFormatConverter`/`StorageKeyManager` (always-encrypted SQLCipher). Revisit only with that feature. Keys: touches the storage key Keychain guard. |
| 24 | `7f3fc8675` # | **Skip** | appcast-next 1.0.3. |
| 25 | `8e5d58598` #3420 | **Deferred** | Insights and New Agent main-window pages, `AgentCreator*`: 1.0 navigation / Configurator. |
| 26 | `4ba3d4d09` #3419 | **Port** | Help menu links opened asynchronously. Intel `App/osaurus/osaurusApp.swift` l.560 `openURL` uses `NSWorkspace.shared.open(url)`; `Utils/NSWorkspaceAsyncOpen.swift` exists. (Also 45 direct `NSWorkspace.shared.open(` calls in Core.) Batch E. |
| 27 | `79d955e8c` #3413 | **Incompatible** | Model update polling schedule off main: `ModelUpdatePolling` absent (HF local models). |
| 28 | `24908715e` #3408 | **Incompatible** | Sync sleep handler presence write. |
| 29 | `5fe6f5c20` #3423 | **Port** | Agent "Lock Model": `Agent.modelLocked`, fixed picker chip, template `strictness: always`, config key, `AgentManager.lockedModel(for:)`. Absent on Intel (no `modelLocked` anywhere). Batch F. |
| 30 | `9002bf737` #3424 | **Deferred** | Help: bug reports and support threads via Osaurus cloud (`HelpView`, `SupportService` absent): 1.0 Help page. |
| 31 | `0435a775e` #3425 | **Incompatible** | Selectable embedding model in Model Defaults: `EmbeddingService`/`MetalSafeEmbedder` excluded, no local embeddings. |
| 32 | `84e75e941` # | **Skip** | appcast-next 1.0.4. |
| 33 | `e50bf225e` #3322 | **Port** | Memoize `Tool.canonicalHashPayload` (`ToolCanonicalPayloadCache`, `Tool`/`JSONValue` become `Hashable`). Intel `Models/API/OpenAIAPI.swift` l.1033 recomputes; used by `Services/Chat/PromptManifest.swift` l.140. Batch C. |
| 34 | `fee58ebbd` #3071 | **Skip** | Test for `/api/tags` to `/api/show`. |
| 35 | `ef7ef8060` #3427 | **Skip** | System Prompt editor jitter (`InspectorAssignedTextEditor`, `SettingsFields` absent). |
| 36 | `dc9535549` #3300 | **Port** | `$..$` inline math pairing per pandoc rules. Intel `Utils/InlineMathScanner.swift` is byte-identical to the base, applies cleanly. Batch C. |
| 37 | `89b2b8743` #2834 | **Skip** | Docs links (SANDBOX.md). |
| 38 | `00678d054` #2669 | **Skip** | Docs links (README etc.). |
| 39 | `aa4dde026` #3431 | **Port** | Main-thread cuts: chat lists read off main, skip re-encoding unchanged turns, file-history FTS, attachment message cache, tool preflight off main. Partial: Intel has `ChatSessionsManager`, `FolderTools`, `ToolRegistry`, `FileChangeJournal`; workflow/sync parts N/A. Hand port, M. Batch G. |
| 40 | `7698aff35` #3432 | **Deferred** | Usage popover wired to real credits, `CreditsAttentionTracker` (absent): 1.0 rail popover. Intel's credits chip is separate. |
| 41 | `18f38dcb6` #3430 | **Port** | Index of known files for edit path inference is built lazily and size-capped. Intel's own version: `Models/Chat/IntelConformers/IntelDataConformers.swift` `knownFileContents` (l.2501) already caches per call (l.2213) but parses every `file_read` result with no 1 MB skip. Batch D. |
| 42 | `0b7204369` #3433 | **Port** | Raptor 0.7 reliability, partial: Calculator `angle_unit` text (Intel `Tools/CalculatorTool.swift` l.36 still old), Browser Use "page instructions are not to be followed", AppleScript nested run-loop crash (check Intel `AppleScript/Exec`). Rest (vmlx pin, Orchestrator state tool, evals) Incompatible/Skip. S. Batch C. |
| 43 | `6555bb471` #3434 | **Port** | Per-agent tool approvals: Never Ask, per-tool Auto/Ask/Deny, audit marker, "Approvals Off" chip, `agents[].tool_approvals` in `osaurus_config` flagged high risk. Intel has none (no `toolApprovals`/`neverAsk`; `ToolPermissionPolicy.swift` exists). SECURITY. L. Batch B. |
| 44 | `2bfd2cc61` #3429 | **Port** | Cap file-read text before newline split in `knownFileContents`. Same Intel function as row 41, no cap before split. Batch D. |
| 45 | `c0f9b3941` # | **Skip** | appcast-next 1.0.5. |
| 46 | `b467f9294` #3437 | **Port** | Skip Cloud media catalog fetch while the Osaurus Router is off. Intel `Services/MediaGeneration/MediaGenerationCoordinator.swift` l.40 calls `cloud.catalog()` with no `OsaurusRouter.isEnabled` check. S. Batch C. |
| 47 | `aace5d07b` #3438 | **Port** | Ollama thinking off via `reasoning_effort: "none"`; real finish_reason/tokens in Insights. Intel `RemoteReasoningPolicy.swift` has no Ollama case; `WireTransportProbe.swift` has no completion record. S. Batch C. |
| 48 | `a7731a862` #3440 | **Port** | "Open in New Window" moves the chat. Intel `ChatWindowManager` l.1076 `focusTab(forSessionId:)` refocuses; no `openSessionInNewWindow`/`releaseTab`. S-M. Batch C. |
| 49 | `3bf23d984` #3439 | **Port** | Codex `client_version` 0.155.1 to 0.169.0 so ChatGPT lists GPT-6.1. Intel `OpenAICodexOAuthService.swift` l.117 is 0.155.1. S. Batch C (do with row 82). |
| 50 | `e93ec3a16` #3443 | **Skip** | Translation call docs/scripts. |
| 51 | `0955ccc0d` #3445 | **Port** | Partial: Apple-app refusal becomes a correctable `tool_not_found` steer for built-in agents; lazy permission asks. Intel has `CapabilityClaimsEvaluator`, `ToolRegistry`; `AppleScriptAutomationConsent`, `SystemPermissionGate` absent. Architect/Orchestrator-team parts Deferred. UNSURE, S-M. Batch G. |
| 52 | `9ed9acaa7` #3442 | **Deferred** | `CreditsAttentionTracker` nonisolated transforms: tracker absent (1.0 popover). |
| 53 | `0ef5dc787` #3446 | **Port** | Credits timeline reads Insights presence off main (`knownHasLog`). Intel `CreditsView` (`Views/Credits`) calls `insightsService.hasLog` and has `presenceCache` in `Managers/InsightsService.swift` l.96. S. Batch E. |
| 54 | `c5c1f3935` #3444 | **Deferred** | Workflows redesign, Automations, Activity, sharing. |
| 55 | `71b2f73fc` # | **Skip** | appcast-next 1.0.6. |
| 56 | `7f27c3bd5` #3452 | **Incompatible** | Local Models page chips. |
| 57 | `d9245d8e0` #3454 | **Deferred** | Workflows card borders / Automate popover. |
| 58 | `ebece1f0d` #3456 | **Deferred** | Workflow Dependencies step. |
| 59 | `e99ed0c9d` #3455 | **Port** | Hide hold/hold_release/settle ledger rows from the wallet activity list. Intel `Services/Router/WalletActivityProjector.swift` byte-identical to base: clean apply. S. Batch C. |
| 60 | `e9ec32a78` #3458 | **Deferred** | Custom themes + osaurus.ai palette re-skin (1.0 design system; Intel never lost custom themes, `CustomTheme.swift` present). |
| 61 | `6430bd4c2` #3457 | **Port** | Replay Anthropic thinking blocks only within the current exchange (prefix-mismatch 400s). Intel `Services/Provider/IntelAnthropicMessagesAdapter.swift` l.98 replays every message's `anthropic_thinking_blocks`. S, bug fix. Batch C. |
| 62 | `d4051e311` #3459 | **Port** | Privacy Filter: choices remembered per conversation, auto-redact model output, Never Redact list, calmer review sheet, composer chip. Intel has `PrivacyFilter/Core/*`, `SessionRedactionStore`, `RedactionReviewSheet` (all in diff). L. Batch I. |
| 63 | `c0f45b8d6` #3460 | **Deferred** | Architect living preview. |
| 64 | `a70e644cf` #3462 | **Deferred** | Three-tone window / Transparency themes. |
| 65 | `ab606b288` #3447 | **Skip** | Full Disk Access cache in `DiscoveryCenter`: absent. |
| 66 | `6c0645a57` #3448 | **Port** | `CenteredMessageScrollView.tile()` reentrancy guard. Intel `MessageTableRepresentable.swift` l.109 `tile()` has no `isTiling`/re-tile guard. S. Batch D. |
| 67 | `6527f512c` #3463 | **Skip** | Sentry reports of NSExceptions: no `CrashReportingService` on Intel. |
| 68 | `0ac90979a` #3453 | **Incompatible** | iPhone sync attention/workflow feeds (`Sync*`, workflows). One line of value: an attention item "names the launching chat" in `AttentionItem` (Intel has `AttentionCenter`); not worth a port. |
| 69 | `f18d6eb76` #3465 | **Incompatible** | Delete installed local models, folder watcher. |
| 70 | `7a6a13da5` #3466 | **Incompatible** | Image model bundle scans. |
| 71 | `d9926f137` #3467 | **Port** | Deleted Orchestrator chats stay deleted across windows/imports/relaunch. Intel has `ChatSessionStore`, `ChatWindowManager`, `ChatSessionsManager` (one JSON per chat); sync/legacy-importer halves N/A. UNSURE if Intel can resurrect a chat; check before porting. S-M. Batch C. |
| 72 | `3d175b82a` #3239 | **Deferred** | Agent-channel config cache: channels. |
| 73 | `293749449` #3464 | **Incompatible** | Local-model runs that fail well: `ChatRunOutcome`, RAM admission, `ModelRuntime`. UNSURE: `InFlightRunMarker`/`RunNoticeView` (interrupted-run notice) could suit cloud runs too. |
| 74 | `9498bdf6d` #3319 | **Port** | `SidebarLensBar` uses indices with `\.self` instead of `enumerated()`+`\.offset`. Intel `Views/Management/SharedSidebarComponents.swift` l.257 has the old form. S. Batch E. |
| 75 | `85bf1fda2` # | **Skip** | appcast-next 1.0.7. |
| 76 | `ea81c704e` #3468 | **Deferred** | Welcome Classic upgraders, Raptor starter team. |
| 77 | `bf89e9e08` #3473 | **Incompatible** | Stop reading safetensors headers on main (local model image support). |
| 78 | `42d4d542a` #3475 | **Deferred** | Workflows Home / New Workflow. |
| 79 | `08ae15ae9` #3469 | **Incompatible** | FluidAudio 0.18.3, on-device TTS seam (`Services/Voice` FluidAudio is an IntelStub). |
| 80 | `b52b6d6a2` #3470 | **Incompatible** | Kokoro on-device TTS. |
| 81 | `dc84a6871` #3476 | **Deferred** | Workflows UI polish. |
| 82 | `a045d9355` #3471 | **Port** | Osaurus publishes the Codex client version (`CodexClientVersionStore`, daily re-read, "Check for new models" on ChatGPT provider sheet; 0.170.0). Intel has none (`CodexClientVersionStore` absent). Network fetch to osaurus.ai: needs owner OK per the Intel privacy stance. S-M. Batch C. |
| 83 | `ac1a5ab1e` #3474 | **Port** | Insights activity store opened in the background. Intel `Managers/InsightsService.swift` l.107-120 opens SQLCipher synchronously in `init` (comment says upstream #3289's deferred open "not needed" on Intel). S. Batch E. |
| 84 | `ea341d956` # | **Skip** | appcast-next 1.0.8. |
| 85 | `eef742767` #3478 | **Port** | Claude Code runtime: Osaurus tools over the MCP bridge (Use Osaurus Tools), sign-in from composer picker, hide uninstalled runtimes, Settings > Orchestrator options. Intel has `ClaudeCodeHarnessAdapter`, `HarnessGrantStore`, `MCPCommand`; `run_workflow`/Architect-bridge parts Deferred. M. Batch J. |
| 86 | `3555a6f71` #3480 | **Port** | Raw `/chat/completions` and plugin `complete` calls stay out of chat history (`isRawInferenceRecord` filter). Intel HTTP path has no `persistInBackground` call already (Covered there), but `Services/Plugin/IntelPluginInference.swift` l.1196 `persistInference` still writes `.plugin` sessions and no list filter exists. S. Batch C. |
| 87 | `74bd5992f` #3481 | **Port** | MCP: Always Allow for custom MCP tools (For the Rest of This Reply / agent / every agent; `destructiveHint` tools take only per-tool grants). Intel `MCPProviderTool.swift`, `ToolPermissionPolicy.swift`, `ToolPermissionView.swift`. SECURITY-adjacent (`destructiveHint` exclusion). M. Batch B. |
| 88 | `bf7a82f61` #3483 | **Deferred** | Workflow failure classes, provider wait at launch, agent steps keep model. |
| 89 | `566f02e93` #3484 | **Skip** | `AssignedNativePicker` dirtying: file absent. |
| 90 | `ba2b2454f` #3485 | **Deferred** | Help: redesigned Report a Problem via Osaurus Cloud. |
| 91 | `ee6ae8096` #3482 | **Deferred** | Slack connection id cache: channels. |
| 92 | `8396fa981` #3486 | **Deferred** | Chat sidebar select/batch actions, All chats page (1.0 sidebar). Batch select + batch archive/delete is a candidate if the owner wants it later. |
| 93 | `edea45ba2` #3487 | **Covered** | Share Agent sheet needs its own alert layer for the Remote Access consent. Intel `Views/Agent/ShareAgentSheet.swift` has no consent alert at all (turns relay on at l.114/160); the bug cannot occur. UNSURE; reconsider in Batch A (does Intel ask consent before exposing?). |
| 94 | `6bc22331c` #3488 | **Deferred** | Workflow app requirements, Mac app trigger, Shortcuts Run Workflow. |
| 95 | `e7131269c` # | **Skip** | appcast-next 1.0.9. |
| 96 | `238cb6bd4` #3489 | **Port** | Agent templates never carry `shared_tool_approval`. Intel `Models/Template/Template+Agent.swift` exists; lands with row 43. SECURITY (a template must not switch off approvals). S. Batch B. |
| 97 | `ddb6025f4` #3491 | **Deferred** | Workflow installer. |
| 98 | `5108cf343` #3492 | **Incompatible** | Models pages plain-language labels / image model rows (local image models). |
| 99 | `67cdc78b5` #3493 | **Incompatible** | vmlx-swift pin (Inkling-2-Mini). |
| 100 | `24f128d08` #3490 | **Incompatible** | iPhone run approvals/large files, devices page rework, Classic upgrade sheet (Sync/workflows). |
| 101 | `0816708f9` #3495 | **Incompatible** | Vision `cachedOrWarm` (`LocalVisionEvidence` absent). |
| 102 | `9ebaea0e7` #3494 | **Covered** | `LaunchGuard` health-check writes. Intel `Managers/LaunchGuard.swift` has no `/health` hook or `noteHealthyHealthCheck` (only launch/complete writes). |
| 103 | `736a6012b` #3496 | **Incompatible** | Explicit thinking budgets on HTTP API carried to vmlx. UNSURE: the 400 for non-positive budgets might apply to `IntelHTTPAnthropic`/`IntelHTTPResponses`; minor. |
| 104 | `ec2c7f6fa` #3497 | **Incompatible** | Share model files with nearby Macs. |
| 105 | `be0217781` #3498 | **Incompatible** | vmlx decode speedups; background calls reasoning off on effort-ladder models. |
| 106 | `c27c9a9ec` # | **Skip** | appcast-next 1.0.10. |
| 107 | `e5c5d8b65` #3500 | **Incompatible** | Freeze session-state block for prefix-cache reuse (no `SessionStateExtraction` on Intel; local prefix cache). |
| 108 | `13a50182e` #3501 | **Port** | A tool named with an ordinary word (`status`, `clarify`) forces a call only when invoked. Intel `Services/Chat/ChatToolChoicePolicy.swift` `containsCallableName` (l.158) is whole-word only, so "what's the status" forces `tool_choice=required` when the Orchestrator tools are present. S. Batch C. |
| 109 | `bff8b097d` #3499 | **Incompatible** | vmlx pin. |
| 110 | `4ae0f91a2` #3502 | **Incompatible** | Inkling-2 image input; `VLMDetection` excluded. |
| 111 | `c44af4567` #3504 | **Incompatible** | vMLX pin. |
| 112 | `c5366982b` #3505 | **Deferred** | Generation overrides when creating an agent (`AgentDraftPanel`, Configurator). |
| 113 | `a0b7e9a80` #3506 | **Incompatible** | Runtime repin 1.0.11. |
| 114 | `bb6de84e7` #3508 | **Incompatible** | Runtime repin 1.0.11. |
| 115 | `f0ae92bce` # | **Skip** | appcast-next 1.0.11. |
| 116 | `d6c71cdd4` #3503 | **Deferred** | Configurator handoff settings search. |
| 117 | `ecef886c5` #3355 | **Port** | Built-in chat reasoning scoped to the conversation (`ChatModelControls`, saved on `ChatSessionData`). Intel has `ChatTurnGenerationControls` and `ChatSessionData`; the speculation half is local. UNSURE, M. Batch F. |
| 118 | `7deda1ed2` #3358 | **Incompatible** | Image controls per model family. |
| 119 | `13d6a10b1` #3509 | **Port** | Previous identities kept per Mac (`MasterKeyArchive`, "Previous Identities" sheet, new Keychain service `com.osaurus.account.archive`). Intel has `MasterKey.swift`, `IdentityView`, `OsaurusKeychainServices.swift`. SECURITY + Keys: see notes. M. Batch K. |
| 120 | `b4c5caf23` #3511 | **Incompatible** | vMLX stop strings pin. |
| 121 | `02065d397` #3512 | **Incompatible** | Session-state extraction speculation setting. |
| 122 | `1238f4abf` #3513 | **Incompatible** | `partURL` lstat on MainActor in model downloads (nearby sharing, local models). |
| 123 | `8dbe4cfec` #3515 | **Incompatible** | Nearby sharing catalog rebuilds. |
| 124 | `e8c14368a` #3334 | **Port** | `effectiveRuntime(for: Agent)` overload avoids repeated `agent(for:)` lookups in spawn descriptor resolution. Intel `Managers/AgentManager+Harness.swift` l.18 has only the id overload. S. Batch E. |
| 125 | `44cf683b1` #3519 | **Covered** | OCR continuation resumed once. Intel `Folder/FileReadImageSupport.swift` l.124 already has `ResumeOnce`. |
| 126 | `a11d7ef02` #3520 | **Skip** | Auth gate test. |
| 127 | `dcd531875` #3510 | **Incompatible** | Arranged agent calls on Mac and iPhone inbox (Sync, `SyncAgentCalls`). |
| 128 | `8a4461a0d` #3528 | **Incompatible** | Embedding catalog bundles off main. |
| 129 | `07a9b4efd` #3529 | **Incompatible** | Installed-model check off main in config export (MLX; `ConfigHistory*` absent). |
| 130 | `4d3fde891` #3517 | **Port** | CLI overhaul: Command-Line Tool Access approval (`POST /cli/access`), no duplicate app launch, agent/MCP commands, deprecated plugin commands removed. Intel has `Packages/OsaurusCLI` + `osaurus mcp`. SECURITY (new approval endpoint, plugin commands tie into the signed plugin installer: check before removing). Workflow commands Deferred. M. Batch J. |
| 131 | `310baadf8` #3530 | **Port** | Chat rows' nested hosting views ignore the titlebar safe area (`EmbeddedHostingView`). Intel `Views/Common/TableViewComponents.swift` l.123/165 creates plain `NSHostingView`s. S, UNSURE it reproduces on Ventura. Batch D. |
| 132 | `38cf3b7bb` #3532 | **Deferred** | Trusted channel senders use Apple app tools: channels. |
| 133 | `b9424e636` #3523 | **Skip** | Japanese i18n batch. |
| 134 | `be26bab12` #3514 | **Port** | Tool schema tokens estimated in UTF-8 bytes (O(1)). Intel `Tools/ToolRegistry.swift` l.74 `ToolSpecTokenEstimator` is an upstream-old copy. S. Batch C. |
| 135 | `78bd81e94` #3534 | **Port** | `FileChangesPanel` static labels via `LCached`. Intel `Views/Chat/FileChangesPanel.swift` exists, `LCached` exists in `Utils/Localization.swift`. S. Batch E. |
| 136 | `e36ce9bb8` #3533 | **Deferred** | Onboarding plan save off main. |
| 137 | `97be84e5f` #3535 | **Deferred** | Chat activity polish, flat settings cards, avatar loader (1.0 design). |
| 138 | `430d4e533` #3536 | **Incompatible** | Pull every model from a nearby Mac. |
| 139 | `ff12a75b2` # | **Skip** | appcast-next 1.0.12. |
| 140 | `39fae5cb0` #3544 | **Deferred** | Agent pages, providers, chat launch state polish (1.0). |
| 141 | `07abadbd9` #3545 | **Incompatible** | Bonsai 2.5 (local). |
| 142 | `19edf17bf` #3541 | **Incompatible** | Runtime repin for Inkling JANGHT. |
| 143 | `83bf72e9f` #3547 | **Deferred** | Delegated first-run on Cloud stand-in. |
| 144 | `a777417d1` #3548 | **Deferred** | Settings callout buttons (settings kit). |
| 145 | `f23a18032` #3543 | **Incompatible** | Pairing offer off main (`SyncStatusModel`). |
| 146 | `cbc5bee64` #3542 | **Incompatible** | Foundation Models probe off main at startup; Intel macOS 13 never has them. UNSURE: `AppConfiguration.refreshFoundationModelAvailable` (l.41) probes synchronously but returns false quickly. |
| 147 | `c21e87a8f` #3549 | **Skip** | Japanese i18n batch. |
| 148 | `f32f6fabc` #3540 | **Covered** | Settings search matches localized labels. Intel `Models/Configuration/SettingsSearchIndex.swift` l.112-129 already has `searchScored(locale:)` and `localizedFields`. |
| 149 | `352ab3a55` # | **Skip** | appcast-next 1.0.13. |
| 150 | `f7ed6ea38` #3553 | **Incompatible** | ERNIE/DSpark vmlx pin. |
| 151 | `699a07636` #3546 | **Port** | Computer Use upgrade, SPLIT. Port candidates (L): takeover shield and Stop pill with global Esc, window-bound input, `Lock App While Working`, batched actions, per-step gating, Stop cancels the model step (Intel has `ComputerUse/Driver`, `Loop`, `Policy`). Incompatible: grounding models, "Computer Use model" category, Local Models tab. Removes the AppleScript subagent, which Intel's Apple apps rely on (`AppleScript/Exec`, `AppleApps/*`): do not take that part. UNSURE how much is cloud-model friendly. Batch L. |
| 152 | `32349ece2` #3555 | **Incompatible** | Holo4 runtime pin; reasoning-effort discovery for local models. |
| 153 | `7edab8cc2` #3558 | **Incompatible** | vmlx pin; same-model concurrency. |
| 154 | `b5b0140e6` #3559 | **Incompatible** | vmlx pin; per-agent Keep Cache in RAM. |
| 155 | `4b9f8d751` # | **Skip** | appcast-next 1.0.14. |
| 156 | `5b78c88bb` #3562 | **Port** | Sentry crash/hang fixes + subagent parity: partial and UNSURE (ChatSessionsManager/ChatWindowState hydration, `AgentSubagentRunner`, `ChatExecutionContext`); vmlx pin Incompatible. Read the diff first. Batch G. |
| 157 | `5f530fc4f` #3565 | **Port** | Partial: transcripts hydrated off the main actor in `ChatWindowState.loadSession`/`init`, `reopenLastClosedTab`, `openSessionInNewWindow`, `ChatSessionExportCoordinator.run`; `ChatSessionSidebar.savedConversation` avoids sync loads. SSD cache, `SyncService`, `AssignedActionMenuInput` parts N/A. M. Batch G. |
| 158 | `3136f9a7a` #3567 | **Incompatible** | vmlx pin (tool property order). |
| 159 | `027d3d889` # | **Skip** | appcast-next 1.0.15. |
| 160 | `3339b1768` #3568 | **Port** | Computer Use: classify `AXCloseButton` presses as consequential (`EffectClassifier`), preserve tool property order. Intel `ComputerUse/Policy/EffectClassifier.swift` has no `AXCloseButton`; `ToolWirePropertyOrder` exists. SAFETY, S. Batch A. |
| 161 | `6951df7da` #3569 | **Incompatible** | Release ASR/VAD weights off main (FluidAudio). |
| 162 | `57247a25c` #3563 | **Port** | Release retired Insights `pagedLogs` off MainActor. Intel `Managers/InsightsService.swift` l.58/203/295 sets `pagedLogs` on main. S. Batch E. |
| 163 | `1f46cbd71` #3556 | **Port** | `ManagementTab` labels via `LCached`. Intel `Views/Management/ManagementTab`/`ManagementView` exist. S. Batch E. |
| 164 | `a3c8ce502` #3554 | **Incompatible** | Sandbox startup metrics persistence. |
| 165 | `8d6024d02` #3551 | **Port** | Relay configuration written off main. Intel `Models/Configuration/RelayConfiguration.swift` exists (same file as row 1). S. Batch A. |
| 166 | `0f0a88fac` #3561 | **Skip** | Japanese i18n batch. |
| 167 | `ba4fbcb4a` #3566 | **Skip** | Japanese i18n batch. |
| 168 | `8146a0e75` #3570 | **Skip** | Japanese i18n batch. |
| 169 | `181f15027` #3552 | **Skip** | Docs (AGENT_LOOP, FEATURES). |
| 170 | `a30b97c74` #3560 | **Incompatible** | Hold sleep via IOKit in `SyncService`. |
| 171 | `6d4775129` #3557 | **Skip** | Test only (AgentDatabase expression index). |
| 172 | `9c7fccd39` #3550 | **Port** | Per-agent context window cap (`generation_settings.context_length_cap`, `chat.context_length_cap`, tighter of agent/global/model, chip names the cap). Intel has `AgentGenerationSettings`, `CONTEXT_BUDGET_INTEL.md`; no `context_length_cap` anywhere. M. Batch F. |
| 173 | `6f3edfb50` #3571 | **Skip** | Evals suite, Pi harness. |
| 174 | `79f1b67ff` #3572 | **Port** | `file_search` retries grep syntax as a regex when the literal finds nothing. Intel `Folder/FolderTools.swift` has the literal-only tool text. `BuiltinSandboxTools` half N/A. M (upstream refactored `scanContent`). Batch G. |
| 175 | `dfe093dba` #3573 | **Incompatible** | Remaining-context output cap, reasoning-only resample, adaptive disk cache (`ChatEngine`/`ModelRuntime` local). UNSURE: the reasoning-only cutoff resample may help cloud models too. |
| 176 | `75b8de787` #3574 | **Port** | Lean code-only workspace tool surface and de-duplicated post-edit notices (`FolderContext`, `SystemPromptComposer`, `AgentTaskState`). Intel has these files. For local models mostly; the notice de-dup is general. UNSURE, M. Batch G (with rows 182, 191). |
| 177 | `5a8017bec` #3575 | **Covered** | Typing indicator font/style rebuild on RAM ticks. Intel `NativeBlockViews.swift` has no RAM readout. |
| 178 | `dc4413456` #3577 | **Port** | Image input decoding rejects `file://` and `http(s)`. Intel `Networking/IntelHTTPMedia.swift` l.106 `decodeImageInput` still reads `file://` via `Data(contentsOf:)` (callers l.563/580 use it as a validity check, so a caller can make Osaurus open a local file). SECURITY, S. Batch A. |
| 179 | `c76cf2779` #3578 | **Incompatible** | Model download source/progress (MLX downloads). |
| 180 | `037ce3616` #3579 | **Skip** | Docs (code-only workspace). |
| 181 | `138c46236` #3580 | **Incompatible** | Vendored osaurus-sync 0.1.0-beta.9 binary. |
| 182 | `5089d392e` #3582 | **Port** | Explicit code mode for delegation and working-folder pass-through fix. Intel `Services/AgentDelegation/AgentDelegationDispatcher.swift`, `DispatchRequest`, `ExecutionContext` exist; `AgentNodeSpec` is workflow. UNSURE, M. Batch G. |
| 183 | `4ab2f6e64` #3581 | **Port** | SPLIT: Chinese over-redaction fix in the regex/Asia-Pacific presets (`RegexEntityDetector`, `PrivacyRulePresets+AsiaPacific`) is Port S; AIguard MLX detector Incompatible. Batch I. |
| 184 | `13f9b4eaa` #3231 | **Skip** | Traditional Chinese i18n. |
| 185 | `25d8d9b93` #3583 | **Port** | Menu bar popover as notifications inbox (count badge, Needs You cards, Updates list, shared `AttentionAnswerModel`). Builds on Intel's `AttentionCenter`/`ApprovalsView`; Intel `StatusPanelView` still the old popover. M. Batch H2. |
| 186 | `dc99e57a3` #3585 | **Incompatible** | Ling-3.2-Air VL/MTP vmlx. |
| 187 | `ea361a322` #3584 | **Skip** | Japanese i18n batch. |
| 188 | `aa720919f` #3586 | **Incompatible** | vmlx FastGPUSampler pin. |
| 189 | `3e349e826` #3576 | **Incompatible** | Sentry breadcrumbs on memory pressure (`ModelRuntime` excluded). |
| 190 | `f6af9f384` #3589 | **Skip** | i18n catalog prune. |
| 191 | `0e433ff6e` #3590 | **Port** | Lean code-only follow-ups, durable delegation code mode, clean Stop results (`ChatFolderState`, `FolderTools`, `ChatSessionData`). Intel has them. UNSURE, M. Batch G. |
| 192 | `f982b5604` # | **Skip** | appcast-next 1.0.16. |
| 193 | `ea650384e` #3597 | **Port** | Apple-standard keyboard shortcuts, Chat menu, Keyboard Shortcuts window (`AppShortcutCatalog`, `KeyboardShortcutsView` absent; touches `osaurusApp`, `ChatConfiguration`). M. Batch H2. |
| 194 | `b2ce8db81` #3599 | **Deferred** | Workflows tab under Abilities, tool icons (`ToolGlyph`). |
| 195 | `871e7fba7` #3600 | **Port** | SPLIT: security first, S: model-supplied `ref` is interpolated raw into `evaluateJavaScript` (Intel `Browser/Runtime/BrowserSession.swift` l.639 and `refPreamble` l.610 `window.__osaurus_refs?.get('\(ref)')`) so a crafted ref runs script in the page and bypasses the autonomy gate; typed text escaping is hand-rolled (l.700, no `\r`, U+2028) and writes `innerHTML` on contenteditable. The rest (isolated content world page engine, 11-tool child loop, live run card, preview window) is a large rework: L, optional. Batch A (fix) and L. |
| 196 | `f058620d8` #3601 | **Port** | Export Conversation: opt-in Thinking and Diagnostics toggles (Markdown/PDF/Zip). Intel has `Managers/Chat/ChatSessionExporter.swift`, `ChatSessionExportCoordinator`, `ChatExportOptions`, `ExportChooserSheet`. S-M. Batch H2. |

Correction 2026-12-02: rows 33 (#3322) and 134 (#3514) are N/A, not Port: `OpenAIAPI.swift`, `PromptManifest.swift` and `ToolRegistry.swift` are in `Package.swift`'s `exclude:` list on Intel (the audit grepped files without checking exclusion).

## Port batches, ordered by user value

Sizes: S = under a day with tests, M = 1-3 days. L items are listed last and need an owner decision. Each batch ends with its Rosy retest. Never take a row's Deferred or Incompatible half.

**Batch A (S-M): exposure and injection hardening.** Rows 1, 165, 178, 195 (security half), 160.
- 1/165 (#3392, #3551): `MobilePairingService.swift` (replace `syncRelay()` on agent publish with `relayNewlyAddressedAgents`), `RelayTunnelManager.swift` (`keepTunnelOff`, `isTunnelKeptOff`), `RelayConfiguration.swift` (kept-off set, write off main), `ConfigApplier.swift` (`applyRelay`), `AgentManager.swift`/`AgentStore.swift` (address uniqueness repair at launch), `IdentityHealthCheck.swift`. M. Relevant to the "network exposure off by default" rule.
- 178 (#3577): `Networking/IntelHTTPMedia.swift` `decodeImageInput`. S.
- 195 first slice (#3600): `Browser/Runtime/BrowserSession.swift` (validate `ref` as `E`+digits at `Browser/Tool/BrowserToolExecutor.swift`, JSON-encode every interpolated string, no `innerHTML` writes). S.
- 160 (#3568): `ComputerUse/Policy/EffectClassifier.swift` (`AXCloseButton` as consequential). S.

**Batch B (M-L): per-agent tool approvals and MCP Always Allow.** Rows 43, 87, 96, 11.
- Files: `Models/Agent/Agent.swift`, `AgentStore`, `Models/Tool/ToolPermissionPolicy.swift`, `Services/.../ToolPermissionPromptService.swift`, `Views/Plugin/ToolPermissionView.swift`, `Tools/ToolRegistry.swift`, `Tools/MCPProviderTool.swift`, `Networking/IntelHTTPApprovals.swift`, `Configuration/Declarative/{ConfigManifest,ConfigPlanner,ConfigRisk,ConfigExporter,OsaurusConfigDocument}.swift`, `Models/Template/Template+Agent.swift`, `Views/Agent/AgentsView.swift`, `FloatingInputCard.swift` (Approvals Off chip), `Managers/Insights` (audit marker). Port #3489 in the same change as #3434 (a template must never carry the shared approval switch). Tie the new "Never Ask" into the attention center: only ordinary tool calls may be auto-answered; Deny, per-call send/delete, config changes, delegation, media cost, Computer/Browser Use must still ask. 

**Batch C (S each, 12 rows): provider, chat and small correctness fixes.** Rows 61, 47, 49+82, 46, 108, 86, 48, 33, 134, 36, 59, 19, 42.
- 61 `IntelAnthropicMessagesAdapter.swift` (only replay thinking after the last user message). 47 `RemoteReasoningPolicy.swift`, `Networking/IntelHTTPOllama.swift`, `CoreModelService.swift`, `WireTransportProbe.swift`. 49/82 `OpenAICodexOAuthService.swift` + new `CodexClientVersionStore` + `RemoteProviderEditSheet` (needs owner OK for the osaurus.ai fetch; ship 49 alone first). 46 `MediaGenerationCoordinator.swift`. 108 `ChatToolChoicePolicy.swift`. 86 `Services/Plugin/IntelPluginInference.swift`, `Models/Chat/ChatSessionData.swift` filter. 48 `ChatWindowManager.swift`, `ChatWindowState.swift`, `ChatTabStripView.swift`, `ChatSessionSidebar.swift`. 33 `OpenAIAPI.swift` + new `ToolCanonicalPayloadCache.swift`. 134 `ToolRegistry.swift`. 36 `InlineMathScanner.swift`. 59 `WalletActivityProjector.swift`. 19 `NativeSearchBackends.swift`, `SearchHTMLHelpers.swift`. 42 `CalculatorTool.swift` text. Split into two porting agents (providers vs chat/tools).

**Batch D (S): chat table layout and cost.** Rows 21, 66, 44+41, 131.
- `Views/Chat/MessageTableRepresentable.swift` (settle-back skip at flush l.737; `tile()` reentrancy guard l.109), `Models/Chat/IntelConformers/IntelDataConformers.swift` (`knownFileContents`: cap before split, skip results over 1 MB), `Views/Common/TableViewComponents.swift` (safe-area-ignoring hosting views, UNSURE). Needs Rosy for the table behaviours.

**Batch E (S, 9 rows): main-thread hang fixes.** Rows 26, 74, 135, 163, 53, 83, 162, 124, 18.
- `App/osaurus/osaurusApp.swift` (async open; consider one helper for the other 45 call sites), `Views/Management/SharedSidebarComponents.swift`, `Views/Chat/FileChangesPanel.swift`, `ManagementTab.swift` (`LCached`), `Views/Credits/CreditsView.swift` + `Managers/InsightsService.swift` (`knownHasLog`, background store open, release `pagedLogs` off main), `Managers/AgentManager+Harness.swift` (`effectiveRuntime(for: Agent)`), `Views/Common/GridDiffAnimation.swift` (low value).

**Batch F (M): agent controls.** Rows 172, 29, 117.
- 172: `AgentGenerationSettings`, `Configuration/Declarative/*` (`context_length_cap`), the context-window resolver (see `CONTEXT_BUDGET_INTEL.md`), context chip in `FloatingInputCard`. 29: `Agent.swift`, `AgentManager.lockedModel(for:)`, `Template+Agent.swift`, `ChatEngine`, picker chip. 117: `ChatSessionData`, `ChatTurnGenerationControls.swift`; UNSURE whether Intel's global thinking toggle leaks across chats.

**Batch G (M, 8 rows): working folder tools, delegation, main-thread chat IO.** Rows 174, 176, 191, 182, 39, 157, 156, 51.
- 174 `Folder/FolderTools.swift`; 176/191 `FolderContext.swift`, `FolderContextService.swift`, `AgentTaskState`, `SystemPromptComposer.swift`, `ChatFolderState`; 182 `AgentDelegationDispatcher.swift`, `DispatchRequest.swift`, `ExecutionContext.swift`; 39/157/156 `ChatSessionsManager.swift`, `ChatWindowState.swift`, `ChatSessionExportCoordinator.swift`, `ChatSessionSidebar.swift` (read the diffs first, partial); 51 `CapabilityClaimsEvaluator.swift`, `ToolRegistry`. 176/191/182 are mostly for local models: check each hunk for cloud value before taking it.

**Batch H (L, owner decision): chat thread smoothness.** Row 17 (#3411). Hand port into `ChatView`/`MessageTableRepresentable`; high regression risk, needs a full Rosy scroll/stream retest. **2026-12-31:** the follow part is in, needed by #3962 (`CHAT_LOOK_PORT_3962.md`, Status), and so are the animated steps. Left: row heights kept per width, the docked sidebar.

**Batch H2 (M each): UI features.** Rows 185 (menu bar inbox: new `AttentionAnswerModel`, `AppDelegate`, `StatusPanelView`, `AttentionProducers` reply options), 196 (export thinking and diagnostics: `ChatSessionExporter`, `ChatExportOptions`, `ExportChooserSheet`; S-M), 193 (keyboard shortcuts: `osaurusApp.swift`, `AppShortcutCatalog`, `ChatConfiguration`, `SettingsSearchIndex`).

**Batch I (L): privacy filter.** Rows 62, 183 (regex half only). `PrivacyFilter/Core/*`, `Store/SessionRedactionStore.swift`, `Store/PrivacyFilterConfiguration.swift`, `Views/*`, `ChatView`, `RemoteProviderService`. Per-conversation choices, auto-redact output, Never Redact list. Test against `docs/PRIVACY_FILTER.md` before and after.

**Batch J (M each): CLI and Claude Code.** Row 130 (#3517; read `/cli/access` first, keep the plugin commands that the signed installer needs), row 85 (#3478; Claude Code Osaurus tools over the MCP bridge, composer sign-in).

**Batch K (M): identity.** Row 119 (#3509). `Identity/MasterKey.swift`, new `MasterKeyArchive.swift`, `IdentityView`, `OsaurusKeychainServices.swift`. See Keys notes before starting.

**Batch L (L, owner decision): Computer Use takeover (row 151) and Browser Use overhaul (row 195 remainder).** Takeover shield, Stop pill, window-bound input and batching in `ComputerUse/*`; do not take AppleScript removal or grounding models. Browser: isolated content world and the 11-tool loop for `Browser/*`.

Not batched: row 71 (deleted Orchestrator chats stay deleted; check whether Intel can resurrect a chat before porting, S-M).

## Security-relevant and Keys / CredentialStore notes

Security (all listed Port above):
1. Rows 1, 165: Remote Access auto-enabled for every agent after config apply or agent edit. Fix before more exposure work.
2. Row 178: `file://` read through the image API (`IntelHTTPMedia.decodeImageInput`).
3. Row 195: model-controlled string run as JavaScript in a web page, bypassing the autonomy gate.
4. Rows 43, 96, 87: Never Ask must not cover Deny, destructive MCP tools, config changes, delegation, media cost, Computer/Browser Use; templates must never carry the switch; enabling it through `osaurus_config` must be high risk.
5. Row 160: window close button presses were not classed consequential.
6. Row 130: new `/cli/access` approval; plugin command removal touches the signed installer.
7. Row 62, 183: privacy filter changes can alter what leaves the machine; retest redaction.

Keys / CredentialStore (slice 2) assumptions:
- Upstream's Keys page (`Views/Credentials/*`, `Services/Credentials/CredentialReveal.swift`, `CredentialRegistry`) is not in Intel; slice 1 is Intel's own. No commit in this range changes the credential storage model; #3401 (row 6) only restyles it (`DataInk`), so the slice 2 plan in `UPSTREAM_SYNC.md` "Keys page, slice 1" stands.
- Row 5 (#3399) adds `CredentialReveal.confirmOwner(reason:)`: for account actions, a Mac with no login password or Touch ID passes (`passcodeNotSet`) instead of being locked out. Use this behaviour for Show/Copy/Remove in slice 2. Constants in upstream: auth window 60 s, re-mask after 10 s, clear clipboard after 60 s.
- Row 119 (#3509) adds a new Keychain service `com.osaurus.account.archive` (device-only copies of every master seed, via `MasterKeyArchive`, queried through `SpaceKeychainScope`). Slice 2's copy-only migration and the Keys listing must exclude it, as with the identity and Sparkle keys. If row 119 is ported, add the service to the "never touch" list first. Intel Test Spaces already namespace Keychain services: the archive must use the same scope.
- Row 130 (#3517): CLI resolves access keys from `--access-key`/`--api-key`/`--token` and env `OSAURUS_MCP_ACCESS_KEY`, `OSAURUS_ACCESS_KEY`, `OSAURUS_API_KEY`, `OSU_ACCESS_KEY`, `OSU_API_KEY`; `AccessKeyCredential` becomes public. Keys page copy text that names how to use a key should mention these.
- Row 23 (#3414) changes the storage key guard (plaintext data no longer blocks minting a key); relevant only if opt-in storage encryption is ever ported (Deferred), then the storage key joins the "never touch" list.
