---
title: Settings Overview
summary: Where the settings live in this build, which ones the assistant can change for you, and which names are different controls.
order: 120
---

# Settings Overview

Settings… (⌘,), or the gear at the foot of the bar on the left, opens Settings inside the main window; the speech bubble at the top of that bar goes back to the chat. Type a name in the Settings search to jump to a control. The built-in assistant uses the same catalog through `osaurus_help` `{action: find}`: it quotes a breadcrumb instead of inventing a path.

Ask the assistant to change declarative settings in chat (`osaurus_config`); every change shows a plan in a **Review configuration changes** window first, and nothing is applied until you approve it (see the Declarative Configuration topic).

## Settings sidebar

General (Approvals, General, Conversation, Voice, Themes, Credits, Mobile, Keys, Identity, Permissions, Privacy), Models (Cloud Models, Model Defaults), Agents (Orchestrator, Agents, Runtimes), Capabilities (Web Search, Knowledge, Projects, Memory, Tools & MCP, Skills, Commands, Plugins), Automation (Automations, Computer Use, Browser Use), Developer Tools (Tasks, Server, Sandbox, Insights). Local Models is listed under "Not Available on This Mac".

## What the assistant can change in chat

- The Orchestrator itself: display name, model, temperature, max output tokens, persona.
- Memory: enabled, token budget, retention days.
- Agents: create and update custom agents, their capability toggles, which agent new chats open with (`new_chat_agent`), and which built-in Apple apps an agent may use (`capabilities.apple_apps`). The Orchestrator never calls the Apple app tools itself; ask it to "give Planner access to Calendar" and it patches that custom agent.
- Tools: global enablement and permission policies.
- Delegation: which custom agents the Orchestrator may delegate to (`delegation.spawnable_agents`).
- Also: MCP servers, plugins, cloud providers (a provider key goes through a secure sheet, never chat), web-search providers, slash commands, knowledge collections, automations.

## What lives only in the Settings UI

- **Server**: tabs **Overview** (server address, **Who Can Connect**, relays), **Network & Access** (Connection, Access Keys, Request Limits, Proxy), **Connect Apps** (command-line tool, Codex CLI), **Models** and **API Reference**. **Expose to Network** is under Network & Access → Connection (off by default; the assistant never turns it on, because it opens this Mac to the local network). Port and exposure changes restart the server.
- **Orchestrator**: System Prompt (identity), Generation (model, temperature, **Max Output Tokens**, inherited from General until overridden), **Delegation** (turn it on, choose the allowed custom agents, **Add all agents**), and **Declarative Configuration** (a reviewed JSON plan sheet). Which cloud models the Orchestrator may delegate to, its permission modes and child limits are Settings-only.
- **Conversation**: Smooth Streaming, Group Thinking & Tool Activity, Check Spelling While Typing, Automatically Name Chats, Suggest Follow-Up Questions, Clipboard Monitoring, Confirm Before Deleting Chats (turns off when you choose **Don't ask me again** in the delete dialog), Collapse Long Pastes, Keep Mac Awake, and under Advanced the Top P Override, Max Tool Attempts and **Context Window Cap** (sends less history; agents can have their own, tighter cap). Long chats compact automatically near the context limit, and on demand with **Compact conversation** in the chat's context budget popover or the `/compact` command.
- **General**: Global Hotkey, Start at Login, Hide Dock Icon, Beta Updates, Core Model (the model used for background jobs such as chat titles and memory distillation), Notifications (toasts), and under Advanced the Max Concurrent Tasks, **Data & Storage** (encryption key and backup, **Keep File History** and its size limit, **Keep Activity History**; **Folders Without Snapshots** lists the folders where shell commands run without the “too large to snapshot” approval card, added from that card's **Don't ask again for this folder…**, each with a remove button; shell snapshots leave out what a folder's `.gitignore` excludes and dependency or build folders such as `node_modules`, `Pods` and `DerivedData`). **Factory Reset…** sits at the very bottom.
- **Themes**: the gallery, the editor and import/export. **Small body** under Text & Fonts sets the font size of compact controls.
- **Permissions**: macOS permission grants (Accessibility, Automation, …). Tool Auto / Ask / Deny policies and **Auto-Allow All Tool Calls** live under Tools & MCP → All Tools.
- **Tools & MCP**: **Services** (connected MCP services, **Add Service**, the **Directory**), **All Tools**, and **Plugins**.
- **Runtimes** (Agents → Runtimes): the external harnesses an agent can run on. Each row has Test (starts the runtime once to check a chat can launch it), Sign In (Claude Code), Edit and Delete. Add Runtime takes a protocol (Claude Code or Pi RPC), the command, one argument per line, and an environment overlay (KEY=value lines, saved unencrypted, no `OSAURUS_*`). The overlay is the only way to give a runtime a variable: Osaurus starts runtimes with a narrow environment (PATH, HOME, USER, LOGNAME, TMPDIR, locale), not the app's. Nothing here starts a runtime except Test and Sign In.
- **Projects**: every chat project in one place. **New Project** creates one; a project's page edits its name, default agent, instructions, knowledge collections and working folder, opens its shared memory, **Open in Chat** shows it in the chat window, and **Delete Project** removes it (its chats are kept, and nothing on the Mac is deleted).
- **Browser Use**: saved browser sessions (open, close, reset); the per-agent switch is under Agents → Abilities (see the Browser Use and Mac Automation topic).
- Identity (master address, recovery phrase), Credits, and Insights are their own tabs.
- Secrets of any kind (API keys, tokens) are always entered in native secure fields, never in chat.

## Common names that are different controls

| You might say | Actual control | Path |
|---|---|---|
| Memory budget / token budget (memories) | Memory Budget | Settings… (⌘,) → Memory |
| Max tokens (reply length) | Max Output Tokens | Settings… (⌘,) → Orchestrator → Generation |
| Orchestrator folder / file access | Add folder (a working folder belongs to the chat) | The **+** in the chat's message box; once set, the folder name beside the model |
| Ask before delegating / who it can delegate to | Delegation | Settings… (⌘,) → Orchestrator → Delegation |
| Audit log / activity history | Insights (dashboard) and Keep Activity History (policy) | Settings… (⌘,) → Insights; Settings… (⌘,) → General → Advanced |
| Undo agent file changes / how long to keep them | Keep File History | Settings… (⌘,) → General → Advanced → Data & Storage |
| Tool permissions | Could be All Tools, the chat's folder tools or macOS Permissions: ask `find` | |
| Calendar / Reminders / Contacts / Notes / Mail / Messages / Maps / Music / Shortcuts access for an agent | The agent's Apple app group | Settings… (⌘,) → Agents → the custom agent → Abilities (declarative: `agents[].capabilities.apple_apps`) |
| Calendar / Contacts / Automation grant for the whole app | macOS permission | Settings… (⌘,) → Permissions |
| Run Osaurus in the background / hide it | Hide Dock Icon, Start at Login | Settings… (⌘,) → General |

## Agent descriptions

Each custom agent has an optional **Brief description** under Settings → Agents → the agent. It is a one-line summary of what the agent does and when to delegate to it, shown wherever the Orchestrator lists targets. It is routing metadata only: it never grants tools or permissions.

## Where settings are stored

Config JSON lives under `~/.osaurus/config/`. Secrets live in the macOS Keychain.

## Keys

Settings, General, Keys shows every key Osaurus keeps: what it is, where it is used, and whether it is set. **Show** and **Copy** ask for your login password or Touch ID first; a shown key hides again after 10 seconds, and a copied key is cleared from the clipboard after 60 seconds unless you copied something else. Replace and Remove also ask first. Sign-ins can be removed here; sign in again on the provider's page. The assistant can never show or copy a key.

MCP, plugin and agent secrets are kept in one store (**Keep MCP, plugin and agent keys in one store**, on by default, at the top of the page). Turning it on copies the old items once and never deletes them; turning it off goes back to the old items, and changes made while it was on are not seen there.
