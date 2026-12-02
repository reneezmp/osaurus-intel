# Rosy build 80 short list (candidate, not cut)

Build 79's list (`ROSY_BUILD_79_SHORT_LIST.md`) is still untested. Test it first; this adds one section for the next build. Back up first: `cp -Rp ~/.osaurus ~/osaurus-backup-before-80`.

## Automatic chat compaction (`W-chat-auto-compaction`)

Cheap trigger: Settings, Conversation, Advanced, Context Length at its minimum (2048), a cheap compaction model, and a task that reads a few files with a Folder attached.

- **A. Setting and search:** search "compact automatically"; it opens Advanced and the toggle is off. Turn it on, quit, reopen: still on.
- **B. Off means off:** toggle off, small Context Length, run the multi-file task. No compaction toast, no marker; the model may be told to wrap up.
- **C. On triggers:** toggle on, same task in a new chat. Expect a "compacted" toast naming the model, the marker in the chat, and the run finishing. A follow-up message works and remembers earlier results.
- **D. Failure:** with an invalid compaction model, a "failed, continuing without compacting" toast, the run still finishes, only one attempt. Stop during the summary: nothing is stored, the composer goes idle.
- **E. Edit above the marker:** the marker disappears and the chat still works.
