---
title: Automations
summary: Run an agent or ask a model at a set time, when a folder or feed changes, when an app opens, or when another automation fails. Agents can also self-schedule.
order: 90
---

# Automations

An automation is a rule: when something happens, do something. Automations replace the old Schedules and Watchers pages. Open them at Settings… (⌘,) → **Automations**.

For folders, see Watching a Folder.

## What starts an automation

Click **Add Automation** and pick one of six starts:

- **At a set time**: once, every few minutes, hourly, daily, weekly, monthly, yearly, or on a cron expression.
- **When a file shows up**: files in a folder you choose change.
- **When a site posts something new**: an RSS, Atom, or JSON feed has a new item.
- **When something goes wrong**: another automation fails.
- **When Osaurus opens**: Osaurus starts, or the automation is turned on or changed. Pick any of these.
- **When an app opens**: a Mac app opens, quits, comes to the front, or leaves the front.

## What it does

Under **Do**, choose an **Action**:

- **Run Agent**: an agent you created runs your instructions in a chat.
- **Ask a Model**: the model gives one answer, without tools or files. Pick a model, or keep **Use the chat model**.

An automation that runs an agent needs an agent you created. The built-in Default agent cannot run automations. If the agent is missing, the automation shows **Needs an agent** and does not run. Choose an agent in **Edit**.

## Only when

Some starts have an **Only when** section. Leave it empty to run every time.

- **Has any of these words** and **Has all of these words**: feeds. Separate words with commas.
- **Only files matching**: folders, for example `*.pdf, *.md`.
- **Conditions, one per line**: feeds and failures. Each line names a value and what it must equal, for example `feed.item.title = release`.

## Working folder and chats

- **Working folder (optional)**: for Run Agent, the folder the agent works in. Empty uses the agent's own folder, if it has one. A folder automation works in the folder it watches, so this field does not show for it.
- **Start a new chat each time**: shows for Run Agent. It is on by default, except for a folder. Turn it off to have every run continue one chat. A folder keeps one chat by default.

## When it is still busy

**Run even if the last run is still going** lets runs overlap, up to three at a time. It is off by default. With it off, a set time that comes due while the last run is still going is skipped, and the history says **It was still busy with the run before.**

Under **If it happens again** (not shown for folders), **Up to N can wait their turn** holds runs that come in while one is going. Up to 100 can wait. **None waits its turn** skips them instead.

## Missed times

For **At a set time**, **If Osaurus was closed at that time** decides what happens to times missed while the app was closed:

- **Run once on launch** (default): run the latest missed time when Osaurus opens.
- **Skip**: drop the missed times and wait for the next one.
- **Run every missed time**: run each missed time, oldest first, up to 24.

For **When a site posts something new**, **After Osaurus was closed** decides what happens to new items:

- **Only the newest** (default).
- **Everything since last check**.
- **Skip what arrived while closed**.

## Run Now, and the list

- Click the play button in a row, or **Run Now** in the details. Run Now works even when the automation is off. It skips the on/off switch, the **Only when** filter, and the duplicate check.
- **Stop Runs** in the details stops a run that is going, and any runs waiting behind it.
- The switch in a row turns the automation on or off.
- The **…** menu has **Edit**, **Duplicate**, **Export…**, and **Delete**. Duplicate makes an off copy named "… copy". Delete asks first, and removes the run history too.

## Details and run history

Click an automation to open its details. They show:

- **Steps**: When, Only when, Do, Instructions, and Result.
- **Source**: whether it is on, the last check, the next check, the next run, the last run, and how many runs are waiting.
- **Run history**: the latest 50 runs. **Open Chat** opens the chat of a run.

Osaurus keeps up to 500 runs for each automation, and drops runs older than 30 days. A run that did not happen says why, for example **It didn't match "Only when"**.

## Import and export

- **Export…** in the **…** menu saves the automation as a JSON file.
- **Import** in the list header adds automations from JSON files. An imported automation starts turned off. Turn it on yourself after you check it.
- Import does not keep a folder's permission. Check the folder in **Edit** before you turn the automation on.

## Adding values to the instructions

Under **Add a value**, each button adds a placeholder such as `{{feed.item.title}}` to the instructions. When the automation runs, Osaurus fills in the value.

Every automation has **Time it fired** and **Automation name**. The other values depend on the start:

- **At a set time**: Scheduled time.
- **When a file shows up**: Changed files, Watched folder.
- **When a site posts something new**: Item title, Item link, Item summary, Item content, Published, Author, Categories, Feed title, Feed URL.
- **When something goes wrong**: Error, Automation name, Run ID, What failed, Started by, Failed at.
- **When Osaurus opens**: What happened, App version.
- **When an app opens**: What the app did, App name, Bundle ID, Process ID.

For a feed, each value is filled in as short quoted text when it runs.

## Agent self-scheduling

- Per-agent, off by default: agent → Abilities → Overview → Self-scheduling.
- The agent gets `schedule_next_run` / `cancel_next_run` / `notify` tools and one pending "next run" slot; each wake is a fresh chat, and the agent must re-schedule to repeat.
- Modes bound how often it can wake: Ambient (7-day horizon, max 6/day, quiet hours 22:00–07:00), Reactive (24h, up to 48/day), Project (30 days, 4/day, quiet hours).
- A Next Run banner in the agent view shows the pending wake with Pause / Run now / Edit / Cancel.

## Notes

- Automations run only while Osaurus is open. Runs that were missed while it was closed follow the settings above.
- Each agent's page has an **Automations** section that lists that agent's automations and adds new ones.
