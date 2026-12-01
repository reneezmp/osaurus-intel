# Rosy build 78: short test list

Not built yet (testing is deferred; sections are appended as features land).
Build 77's list is [`ROSY_BUILD_77_SHORT_LIST.md`](ROSY_BUILD_77_SHORT_LIST.md);
its checks still stand if build 77 was never tested.

Send up to 5 screenshots per message.

## Before installing

Quit Osaurus, then run this once in Terminal on Rosy:

```bash
cp -Rp ~/.osaurus ~/osaurus-backup-before-78
```

Also keep the current app (rename it in /Applications).

## 1. Approvals tab (Settings, General, first row)

Use a throwaway chat. Give an agent a tool that asks first (set a tool to
"Ask" in Tools, for example a read-only one).

- [ ] A. The sidebar has **Approvals** at the top of General. Empty: it says
      nothing is waiting.
- [ ] B. Ask the agent to use the tool. The usual permission window appears
      **and** a row appears in Approvals (tool name, what it does, the
      arguments). The sidebar shows a count.
- [ ] C. In Approvals, press **Allow**: the window disappears, the tool runs,
      the row moves to "Recently answered" as Approved.
- [ ] D. Repeat, but press Allow in the permission window instead: the row
      leaves the list as well.
- [ ] E. Repeat and press **Deny** in the list: the agent is told it was denied.
- [ ] F. A tool whose approval shows a very long argument (paste 5000
      characters): the row has no Allow button, only Deny and Open.

## 2. Approve the Rest

- [ ] G. With one request waiting, **Approve the Rest…** is greyed out.
- [ ] H. Get two or three "Ask" tools waiting at once (a chat that calls tools
      in parallel, or two chats). Press **Approve the Rest…**: the sheet lists
      **exactly those calls** with their arguments, and says each is allowed
      once.
- [ ] I. While the sheet is open, let a new request arrive. Press Approve: the
      listed calls run, the new request is **still waiting**.
- [ ] J. Cancel closes the sheet and approves nothing.
- [ ] K. After it, the next call of the same tool **asks again** (nothing was
      remembered).
- [ ] L. Have an image or video generation approval (it spends money) and a
      Computer Use step waiting together with an ordinary tool: the sheet lists
      only the ordinary tool; the others appear under "These stay with you".
      Nothing about money, secrets, configuration, network or Computer Use is
      ever approved by this button.

## 3. Other items in the list

- [ ] M. Computer Use: a step that asks shows action, app, effect and any typed
      text. Allow / Deny work from the list. **Approve remaining** exists only
      on the chat card, not in the list.
- [ ] N. An `osaurus_config` plan waiting: the row shows the plan lines and has
      **Deny and Open only** (no Allow). Apply is still the chat card's button.
- [ ] O. A question from an agent and a secret request show as rows with Open
      only; Open brings that chat forward. Answering in the chat removes the
      row.
- [ ] P. Press Stop on a run that is waiting: its rows disappear (no stuck
      rows). Quit and reopen: the list starts empty.

## 4. Notifications and routing

- [ ] Q. First time a notification is needed macOS asks for permission; allow
      it. With Osaurus in the background, a tool request shows a notification
      with **Allow** and **Deny**.
- [ ] R. Press **Allow** on the notification: the tool runs and the row is
      answered. Press **Deny** on another: denied.
- [ ] S. A billable image request, a Computer Use step or a config plan:
      the notification has **no Allow** (Deny and click-to-open only).
- [ ] T. The notification text names the tool but never shows its arguments.
- [ ] U. Click the notification body: Osaurus opens the chat (or Approvals).
- [ ] V. Approvals, bottom, "How you are notified": switch **Desktop** off for
      Approvals, trigger a request: no notification, the row is still listed.
      Switch it back on.
- [ ] W. With Osaurus in front, no desktop notification appears (the switch
      "Only notify on desktop when Osaurus is in the background" is on).
      Switch it off: with Osaurus in front, the notification appears too.
- [ ] X. An agent's `notify` message (self-scheduling) still appears as a
      desktop banner, and as a row in Approvals with Open and Dismiss.
- [ ] Y. Settings search for `notifications` finds "How you are notified".

## 5. Still normal

- [ ] Z. A normal chat, a tool approval answered in its own window, and the
      Settings window still behave as before; the new tab does not slow
      opening Settings.
