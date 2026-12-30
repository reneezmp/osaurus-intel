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
