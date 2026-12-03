# Rosy build 81 short list (cut 2026-12-02; superseded by build 83, test 83 and use this list as part of it)

Archive: `Osaurus-Intel-RC-1.0.62-81-2026-12-02.zip` (Desktop of the build Mac), SHA-256 `c25d7362b444330e109ea23be4b187864b5eec0c2c39e70fdc538ac0f36d749e`, from `632c2d335`. Contains everything in builds 79 and 80. Test build 81 only; 80 can be skipped. The app target (Help menu async open, #3419) compiled in this build.

Adds to `ROSY_BUILD_80_SHORT_LIST.md` (and 79's list). Back up first: `cp -Rp ~/.osaurus ~/osaurus-backup-before-81`.

## Keys page (`W-keys-credentials` slice 1)

- **A.** Open General > Keys. Compare with Cloud Models, Tools & MCP, Web Search, Voice, Plugins and Agents: rows and Set / Not set badges match. Settings search "api keys" finds Keys.
- **B.** Replace a cloud provider API key and an agent secret with a throwaway value (then put the real one back); the provider's own page and a chat still work, and no keychain prompt appears.
- **C.** Remove a plugin secret and an MCP header secret (confirmation shown); the owning page shows it missing. Open Settings from a row lands on the right page.
- **D.** Remove an MCP sign-in; the provider asks to sign in again; sign in again. Check light/dark and the Replace sheet.

## FolderTools hint (registry cleanup)

- **E.** Folder agent, a file over ~60k characters, ask the model to read it chunk by chunk: the second result's "far too large to page" hint names `file_search`/`file_edit`/`shell_run`.
- **F.** Same with Read Only on: the hint does not mention `file_edit` or `shell_run`; writes still refuse.

## 1.x Batch A: security hardening


- **G.** Fresh profile, Reach From Anywhere off: edit and rename an agent, run `config apply` with an agents section; Settings > Remote Access stays off for every agent and nothing connects to the relay.
- **H.** Pair the iPhone, turn Reach From Anywhere on, then edit an existing agent: its Remote Access switch does not change. Turn one agent's switch off, edit another agent: the first stays off.
- **H2.** Paired, Reach From Anywhere on: create a new agent and give it an address; it joins and a "Reach From Anywhere" toast names it.
- **I.** `config apply` with `relay_enabled: false` for a new agent, then give it an address (Identity): it stays off.
- **J.** Image API: POST `/v1/images/edits` with `"image": "file:///<any local png>"` is refused; a `data:` URI works.
- **K.** Computer Use, balanced autonomy: asking it to close a window asks for confirmation first.

## 1.x Batch C1: providers and small fixes

- **L.** Anthropic: chat, a tool call, then a follow-up in the same chat; no HTTP 400.
- **M.** Ollama (if reachable): a chat title generates with thinking off.
- **N.** Router off: wallet list shows no hold/settle rows after a billed turn; nothing fetches the media catalog.
- **O.** Web search "how heat pumps work" returns on-topic hits. Run an AppleScript task while a terminal block shows an elapsed timer: no crash.

## 1.x Batch D+E: chat table and hangs

- **P.** Open a long chat (50+ messages with tool calls), expand/collapse several tool groups, resize the window and scroll up and down: no stutter or beach ball, rows don't jump, and the reply still follows when pinned to the bottom.
- **Q.** Open a chat where the model read a large file (more than 1 MB), then let it edit that file: the edit card still shows (the name may stay a placeholder until the path streams) and the app does not freeze.
- **R.** Launch with the existing Insights activity log: the app is responsive immediately, Insights fills in a moment later, and a chat message sent in the first seconds appears in Insights (Settings > Insights; Credits "view log" links also appear).
- **S.** Help menu > Documentation and Keyboard Shortcuts open the browser without freezing the app; Credits tab and the sidebar labels (switch language once) render normally.

## 1.x Batch B: per-agent approvals

- **T. Defaults and card.** New custom agent: Tools tab shows Tool Approvals = Use Global Setting, no "Approvals Off" chip. Trigger a `file_write` ask: the card shows the full path with a tag, Copy Path works, Show in Finder opens it. "Don't ask again" menu offers "Always Allow for <agent>" and "Never Ask for <agent>"; built-in Default agent's card shows the old single Always Allow button.
- **U. Never Ask limits.** Set the agent to Never Ask (confirm alert lists what still asks). Chip shows "Approvals Off"; `file_write` runs with "Ran without asking" (hover: why). Then try `generate_image` / a mail send / a calendar delete / `osaurus_config` / Browser Use: every one still shows its card. Chip "Turn Back On" restores Use Global.
- **V. Per-tool policy.** On the agent's Tools tab set one tool to Auto, another to Deny: Auto runs with the marker, Deny refuses. Tools that always ask do not offer Auto. Reset All clears. Duplicate the agent: the copy is back on Use Global with no overrides.
- **W. Config and import.** Ask the Default agent to set `tool_approvals: never_ask` through osaurus_config: the plan card shows the high-risk line, Deny applies nothing, approve applies it. Save the agent as a template and install it: it arrives on Use Global. Import an agent bundle: same.
- **X. MCP.** Connect an MCP server: an annotated read-only tool runs, a normal tool's card offers "For the Rest of This Reply" and Always Allow; a tool with no hints or a destructive hint ignores Auto-Allow All Tool Calls and the agent's Never Ask until Always Allow is chosen for that tool by name (card shows no Never Ask).

## 1.x Batch C2: chat and tools

- **Y.** Right-click a chat tab, "Open in New Window": the chat moves to a new window and disappears from the old one (also from History pane).
- **Z.** Open the same chat in two windows, delete it from one: it vanishes from both and does not come back after relaunch.
- **AA.** Ask "what's the status of my order?" with Orchestrator tools on: normal prose answer, no "completed without the required tool call" error. "Use `status`." still forces the call.
- **AB.** A plugin `complete` call without `session_id` creates no chat; with a `session_id` it still grows one chat; older id-less plugin/API chats no longer list.
