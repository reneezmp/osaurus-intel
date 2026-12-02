---
title: Read-Only Working Folder
summary: Per-agent switch that lets an agent read and search its working folder but not change it; what it blocks, and what it cannot control.
order: 42
---

# Read-Only Working Folder

An agent's working folder is where it reads and edits files. **Read Only** lets it look but not touch: it can read and search the folder, and cannot change it. It is a per-agent switch, off by default: Agents → pick the agent → **Working Folder** → **Read Only**. The built-in Orchestrator never has it. It is checked on every call, so turning it on applies from the next tool call.

## What it blocks

For a run whose working folder is read only, Osaurus removes these tools and refuses them if asked, and no approval or "Always Allow" overrides it: writing, editing, copying, undoing and redacting files, running shell commands, committing to git, and exporting the agent database into the folder. The folder-history tools are hidden too, since nothing changes. The agent is told the folder is read only and can ask you to turn it off.

It also holds back, when the target would land inside the folder: knowledge writes, skill updates and Browser Use screenshots. Sandbox tools that can write are refused when the sandbox can reach that folder, and git status and diff are held back as well.

Other agents and runtimes:

- A helper an agent delegates to that was handed this folder stays read only.
- An agent on Claude Code is started confined to reading; one on the Pi runtime is refused, because it can't be confined.
- A call that is already running when you switch it on finishes.

## What it does not control

Read Only covers Osaurus's own file tools. It does **not** bind native plugins, MCP servers, AppleScript, Shortcuts or Computer Use: those act through other programs, and an agent with them can still change files. If the folder must not change, leave those off for that agent. A read-only agent can also delegate to a different, writable agent whose own folder is the same one. The Orchestrator can turn Read Only off through its configuration tool, but only after you approve the change.
