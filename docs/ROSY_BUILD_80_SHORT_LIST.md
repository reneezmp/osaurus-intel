# Rosy build 80 short list (cut 2026-12-02)

Archive: `Osaurus-Intel-RC-1.0.62-80-2026-12-02.zip` (Desktop of the build Mac), SHA-256 `702236784ffb94bf0ab1b5276fd86996e66e85bb46dd33d2e00ca60f420f1f5c`, from `ac1d4c174`. Contains everything in build 79 plus these sections. Test build 80 only; 79 can be skipped.

Build 79's list (`ROSY_BUILD_79_SHORT_LIST.md`) still applies in full; this adds two sections. Back up first: `cp -Rp ~/.osaurus ~/osaurus-backup-before-80`.

## Automatic chat compaction (`W-chat-auto-compaction`)

Cheap trigger: Settings, Conversation, Advanced, Context Length at its minimum (2048), a cheap compaction model, and a task that reads a few files with a Folder attached.

- **A. Setting and search:** search "compact automatically"; it opens Advanced and the toggle is off. Turn it on, quit, reopen: still on.
- **B. Off means off:** toggle off, small Context Length, run the multi-file task. No compaction toast, no marker; the model may be told to wrap up.
- **C. On triggers:** toggle on, same task in a new chat. Expect a "compacted" toast naming the model, the marker in the chat, and the run finishing. A follow-up message works and remembers earlier results.
- **D. Failure:** with an invalid compaction model, a "failed, continuing without compacting" toast, the run still finishes, only one attempt. Stop during the summary: nothing is stored, the composer goes idle.
- **E. Edit above the marker:** the marker disappears and the chat still works.

## Task queue leftovers (Tasks tab)

- **F. Max Concurrent Tasks:** Tasks tab, Limits: stepper stops at 1 and 50; Settings, Advanced shows the same number; search "concurrent" finds both. With the limit at 1 start two runs: the second waits "All slots are busy"; raise to 2 and it starts. Relaunch keeps the number.
- **G. Paused banner:** Pause Queue shows an orange "Queue is paused" banner with Resume. Quit and relaunch: still paused; a new run waits. Resume in the banner starts it.
- **H. Stale (negative check):** a run going over 2 minutes, and one waiting on approval for 5 minutes, never get a Stale badge. If one ever appears, note what the run was doing, then Mark as Failed: it moves to Finished and nothing else changes.
- **I. Relaunch closes open tasks:** Cmd-Q with a running and a waiting task; on reopen they are Interrupted/Stopped, no Stale badge, nothing re-runs.
