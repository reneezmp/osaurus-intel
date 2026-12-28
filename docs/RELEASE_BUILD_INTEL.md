# Release (optimized) builds on Intel

**State (2026-12-27):** every public Intel version up to 1.0.66 is a *Debug* build
(`cut_intel_release.sh` passes `CONFIG=Debug`, `build_rosy.sh` defaults to it), so the
Swift code ships with `-Onone`. Branch `release-optimized` prepares the switch to
`CONFIG=Release`. The defaults stay Debug until a Release build has passed on Rosy.

**Test build 1.0.67 (108), first Release build, cut 2026-12-28 from `992bf139d`; not a
release, not yet tested on Rosy.** `Osaurus-Intel-RC-1.0.67-108-2026-12-28.zip`, 84,878,611
bytes, SHA-256 `20a63a4ead77fd324220bb0d2c3319b657a336a12bf0315c40da90433cffcd6f`. x86_64, macOS 13.0, codesign OK.
The next build number must be above 108.

## What a Release build changes

- Swift is optimized (whole module). A clean app build takes about 11 minutes on the
  M4 and up to ~5 GB of memory; don't run the test suite beside it.
- The app goes from 458 MB to 289 MB unpacked. There is no `osaurus.debug.dylib`: all code is in
  `Contents/MacOS/osaurus`.
- The product is in `build/rosy-deploy/Build/Products/Release/`, not `Debug/`.
  `cut_intel_release.sh` has the Debug path written out; change both together.
- `#if DEBUG` code goes away. Reviewed 2026-12-27; besides previews and test hooks:
  - **Plugins:** `verifyInstalledDylib` runs before a plugin loads: receipt, SHA-256,
    a valid code signature (ad hoc is enough) and the `.user_consent` marker. Plugins
    moved from the old flat layout have the marker. Plugins installed or updated from
    the registry don't, so **each asks for approval once** (Plugins page, Approve), as
    upstream. Intel's `grantConsent` was an empty stub until this change: in a Release
    build Approve would have done nothing.
  - `ai.osaurus.router.baseURL` is ignored: the Router address can't be redirected.
  - `ChatPerfTrace`, `TTFTTrace` and `MainThreadWatchdog` stop.
    `OSAURUS_TTFT_TRACE=1` covers the callers of `TTFTTrace.makeIfEnabled`, not the
    chat window, which creates its trace under `#if DEBUG`.
  - `OSAURUS_LESSONS_DIR` and `USE_MOCK_MODELS` are ignored.
  - `assert` and `assertionFailure` no longer stop the app.
- The unit tests always run as DEBUG. Code under `#if !DEBUG` needs its own testable
  function, like `verifyInstalledDylib`.

- A plugin waiting for approval shows "Approval Required" with an **Approve** button on
  its card, its page and the agent's plugin tab (`PluginApprovalRow`), not a red "Error".

- Checked in the Release test copy (2026-12-28): an unapproved plugin is held back with the
  new card, and loads once its approval marker exists. The button itself was not pressed
  there: the whole card was one `Button`, so assistive apps and background clicks could not
  reach the controls inside. Plugin and agent cards now use `opensCard` / `cardTitleButton`
  (after build 108). **Rule:** don't put buttons or menus inside a `Button`'s label.

## Measurements (M4 under Rosetta, 2026-12-28, one run each, CPU seconds)

| | Debug (as 1.0.66) | Release |
|---|---|---|
| Practice reply `BIG REPLY`, ~21 s of streaming | ~13 | ~10 |
| Settings, Themes, Permissions, Cloud Models, Conversation, back | ~3.2 | ~2.5 |
| Idle after the reply, per second | ~0.1 | ~0.1, and 0.00 with the timer fix below |
| Start + 30 s | 10.3, 205 MB | 8.1, 161 MB |

Much of the work is in Apple's frameworks, which are optimized in both builds. Rosy's own
numbers decide.

## Chat timers that never stopped (all versions up to 1.0.66)

The idle row in the table is a leak, not normal use: before the first reply it was about 0.
A repeating `Timer` belongs to the run loop. `[weak self]` lets the view go, but the timer
keeps firing. `NativeMarkdownView` had no `deinit` and did not stop when its row was
recycled or thrown away mid-reply, so its 20-per-second timer could run until quit, and
more replies could add more. Fix: upstream 1.0's `resetForReuse` (15d4089fe) from
`prepareForReuse`, plus Intel's own stop when the view leaves the window and `invalidate`
in `deinit` (also `TrailingTextFader`, `NativeCodeBlockView`, `TerminalDisplayView`).
Tests: `ChatRowTimerTests`. **Rule:** a view that owns a repeating timer invalidates it
in `deinit` and when its window goes away.

## Incident: prompts written to /tmp (all versions up to 1.0.66)

`ChatView` has upstream's "FULL PROMPT DUMP" under `#if DEBUG`. Because Intel ships Debug
builds, every public version from June 2026 on appended each chat's full prompt (the
conversation, the system prompt with any memory, and tool descriptions) to
`/tmp/osaurus_debug.log`, mode 0644: readable by other accounts and programs on the
same Mac. Nothing was sent anywhere. Upstream's `debugLog` also writes in Release
builds, including the text of cleaned-up dictation. API keys are not written by the
dump itself, but anything typed in a chat is.

Fix: `debugLog` does nothing unless the app is launched with `OSAURUS_DEBUG_LOG=1`; the
file is then created 0600 and links are refused. At launch the app deletes the three
old logs (`osaurus_debug.log`, `osaurus_chat_perf.log`, `osaurus_ttft_trace.log`) when
they are regular files of the same account. Test copies (`OSAURUS_TEST_ROOT`) don't.

**Rule:** when picking upstream code, `#if DEBUG` means "on our users' Macs" for as long
as Intel ships Debug builds.

## Checks

- `CONFIG=Release VERSION=… BUILD_NUMBER=… scripts/build/build_rosy.sh`
- Test copy: the build command in `scripts/test/run_dev_app.sh` with
  `-configuration Release`, then `run_dev_app.sh build/intel-dev/Build/Products/Release/osaurus.app`.

## Build 108 on Rosy (2026-12-28)

Release 108 against Debug 106 on the same Mac (Core m3, Sonoma 14.8.9, plugged in). 106 stood
in for 107 because it was already installed; both are Debug builds with the 1.x interface.

| Measure | 106 (Debug) | 108 (Release) |
|---|---|---|
| CPU in the first 30 s after launch | 34.2 s, 40.8 s | 26.5 s, 30.3 s |
| BIG REPLY, CPU | 25.8 to 26.3 s | 21.3 to 21.4 s |
| BIG REPLY, time | 28 to 29 s | 25 s |
| Settings round, CPU (one run) | about 26 s | about 17 s |
| Idle 30 s after three long replies, CPU | 6.85 s | 0.18 s (the timer fix) |
| Memory after the replies | 481 MB | 417 MB |
| Usable window after launch (screenshots, ±2 s) | about 4 and 5 s | about 6 and 8 to 9 s |

- The window times in the table are screenshot timings and overstate it. Rechecked on 108 with a
  script polling the window list every 0.05 s from `open -a`: 3.31, 3.31 and 3.21 s. 106 was
  not re-timed that way, so the two can't be compared.
- Debug logs in `/tmp` were gone after the first launch and stayed gone.
- **Stop left the shell command running** (`sleep 45` finished by itself). Fixed after 108:
  `shell_run` ends the command when the chat run is cancelled (upstream 1.0, `15d4089fe`), and
  Intel also ends the processes the command started (`ShellRunStopTests`).
- Browse showed 0 plugins on the first visit: the catalog had not finished loading. Later it
  showed 5, as on the M4 (the sixth, web search, is hidden because it is built in).
- Not tested: agent handoff, schedule run, web search, MCP, knowledge and memory, PDF and
  image attachments, read aloud, microphone, all window-button states.

## Checks of the changes after 108, on the M4 (2026-12-28, Release test copy)

- Help and Osaurus menus: contents as planned, no duplicate Documentation.
- Wrapped ×: chip and snow gone; Help still lists Wrapped.
- Agent and plugin cards: title, "…" and Approve are separate elements; a click elsewhere
  still opens the card. **Approve pressed:** the plugin went to Loaded.
- Traffic lights right with the sidebar open, closed, and in a half-width window; full screen
  not repeated.
- Not visible here: the AppKit menu icons (macOS 13 to 15 only). Check them on Rosy.
- To see the Wrapped chip in a test copy, the seed's chats need at least one user turn.

**Build 109** (1.0.67, Release, from `669dfa474`): SHA-256 `a0e529920d24d6b149150009b6acbbca051db40b221be12275e6067f44e93ce1`. Test plan sent to Rosy
2026-12-28. The next build number must be above 109.

## Build 109 on Rosy (2026-12-28)

- **Pass:** menu icons on Sonoma, Help menu, Check for Updates, Stop ends shell commands and
  their children, cards, PDF and image attachments, every Settings page, no crash reports.
  Start 3.3 s, idle CPU 0.00 s in 30 s.
- **Fixed after 109:** a schedule or watcher left on "Default" never ran, at its time or with
  Run Now, and said nothing: `BuiltInAgentGuard` refuses the built-in agent, but the editors
  offered it and started on it. The editors now require an agent the user created, cards show
  "Needs an agent", and Run Now explains why it can't run (`AutomationNeedsAgentTests`).
- **Not a bug:** no snow on Rosy, because macOS Reduce Motion is on there. The Wrapped chip was
  not shown either; it needs 30 active days in the year. The × was checked on the M4.
- **Not tested:** watcher, agent handoff, knowledge, web search, plugin Approve, narrow and
  full-screen window.

## Build 110 and M4 checks (2026-12-28)

**Build 110** (1.0.67, Release, from `3184617cd`): SHA-256
`30be288c8dbd8b7297302fee8468e24084655e9fd2ae8ee5a7c1bae7185777c2`. The next build number must
be above 110. `build_rosy.sh` now defaults to Release and `cut_intel_release.sh` builds Release.

Tested on the M4 with deepseek-flash (Release test copy), instead of on Rosy:
- **Pass:** schedule at its set time, watcher on a new file, "Needs an agent" on both cards, the
  watcher's Run Now message, knowledge search, web search, delegation to another agent.
- Delegation needs three things: the agent's Spawn switch, the target in its list, and the
  target's model in the admitted models. A scheduled run also needs that pair on Always Allow.
- **To test features with the screen locked:** seed schedules whose instructions ask the
  question (`everyNMinutes: 5`), then read the answers from the temp root's `sessions/`.
- **Pass, looked at later the same day:** schedule card opens on click with a separate "…" button,
  "Choose an agent" in the watcher form, full screen (Settings and chat) and back.
- **Not pressed:** Run Now in the schedule card's "…" menu (menus can't be opened in the
  background). The renamed `runNow` result is covered by `AutomationNeedsAgentTests`.
- **For 1.0.68:** the watcher form's primary button is disabled without an agent but still drawn
  at full strength (`WatcherPrimaryButtonStyle` ignores `isEnabled`).
- Renée chose to skip installing 110 on Rosy; 109 was tested there.

## Released: 1.0.67 (build 111), 2026-12-28

First public Release-configuration build. Same app code as build 110. Zip SHA-256
`1ed8f1a18b18a6614551866922b202d7082eb67a15b23c880a39566d1baac32b` (84,939,344 bytes). Checked after
publishing: the download matches the local zip, version 1.0.67 (111), minimum macOS 13.0, x86_64,
code signature, live appcast, and the update signature against the app's `SUPublicEDKey`. The next
build number must be above 111. `gh` needs `--repo reneezmp/osaurus-intel` here (its default is
upstream). Next: 1.0.68, Automations, not before 2026-12-30.
