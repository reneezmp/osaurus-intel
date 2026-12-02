---
title: Tasks and the Background Queue
summary: The Tasks page lists background agent runs (schedules, watchers, plugin and API dispatches, self-wake-ups, helpers) waiting, running and finished; pause the queue, stop a run, and see what it left behind.
order: 93
---

# Tasks and the Background Queue

A **task** is one agent run that happens without you watching: a schedule or watcher firing, a plugin or API dispatch, an agent waking itself, or a helper another agent started. Each is recorded with a timeline and waits for a free slot if too many are running. Open it at Settings… (⌘,) → **Developer Tools** → **Tasks**. The sidebar badge counts tasks that are running or waiting and lights up when one needs you.

A chat you open and type into is not a task: you are already watching it.

## The page

- **Waiting on you**: a run stopped for your answer (a tool approval, a question). Answer it in **Approvals** or on its card. While it waits, its slot goes to the queue, and it takes one back when you answer.
- **Running**, **Waiting** (oldest first, which is the order they start) and **Finished** (the latest 25). A row shows the title, where it came from (Automation, Agent-scheduled, Helper, API, Plugin), the agent, and one status line: why it waits (the queue is paused, all slots are busy, this agent is at its limit), how long it has run, or how it ended and how long it took.
- **Stop** cancels a task; a waiting one never starts. **Open** brings up the run's chat while it is still live. **Details** shows the summary, error, result and a timeline of what happened.
- Finished states: Succeeded, Failed, Stopped, Interrupted, and Skipped (refused because the waiting list was full).

## Limits and Pause

- **Pause Queue** admits nothing new: new runs wait, runs already going finish, and nothing starts until **Resume Queue**. The pause is remembered across launches.
- **Max Waiting Tasks** (0 means no limit) caps the waiting list. A run that would have to wait when the list is full is refused and listed as Skipped; a run that gets a free slot is never refused.
- How many run at once is set in Settings → General → Advanced → **Max Concurrent Tasks**; each agent also runs at most 5 at a time. The page shows both numbers.

## After a restart

Tasks left open when Osaurus quit are closed at the next launch: a waiting one as **Stopped**, a running one as **Interrupted**, with "Closed when Osaurus quit". A queued run's prompt lived only in memory, so **nothing is re-run or resumed automatically**; the list is history, not work. A schedule that came due while Osaurus was closed is handled by Schedules, not here.

## Privacy and limits

The record holds the title, agent, origin, state and short status text. The prompt, tool arguments and secrets are never stored. Finished tasks are kept for 30 days (up to 5,000) and pruned at launch, and deleting an agent removes its tasks. The queue only decides when a run starts: approvals, spend gates, the read-only folder and every other check still apply inside the run.

Not in this build: your own queues, history filters, retries and run windows. There is one queue, **Default**.
