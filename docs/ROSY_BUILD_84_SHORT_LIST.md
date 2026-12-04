# Rosy build 84 short list (cut 2026-12-03)

**Superseded by build 85** (`ROSY_BUILD_85_SHORT_LIST.md`): 84 passed on Rosy; its open items are retested there.

Archive: `Osaurus-Intel-RC-1.0.62-84-2026-12-03.zip` (Desktop of the build Mac), SHA-256 `fe7f6d73f8d0c673c4f8f00478ab4c1ad456d4d5fc037bfd9f9a4300599fca80`, from `7d8bd15fa`. All build checks passed (x86_64, minos 13.0, Sparkle key match, codesign before/after unzip, CLI 1.0.62 (84)). First build that compiles the keyboard-shortcut menus and the single-instance guard in the app target.

Build 84 replaces 83 (untested): it contains everything in builds 79, 80, 81 and 83. Test 84 only.

Order: back up first (`cp -Rp ~/.osaurus ~/osaurus-backup-before-84`), then `ROSY_BUILD_79_SHORT_LIST.md`, `ROSY_BUILD_80_SHORT_LIST.md`, `ROSY_BUILD_81_SHORT_LIST.md` (Round I: export one throwaway 1.x plaintext backup chat first), `ROSY_BUILD_83_SHORT_LIST.md` (Keys A-F in a throwaway Test Space first), then this list. Note for 83's rounds and earlier lists: Toggle Sidebar is now ⌃⌘S and Voice Detection ⌃⌘V (see W-AB below).

## Export Thinking and Diagnostics (#3601)

- **A.** A chat with thinking, Export Conversation: page 2 shows Timing and Content groups, nothing in Content on by default, no clipping.
- **B.** A chat without thinking: Thinking toggle greyed with the footnote; Diagnostics usable.
- **C.** Markdown, PDF and Zip with both on: reasoning above the answer, "Result for" and call ids, the Diagnostics line. Both off: same output as before.
- **D.** Relaunch after using the old export options: previous timing choices kept.
- **E.** Light and dark, German labels.

## Menu bar inbox (#3583)

- **F.** Nothing waiting: icon as before. Raise a tool approval in a chat: "1" beside the icon, tooltip "1 waiting on you"; answer on the card: count gone.
- **G.** Two tool approvals: popover shows two cards oldest first; Allow / Deny work and the chat card disappears; icon count = Approvals sidebar badge (the badge is new on Intel: it never showed before).
- **H.** A tool approval with arguments over 4000 characters: no Allow in the popover, only Deny / Open.
- **I.** A clarify question with options: tap a chip in the popover, the chat gets the answer and its card goes. Multi-select joins with ", ". Typed answer + Return works. Same from the Approvals tab.
- **J.** A secret prompt shows only Open (no field) in the popover and in Approvals. A config plan: Deny / Open. A Computer Use step: details + Allow / Deny.
- **K.** Agent `notify`: under Updates; × dismisses; click opens and clears; Clear clears all; "Show N More" past 5.
- **L.** Popover resizes as items come and go, scrolls past ~380 pt, never covers the Ask AI / Settings bar; answer from Approvals while it is closed, reopen: no crash.
- **M.** Typing in the popover reply field works; Chinese/Korean IME not cut off.
- **N.** Server dot, URL copy, task row, CPU/RAM, Ask AI / Settings / Docs / Quit still work; popover opens over a full-screen app.

## CLI overhaul (#3517), in Terminal with the app running and Expose to Network off

- **O.** `osaurus status` and `osaurus list` work without opening a second Osaurus; `osaurus doctor` reports one instance.
- **P.** Settings > Server > Settings > Connection > **Require an access key for local apps** on (the Intel name; this list first said upstream's "Require Access Key for Local Admin Routes"): `osaurus agent list` shows the Allow prompt. Don't Allow: command fails, a retry soon after says to wait. Retry, Allow: works. Settings > Server > Overview shows "Allowed <date>"; Revoke makes the next command ask again.
- **Q.** Leave the prompt unanswered (or Ctrl-C): the alert closes by itself.
- **R.** `osaurus agent run default -p "hi"` streams a reply.
- **S.** `osaurus mcp install --client cursor --print` prints config and writes nothing.
- **T.** Expose to Network still off afterwards.
- **U.** Quit the app: `osaurus status` says not running; `osaurus serve` starts it.
- **V.** App-target change (`osaurusApp.swift`, single-instance guard): `open -n /Applications/osaurus.app` while it runs focuses the first copy and the second exits. This build is the first to compile it.

## Keyboard shortcuts, Chat menu (#3597)

Moved: Toggle Sidebar ⌘B -> ⌃⌘S (⌘B still works in chat windows); Next Agent ⇧⌘. -> ⌥⌘↓ (Previous Agent ⌥⌘↑ new); Voice Detection ⇧⌘V -> ⌃⌘V (now in the Chat menu; ⇧⌘V is Paste and Match Style).

- **W.** ⌘N, ⇧⌘N, ⌘T, ⇧⌘T in a chat window, and ⌘N on a project page. With the Chat setting off, ⌘N is New Window and File shows no New Chat.
- **X.** ⌃⇥ / ⌃⇧⇥, ⇧⌘] / ⇧⌘[, ⌘1–⌘9 (⌘9 = last tab).
- **Y.** ⌘F, ⌘G, ⇧⌘G; ⌘L focuses the message field; ⌘. stops a streaming reply; ⌥⌘F opens History with search focused; ⌃⌘I toggles the inspector.
- **Z.** ⌃⌘S and ⌘B; ⌥⌘↓ / ⌥⌘↑ cycle agents; ⌃⌘V; menu items grey out sensibly.
- **AA.** Help > Keyboard Shortcuts (⌘/) and `/help` open the window: search works, not blank, theme right.
- **AB.** The Chat menu sits between View and Window; your Global Hotkey (if set) still works and clashes with nothing.

## Claude Code uses Osaurus tools (#3478) (needs the real Claude Code CLI, signed in)

- **AC.** Fresh Claude Code agent: Agents > Configure > Claude Code Options shows Use Osaurus Tools OFF, config switch disabled. Ask "what Osaurus tools do you have?": none, and it names the setting.
- **AD.** Turn it on (server running; one plugin tool Auto, another Ask): Claude calls the Auto tool; the Ask tool returns "needs approval in the Osaurus app ... Set it to Auto". No shell / file-write / Computer Use tool appears.
- **AE.** Default agent on Claude Code: Settings > Orchestrator shows Claude Code Options; switches behave; a config change still asks in the app.
- **AF.** Stop during a slow Osaurus tool call: call ends, no late result.
- **AG.** Model picker: Claude Code hidden if `claude` isn't installed; signed out shows "Not signed in", picking opens sign-in, runtime applies after Done. `claude auth status` appears in Activity Monitor at most every 30 s while opening the picker.
- **AH.** Settings search "Use Osaurus Tools" lands on the toggle (Agents and Orchestrator).
- **AI.** An existing Claude Code agent that had "Allow Osaurus read tools" on now shows Use Osaurus Tools OFF (by design): turn it on again if wanted.
- **AJ.** Terminal, with a Claude Code chat running: `ps aux | grep "osaurus mcp"` shows `--tools a,b,c` (names only, no `osh_` token).

## Rosy results so far (2026-12-03)

- `ROSY_BUILD_83_SHORT_LIST.md` A-M: all pass, with three display findings, fixed on `intel-fork` after 84 (they ship in the next build, not in 84):
  - **G:** Settings > Conversation > Advanced rows overlapped on Ventura (titles and descriptions over the hairlines). Fix: `SettingsRow` holds its own height (`fixedSize(vertical:)` in `SettingsKit.swift`). Retest: open Advanced, every row evenly spaced, nothing touches a line; also glance at Privacy rows (same row code).
  - **H:** the plan review showed `generation_settings: (unset) -> AgentGenerationSettings(topP: nil, ...` cut at 80 characters, so the changed key never showed. Fix (Intel deviation, upstream prints the struct too): one line per key, e.g. `generation_settings.context_length_cap: (unset) -> 4096`; keys the document drops show `(cleared)`. Retest: repeat H, the review names the cap.
  - **J:** the locked-model Send toast ran past its three lines. Fix: upstream's shorter copy ("This agent is locked to this model, which isn't available. Repair it or change it in the agent's settings."); the chat notice still names the model. Retest: repeat J, the whole message shows.

## Rosy results, this list (2026-12-04)

- A-O, R-V, X-AD, AF-AJ: pass.
- **P / Q:** no key was asked. Cause found: this list named upstream's switch ("Require Access Key for Local Admin Routes"); on Intel it is **Require an access key for local apps** (Server > Settings > Connection), so the switch the test needs was most likely never on. The gate is right (`localKeyPolicyOn_keylessLoopbackGets401OnProtectedRoutesOnly` covers `/agents`, `/mcp/*`, `/sessions`, `/admin/*`). The upstream name was also in the Allow alert text, `osaurus mcp --help`, `osaurus import --help` and the Server guide; all now say the Intel name (alert translations kept, marked needs_review). Retest P and Q with the right switch on (works on build 84: only text changed).
- **W:** shortcuts pass. Open finding: Mission Control (three-finger swipe), pick another Osaurus window: focus bounces to a different app at once. Not yet known whether this is Osaurus or macOS; asked Renée whether build 75 (1.0.62) and other apps do the same. No Osaurus code changes the activation policy except Hide Dock Icon (`AppDelegate`).
- **AE:** no Claude Code Options on Settings > Orchestrator. As upstream, the section shows only while the Orchestrator itself runs on Claude Code (`OrchestratorSettingsView.runsOnClaudeCode`); then Generation also reads "The Orchestrator runs on Claude Code (...)". Asked Renée whether that line showed; if it did, the section is missing and needs a look. To set it: in an Orchestrator chat, pick Claude Code in the model picker, then reopen Settings > Orchestrator.
- **2026-12-04, later:** AE passes once the Orchestrator runs on Claude Code (it was not yet). AH, AJ pass. **W window bounce:** other apps do not do it, so it is Osaurus-side; low priority (Renée: "just a bit annoying"), not a release blocker, cause not yet looked for. Renée asked why the Orchestrator's Generation > Model picker has no Claude Code: upstream has no Model field there at all (Intel addition) and offers the runtime only in the chat picker and the agent editor; adding Claude Code to that field is an open offer.
- **Added 2026-12-04 (next build):** Settings > Orchestrator gets a **Runtime** section (Runs on: Osaurus (built-in) or a registered runtime, Manage Runtimes link), like the agent editor's; Intel addition, upstream sets the Orchestrator's runtime only from the chat picker. Retest: pick Claude Code there, Claude Code Options and the "runs on Claude Code" line appear at once, an Orchestrator chat runs on Claude Code; pick Osaurus (built-in), both go and chats use the model again. Settings search "Runs on" lands on it. The Generation > Model field still lists provider models only (by design: the runtime is chosen in Runtime).
- **Window bounce fix attempt (2026-12-04, next build):** best-evidence cause, not reproduced on the build Mac: Intel's `ChatWindowManager.bringToFront` (from `a376c3bc5`, hotkey summon over full-screen apps) inserted `.moveToActiveSpace` on every chat window it fronted and never removed it; upstream never sets it. It is now removed on the next run loop turn after the summon. Retest: two chat windows, three-finger swipe down, pick the other one: it stays in front. Also: global hotkey from a full-screen Safari still brings the chat over it. If the bounce remains, the next suspect is the toast/overlay panels; capture which app gets focus.
