---
title: Approvals and Notifications
summary: One list of everything waiting on you (tool approvals, configuration plans, Computer Use steps, secrets, questions), the Approve the Rest button and what it never covers, and where each kind of alert is delivered.
order: 46
---

# Approvals and Notifications

Whenever a run needs a person, Osaurus raises an item. The same item appears on its own card in the chat (or the tool permission window) and in Settings… (⌘,) → **Approvals**, the first page under General. Whichever place you answer first settles it; the others disappear. The sidebar badge counts what is blocked on you.

The **menu bar** icon shows the same count, and its popover is a small inbox: **Needs You** cards (Allow, Deny, Allow for This Task where the card offers it; a question's reply chips or a text field; **Open** for secrets, forms and configuration plans, which are never answered there) and **Updates** (agent notices: click to open, × to dismiss, Clear for all). Answers from the popover go through the same checks as this page. Questions can also be answered with a typed reply here.

## What lands here

- **Tool approvals**: a tool that asks before it runs.
- **Configuration changes**: an Orchestrator plan waiting for review.
- **Computer Use steps**: an action or cloud-vision consent waiting for a yes.
- **Secret requests** and **MCP forms**: answered on their own card.
- **Questions from an agent**: it stopped to ask you something.
- **Agent notifications**: a message an agent sent with its notify tool. These block nothing and can be dismissed; one nobody withdraws is dropped after 24 hours.

The page lists **Waiting on you** first, then **Recently answered** (the last 50, with how each was settled: approved, allowed for the task, denied, dismissed, timed out, ended or withdrawn).

## Answering from the list

Each row shows the agent, what it wants and, for a tool call, its arguments (shown only here, never in a notification). The buttons depend on the kind:

- A tool approval offers **Allow**, **Allow for This Task** (the same as on the card) and **Deny**.
- A Computer Use step offers **Allow** and **Deny**, one at a time.
- A configuration plan offers **Deny** and **Open**; to apply it, open it and use its review window.
- A secret, an MCP form or a question offers **Open**, which takes you to the card or chat that holds it. They are never answered from the list.

A request that times out, or whose run stops or Osaurus quits, counts as **no**. Waiting items live only as long as the run: after a restart they are gone, and a notification button pressed on one says the request has ended and nothing was approved.

## Approve the Rest

**Approve the Rest…** (top right, active when at least two calls qualify) shows exactly which waiting calls it would approve, with their arguments, and which ones stay with you and why. **Approve N Calls** allows each listed call **once**. Nothing is remembered: no "Always Allow", no policy change, and later requests still ask. A call that arrives after the list was shown is not included.

It only covers an ordinary tool call that no policy forces to ask every time. It never covers, and leaves for you:

- tools that ask every time (sending mail or messages, deletes), and calls too long to show in full;
- anything that can spend money (image, video or other paid generation, payments, purchases, starting helper agents);
- secrets, credentials, tokens and keychain access;
- configuration, settings and policy changes;
- network exposure (the server, relay, tunnels);
- Computer Use, Browser Use, AppleScript and screen actions;
- questions, forms and notices, which need your own answer.

It decides by what the item is and by the tool's name, and when unsure it keeps the item for you. A harmless tool whose name happens to match one of those words is simply left in the list.

## How you are notified

At the bottom of the page, **How you are notified** has a switch for each kind of alert (Approvals, Questions from Agents, Agent Notifications) and each place (In the app, Desktop); all are on by default.

- **In the app** is a toast with an **Open Approvals** button. A tool approval already has its own permission window, and a notice has nothing to answer, so neither gets a toast.
- **Desktop** is a macOS notification. If macOS has them switched off for Osaurus, the top of the page says so, with a button to System Settings. **Only Notify on Desktop When Osaurus Is in the Background** (on by default) skips it while the app is in front and already showing the card.
- A notification carries a title and the tool's name, never its arguments. Its buttons are narrow: **Deny**, and **Allow** only for an ordinary tool call that Approve the Rest would also cover. Everything else (configuration plans, Computer Use, secrets, forms, questions, tools that ask every time, anything that could spend) just opens Osaurus. Clicking a notification opens the chat or the Approvals page; swiping away a notice dismisses it, but a blocking request stays answerable in the app.

## What this does not do

It is not a new permission system. Tool policies, per-agent grants, spend gates and Computer Use rules are unchanged; the list only gives you one more place to answer. Alerts to an iPhone and push delivery are not part of this build (see "What runs on this Intel Mac").

## Per-agent approvals
A custom agent can have its own Tool Approvals (agent → Abilities → Tools): **Use Global Setting** (the default), **Ask**, or **Never Ask**. **Never Ask** skips the approval card for ordinary tools only. Spending (image and video generation), secrets and credentials, configuration changes, turning on network access, Computer and Browser Use, delegating to other agents, sending and deleting, AppleScript confirmation, tools set to Deny, and MCP tools their server marks destructive (or publishes no hints for) always ask. **Don't ask again** on a card can allow that one tool for the agent or for every agent, or turn on Never Ask for the agent; it appears only for a custom agent's own chat on this Mac. While cards are skipped the composer shows **Approvals Off**; a call that ran without its card is marked **Ran without asking** and recorded in Insights. Duplicates, templates, bundles and drafts never carry these settings, and `osaurus_config` can change them only after you approve the plan.
