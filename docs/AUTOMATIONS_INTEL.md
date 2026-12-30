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
- **Feed limits:** 5 MB, 90 s, no XML entity declarations, 5,000 items. A changed address starts from a new baseline.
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

## Status

- 2026-12-30: foundation, engine, all six sources and "Ask a model" joined on `automations`. Not yet run in the real app.

