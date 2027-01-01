# Automations on Intel (`W-automations`, 1.0.68)

One list of "when this happens, do that" rules replaces Schedules and Watchers. Upstream's
design is `docs/AUTOMATIONS.md` on `upstream/main`; this file says what Intel takes and changes.
Started 2026-12-30 on branch `automations`.

## Scope

| | In | Out (and why) |
|---|---|---|
| When | schedule, folder, RSS/Atom/JSON feed, Mac app, app event, failed automation | webhook (needs the server reachable), event stream, email and channel message (no Channels on Intel) |
| Do | run an agent, ask a model (one answer, no tools) | run a workflow (no Workflows on Intel) |
| Only when | keywords, file patterns, payload conditions | senders |
| Queue | one at a time or overlapping, how many wait, missed times, duplicates | named task queues, `ResourceArbiter`; Intel's own background slots still apply |

Files keep upstream's format and place (`~/.osaurus/events/<id>.json`). A file whose kind or
action Intel lacks is skipped and **never deleted or rewritten**. Self-scheduling
(`NextRunScheduler`) stays as it is.

## Design decisions

1. `EventManager` is an `ObservableObject` (macOS 13), otherwise upstream's API.
2. A fire runs through Intel's `AutomationRunner` and `BackgroundTaskManager`, so provider wait, the
   one retry, `TurnWatch`, slots and the Tasks page keep working. Lanes (one at a time, waiting
   fires) are a small queue inside the engine, not upstream's `TaskScheduler`.
3. `ScheduleManager` and `WatcherManager` stay as **thin views over `EventManager`** with the same
   public API. Settings as text, `osaurus_inspect`, plugin import, lessons and the agent page keep
   working and there is one engine, so nothing can run twice.
4. The run ledger (`EventRunDatabase`) is encrypted like Intel's other databases.
5. Agents: `Agent.canRunAutomations` still decides; no agent means "Needs an agent" and never runs.

## Migration (the part that must not go wrong)

- First launch copies `schedules/*.json` and `watchers/*.json` into `events/` with the **same ids**,
  so chats keep their grouping. The old files are read only: never moved, renamed or changed.
- `events/migration.json` is written last. A crash before it repeats the copy; an automation that
  already exists is never overwritten.
- An unreadable old file is skipped, noted in the marker, and left alone.
- Anchors (`lastTriggeredAt`, `lastRunAt`) come along, so a finished one-time schedule does not run
  again and a slot already used does not repeat.
- Going back to 1.0.67 works: it reads its old files (changes made in 1.0.68 are not in them).
  Chats started by a feed, Mac app, app event or failed run carry the new source `automation`, which
  1.0.67 doesn't know: it leaves those chats out of the sidebar (the files stay). From 1.0.68 on an
  unknown source reads as an ordinary chat.

## Work items

1. **Foundation** (lead): models, matcher, adapter protocol, feed parser, polling runtime, skeleton.
2. **Engine**: `EventManager`, ledger, schedule and folder sources, migration, the two thin views.
3. **Sources**: feed, Mac app, app event, failed run, and the ask-a-model worker.
4. **Screens**: Automations page (list, details, editor, history, ready-made ideas).
5. **Wiring**: sidebar, agent page, history filters, inspect, in-app guide, translations.

## Where Intel differs from upstream on purpose

- **Outside text is quoted.** A value from a feed used in the instructions (`{{feed.item.title}}`) goes in as one short
  quoted line; the feed item itself follows inside an "Untrusted external content" block. Upstream puts the bare text in.
- **Feeds are read over https.** App Transport Security blocks plain `http` for domain names and the app has no
  exception (nor does upstream's), so `http://` addresses are upgraded, redirects too. Local names and IP addresses stay.
- **Feed limits:** 5 MB, 90 s, no XML entity declarations, 5,000 items. A changed address starts from a new baseline,
  and is checked at once (after build 113; before, it waited for the next check).
- **Long polling intervals work.** Upstream's sleeper cuts every wait at one hour, so a daily feed was checked hourly.
- **Folder baseline at launch:** changes made while the app was closed run nothing, as Intel's watchers always did.
- **Mac app:** Osaurus itself never fires.

## Changes a user of 1.0.67 may notice

- Deleting an automation, or turning a folder one off, also stops the agent turn that is running.
- A newly enabled folder names the changed files on its first run instead of handing over the whole folder.
- A schedule that comes due while it is still running uses that slot up and the history says "busy".
- History keeps 500 runs or 30 days per automation, in the encrypted `events/` ledger (listed for key rotation and
  recovery as "automation runs"). The plain backup includes `events/`.

## Traps found while building

- `XMLParser` doesn't report *external* entity declarations; the test proves an external file is never read.
- The ledger waits for the storage migration and the key when it opens. Never open it on `EventManager.ioQueue`: the
  main thread reads the automation files through that queue and would hang with it.
- A folder that exists but can't be listed must not count as empty in the migration, or the marker hides the old files.
- Tests of one-time schedules: success turns the schedule off.
- `merge-upstream-keys.py` takes path fragments: `Event/` also matches `Tests/Event/` and adds sample words. Name the
  source folders in full.

- The menu bar lives in `App/osaurus/osaurusApp.swift`, outside the package: `swift build` and the gate don't compile it.
  After removing or renaming anything public, build the app too (`xcodebuild`, end of `scripts/test/run_dev_app.sh`).

## Checking in the app

`scripts/test/automation_seed.py make <folder>` writes a throwaway setup (old schedules and watchers, all six kinds, one
file from a newer Osaurus); `... feed <folder>` serves its feed. With `mock_provider.py` running:
`DEV_SEED=<folder> zsh scripts/test/run_dev_app.sh`. No key or credits needed, and it works with the screen locked.
To test a restart, copy the data root before quitting (the script deletes it) and use the copy as the next `DEV_SEED`.
With the Keychain off the storage key changes at every start, so **every** encrypted file (run history, Tasks, scheduler)
fails with "file is not a database" after such a restart. That is the test setup, not a bug.

Checked on the M4, 2026-12-31:

| Check | Result |
|---|---|
| Three old schedules, one old watcher, one broken file | converted; broken file skipped and noted; old files byte for byte the same |
| Finished one-time schedule, schedule with a deleted agent | did not run |
| Schedule, folder, feed, Mac app (open and quit), Osaurus starts | each ran once, right text, feed text quoted and marked as outside content |
| Failed automation | "When one fails" ran once |
| Closed across a scheduled time | ran once after the restart; nothing converted again |
| File from a newer Osaurus | skipped and unchanged |
| Run history on disk | encrypted; when it can't be opened, automations still run |

Looked at on the M4 with the screen unlocked, 2026-12-31 (dark and light; wide, half width, full screen; sidebar wide and
small): list, details, all six editor forms, model list, agent page. "Ask a Model" answered with a real model
(deepseek-flash), and with the Privacy Filter on the model received `[EMAIL_1]` instead of the address. Found and fixed:

- **The details page crashed** (stack overflow) for feeds, Mac apps, app events and failure handlers. `EventManager.status(of:)`
  asks the adapter, and the adapters' `host.status` asked `status(of:)` back. Adapters now read `publishedStatus(of:)`.
  The adapter tests use a stand-in host, so they can't see this kind of loop: test new adapters through `connectForApp()` too
  (`everyKindAnswersWithItsStatusThroughTheRealSources`).
- A finished one-time schedule said "On"; it says "Completed".
- `ManagerHeaderWithActions` shrank its title to a few letters in a narrow window; the buttons now go below it. The small
  Settings sidebar is 80 points wide, because at 64 its edge ran through the window's sidebar button (since 1.0.66).
- "Manage Automations…" stayed on an open details page. The failure form's example condition named a value that doesn't exist.

- The small lists (agent, how often, date, month) had the form's own colour; they use the window colour now.

Not checked by a click: choosing a row in the model or agent list (background control clicks what is behind the pop-over).
Still open, on Rosy: `ROSY_AUTOMATIONS_TEST_LIST.md`.

## Status

- 2026-12-31: engine, sources, page, menu, guide and translations are on `automations`. Full suite: 8,614 tests, one
  outdated wording test (fixed). Not released.
