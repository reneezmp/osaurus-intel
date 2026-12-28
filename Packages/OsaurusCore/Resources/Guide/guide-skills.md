---
title: Skills
summary: Reusable instruction packages agents load when relevant — built-ins, your own, and importing from files or GitHub.
order: 60
---

# Skills

Skills are reusable packages of instructions (plus optional reference files) that teach the model specialized workflows — like a playbook it loads when relevant.

## Built-in skills

Osaurus ships these built-in skills: Web Researcher, Content Summarizer, Mac Automator, Personal Organizer, Document Builder, Workspace Assistant, Data Keeper, Autonomous Scheduler, and Data Visualizer. Built-ins are view-only.

## Using skills

- Skills load on demand during chat in an agent's Auto tool mode; installing a skill puts it in the library for every custom agent.
- Type `/skill-name` in chat to force-load one for a single message.

## Managing skills

- Settings… (⌘,) → Skills: create, edit, and delete your own skills (name, description, category, keywords, instructions). Keywords matter — search indexes the name, keywords, and description, not the instructions body.
- **Import skill** (the arrow button at the top) accepts a `SKILL.md`/Markdown file or a zip with the skill's files.
- **Import Claude plugin from GitHub** (the link button) reads a repository and adds the skills, agents, commands and MCP servers you pick. The **Claude Plugins** tab lists plugins you can install.
- **Export** on one of your own skills saves it as `SKILL.md`, or as a zip when it has extra files.

## On disk and caveats

- Stored under `~/.osaurus/skills/<skill-name>/`.
- Skills need the agent's tool mode to be Auto with tools enabled; Manual tool mode won't auto-load them.
- A brand-new skill may need a new chat before it is offered automatically — or force it with `/skill-name`.
