# Intel Feature Parity Ledger

This is the authoritative product-level companion to `UPSTREAM_SYNC.md`.
The commit ledger answers which upstream commits were examined. **It does not
prove that the Intel app has the resulting feature.** A sync may be current at
the commit level while feature parity remains incomplete.

## Status at release 1.0.62 (2026-11-28)

Parity with upstream Classic 0.25.33, apart from: **Incompatible** (local MLX
models and the two AI privacy detectors, on-device image model, FluidAudio and
live voice audio, the Linux VM sandbox), **Deferred** by the owner (channels,
shared workspaces, opt-in storage encryption) and **Open**
(`W-chat-auto-compaction`). Exercised on Rosy with builds 72–74: chat, tool
approval, privacy filter, agent runtimes, setup wizard and templates, Apple app
groups, Computer Use settings, Seatbelt sandbox, local server checks, delete
agent data, CLI, web search, titles, new plugin tools reaching agents. **Not
yet exercised on Rosy:** iPhone pairing, Codex on this release, paid image and
video, Computer Use runs, the spreadsheet and slide plugins, and much of the
long checklist. Per-feature rows below may predate this entry; 1.x picks are in
`INTEL_MISSING_FEATURES_BACKLOG.md`.

## Status vocabulary

Use exactly these product states:

- **Working and tested** — the user-facing surface, runtime action, persistence,
  and focused tests work on Intel. Record what was actually tested.
- **Partial** — useful behavior works, but named upstream behavior is missing.
- **Dependency-blocked** — the intended route or explanatory state may exist,
  but the required Intel backend does not. This is not implementation.
- **Absent** — neither a usable feature nor an intentional dependency state is
  present.
- **Intentionally omitted** — the behavior has no place in the Intel product;
  record the product reason. Difficulty, conflict size, an absent file, or an
  `exclude:` entry is never sufficient.

The words **synced**, **current**, **reviewed**, and **ported** must always be
qualified. Prefer “commit coverage current through `<sha>`” or “the Intel slice
of `<feature>` is working and tested.” Never use commit coverage as shorthand
for feature parity.

## Mandatory upstream-review workflow

Every future upstream range review must do all of the following before calling
the work complete:

1. Read this file, `UPSTREAM_SYNC.md`, the current `Package.swift` exclusion
   list, and the latest feasibility/backlog documents.
2. Inventory user-visible upstream features in the range, including commits
   that touch only new, absent, or excluded files.
3. Give every affected feature one product state from the vocabulary above.
4. For **Partial** and **Dependency-blocked**, name the missing behavior and the
   exact dependency cluster. Add or update a dependency-ordered backlog entry.
5. Revisit prior SKIP and DEFER decisions when a feature adopts a replacement
   Intel backend. Exclusion is a routing signal for a hand port, not a verdict.
6. Verify both layers separately:
   - commit coverage: every commit classified with evidence;
   - feature coverage: every user-visible feature represented in this ledger.
7. Test behavior, persistence, relaunch, failure states, and Intel architecture.
   A green suite covering only compiled files does not prove upstream parity;
   list excluded or unavailable test families explicitly. Record automated and
   Rosy manual evidence separately; never imply one from the other.
8. Report the result using separate headings: **Working**, **Partial**,
   **Dependency-blocked**, **Absent**, and **Intentionally omitted**.

No visible control counts as shipped until its store, runtime action,
persistence, and focused tests work. An explanatory dependency card is useful
UI, but its feature state remains **Dependency-blocked**.

## Current checkpoint — Rosy acceptance and build 53

The consolidated end-of-roadmap Rosy pass lives in
[`ROSY_FINAL_ACCEPTANCE_CHECKLIST.md`](ROSY_FINAL_ACCEPTANCE_CHECKLIST.md). Add
new feature-specific acceptance work there when a roadmap slice lands so the
final Intel release is tested as one integrated product.

| Area | Product state | Evidence and remaining work |
|---|---|---|
| OpenAI ChatGPT/Codex OAuth | Working and tested | Login, catalog filtering, Responses Lite streaming, follow-up context, and cancellation passed Rosy acceptance. |
| Knowledge | Working and tested | Local collections, indexing, search, refresh, unavailable-folder reporting, project attachment, richer details, indexed document/category rows, observable/persistent custom-agent grants, and live runtime enforcement passed on Rosy with replacement `1.0.38` build `39`, including fresh/restored chats, open-chat revocation, new-chat denial, and re-grant. Inline Edit, categorized/uncategorized badges, and the shared card/detail deletion confirmation also passed in the completed 2026-09-22 window-safety phase. |
| Projects and working folders | Working and tested | Instructions, Knowledge attachment, shared memory, default agent, per-chat folder ownership, persistence, and relaunch passed Rosy acceptance. |
| Claude Code | Working and tested | CLI auth, streaming, cancellation, progress, folder access, and opt-in file/shell execution passed Rosy acceptance. Osaurus MCP configuration remains dependency-blocked. |
| Agent Settings — General and Appearance | Working and tested | Rosy's 2026-09-25 build 53 retest passed deleted-chat non-resurrection across relaunch and live custom-avatar replacement/clear across Settings, Agents, header, and sidebar, in addition to the earlier model isolation and Agent Data checks. |
| Agent Settings — Abilities Overview and Tools | Partial | `renee.rag` `search_memory` worked while enabled; after disable, the agent correctly used the still-offered `search_knowledge` and acknowledged `search_memory` was unavailable. Build 54's no-tools folder prompt correction passed Rosy's retest. A real stale structured-call rejection remains a separate test. `search_memory` is the personal Obsidian plugin tool, not upstream semantic Memory. |
| Agent Settings — Connections | Working and tested | Rosy retest on 2026-09-13 confirms Network, Remote Connections, and Agent Channels navigation; immediate and persistent Bonjour state; matching explanatory status; and `_osaurus._tcp` appearance/disappearance on a second device. Relay/workspace sharing, remote grants, and Channels remain accurately dependency-blocked with no dead actions; see `INTEL_AGENT_SETTINGS_BACKLOG.md`. |
| Agent Settings — Automation | Working and tested | Rosy passed conventional schedule/watcher creation, execution, folder inheritance, persistence, cleanup, and the visible standalone Edit, Run Now, Pause/Resume, and Delete actions with confirmation on build 53. Model-callable Self-scheduling remains a separate unavailable backend, not included in this promotion. |
| Agent Settings — Memory | Working and tested | DeepSeek distillation, cold routing, empty state, Memory off/on, paid consent, backfill, persistence, scoped cleanup, and the Ventura filters/720×500 inspector passed. Build 54's privacy-safe live shape proved the Qwen failure is a textless `finish_reason=length` at the 1,024-token output cap, not a missing SSE decoder field. The next candidate gives only Router `qwen-3-8-max` a bounded 4,096-token distillation allowance; Rosy acceptance remains pending. Rosy acceptance on public build `1.0.55` (`56`), 2026-09-25, passed the Qwen retest; Memory is accepted. |
| Agent Settings — Private Database (B4) and History (B5) | Partial | Release 1 of `AGENT_DATABASE_INTEL_PLAN.md` (2026-09-28): encrypted per-agent database, 15 `db_*` tools (raw SQL and migrations ask by default), Database workspace (Overview/Tables/Saved Views/History), run history plus a "Chat & manual edits" entry, and complete delete/reset behaviour. Package gate is 1,222 tests. **Not yet tested on Rosy.** Release 2 (same day): `db_import`/`db_export`/`db_execute path:` for CSV, TSV, JSON, JSONL and **xlsx** from the chat's working folder (symlink-safe), plus Tables Import/Export and drag-and-drop; package gate 1,239 tests. Release 3 (same day): encrypted `.osaurus-agent` bundle export/import with review before activation and symlink-safe unpacking; package gate 1,244 tests. Self-scheduling shipped 2026-09-29 (awaiting Rosy). |
| Agent Settings — Subagents and Sandbox | Working | `spawn_agent` on cloud models since 2026-11-25 ([`W_SUBAGENTS_PLAN.md`](W_SUBAGENTS_PLAN.md)); the macOS (Seatbelt) sandbox tools, page and per-agent switches since 2026-11-27 ([`W_SEATBELT_SANDBOX_PLAN.md`](W_SEATBELT_SANDBOX_PLAN.md)), checked on Rosy with build 73. The Linux VM sandbox and local-model workers need Apple Silicon. |
| Approvals center and notification routing (`W-attention-center`, `W-notification-routing`) | Partial; awaiting Rosy | Built 2026-12-01 (build 78 candidate), see `UPSTREAM_SYNC.md` "Attention center, 2026-12-01": Approvals tab listing tool approvals, config plans, Computer Use, privacy reviews, MCP forms, secret requests, questions and agent notices; Allow / Deny from the list and from notifications for ordinary tool calls only; "Approve the Rest…" (ordinary tool calls only, shows what it approves, never spend / secrets / config / network / Computer Use); per-category routing (in the app / desktop). Missing, Incompatible without Sync: iPhone feed and push, owner approvals for shared agents, participant names, workflow dialogs, inbound messages. |
| Test Spaces (`W-spaces`) | Partial; awaiting Rosy | Built 2026-12-01 (build 78 candidate): separate data root, preferences and keychain services per Space, Dock-menu management, see `UPSTREAM_SYNC.md` "Test Spaces, 2026-12-01". Tests use a temp registry and never touch the keychain; the real switch (relaunch, preferences swap, keychain scoping) is unverified until Rosy. |
| Task queue and Tasks tab (`W-task-queue`) | Partial; awaiting Rosy | Built 2026-12-01 (build 78 candidate), see `UPSTREAM_SYNC.md` "Task queue, 2026-12-01": a task ledger for every dispatched background run (schedules, watchers, plugin / API dispatches, self-wakes, helpers) in the encrypted `scheduler.sqlite` (prompts never stored); Tasks tab (Developer Tools) with waiting on you / running / waiting / finished, Stop, details and timeline; Pause Queue and Max Waiting Tasks; a run waiting for approval frees its slot; at launch whatever the last launch left open is closed as Stopped / Interrupted and never re-run. Admission queue, per-agent cap and retained Activity tabs were already Intel's. Missing: lease heartbeats / Stale chip (model only), scheduler lanes and resource arbiter, workers, workflow and automation tasks (deferred), user-made queues, retries, `agent_runs` import, Insights task scope, History filters. |
| Insights | Working and tested; activity-log port awaiting Rosy | Rosy retest on 2026-09-13 confirms ordinary and tool-using chat records, model, duration, request/output, token and completion data, offered/executed tools, useful provider failures, and non-empty list rendering. **2026-10-01:** upstream's persisted, hash-chained activity log and redesigned Insights (#2964, with #2926/#1595/#1350) ported: encrypted store, Verify/Export, retention + content settings on Data & Storage, chat rows with turn/agent/endpoint/wire bytes, Inspect response focuses its row, HTTP errors logged; rows also come from web search, page fetches, MCP, Router, voice (TTS and Apple Speech), titles/memory/compaction one-shots, delegation and the local API. See [`INSIGHTS_INTEL.md`](INSIGHTS_INTEL.md). |
| Ventura native controls | Working and tested | Themes, carets, readable controls, Knowledge forms, and message statistics passed earlier Rosy acceptance. `1.0.46` build `47` removed the Settings white band and passed Rosy acceptance with visible/clickable active and inactive traffic lights. Preserve the deliberate compatibility split: chat installs its replacement strip beside the native close button; Settings installs in the persistent frame root and uses the native button only as its coordinate source. |
| Web Search | Working and tested | Rosy acceptance on 2026-09-13 covers default-off per-agent runtime gating, keyless built-ins, web/news/image categories, provider failure/fallback/cancellation, credential lifecycle and secrecy, ordering, category preferences, custom REST providers, bounded safe extraction, legacy-plugin suppression, and Premium consent boundaries. Image search returns structured image/thumbnail URLs; inline gallery rendering is outside the current tool contract. Funded Router accounting remains tracked under Credits and Router. **2026-10-10:** brought to upstream (`W-web-search-sync`): multi-URL fetch, honest extraction failures, raw CSV/TSV/JSON kept for charts, blocked statuses no longer retried, provider API updates. Intel keeps Premium off until consent and never sends private URLs to the hosted extractor. Needs a Rosy retest. |
| Credits and Router | Working and tested | Signed hosted inference, balance, Checkout, usage, activity, and metadata-only diagnostics compile on Intel. Gates C1-C3 add an explicit Router opt-out, bounded top-up parsing, credit-unit presentation, Credits-only code redemption, an account usage center, Premium Web Search consent, a separate wallet auto-pay switch, and safe billing status. Onboarding redemption, Insights correlation, and Rosy Ventura acceptance remain pending; commit coverage alone is not parity. **Owner field acceptance, 2026-09-25:** Renée confirmed Credits and Router working on Rosy with build `1.0.55`; this closes the owner-deferred Credits/Router field test. **2026-10-10:** the Credits page, redeem card, usage center and Router services are upstream's current ones (`W-credits-ui-sync`); the welcome credit is click-only on Intel. Needs a Rosy retest. |
| Orchestrator | Partial | Build 53's built-in chat reported an empty admitted roster despite both toggles being on. Build 54 shares admission logic across Settings/manual launcher/chat, reports blocked reasons, adds a built-in-only live `orchestrator_targets` query, and surfaces failed saves. The configured mascot replaces the hardcoded grey built-in avatar. Rosy reports that the build 54 focused checks passed; record a separate detailed approval/revocation trace before promoting the bounded delegation backend beyond partial. |
| DeepSeek hosted API models | Working and tested | Rosy build 53 passed hosted `deepseek-flash` and `deepseek-v4-pro` discovery and replies, direct versus reasoning-rail separation, and historical/local V4 compatibility. This is only the DeepSeek slice of upstream `a0aaa945d`; its Astra/Codex and other provider updates remain Partial below. |
| Chat tabs | Partial | Stage 1 shipped 2026-10-01 ([`CHAT_TABS_INTEL.md`](CHAT_TABS_INTEL.md)): per-agent browser-style tabs with the agent pill, right-click menu, shortcuts, remembered tabs, hibernation and per-tab scroll; closed running tabs keep going (upstream `BackgroundTaskManager.adoptSession` since 2026-11-06; Intel's `DetachedChatRunRegistry` before). Package gate green. **Not yet tested on Rosy** (checklist section "Chat tabs" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`). Stage 2 (chat-window layout, [`CHAT_WINDOW_LAYOUT_INTEL.md`](CHAT_WINDOW_LAYOUT_INTEL.md)): navigator, History inspector, project page, runs as tabs, layout tour, window size and full-screen header all shipped 2026-10-01; File Changes shipped with `W-file-history` the same day. Not yet tested on Rosy. |
| Model picker (`W-model-picker-2947`) | Ported | 2026-10-06 ([`MODEL_PICKER_INTEL.md`](MODEL_PICKER_INTEL.md)): upstream's Provider / Model / Model options card with favourites and starter favourites, Cloud model browser, #3017 popup restyle and anchored context card; Ventura keyboard via key monitor. Credits chip/wallet card staged. **Not yet tested on Rosy.** |
| Chat import with review (`W-chat-import`) | Built; awaiting Rosy | 2026-12-02 (`UPSTREAM_SYNC.md` "Chat import review, 2026-12-02"): Intel-only layer (upstream's `ChatImport/*` is the agent-config importer, not chats): picked files or folders are read first, a review sheet lists every chat (new / already imported / repeated, notes, warnings) with checkboxes, and only ticked chats are saved as new sessions (duplicates as copies); imported system turns, tool calls and folder paths are not carried over. Reads ChatGPT, Claude, Grok, Gemini, Open WebUI, Osaurus generic JSON and a guessed 1.x plaintext backup (no real sample seen yet). Missing: 1.x per-chat Markdown / PDF reading; no attachment spill store on Intel (attachments are inline in the chat JSON). |
| Chat UX batch (`W-chat-ux`) | Ported | Finished 2026-10-06 ([`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md)): composer history, "@" files, follow-ups, compaction marker/dialog/model, activity roll-up, expand thinking, smooth streaming, `/screenshot`, import guide, Markdown parser, dispatch badges (self-scheduled + watcher), built-in agent guard, slash registry parity. Plugin dispatch follows upstream's guard (calling chat's agent, never Default; 2026-10-07). **Not yet tested on Rosy** ("Chat UX batch" in `ROSY_2026-09-25_UPSTREAM_BATCHES_RETEST.md`). |
| MCP connectors (remote providers) | Ported; awaiting Rosy | 2026-10-07 ([`UPSTREAM_AUDIT_2026-10-07.md`](UPSTREAM_AUDIT_2026-10-07.md), #2990): upstream's current OAuth (redirect hardening, HubSpot client secret, issuer-bound ids, metadata document, scope step-up), hint-driven approvals, plain errors, 401 → sign-in, progress on the tool row, elicitation, full connector catalog. Missing: the external-caller tool policy (`W-server-api`). |
| PDF reading (`file_read`, search) | Ported; awaiting Rosy | 2026-10-07 (#2976, #2983): flattened forms in visual order, page markers, `pages` ranges, table cell identity. Upstream's full `file_read` / `file_search` since 2026-10-09 (tail/max_chars, workbook previews, directory reads, search paging and skipped-files note). |
| Router billing (balance, ledger, charged-no-reply notice) | Ported; awaiting Rosy | 2026-10-08 (`W-router-billing`): per-turn Router charges update the balance, fill Credits' charge history and show a notice with Retry when a charged turn produced nothing. Missing: workspace billing routing, the composer spend chip. |
| Native plugins (dylib) | Partial | x86_64 dylibs from `reneezmp/osaurus-intel-plugins`. 2026-11-06 (stage 2g, awaiting Rosy and the signed publish): upstream's installer and plugin list (signed zips, TOFU key pinning, bounded extraction, `Tools/<id>/<version>/` with receipts; old installs moved), `OsaurusRepository` at upstream, `intel-plugins/publish-signed.sh` (dylibs rebuilt for macOS 13). 2026-11-06 (stage 2f, awaiting Rosy): upstream's `/plugins/<id>/…` routes and web apps on the local server (per-route auth, tunnel exposure), and the relay tunnel URL delivered to routed plugins. 2026-11-06 (stage 2e-4, awaiting Rosy): upstream's killable out-of-process host (`osaurus-plugin-host`, off by default) embedded by the Rosy build. 2026-11-06 (stage 2e-3, awaiting Rosy): upstream's per-agent `PluginConfigView`; plugin keys through upstream's key sheet; failed plugins listed under Installed. 2026-11-06 (stage 2e-2, awaiting Rosy): upstream's crash-loop guard (quarantine, release on update, Retry), superseded-plugin skip, first config delivery and the agent add / remove lifecycle. 2026-11-05 (stage 2e-1, awaiting Rosy): loaded as upstream's `ExternalPlugin` with upstream's `ExternalTool` (tools ask before running by default) and load checks (`min_osaurus` / `min_macos`, ABI table, manifest identity); load failures shown; per-agent plugin instructions; every host callback upstream's. 2026-11-05 (stage 2d, awaiting Rosy): upstream's `complete` / `complete_stream` / `complete_cancel` contract on Intel's engine (agent prompt and tools, plugin instructions, sidebar chats), `embed` on Intel's CPU embedder, `list_models`. 2026-11-05 (stage 2c, awaiting Rosy): upstream's dispatch and task control, task events to plugins, `get_active_agent_id`. 2026-11-05 (stage 2b, awaiting Rosy): upstream's encrypted plugin database with its SQL guard and 100 MiB cap; old plaintext data moved in. 2026-11-04 (stage 2a, awaiting Rosy): upstream's `http_request` (SSRF, redirects, rate limit) and `file_read` (artifacts only), dispatch rate limit. 2026-10-10 (awaiting Rosy): keys in the Keychain per agent with upstream's rules, upstream's key sheet, `_secrets` / `_context` in tool calls, load-time ABI and manifest checks, plain-text config migrated; 2026-10-09: off-main card checks (#3057). Behind upstream: upstream's Plugins tab layout (Claude plugin import and more: `W-skills-plugins-import`, `W-tools-tab-sync`). |
| Automations (`W-automations`) | Partial; tested on the M4, look and Rosy open | 2026-12-31: one page replaces Schedules and Watchers (schedule, folder, feed, Mac app, Osaurus events, failed automation; run an agent or ask a model). Left out: webhook, event stream, email and channel sources, Workflows. See [`AUTOMATIONS_INTEL.md`](AUTOMATIONS_INTEL.md). |
| App menu bar | Ported; awaiting Rosy | 2026-10-10 (`W-app-menus`): upstream's File (New Window with Agent, Voice Detection, Schedules, Watchers, Agents; since 2026-12-31 one Automations menu), View (Theme submenu, zoom), Window (Models, Tools, Server) and Help (docs, shortcuts, tour, Acknowledgements). Intel keeps its About panel and leaves out Discord / Report an Issue. |
| Themes: system accent, library, sharing | Ported; awaiting Rosy | 2026-10-27 (`W-ui-misc`, `UPSTREAM_SYNC.md` "System accent colour" and "Theme library and sharing"): Dark/Light follow the Mac's accent live; upstream's Themes page (filters, search, Library Health, System card, badges); sharing to themes.osaurus.ai and import by link or ID; `osaurus://themes-install` and `osaurus://settings?tab=` links; deferred theme loading at launch. |
| Onboarding | Ported; awaiting Rosy | 2026-10-27 (`W-ui-misc`, [`ONBOARDING_INTEL.md`](ONBOARDING_INTEL.md)): upstream's Welcome → Create your Dino → brain flow; the brain step offers Osaurus Cloud, providers (sign-in or key), Claude Code and Custom (no local MLX path); existing installs are marked complete once; the post-onboarding chat-history import prompt. |
| In-app guide (`osaurus_help`) | Ported; awaiting Rosy | 2026-10-27 (`W-ui-misc`, [`GUIDE_INTEL.md`](GUIDE_INTEL.md)): the Orchestrator answers questions about Osaurus from a 22-topic guide written for this Intel build (including what this Mac doesn't have) and finds settings in the live catalog. |
| Provider screens (`W-providers-ux`) | Ported; awaiting Rosy | 2026-10-27: upstream's Cloud Models dashboard (connectivity, Reconnect, issue badges), catalog-driven Add Provider sheet, MCP Services probe and health; Fireworks serverless catalog and MCP-URL detection in discovery. The per-provider Timeout slider isn't honoured yet (fixed 300 s). |
| Browser Use (`W-browser-use`) | Ported; awaiting Rosy | 2026-10-28 ([`SUBAGENTS_INTEL.md`](SUBAGENTS_INTEL.md)): custom agents browse in a WebKit session with upstream's live step feed, confirmations for typing and consequential actions, and a sign-in window; Settings → Browser Use lists the sessions. On Ventura all agents share one browser profile (macOS 14+ gives each its own). |
| Mac Automation with AppleScript (`W-applescript-agent`) | Ported; awaiting Rosy | 2026-10-28 ([`SUBAGENTS_INTEL.md`](SUBAGENTS_INTEL.md)): custom agents control Mac apps through `applescript` / `mac_query`, with upstream's live step feed and per-script confirmation; the scripts are written by the chat's cloud model (upstream uses an on-device model). Built on a new subagent base (host, feed, confirmations, model step) that spawn, Computer Use and Browser Use will reuse. |
| Images and video (`W-media-generation`) | Ported; awaiting Rosy | 2026-10-28 ([`MEDIA_GENERATION_INTEL.md`](MEDIA_GENERATION_INTEL.md)): Osaurus Cloud and Venice image/video models in the chat picker (approval with price, result in the reply) and custom agents' `image` / `video` tools (per-agent switches). Local generation needs Apple Silicon. The `/v1/images` / `/v1/videos` routes wait for `W-server-api`'s access-key check. |
| Shortcuts and Siri (App Intents) | Ported; awaiting Rosy | 2026-10-10 (`W-app-intents`): Ask Osaurus (reply returned to Shortcuts / Siri) and Run Osaurus Agent (background run, toast), with automatic App Shortcuts. In-process on Intel (no `/agents` HTTP routes yet); an ask is saved as an HTTP chat. |
| Images to cloud models (vision) | Ported; awaiting Rosy | 2026-10-10: attached / pasted images are sent to cloud models (OpenAI-compatible parts, Codex `input_image`); text-only models fall back to text with a note. Before this, Intel sent no image to any model. The Anthropic, Gemini and OpenAI presets got their native wires the same day (`W-provider-wire-formats`). |
| OpenAI, Anthropic and Google providers | Ported; awaiting Rosy | 2026-10-10 (`W-provider-wire-formats`): native Responses / Messages / generateContent wires through translators in front of the engine's tool loop. Before this, chats with these presets failed. Thinking options and a few wire extras remain. |
| Context budget indicator | Ported | Upstream's ring chip and popover since 2026-10-01 ([`CONTEXT_BUDGET_INTEL.md`](CONTEXT_BUDGET_INTEL.md)); window from the model catalog or Settings › Context Length; advisory only (never blocks Send). **Not yet tested on Rosy.** |
| Cross-block chat selection | Ported | Shipped 2026-10-01 ([`CROSS_SELECTION_INTEL.md`](CROSS_SELECTION_INTEL.md)): drag-select across paragraphs, code blocks and table cells of a reply, with auto-scroll and ⌘C / menu Copy of the whole selection (upstream #2247, #2899). **Not yet tested on Rosy.** |
| Per-chat file history (File Changes, `file_undo`, diff cards) | Ported | Shipped 2026-10-01 ([`FILE_HISTORY_INTEL.md`](FILE_HISTORY_INTEL.md)): every file a chat's folder tools create, edit or delete (shell commands included) is snapshotted and listed in the File Changes panel, revertible per change, per file or all at once, with conflict checks and Undo; agents get `file_undo` and `file_operation_history`; retention under Data & Storage. Inline diff cards under every write/edit (live while the model writes). Rows in an encrypted `FileHistoryDatabase` (upstream: its chat-history database). Package gate green. **Not yet tested on Rosy** (checklist section "Per-chat file history"). |

## 2026-10-27 upstream range audit — product impact

Commit coverage current through `bce907045` (11 commits,
[`UPSTREAM_AUDIT_2026-10-27.md`](UPSTREAM_AUDIT_2026-10-27.md)). Automated
tests only; Rosy section "Upstream audit 2026-10-27".

- Memory quality (#3210): no verbatim one-off instruction pinned, no
  placeholder identity facts, function words out of Memory and Knowledge
  search; delegated-session provenance ready for `W-subagents`.
- Recall found in SKIP-triaged commits: loose-term fallback for pinned facts
  and episodes (#1967); Knowledge search OR-prefix (#1815's knowledge half);
  distill prompt caps (#1635 I4).
- Storage figure counts purgeable space (#3217).
- Chat transcript performance (#3080, from the 2026-10-26 range, shipped
  2026-10-27): height notes batched per update; first load of a tool-heavy
  chat 134 → 9 `noteHeightOfRows` calls in the test harness.
- Gemini reasoning effort (#3115, shipped 2026-10-27): each Gemini text
  model's documented levels in the picker on native Gemini, Google's
  OpenAI-compatible endpoint and OpenRouter; native requests carry
  `thinkingConfig`.

## 2026-10-26 upstream range audit — product impact

Commit coverage current through `fc75a1e06` (102 commits,
[`UPSTREAM_AUDIT_2026-10-26.md`](UPSTREAM_AUDIT_2026-10-26.md)). Automated
tests only; Rosy evidence pending (section "Upstream audit 2026-10-26").

### Working and tested (automated)
- Hang and crash fixes on Intel files (#3065, #3053, #3144, #3092, #3131,
  #2946, #2925, #3079 ×3, #3130, #3195), the copy button (#3067), the model
  picker (#3133, #3169, #3200), chat window drag and attachment sheet
  (#3173, #3185), RAM gauge (#3157), avatars (#3159).
- Folder documents: `file_write` without a length cap and with
  `source_path` (#3066); workbook formatting kept through edits (#3073).
- Provider context windows from `context_window` / DeepInfra metadata
  (#3068); `gpt-6.1-sol` (#3141); MCP progress past 120 s (#3193).
- Memory recall: OR-prefix FTS matching (#1815, found SKIPped) and
  relevance-first pinned ranking (#3083).
- Memory store at upstream's schema (`W-memory-db-sync`, 2026-10-27): v10 with
  upstream's numbering, refusal of a newer file, a failed migration closes the
  store, and the distill retry cap with dead-lettering (#1323, #1444, #1452,
  #1635 D1/D2).

### Partial
| Area | Missing behavior exposed by upstream | Next Intel gate |
|---|---|---|
| Anthropic signed thinking | Upstream keeps and replays Anthropic's signed thinking blocks (#3203); Intel shows the thinking but drops the blocks. | `W-anthropic-thinking-replay`. |

### Dependency-blocked
| Area | Dependency before implementation/promotion |
|---|---|
| Harness runtimes (Claude Code, Pi) | `W-harness-runtimes`; replaces Intel's own Claude Code integration. |
| Agent templates, Osaurus bundles | `W-declarative-config`, then `W-agent-templates` / `W-osaurus-bundles`. |
| Local access key for sensitive routes | `W-server-api` (#3178). |
| Phone, privacy filter, computer use, subagents, Seatbelt | Existing rows (`W-identity-mobile`, `W-privacy-filter`, `W-computer-use`, `W-subagents`, `W-seatbelt-sandbox`). Media shipped 2026-10-28 (`W-media-generation`) except its server routes (`W-server-api`). |

### Intentionally omitted
None in this range. Channels and workspace pairing work is deferred, not
omitted (Renée, 2026-10-11).

## 2026-09-25 upstream range audit — product impact

The [complete 171-commit feasibility audit](UPSTREAM_AUDIT_2026-09-25.md)
classifies `7e109ade6..a4daf94c4`. This section is a **state and work map**, not
an implementation or Rosy-test claim. `7e109ade` remains the last synced
upstream checkpoint. The existing build 53 acceptance gates above remain open.

### Working and tested

- No newly audited feature was promoted by this assessment. Intel already has
  persistent Memory consolidation and launch catch-up equivalent to
  `888d8a55a`, and its bounded top-up conversion covers `8de938f91`; their
  existing Rosy and backend gates still apply.

### Partial

| Area | Missing behavior exposed by upstream | Next Intel gate |
|---|---|---|
| MCP and tool calls | `ff92720ee` fixes Foundation `NSNumber` 0/1 becoming booleans; `19c6786e7`, `fb2efe4db`, and `ffbd07bf6` cover no-arg schemas, canonical names, and null/primitive calls. | Hand-port to compiled MCP/provider and chat loop, preserving request scope and live allowlists; focused tests with actual encoded arguments. |
| Chat persistence | `979d53b40` and `219640c82` address single chat ownership and history-schema repair. | Adapt migrations to Intel's compiled stores, then verify old Rosy chats and tombstones through relaunch. |
| Automation | `7666cc6ba` fixes an early-wake/double-fire pattern still present in Intel `ScheduleManager`. | Anchor the consumed due slot, catch up per schedule, guard overlapping runs; test clock edges and background execution. |
| Core Model and Memory | `93513e8d6` adds configured-primary first-token timeout/circuit-breaker fallback; Intel currently falls back only for unavailable primaries. | Port to `CoreModelService`; distinguish timeout, cancellation, and intentionally resident/no-fallback configurations. |
| Themes and chat UX | `11f26f9a8` fixes an alpha-order round-trip still present in Intel; `5c6b998ec` and `210685eb9` improve attachment types and small-screen sizing. | Port with Ventura visual and save/reload tests; do not disturb the accepted traffic-light compatibility split. |
| Hosted model catalog and accounting | Only the DeepSeek slug slice of `a0aaa945d` is present. Astra/Codex OAuth discovery and fallback, context/reasoning profiles, `9b3336d68` prompt-cache fields, and `2ac423378` compaction remain. | Hand-port by provider, with authentication, stream, usage, and billing tests; compaction needs an Intel service and consent/state design. |
| Credits, Orchestrator, and folder tools | `9631a3b41` local read-only Credits API, `09844d5d6`/`c9021e91c` agent description UX, and `65ff7cc4e` richer file formats can attach to current Intel seams. | Separate endpoint authorization, existing-agent migration, and folder format/import limits; bounded Orchestrator is not native subagent parity. |

### Dependency-blocked

| Area | Dependency before implementation/promotion |
|---|---|
| Workspaces and remote sharing | `940d86a31` and follow-ups need B1/B2 identity, pairing, relay, host grants, workspace Router schema/billing, and revocation. |
| Channels and n8n | `a609acdb5` and follow-ups need B3 transport, credential isolation, reply assignment, outbox/approval policy, and diagnostics. |
| Native subagents and sandbox tools | Done 2026-11-25 to 2026-11-27 (cloud models, macOS sandbox); see the row above in the checkpoint table. |
| Rich sandbox-backed file routes | The sandbox `/workspace` import path in `65ff7cc4e` needs sandbox and database restoration; Intel can separately port safe rich reading to existing folder tools. |

### Absent

- Native Apple app tools (`348bc70cb`): **all nine apps shipped 2026-09-29**
  in three releases, with a macOS 13 EventKit path, per-agent switches,
  reads-auto/changes-ask approvals, per-call deletes and sends, and plugin
  migration. Awaiting Rosy.
  See [`APPLE_APPS_INTEL_PLAN.md`](APPLE_APPS_INTEL_PLAN.md).
- Rich document generation and in-place editing shipped 2026-09-29
  (Word/Excel/PowerPoint/PDF). Upstream Privacy filtering and Browser
  Use/Computer Use remain absent. Each needs a separate Intel capability and
  authorization design; the upstream audit records their commit slices.
- **Full sweep 2026-09-29:** every upstream feature Intel lacks is listed,
  sized and ordered in [`INTEL_MISSING_FEATURES_BACKLOG.md`](INTEL_MISSING_FEATURES_BACKLOG.md)
  (770 upstream files, all classified). It found features that had been
  silently missing or mislabeled: the `todo`/`complete`/`clarify` agent-loop
  tools (now shipped), automatic tool discovery, self-scheduling ("out of scope"),
  `file_copy` ("by design") and Voice ("Apple-Silicon-only" — true only of
  the FluidAudio engine; Apple Speech works on Intel).
- **Voice shipped 2026-09-29** ([`VOICE_INTEL.md`](VOICE_INTEL.md)): chat
  microphone, Transcription Mode hotkey, VAD Mode wake words, speaker button,
  auto-speak, per-agent voice and the `speak` tool, on Apple Speech and the
  macOS system voices (plus upstream's OpenAI-compatible TTS server). Awaiting
  Rosy.
- **Automatic tool discovery shipped 2026-09-30**
  ([`TOOL_DISCOVERY_INTEL.md`](TOOL_DISCOVERY_INTEL.md)): Auto mode loads
  plugin/MCP tools and skills on demand through `capabilities`; skills now reach
  the model (slash popup and discovery). Awaiting Rosy.
- **Knowledge writing (part 1) shipped 2026-09-30**
  ([`KNOWLEDGE_WRITE_INTEL.md`](KNOWLEDGE_WRITE_INTEL.md)): agents write, edit
  and delete markdown in granted collections after a diff approval; History
  tab reverts; outside edits re-index automatically. Part 2 (same day): staleness
  tickets with "Fix in a chat", git Sync for repo folders, clickable knowledge
  paths in replies, inferred document types. Awaiting Rosy.

### Intentionally omitted

(Per the verdict rule, these are **incompatible**, not omitted by choice.)

- MLX/vMLX pins, local model downloads/residency and bundle-specific fixes
  need Apple Silicon (MLX/Metal); a different local runtime for Intel would be
  a new project, not a port. The Linux VM sandbox needs Apple Containerization
  (Apple Silicon only); the host Seatbelt shell sandbox is portable. Upstream arm64 appcasts and
  release scripts do not replace the Intel x86_64 release flow. Raptor
  campaign UI and new install-cohort telemetry are not Intel product features.
  This does **not** omit generic fixes contained in mixed commits; their
  Intel slices are marked Split or Port in the full audit.

## Prioritized roadmap

These are explicit product priorities, not promises that their current upstream
implementations compile unchanged on Intel.

1. **Completed 2026-09-22 — Rosy acceptance repairs** — Knowledge grants,
   card parity/deletion safety, inactive controls, Core Model rendering, and
   integrated Settings chrome passed on Rosy. Preserve the Settings frame-root
   traffic-light compatibility rule documented in `UPSTREAM_SYNC.md`.
2. **Complete the remaining main acceptance pass** — rerun the still-open Agent
   General/Appearance, Abilities/Tools, Automation, Memory, Orchestrator, and
   declarative-configuration gates in `ROSY_FINAL_ACCEPTANCE_CHECKLIST.md`.
3. **Orchestrator** — restore the built-in configuration/delegation agent in
   dependency order. Separate configuration features that can use current Intel
   managers from delegation features that require the subagent runtime.
   The dependency gates, cloud/custom-agent spike, unavailable target boundary,
   storage-safe test contract, and Rosy Ventura checklist are tracked in
   [`ORCHESTRATOR_INTEL_PLAN.md`](ORCHESTRATOR_INTEL_PLAN.md). Configuration and
   runtime routing (Gates 1–2), the internal Gate 3 probe, bounded Gate 4, and
   bounded declarative configuration Gates 5A–5B are implemented. Child tools, durable or
   background execution, and model-owned autonomous delegation remain later
   dependency work.
4. **Revamped Credits** — audit wallet, activity, redemption, premium-search,
   Router, and diagnostics paths. Never expose balance-changing controls without
   the real remote service and error handling.
5. **Channels** — Discord, Slack, Telegram, iMessage, WhatsApp, incoming-agent
   assignment, outbox, activity, allowlists, credentials, and send approvals.
   The Agent Settings attachment points are tracked in
   `INTEL_AGENT_SETTINGS_BACKLOG.md` B3.
6. **Browser Use and Computer Use** — run a capability spike before porting.
   Record an Intel/macOS support matrix for Ventura and newer releases,
   Accessibility and Screen Recording behavior, browser-engine availability,
   model requirements, and approval/cancellation semantics. Do not assume these
   are Apple-Silicon-only or universally Intel-compatible.
7. **Web Search — free/custom and Premium C3 implemented** — complete Rosy
   acceptance for provider ordering, hosted/native fallback, test search,
   custom REST providers, Keychain credentials, extraction, billing consent,
   and per-agent opt-in gating. Premium remains Partial until the real Router
   endpoints and funded/test-account paths pass on Rosy.
8. **Media, cloud models only** — implement remote image/video model discovery,
   defaults, permissions, quoting, job recovery, and results. Exclude local MLX
   generation/editing from the Intel scope unless a separate compatible runtime
   is proven.
9. **Privacy** — audit telemetry controls and implement cloud-bound PII
   redaction/review, provider/model policy, placeholder lifecycle, storage, and
   “forget redactions” behavior against the Intel cloud engine.

### New audit-derived implementation queue (after current Rosy acceptance)

1. **Correctness/safety:** MCP number and argument conversion, no-arg schemas,
   canonical provider names, null/primitive calls, chat-owner/schema repair.
2. **Reliability:** schedule due-slot accounting and Core Model timeout/fallback.
3. **Small scoped ports:** theme alpha, file attachment types, window sizing,
   hosted model catalog/profiles and prompt-cache accounting.
4. **Staged feature clusters:** file change history and in-place document
   editing (upstream #2907, plan in `UPSTREAM_AUDIT_2026-09-29.md`),
   rich folder formats, Apple app tools (B6),
   Channels/n8n (B3), Workspaces (B1/B2/B7), and native subagent/computer-use
   capability spikes. Each cluster is a feasible backlog, not a rejection.

## Deliberately later

- The revamped chat interface added upstream on 2026-09-09, including the
  current message action rows, per-message diagnostics affordances, and stats.
- The revamped Workspaces tab added upstream on 2026-09-09.

- Orchestrator child tools and model-owned autonomous delegation. Intel cloud
  tool-loop limits are not request-scoped, so these require a later request-scoped
  budget and lifecycle contract.

They still receive commit classifications and feature-ledger rows during the
next review; “later” means scheduled later, not silently skipped.
