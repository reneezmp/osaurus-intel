# Rosy test list: Automations (1.0.68)

**The build's own list is [`ROSY_BUILD_112_SHORT_LIST.md`](ROSY_BUILD_112_SHORT_LIST.md); it points here for Automations.**

Only what depends on Rosy: a real Keychain, real data, and a slow processor. Everything else was checked on the M4
(`AUTOMATIONS_INTEL.md`, "Checking in the app"). Design and known traps are in that file too.

**Who clicks what.** The Rosy session may press Osaurus's own Allow, Deny and "Don't ask again for this folder" buttons
in QA test folders (Renée, 2026-12-25). Leave macOS permission pop-ups, passwords, anything that spends Osaurus credits,
real mail and plugin Approve buttons to Renée. Use a cheap model that is already set up (deepseek-flash).

**Before.** Copy `~/.osaurus/schedules` and `~/.osaurus/watchers` to a dated folder outside `~/.osaurus`. Never open the
only copy of the data with an older version afterwards.

## 1. Moving over
- [ ] Open the new build. Settings › Automations lists every old schedule and watcher once, same name, same on/off state.
- [ ] The old `schedules` and `watchers` files are still there and unchanged (compare with the copy).
- [ ] Nothing ran that wasn't due. A schedule whose agent is gone says "Needs an agent".

## 2. History after a restart (needs the real Keychain)
- [ ] Make "QA prompt": Osaurus event, "Osaurus starts", Ask a Model, deepseek-flash, "Reply with one word".
- [ ] Press Run Now, wait for "Succeeded", quit, open again: the details page still shows the first run plus the new one.
- [ ] "Open Chat" on the oldest run opens that chat.

## 3. While Osaurus is closed
Schedules and folders are checked on the M4 (`M4_CHECKS_1.0.68.md`). A feed needs the real Keychain: what it has already
seen is in the encrypted history, which the M4's test copy can't open after a restart.
- [ ] A feed that gets new items often: let it check once, quit for an hour, open. The new items run; the old ones don't.

## 4. Speed
- [ ] With ten automations on and nothing running, Osaurus's processor use over 2 minutes is like 1.0.67's.
- [ ] The Automations page, a details page with 50 runs, and the editor open and scroll without stalls.

## 5. Look
- [ ] Traffic lights and the items beside them stay clear and clickable on the Automations page: normal, narrow, full
      screen, sidebar hidden, light and dark.
- [ ] The editor fits the 12-inch screen, and Save stays visible.

## After
Turn off or delete the QA automations and write the results here and in `AUTOMATIONS_INTEL.md`.
Ventura: repeat sections 1, 2 and 5 when a Ventura Mac exists (`VENTURA_TEST_LIST.md`).
