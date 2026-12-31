---
title: Watching a Folder
summary: Point a folder automation at a folder; it runs your instructions automatically whenever the folder changes.
order: 92
---

# Watching a Folder

A folder automation reacts to files being added, changed, or removed in a folder, and runs an agent with your instructions. While schedules run on a timer, this runs when the folder changes. Typical uses: a Downloads organizer, a screenshot renamer, an auto-commit for an Obsidian vault.

## Creating a folder automation

- Settings… (⌘,) → **Automations** → **Add Automation**, then pick **When a file shows up**.
- **Choose the folder to watch**: pick the folder with **Browse**.
- **Include subfolders**: watches subfolders too. Off by default.
- **Responsiveness**: how long to wait after changes before a run. See below.
- **Only when** → **Only files matching**: patterns such as `*.pdf, *.md`. Leave it empty to run on every change.
- **Do**: usually **Run Agent**. The agent must be one you created. The built-in Default agent cannot run automations.
- **Instructions**: what the agent should do. Use **Add a value** to add **Changed files** or **Watched folder**.

A folder automation works in the folder it watches. It has no **If it happens again** section, because one loop handles each set of changes (see below).

## Responsiveness

The debounce coalesces rapid changes into a single trigger:

- **Fast** (~200 ms) — screenshots, single file drops.
- **Balanced** (~1 s) — general purpose (default).
- **Patient** (~3 s) — large downloads, batch drops.
- **Relaxed** (~1 min), **Deferred** (~5 min), **Extended** (~10 min) — active editing sessions where you want one trigger after activity settles (e.g. wiki auto-commit).

## How it runs

- Changes are detected via FSEvents; only file metadata is read for change detection, never contents.
- Each trigger dispatches the agent with your instructions plus folder context (structure and recently changed files). By default, all triggers from one automation accumulate into a single chat, shown as a tab of its agent. Turn on **Start a new chat each time** to get a new chat for each trigger.
- A convergence loop re-checks the folder after the agent finishes: if the agent itself changed files, it runs again until the folder stabilizes (max 5 iterations), so an organizer can't re-trigger itself endlessly.
- The row badges are **On** (waiting for changes), **Running** (agent in progress), **Off** (turned off), and **Needs an agent** (no agent you created is set). The row has a switch to turn it on or off, a play button for **Run Now**, and a **…** menu with **Edit**, **Duplicate**, **Export…**, and **Delete**.

## Tips

- Write idempotent instructions ("skip files already in a subfolder") so repeat runs are harmless.
- Folder automations only fire while Osaurus is running.
- If a folder automation stops triggering, check it is on, the folder still exists, and — if the bookmark went stale after a move — re-select the folder via Edit → Browse.
- Click **Run Now** to test the instructions on the folder's current contents before you rely on the trigger.
