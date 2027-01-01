# Rosy: build 112 (1.0.68) results

Personal names are left out of this copy: the repository is public.

Rosy: 2017 MacBook 12", macOS Sonoma 14.8.9 (OCLP), 2026-12-31, on battery (about 77%). Installed before: **1.0.67 (109)**, so 109 is the comparison. Model for real replies: deepseek-flash, QA Test agent. Zip SHA-256 matched the plan (1c8486b5…8a48).
Theme: after the install the app was Light; Renée says she had changed it herself (it was Dark at the 109 baseline), so Light was left as is. All screenshots-based checks below are therefore in **light** only.

## 0. Before installing
- PASS: installed version written down: 1.0.67 (109).
- PASS: section 2 measured on 109 first (below).
- PASS: 109 kept in `~/rosy-qa-test/osaurus-109.app.bak`. `schedules` and `watchers` copied to `~/rosy-qa-test/osaurus-state-2026-12-31/` before installing.

## 1. Install over 1.0.67
- PASS: installed (x86_64). About: "Version 1.0.68 · upstream 0.25.34 (112)". Chats (134 at the time), agents, QA Test agent, providers and the quick chats are there. Memory and keys pages open and show their entries (not read out). The Keychain-style macOS pop-up appeared on the first launch (Renée answered it; I did not see what it asked, so I can't say whether it was new). No pop-up on the later restart.
- PASS: icon is green: the app icon file (`AppIcon.icns`, 109's was blue) and the About window. **Not looked at:** Dock, Finder and the menu bar panel (Dock/Finder need extra access; I did not open the panel).
- **Automations 1 Moving over: PASS.** Settings > Automations lists the one old schedule (Off) and the one old watcher (Off) once each, off as before. The old `schedules` and `watchers` files have the same SHA-256 as the copy (checked right after the first launch and later). Nothing ran that wasn't due. No schedule says "Needs an agent" (none of the old ones lacked an agent).
- **Automations 2 History after a restart: PASS.** Made "QA prompt" (Osaurus starts, Ask a Model, deepseek-flash, "Reply with one word"); Run Now: Succeeded in 2 s. After quit and reopen the details page shows the first run (16:59) plus a new run (17:10, from "Osaurus starts"), both Succeeded; "Open Chat" on the oldest run opened that chat ("Hello").
- **Automations 3 Feed while closed: NOT RUN** (needs a feed that gets new items and an hour closed).

## 2. Speed on the Core m3 (112 vs 109, same model, same request: "Write a list of 60 sections, numbered heading and one short sentence", new chat each)
- Long reply, Osaurus CPU time from send to the end: **112: 7.7 s; 109: 12.0 s** (about 36% less). The reply was complete in under 25 s on both (I could not tell stutter from screenshots; nothing odd seen). One run each; the text differed (the model wrote different lists).
- Idle 2 minutes with the chat open: **112: 0.18 s of CPU; 109: 0.33 s.** Memory about 418 MB (109: 475 MB).
- Scroll a long finished chat, find: scrolling up 30 ticks was smooth enough and lands where expected on both. **Find "Lamp Switch": 112 jumps to section 59 and highlights it; 109 showed the match count but stayed at the top.** Home and End did nothing because the message box had the keyboard focus (same on 109), so not judged.
- **Automations 4 (ten automations, 50-run page, editor scroll): NOT RUN** (only 3 automations exist; no page with 50 runs). The editor opened and scrolled fine.
- Opening Settings, Server, Themes, Projects: **PASS**, no pause noticed (Themes showed "Loading themes…" for about a second).

## 3. Reduce Motion (on)
- PASS as far as screenshots can tell: expanding a group ("Worked for 16s"), a command step and a changed file shows the open state in the first frame after the click, no flash or jump seen. Screenshots can't show a flash that lasts under 0.3 s. No thinking step appeared (deepseek-flash did not show one), so that one was **not tested**.

## 4. The 12-inch screen
- Traffic lights show, are coloured and clear of the items beside them: PASS in chat and Settings, Automations, Server, Projects, normal and sidebar hidden, **light only**. In Settings with the sidebar hidden the icon strip stays at the left edge and nothing overlaps.
- **Narrow window, full screen, dark theme: NOT RUN.** I can't resize the window with my tools, did not risk full screen, and left Renée's theme as Light.
- Theme editor (Create Theme): Cancel and Save are on screen. New Automation: "Add Automation" and Cancel are on screen. New Project dialog: Create and the close button are on screen. PASS. The existing project's editor was not opened.
- Narrowest window, icon strip beside the sidebar on every Settings page: NOT RUN (needs narrow window).

## Other notes
- Sidebar toggling (button or ctrl-cmd-S) is slow to draw: a screenshot right after the click can show the old state, so a second press undid the first once. Looks like animation lag, not a bug.
- Crash reports: no Osaurus entry in `~/Library/Logs/DiagnosticReports`. The /tmp Osaurus debug logs don't exist.
- The clicks were refused a few times with "Could not verify which document this window is editing" and worked on retry, as before.

## Cleaned up
Deleted: the "QA prompt" automation (and its run history), my test chats (3 test chats and the 2 "QA prompt" run chats; chats back to 132), `qa112.txt`. The old schedule and watcher untouched and still Off. Theme not changed by me. Left running: build 112; backups: 109 and 108/106 in `~/rosy-qa-test`.

---

## Second round (tests I had not run), 2026-12-31 evening

| Test | Result |
|---|---|
| Automations speed, ten automations ON, nothing running | PASS. Osaurus used 0.04 s of CPU in 120 s (earlier 112 idle with 3 automations: 0.18 s; 109: 0.33 s). RSS about 392 MB. |
| Automations page, details page, editor | PASS. Details page of one automation with about 50 runs (made with Run Now; one "Skipped: still busy" entry appeared, as designed) opened and scrolled to the bottom and back with no stall. Editor opened and Cancel worked. |
| Dark theme | PASS. Applied Dark; the window controls are clear in chat, Settings (Themes) and Automations. Light restored afterwards (Themes shows Light active). |
| Narrow window | PARTIAL. Used Window > Tile Window to Left (about half the screen). The Settings icon strip showed on its own, and with the sidebar toggled both sit side by side with no overlap; traffic lights clear. macOS then showed its "choose a window for the right half" screen, which only you could dismiss (you did). I did not walk through every Settings page at the narrowest width. |
| Full screen | NOT RUN. View menu has no Enter Full Screen item, the green button only zooms/tiles in this build, and fn F / cmd+ctrl+F need systemKeyCombos. |
| Reduce Motion thinking step | NOT RUN (deepseek-flash shows no thinking step). |
| Dock/Finder/menu bar panel icon green | NOT RUN (needs a Finder grant; menu bar panel not opened). |
| Existing project's editor buttons | NOT RUN. |
| Feed across a restart | Excluded by you. |

### Cleanup
- Deleted all ten "QA auto 1" automations (dialog checked each time). Only the two old automations remain, both Off.
- Deleted the 39 chats those runs created. Chats count is 132 again, but the last deletion of the batch hit one extra, unrelated chat (details in the private report).
- Theme back to Light. Window back to normal size. No samplers running.

### Osaurus closed for your 1-hour test
Osaurus was quit from its menu at **18:32 (Rosy local time, 2026-12-31, UTC-3)**. It is not running. Reopen it no earlier than **19:32**.

## Follow-up on the M4
- Full screen: a real gap, checked by Rosy in a normal window too. Fixed after 112, see `INTERFACE_REVAMP_INTEL.md`.
- The deleted chat: Renée says nothing important was lost. Intel keeps chats as one file each in `~/.osaurus/sessions`
  (not a database), so a lost chat can be put back from any older copy of that folder while Osaurus is closed.
- Build 113 has the fix; what 112 left open is in `ROSY_BUILD_113_SHORT_LIST.md`.

## Feed while closed (finished 2027-01-01)
- PASS for catching up: with a busy public feed, the first check ran nothing. After a reopen it ran exactly 15 items (the
  limit set), and after hours asleep exactly 15 more; all succeeded, no repeats.
- Rosy couldn't show that items seen before the quit are skipped, because the feed was too busy.
  `firstCheckIsABaselineThenNewItemsRunOldestFirst` covers that.
- Found: a corrected address waited for the next scheduled check. Fixed after 113.
- The first public feed answered 502 and timed out. For a next time, test the feed's address before using it.
