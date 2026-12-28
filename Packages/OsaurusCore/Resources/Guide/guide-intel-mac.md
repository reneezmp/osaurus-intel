---
title: What runs on this Intel Mac
summary: Which Osaurus features this Intel build has, which it doesn't, and what to use instead.
order: 12
---

# What runs on this Intel Mac

This build of Osaurus is for Intel Macs. Most of Osaurus works the same; the features below need Apple Silicon or haven't been brought to Intel yet. When someone asks for one of them, say plainly that this Mac's Osaurus doesn't have it and offer the alternative.

## Not available (needs Apple Silicon)

- **Local models** (MLX downloads, on-device inference, speculative decoding, the Local Models tab). Use Osaurus Cloud, a cloud provider, or Claude Code instead.
- **The Linux container sandbox.** Intel has a macOS sandbox instead; see "Works differently here".
- **On-device image and video generation.** Cloud images and video work (Osaurus Cloud or Venice); see the Images and Video topic.
- **The Privacy Filter's AI detection.** The filter itself works with its pattern rules and your own rules.

## Not in this build yet

- **Agent Channels** (Slack, Discord, Telegram, WhatsApp, iMessage, webhooks).
- **Workspaces, shared agents, and pairing with another Mac.** Pairing your iPhone works (Settings → Mobile).
- **Some declarative configuration keys**: channels, local models, agent skills lists and knowledge switches. See the Declarative Configuration topic for what is covered.

This build also sends no usage analytics and no crash reports.

## Works differently here

- **Sandbox.** A custom agent can run commands in the macOS sandbox, confined to its own workspace folder. It is off by default: turn on **Autonomous Execution** in the agent's Abilities → Overview. Each command asks for approval unless you set its tool to Auto. Network access needs two switches, the agent's own (off by default) and the one in Settings → Sandbox, and it can't be limited to certain sites. The built-in agent doesn't use the sandbox.
- **Shell commands in a chat's working folder** run on the Mac itself, ask for approval, and can write only inside that folder and the temporary folders.
- **Subagents** (`spawn_agent`) run on cloud models only; see The Orchestrator topic.
- **Privacy Filter** (Settings → Privacy) is off until you turn it on, and finds personal data by pattern rules only.
- **Browser Use**: on macOS 13 all agents share one browser profile.
- **Voice** uses Apple Speech and the macOS voices.

## What works the same

Chat with folder tools and file history, the Orchestrator, custom agents, agent templates with their setup steps, agent runtimes (Claude Code, Pi), memory, knowledge collections, web search, MCP connectors, Osaurus as an MCP server for other apps, skills (including zip files and Claude plugins from GitHub), slash commands, native plugins built for Intel, schedules, watchers, the agent database and self-scheduling, cloud images and video, Mac Automation with AppleScript (on the chat's cloud model), Browser Use, Computer Use with its opt-in screen context, the local HTTP API (see the Server and API topic), iPhone pairing, themes, credits, identity, Insights, Shortcuts and Siri.
