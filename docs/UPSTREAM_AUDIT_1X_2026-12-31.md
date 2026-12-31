# 1.x audit `ee02865d6..32713a07c` (2026-12-31)

Small fixes ported on branch `starters-1231` the same day. Larger items Renée picked: #3962 ([`CHAT_LOOK_PORT_3962.md`](CHAT_LOOK_PORT_3962.md)), then #3843, then #3846.

| Upstream | Verdict | Intel |
|---|---|---|
| #3967 deleted chat leaves memory's transcript | Ported | `IntelMemoryService.removeTranscripts`; called from `ChatSessionsManager.delete`, after each transcript write, and when the database opens. Vectors are in the same rows, so there is no index to clean. Chats deleted **before** this change keep their old rows. |
| #3974 delegated tasks remembered as written | Ported | `DispatchEnvelope` now also knows delegated tasks, so those chats show the task under a badge instead of the whole contract. The synced-message half needs Sync: Incompatible. |
| #3969 plugin skill registered once | Ported, and wider | Intel saved every skill of one name into one folder, so **a plugin's skill could overwrite the user's own**. `SkillStore.save` now takes upstream's `availableDirectory` (`name`, `name-2`, …). Importing a skill twice therefore gives two copies, as upstream. |
| #3971 leftover selection takes Cmd+C | Ported | |
| #3975 undo crash in a locked composer | Guard ported | Intel's composer never turns read-only, so the crash could not happen. |
| #3964 launch freeze, Lessons, Slack | Lessons part ported | Lessons polls only while its window is open. Intel's launch gate never waits on the main actor and gives up after 30 s; no Slack or workflows here. |
| #3955 minimap lists every message | Covered | Intel's block list is never windowed, so every message is already listed. |
| #3954 `sandbox:` file links | Ported | |
| #3891 Nano addresses, #3900 Thine MCP template | Ported | |
| #3968 Wrapped and snow removed | Ported | Restore from git before `starters-1231` if someone misses it. |
| #3936 hanging connection while loading a local model | Incompatible | Local models. |
| #3949 Agent mode (beta, 441 files) | Later | Off by default upstream; let it settle. |
| #3882 agent model lock | Declined earlier | Renée keeps the Lock Model switch. |
| #3956, #3970, #3977, #3907, #3909 | Incompatible | Local-model runtime. |
| #3951, #3966, #3880, #3885 | Incompatible | Sync. |
| #3965, #3972 | Later | Workflows. |
| #3894 | Docs only | Claude-Mem as an MCP server; works through Custom Server. |
| Japanese batches | Waitlist | |

## App icon (Renée, 2026-12-31: "the green, the official one")

- `AppIcon.appiconset` is upstream's (from `15d4089fe`, Osaurus 1.0), unchanged. The older blue set had its corners fixed by hand in `0cccb95a1`; the green one has transparent corners already.
- It feeds every full-colour place: Finder, Dock, About, notifications, the update window and the menu bar panel's header (`applicationIconImage`). The menu bar glyph, `osaurus-logo` and the wordmark are single-colour drawings, already equal to upstream's.
- `osaurus-app-icon.icon` is still blue, upstream too; the build doesn't use it.
- Not taken: #3819's installer window (`assets/dmg-bg.tiff`, `create_dmgs.sh`). The fork ships a zip.
- **A dev build can keep showing the old icon** (update window, About). macOS keeps finished drawings per app, build number and size, and every dev build is build 1: only the sizes drawn before stayed blue (64 and 128 px). A copy with another `CFBundleVersion` was green at all sizes and in both windows. A release has a new build number, so it isn't affected.
- #3978 (iPhone messages through Sync): Incompatible.
