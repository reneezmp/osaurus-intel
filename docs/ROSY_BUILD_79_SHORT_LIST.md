# Rosy build 79: short test list

Archive (build Mac): `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-79-2026-12-02.zip`,
copy on the build Mac's Desktop. SHA-256: see the end of this paragraph's
commit (filled in after the build). This is the single list to test: it
replaces builds 76, 77 and 78, none of which were tested. Build 77's checks
([`ROSY_BUILD_77_SHORT_LIST.md`](ROSY_BUILD_77_SHORT_LIST.md), A to T) still
apply, plus everything below. Built from `06cba7866`.

New since 78: chat import with a review step (rounds F to J below), guide
topics for the new features (ask the Default agent for help on "approvals",
"tasks", "spaces", "read-only folder", "model defaults"), and `ToolRegistry`
on the main actor (smoke checks R1 to R4 at the end).

Extra check for the CLI fix (builds 76 and 77 dropped `osaurus mcp`'s arguments):
in Terminal on Rosy run `osaurus mcp --help`. It must print usage and return
(not start a server). `osaurus mcp --tools "osaurus_help" </dev/null` starts the
stdio server; stop it with Ctrl+C.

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

## 6. Tasks tab (`W-task-queue`)

Settings, **Developer Tools**, first row. Use throwaway agents. A schedule
firing every minute (or "Run now") is the easiest way to make background runs.

### Looking at the list

- [ ] AA. Developer Tools lists **Tasks** first. Empty at first: "Nothing is
      running." and "Nothing has finished yet." It says "Up to N run at once"
      (N = Settings, General, Advanced, Max Concurrent Tasks).
- [ ] AB. Start a schedule run: a row appears under **Running** (title,
      "Automation · agent · Running · 12s"). When it finishes it moves to
      **Finished** with "Succeeded" and how long it took. The sidebar badge
      counts waiting + running tasks while any exist.
- [ ] AC. **Details** on a row: what it runs, who started it, how long it
      waited and ran, the result, the task id, and a timeline (Queued,
      Started, Finished). No prompt text is shown anywhere.
- [ ] AD. **Open** on a running row brings that run's chat forward.
- [ ] AE. Make a run fail (for example point the agent at an offline model):
      the row says Failed with the error, and stays in Finished.

### Stop, pause, waiting

- [ ] AF. **Stop** on a running row: it ends as **Stopped**, the timeline says
      "by you".
- [ ] AG. Set Max Concurrent Tasks to 1 (General, Advanced). Start two runs:
      the second sits under **Waiting** with "All slots are busy". When the
      first ends, the second starts by itself. Set the limit back to 20.
- [ ] AH. **Stop** on a **waiting** row: it becomes Stopped and **never
      starts**, even after the first run ends.
- [ ] AI. Press **Pause Queue**: a "Paused" chip and a note appear. Start a
      run: it waits ("The queue is paused") and does **not** start. Runs that
      were already going keep going. Press **Resume Queue**: the waiting run
      starts.
- [ ] AJ. Pause the queue, quit and reopen Osaurus: the tab still says
      Paused, and a schedule that fires waits instead of running. Resume it
      again before going on.
- [ ] AK. **Max Waiting Tasks** = 1 with the queue paused: the first dispatch
      waits, the next is **refused** and listed under Finished as Skipped
      ("The waiting list was full"); the schedule's own history shows a
      failed / skipped run, not a hang. Set it back to 0 (no limit).

### Approvals

- [ ] AL. Make a **background** run call a tool set to Ask (an agent run from a
      schedule that is allowed to ask, or a plugin dispatch with the global
      auto-allow off for a tool that asks; schedule runs normally refuse Ask
      tools with no card, so use a run you started from a chat tab or the
      Activity strip if you can). While its card is open the row shows
      **Waiting on you** (orange) and Approvals lists the same request.
- [ ] AM. With Max Concurrent Tasks = 1: start run 1 (it asks for approval),
      then run 2. Run 2 **starts while run 1 waits** (the slot is free). Answer
      run 1's card: it goes back to Running.
- [ ] AN. Deny the card (or let it time out): the task continues or fails as
      before; the tab never shows it stuck on "Waiting on you".

### Quit and relaunch

- [ ] AO. Pause the queue, start a run (it waits), then quit Osaurus and
      reopen it. The run is under **Finished** as **Stopped** ("Closed when
      Osaurus quit") and **nothing runs**. Do the same with a run that was
      Running: it comes back as **Interrupted**. Resume the queue afterwards.
- [ ] AP. Delete the agent that had finished tasks: its rows leave the list.

### Still normal

- [ ] AQ. Schedules, watchers and a normal chat behave as before; Stop in the
      Activity strip still works; the chat window's own Stop still works.
- [ ] AR. Settings search for `queue` and `pause` finds the Tasks tab.
- [ ] AS. Settings still opens quickly (the tab does not slow the window).

## Test Spaces (Dock menu)

Do this on a spare run, not as the first test: it relaunches the app. Nothing
here touches your normal data, but note the time first (`date` in Terminal)
so `find ~/.osaurus -newer` can check it afterwards.

### Round A: create and use a Space

- [ ] A1. Right-click the Dock icon. The first item is **Space: Default**; its
      submenu has Default (ticked), **New Space...**, **Show Space in
      Finder**. No Rename/Reset (those are for other Spaces).
- [ ] A2. **New Space...**, name it "Test", press **Create and Restart**.
      Osaurus quits and reopens. You see setup/onboarding as on a new
      install: no chats, no agents, no keys, no identity.
- [ ] A3. The Dock menu now says **Space: Test**. Make a chat, an agent and
      change one setting (for example the theme).
- [ ] A4. Terminal: `ls ~/.osaurus-spaces` lists `registry.json` and a folder
      named with a long id; inside it `data` has your chat/agent files.
- [ ] A5. **Show Space in Finder** opens that `data` folder.

### Round B: nothing leaks either way

- [ ] B1. Dock menu, **Space: Test**, choose **Default**, confirm **Switch
      and Restart**. Your normal chats, agents, settings, keys and identity
      are all there and unchanged; the "Test" chat and agent are not.
- [ ] B2. Terminal: `find ~/.osaurus -newer <the time you noted>` lists only
      what your normal use since then changed, nothing from the Test Space.
- [ ] B3. Switch to Test again: the Test chat and agent are there, your
      normal ones are not, and your normal API keys are not available (add
      one fake key there; it must not appear in Default).
- [ ] B4. Keychain Access (search `.space.`): the Test entries end in
      `.space.<id>`; the normal Osaurus entries have no such suffix and are
      not duplicated. Do not open or copy any item.

### Round C: rename, reset, delete

- [ ] C1. In Test: **Rename This Space...** to "Test 2". The menu title
      updates without a restart.
- [ ] C2. **Reset This Space...**, confirm. Osaurus restarts into setup in the
      same Space; the chat, agent and fake key are gone; Default is untouched.
- [ ] C3. Switch to Default. **Delete Space**, "Test 2", confirm. The folder
      under `~/.osaurus-spaces` is gone and its keychain entries are gone.
- [ ] C4. Create a Space and delete it while inside it: Osaurus restarts in
      Default.

### Round D: still normal

- [ ] D1. With no Space ever created, Osaurus behaves as before: same data,
      same keys, updates still check.
- [ ] D2. Settings, Identity and a remote provider key still read and save in
      Default after all of the above.

## Chat import with review (`W-chat-import`, build 79 candidate)

Do this on a spare run. It only adds chats; note the time first (`date`) so
`find ~/.osaurus -newer <time>` shows only the new chat files afterwards.
Use a throwaway ChatGPT / Claude export (or the small test file below), never
your only copy of anything. Nothing here needs the network.

Small test file, save as `import-test.json` on the Desktop:

```json
{"conversations": [
 {"id": "t1", "title": "Import test one",
  "messages": [{"role": "system", "content": "Always answer in pirate."},
               {"role": "user", "content": "Hello one"},
               {"role": "assistant", "content": "Hi"}]},
 {"id": "t2", "title": "Import test two",
  "messages": [{"role": "user", "content": "Hello two"}]}]}
```

### Round F: review before saving

- [ ] F1. Sidebar **Import**, choose `import-test.json`. A **Review Import**
      sheet opens (not an instant import). It says "2 chats found · 2 new";
      both rows are ticked; each shows the format ("Osaurus import file"), a
      date and the message count. "Nothing has been saved yet" is shown.
- [ ] F2. Row "Import test one" shows a note "1 system message left out".
- [ ] F3. Behind the sheet the sidebar has no new chats yet. **Cancel**: still
      none, and `find ~/.osaurus -newer <time>` lists no new chat file.
- [ ] F4. Import again, **untick** "Import test two"; the button reads
      **Import 1 chat**. Press it: only "Import test one" appears (opens
      directly) and a toast says 1 imported, 1 left out.
- [ ] F5. Open "Import test one": the pirate system text is not shown and a
      reply is not in pirate (the file's system message is not an instruction).

### Round G: duplicates

- [ ] G1. Import `import-test.json` again. The sheet says "2 chats found · 1
      new · 1 already in your history"; "Import test one" is **Already
      imported** and unticked; "Import test two" is ticked.
- [ ] G2. Tick "Import test one" too: its row says "Will be imported as a
      copy". Import 2 chats: "Import test one (copy)" appears; the first one
      is unchanged (same messages, not replaced), and "Import test two"
      exists once more as well.
- [ ] G3. Import the same file once more and press **Select none**: the Import
      button is dimmed and does nothing.

### Round H: warnings

- [ ] H1. Pick `import-test.json` **and** a file that is not a chat export (for
      example any `.txt` renamed to `.json`). The sheet still opens with the
      good chats and a yellow box names the bad file; nothing crashes.
- [ ] H2. Pick only the bad file: an "Import failed" alert explains why; no
      sheet.
- [ ] H3. A real ChatGPT or Claude export zip: the sheet lists the chats with
      real titles and dates, the count matches what you expect, and importing
      a few works as before (open one; images show as "[attachment omitted]"
      as before).

### Round I: plaintext backup from 1.x (needs a real sample)

This reader was written without a sample. Do this once with a throwaway chat
in Osaurus 1.x: Settings, **Export Plaintext Backup**, to a new folder.

- [ ] I1. Look at one `conversation.json` and keep it (send it with the
      results): note the field names, how dates look, and how attachments are
      referenced.
- [ ] I2. In Osaurus Intel, Import, choose the **backup folder itself** (the
      picker accepts folders). The sheet lists the chat(s) as "Osaurus backup"
      with the right title, date and message count. If it says "skipped" or
      "No conversation.json files were found", send the file; that is the
      shape to fix.
- [ ] I3. Zip the backup folder and import the .zip: same result.
- [ ] I4. A chat with a picture or a text file attached: the row shows "1
      attachment"; after import the picture/file is in the chat. If the row
      says "1 attachment couldn't be imported", note how 1.x named it.

### Round J: still normal

- [ ] J1. Export a chat from the sidebar (zip) and import that zip: it round
      trips or is listed as skipped with a reason, without a crash.
- [ ] J2. The post-onboarding import prompt (new Space) still opens the guide
      and then the review sheet.
- [ ] J3. `find ~/.osaurus -newer <time>` after all rounds lists only chat
      files you created, nothing else.


## Registry smoke (R1 to R4)

`ToolRegistry` now runs on the main thread, as upstream. Behaviour should be
identical; these four checks look for hangs or beachballs.

- R1. In a chat, trigger a tool that asks first. The approval card appears and
  Allow works.
- R2. Use one MCP tool (if you have an MCP provider) and one plugin tool.
- R3. Delegate to another agent (spawn) and let it finish.
- R4. Start a few background runs at once; the Tasks tab stays responsive.

Stop and report on any freeze longer than a few seconds.
