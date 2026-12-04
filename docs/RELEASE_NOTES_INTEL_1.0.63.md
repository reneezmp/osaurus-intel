First picks from Osaurus 1.0 on the Intel port.

**New**
- **Keys** page in Settings: every API key and sign-in in one place. Show and Copy ask for your password or Touch ID first.
- **Chat import** with a review step, and **Export** can now include the model's thinking and diagnostics.
- **Lock Model** for an agent, a **context window cap** (global or per agent), and thinking settings kept per chat.
- **Automatic compaction** of long tool-heavy chats (off by default).
- **Tasks**: editable Max Concurrent Tasks, a paused-queue banner, and stale runs you can mark as failed.
- **Menu bar inbox**: answer approvals and questions from the menu bar.
- **Keyboard shortcuts** in the Apple style, a Chat menu and a Keyboard Shortcuts window (⌘/). Toggle Sidebar is now ⌃⌘S and Voice Detection ⌃⌘V.
- **Command-line tool** overhaul: `osaurus agent run`, `osaurus mcp install`, and one Allow click instead of copying keys.
- **Claude Code** agents can use their Osaurus tools (off by default), sign in from the model picker, and the Orchestrator has its own Runtime picker.
- Per-agent tool approvals, Always Allow for custom MCP tools, and approval cards that show full paths.

**Changed**
- Agent edits and configuration changes no longer turn on Remote Access.
- Computer Use asks before pressing a window's close button; the image API no longer reads local file paths.

**Fixed**
- Hangs and slow scrolling in long chats.
- Settings rows overlapping on macOS Ventura.
- Picking a chat window in Mission Control no longer jumps to another app.
- Web search snippets, inline math, Anthropic and Ollama thinking, and many smaller fixes.

Local models still need an Apple Silicon Mac.
