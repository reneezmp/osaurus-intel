# Upstream 1.x audit, 2026-12-04

**Range:** `f058620d8..upstream/main` (`34515b436`, Osaurus 1.0.17), 21 non-merge commits. `upstream/classic` has nothing new after `29367dda9`. This is a read-only audit against `intel-fork` at `912df11df` (after release 1.0.63). The four large delegation, workflow and Orchestrator commits were read by a Sonnet helper. The previous audit is `UPSTREAM_AUDIT_1X_2026-12-02.md`.

**Verdicts:** Port 5, Covered 2, Deferred 4, Incompatible 5, Skip 5.

| # | Commit | Verdict | Intel evidence / note | Size |
|---|---|---|---|---|
| 1 | `8f0780427` #3610 (cloud half) | **Done 2026-12-14** | Upstream applies an agent's saved `AgentGenerationSettings` on `/agents/{id}/run` and in plugin inference (`applyAgentGenerationDefaults`, `ChatTurnGenerationControls.applyDefaults`, `PluginHostAPI.enrichRequest`), with request-body values winning. Intel uses `effectiveGenerationSettings` only in chat (`ChatView`, `FloatingInputCard`): `IntelHTTPAgentRun` and `IntelPluginInference` ignore top_p, top_k, stop, seed, penalties, thinking and effort. Keep the cloud keys only; the vmlx pin, Keep Cache in RAM, speculative decoding and `templateKwargs` are local-only. | S-M | Done: `ChatCompletionRequest.applyAgentGenerationDefaults` (`ChatTurnGenerationControls.swift`) reuses the chat mapping; request values win per key, a request reasoning choice wins whole, an unadvertised saved reasoning choice is dropped (a background run cannot show an error). `/agents/{id}/run` now also forwards the body's `top_p`, penalties, stop and seed when the agent has saved settings. Because `IntelSamplingWire.effectiveSampling` lets `explicitSampling` beat `callerSampling`, run defaults must be filtered against the caller's fields first.
| 2 | `37d97cb08` #3593 | **Done 2026-12-14** | `OsaurusRouterAccountService.swift` lines 340, 369 and 401 still call `OsaurusIdentity.exists()` (a synchronous `SecItemCopyMatching` that can hang the main actor). Use the injected `identityExists()`, which defaults to `existsCached()`. | S |
| 3 | `aa7dacb73` #3621 | **Done 2026-12-14** | `SidebarNavigation.toggleSectionExpansion` is upstream's old code: turning a section's switch off while one of its tabs is selected leaves the tabs on screen. Take `SidebarSectionExpansion.toggle(..., fallbackSelection:)` and its test. | S |
| 4 | `2cbee01da` #3595 | **Done 2026-12-14** | `FloatingInputCard.modelSelectorDetails` (l.2214) uses `L(...)` on every chip render, which runs per keystroke, and is read twice per render. Switch the fixed keys to `LCached` and read the value once. | S |
| 5 | `311a0d91a` #3623 | **Done 2026-12-14** | `App/osaurus/InfoPlist.xcstrings`: `CFBundleName` and `CFBundleDisplayName` say "osaurus", so the menu bar shows that. Use "Osaurus". Check it before changing: the bundle id, CLI name and paths must stay lowercase. | S | Done: only `CFBundleName` changed; `CFBundleDisplayName` already said "Osaurus".
| 6 | `56fb8b8bf` #3622 | Covered | Intel chat windows are opaque already (`ChatWindowManager` l.432, and the Intel `NSWindow` defaults to opaque). Intel has no `WindowMaterialView`. | - |
| 7 | `def98ffca` #3604 (agent editor half) | Covered | `AgentsView` l.6108 already keeps `sourceTemplateName` and `sourceTemplateID` on save. | - |
| 8 | `e3260df71` #3608 | Deferred / Covered | The workflow agent steps (`AgentWrapperCatalog`, `AgentNodeExecutor`) are absent. The setup refusal is already in `SpawnAgentTool.setupRefusal`. | - |
| 9 | `2ebe37c52` #3611 | Deferred, **do not cherry-pick** | Upstream removes `spawn_agent`, `SpawnWaveGate` and `SpawnResultCompaction`, and moves every hand-off to `run_workflow`. Intel keeps `spawn_agent` by design: it is Intel's only delegation path, because Workflows are deferred. | - |
| 10 | `7da13fcfe` #3616 | Deferred / Skip | Workflow failure attribution, telemetry and Stop-as-cancelled for workflow steps. Intel's `SubagentSession` already ends a person's Stop as cancelled. `SubagentFailureReason` labels are read by nothing on Intel (optional, S/M). The teammate model-download fallback is local-only. | - |
| 11 | `def98ffca` #3604 (rest) | Deferred | One `run_workflow` roster, built-in helpers (`BuiltInWorker`), per-agent Code Mode (needs the code-only workspace in `SystemPromptComposer`), and the delegation review card for `run_workflow`. Without Workflows they don't fit Intel. A review card for `spawn_agent` would be a new feature (L), not a port. | - |
| 12 | `3b4e9e588` #3592 | Deferred | Agent call tools for phone calls (`Tools/AgentCallTools.swift` is absent). They come with phone runs. | - |
| 13 | `35723d6ae` #3613 | Incompatible | Model residency, unload policy and Load Model While Typing are for local models. | - |
| 14 | `54472f0b6` #3624 | Incompatible | Qwen4 runtime pin, Engram RAM accounting, DFlash2 and the bundle reasoning table (`DeclaredReasoningEffort`) are for local bundles. | - |
| 15 | `bb25ca4c5` #3603 | Incompatible | vmlx pin for Ling-3.2-Air. | - |
| 16 | `5ee5980be` #3606 | Incompatible | `LocalSetupBridge.runModel` in `liveAgentSources`: Intel has neither. | - |
| 17 | `c4b679f44` #3602 | Incompatible | `Subagent/HostContinuationInbox.swift` is absent on Intel (a host-continuation path for local setup). | - |
| 18 | `5397778e4` #3598, `f1c8ada70` #3605 | Skip | Japanese strings (Intel's catalog has 12 Japanese entries). Could be merged by key later. | - |
| 19 | `bacd4028c` #3591 | Skip | Taiwan terms for zh-Hant. Could be merged by key later. | - |
| 20 | `cf274e75c` #3594 | Skip | Test only. | - |
| 21 | `34515b436` | Skip | Upstream appcast. | - |

**Suggested batch:** rows 1-5 in one change, small, with a short Rosy check (an agent run with `top_p`/stop set, the Credits tab staying responsive, the Developer Tools switch, typing speed, the menu bar name).
