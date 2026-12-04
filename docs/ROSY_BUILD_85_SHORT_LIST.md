# Rosy build 85 short list (cut 2026-12-04)

**Superseded by build 86** (`ROSY_BUILD_86_SHORT_LIST.md`).

Archive: `Osaurus-Intel-RC-1.0.62-85-2026-12-04.zip` (Desktop of the build Mac), SHA-256 `3ea3a21b70ae0101441764010d5ef6a1bcf3cea3a808929ddf54255e11b2ae87`, from `9c2b463f9`. All build checks passed (x86_64, minos 13.0, Sparkle key match, codesign before/after unzip, CLI 1.0.62 (85), `mcp --tools` hits 5).

Build 85 = build 84 (lists 79, 80, 81, 83 and 84 all passed on Rosy, except the items below) plus the fixes from those rounds. Test only these. Back up first: `cp -Rp ~/.osaurus ~/osaurus-backup-before-85`.

- **A. Advanced rows (83 G).** Settings > Conversation > Advanced: every row evenly spaced, no title or description over a hairline. Glance at Settings > Privacy too (same row code).
- **B. Plan review (83 H).** Ask the Orchestrator to give a custom agent `context_length_cap: 4096`: the review shows `generation_settings.context_length_cap: (unset) -> 4096`, whole line visible.
- **C. Locked-model toast (83 J).** Locked agent, provider disconnected, Send: the toast shows the whole message ("This agent is locked to this model, which isn't available. Repair it or change it in the agent's settings.").
- **D. CLI key prompt (84 P).** Settings > Server > Settings > Connection > **Require an access key for local apps** on. `osaurus agent list`: Allow alert (its text names that switch). Don't Allow: command fails, retry soon after says to wait. Retry, Allow: works. Server > Overview shows "Allowed <date>"; Revoke makes the next command ask again.
- **E. Unanswered prompt (84 Q).** Leave the alert unanswered (or Ctrl-C the command): the alert closes by itself. Turn the switch off afterwards.
- **F. Orchestrator Runtime.** Settings > Orchestrator > Runtime > Runs on: pick Claude Code: Claude Code Options and the "runs on Claude Code" line appear at once; an Orchestrator chat runs on Claude Code. Pick Osaurus (built-in): both go, chats use the model again. Manage Runtimes opens the runtimes list. Settings search "Runs on" lands on it.
- **G. Window bounce (84 W).** Two chat windows, three-finger swipe down, pick the other one: it stays in front, no jump to another app. If it still bounces, note which app takes focus.
- **H. Hotkey still summons.** From a full-screen Safari, the global hotkey brings the chat over it; afterwards G still behaves.

## Rosy results (2026-12-04)

- B-H pass (D, E = old P, Q; G bounce fixed; F Runtime picker works).
- **A fails:** Advanced rows still overlap. Measured from the screenshot: both switch rows are about 45 pt tall whatever their text (2 lines vs 5), while the Compaction Model subsection, the prompt and the sliders size correctly. So the switch rows were laid out at `rowMinHeight` (20) plus the 12 pt insets: the min-height frame in `SettingsRowChrome` accepted a tiny proposed height. Build 85's `fixedSize` sat inside that frame and could not help. Fix (next build): `fixedSize(horizontal: false, vertical: true)` outside the frame, in `SettingsRowChrome`'s in-group branch (none of its users holds a scroll view). Not reproducible on the build Mac (macOS 27); needs Rosy.
