---
title: Agents
summary: Create custom agents with their own prompt, model, tools, memory, folder, and theme.
order: 40
---

# Agents

Agents are the core of Osaurus. Each agent has its own system prompt, default model, tool grants, memory, and look. The built-in agent — the Orchestrator — explains and configures Osaurus and can hand bounded tasks to your custom agents; custom agents do the hands-on work (see The Orchestrator topic).

## Creating and managing agents

- Settings… (⌘,) → Agents → create, edit, duplicate, or delete agents. Onboarding creates your first one.
- Switch agents in the sidebar (**Agents**); each agent can have its own chat tabs.
- A new agent can start from a specialty (Assistant, Writer, Researcher, Coder, Productivity), which fills in the system prompt and a routing description.
- **Templates.** Agents → Templates opens the template gallery: built-in templates (Cloud Agent, Local Agent, Sub Agent) and your own. **Use Template** shows exactly what would be created (changes, risks, notes) and creates the agent only when you click Create Agent. **Save an Agent as Template** snapshots an agent without secrets, saved answers or absolute paths. **Export File** writes a `.osaurustemplate` file (signed with your Osaurus ID when this Mac has one); **Import Template** reads a file you choose or drop and shows it for review first. Importing only saves the template: nothing runs and no agent exists until you use it. Local Agent and Sub Agent use your default model on this Mac (there are no on-device models here). Using a template opens its setup steps first; its Knowledge step only explains itself on this Mac, so grant collections in the agent's settings afterwards.

## An agent's settings

An agent's page opens with a header: **‹ Agents** goes back, clicking the agent's name lists your other agents to switch to, and the round buttons share or delete it. Below it are five group tabs; the selected group opens into a row of its pages and remembers the last one you used:

- **General** — Configure (name, description, instructions, default model, **Lock Model**, temperature, max tokens) and Appearance (avatar, greeting, quick actions, theme). Lock Model keeps every chat of the agent, older ones too, on its default model; if that model is missing, Send is refused instead of switching. Duplicate keeps the lock. The **Action Bar** (General → Action Bar) holds the starter buttons of a new chat with the agent; a click fills the message field. **Suggest Prompts** there, or the sparkles button under the starters in an empty chat, opens an Osaurus chat with a request for new starters, ready to send: nothing is sent until you send it. A chat only adds starters (up to 4 at a time, 8 per agent, after you approve the plan); removing or replacing them is done on the agent's page. A per-agent context cap (`generation_settings.context_length_cap`) is set through configuration and shown for review first.
- **Abilities** — Overview (what the agent may do), Tools (which tools and skills it can use, Auto or Manual selection; counts show how many are assigned, and hovering a tool shows where it comes from).
- **Connections** — Network (Bonjour discovery on your local network); Remote Connections and Channels are shown but belong to features not in this build.
- **Automation** — the agent's automations. With Self-scheduling on, a **Next Run** banner above the tabs shows the agent's next wake-up, with Run now, Pause and editing its instructions.
- **Memory** — the agent's memory and its private Database.

## Tool approvals per agent (agent → Abilities → Tools)

- **Tool Approvals** at the top of a custom agent's Tools tab decides whether its tools set to Ask show an approval card. **Use Global Setting** (the default, and what every agent starts on) follows Tools & MCP → All Tools → **Auto-Allow All Tool Calls**. **Ask** always shows the card for this agent, even when that switch is on. **Never Ask** runs ordinary tools without a card. Choosing it asks you to confirm.
- **Never Ask** and a per-tool **Auto** skip only the standard approval card of an ordinary tool. These still ask, or still refuse: tools set to **Deny**; anything that spends money (image and video generation); secrets and credentials; configuration changes; turning on network access; Computer and Browser Use; delegating to other agents; sending messages or mail and deleting events, reminders or knowledge (every time); AppleScript confirmation; and MCP tools their server marks destructive or publishes no hints for (until you allow that tool itself).
- A tool's row in the same list has a policy menu: **Default** follows the policy under Tools & MCP → All Tools, while **Auto**, **Ask** or **Deny** apply to this agent only. A tool set to Deny under All Tools stays denied, and tools that always ask do not offer **Auto**. **Reset All** under **Per-Tool Policies** clears the agent's overrides.
- These settings do not apply to the built-in agents, and **Duplicate**, templates, bundles and drafts never carry them: a new agent or copy starts on **Use Global Setting**.
- From an approval card, **Don't ask again** offers **Always Allow for *Agent*…** (this tool, this agent only), **Always Allow for Every Agent…** (the global policy) and **Never Ask for *Agent*…**. The agent entries show only for a custom agent's own chat answered on this Mac, never on a send or delete card, and a paired phone can approve a call but never changes these settings.
- When cards are being skipped for the agent in the open chat, the composer shows an **Approvals Off** chip; its popover says whether the agent or the global switch is the cause, lists what still asks, and has **Turn Back On** and **Open Settings**. A tool call that ran without its card is marked **Ran without asking** (hover for why), and the Insights activity log records it too.
- In config YAML these are `agents[].tool_approvals` (`use_global | ask | never_ask`) and `agents[].tools.policies` (tool name → `auto | ask | deny | default`). `never_ask` and each `auto` are high-risk lines on the plan card, and nothing applies until you approve the plan.

## Per-agent abilities (Abilities → Overview)

- Tools and Memory.
- Off by default, opt in per agent: Web Search, Charts, the Speak tool (voice output), Image and Video Generation (cloud, billed; see the Images and Video topic), **Mac Automation** (AppleScript: the agent controls Mac apps through `applescript` and reads app state with `mac_query`; changing scripts are confirmed one by one unless you choose auto-run with a warning; the scripts are written by the chat's model or one you pick), **Browser Use** (`browser_use`: the agent browses in its own WebKit session; typing and anything consequential ask first; sign-ins happen in a window you type into; sessions are listed in Settings… (⌘,) → Browser Use, and on macOS 13 every agent shares one profile), Memory Recall (`search_memory`), Self-scheduling, Database (a private, encrypted SQLite database with `db_*` tools), and Knowledge collections.
- **Autonomous Execution** (off by default) lets a custom agent run commands in the macOS sandbox, confined to its own workspace folder; each command asks unless you set its tool to Auto. The agent's Sandbox page has Network Access, Background Processes and Plugin Creation, all off by default. The built-in agent doesn't use the sandbox.
- **Subagents** (off by default) lets a custom agent delegate to the agents you list, with `spawn_agent`. Each target needs an admitted cloud model, and runs ask for permission by default.

## Runtime (Configure → Runtime)

Each agent runs on **Osaurus (built-in)** or on a runtime you registered under Settings → Agents → Runtimes (Claude Code, Pi over RPC, or a Pi-based wrapper). A new agent always starts on the built-in loop; a runtime runs only after you choose it for the agent here or in the chat's model picker. Choosing one replaces the Model section: the runtime brings its own model, tools and history, and Osaurus abilities, memory and the sandbox don't apply. For Claude Code the agent gets **Claude Code Options**: Claude model, effort (passed as `--effort`), Allow file changes, Allow shell commands, Use Osaurus Tools (off by default: gives Claude the tools this agent has in Osaurus, run with Osaurus's own approvals, so a tool set to Ask is refused until you set it to Auto), and Allow Osaurus configuration changes (Default agent only). The Orchestrator has the same **Runtime** picker (Runs on) at the top of Settings → Orchestrator, and its Claude Code Options appear there while it runs on Claude Code. Chats of a runtime agent can't be started through `spawn_agent` or the `/agents/{id}/run` route. If you delete a runtime, its agents show Missing runtime until you pick another.

## Working folder

**+** → **Add folder** in the message box gives the current chat access to one folder (it then shows beside the model, where you can change or remove it): file read/write/edit/search, shell, undo/history, and git tools in a repository. Picking a folder (or letting the agent open the picker with `prompt_working_folder`) also remembers it on the agent, so new chats and automations start there. See the Chat topic for the file formats the folder tools handle.

## The Orchestrator vs custom agents

- The Orchestrator answers questions about Osaurus, finds settings, applies its bounded configuration after you approve it, and delegates single tasks to allowed agents. It has no knowledge collections or private database of its own.
- For hands-on work (files, code, research, the web) use a custom agent directly, or let the Orchestrator delegate to one.
- Custom agents get the full tool surface, gated by their ability switches and tool permissions.

## Storage

Custom agents are stored as JSON under `~/.osaurus/agents/`. The Orchestrator's own settings (name, instructions, model, temperature, max tokens, delegation) live in Settings → Orchestrator.
