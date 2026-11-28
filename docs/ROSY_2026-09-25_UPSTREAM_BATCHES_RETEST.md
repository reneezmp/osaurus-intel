# Rosy Upstream Batches Retest — 2026-09-25

Focused manual pass for the three upstream port batches landed after public
build `1.0.55` (`56`): the quick correctness batch, the provider/chat batch,
and the smaller-fixes batch. Row-level detail is in
[`UPSTREAM_AUDIT_2026-09-25.md`](UPSTREAM_AUDIT_2026-09-25.md) and the batch
notes at the end of [`UPSTREAM_SYNC.md`](UPSTREAM_SYNC.md).

Automated gate before this pass: 1,159 tests in 178 suites (isolated root, no
live-data writes) plus an explicit x86_64 package build. Automated tests do not
cover Rosy's Ventura rendering, real providers, FSEvents, or TCC prompts, so
nothing here is accepted until checked on Rosy.

## Candidate

- **Current: `1.0.62` build `71`** (Debug, thin x86_64), built from
  `94544e537` on 2026-11-27: archive
  `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-71-2026-11-27.zip`, SHA-256
  `673fc0c5b81f8a0d543026e177b436deb4161d319be36a8f6508f232dbeea34c`. Build 70 plus the six Dev-Mac pass
  fixes. **Start with [`ROSY_BUILD_71_SHORT_LIST.md`](ROSY_BUILD_71_SHORT_LIST.md).**
- Previous, never tested: `1.0.62` build `70` (Debug, thin x86_64), built from
  `d87400b4a` on 2026-11-26: archive
  `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-70-2026-11-26.zip`, SHA-256
  `78865dfe953d0f1f5afe848f87143b46797e9a807df768f023f8df5bb4a9e8e8`. It
  contains every section marked "Not in candidate 69" and the build 69 ones
  (never tested). Start with "Provider slice 3" (Codex GPT-5.6 Lite),
  "Provider slice 1" (Router billing), "Local server: browser requests
  refused", then the rest. Details: `UPSTREAM_SYNC.md`, "Rosy candidate 1.0.62
  (build 70)".
- Previous, never tested: `1.0.62` build `69` (Debug, thin x86_64), built from
  `2710e77fc` on 2026-11-19: archive
  `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-69-2026-11-19.zip`, SHA-256
  `b9af67f15f6406ac0302444e4fe415da0042c284c24a45d4a4ac2d3b270fb2e8`. It
  contains every section marked "Not in candidate 68" (2026-11-18 and
  2026-11-19) plus everything from candidate 68, which was never tested.
  Start with "Provider slice 3" (Codex GPT-5.6 Lite) and "Provider slice 1"
  (Router billing). Details: `UPSTREAM_SYNC.md`, "Rosy candidate 1.0.62
  (build 69)".
- Previous: `1.0.62` build `68` (Debug, thin x86_64), built from
  `541cd7a06` on 2026-11-13: archive
  `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-68-2026-11-13.zip`, SHA-256
  `98d1ce06b55a9ad72083f1f11074f98e663352c478f9dd9e19d7566fae16bff7`. It
  contains every section marked "Not in candidate 67" (2026-11-11 to
  2026-11-13); test those first. Details: `UPSTREAM_SYNC.md`, "Rosy candidate
  1.0.62 (build 68)".
- Earlier:

- Candidate: `1.0.56` build `57` (Debug, thin x86_64), built from
  `e8c5a6bd4` on 2026-09-26.
- Archive: `build/rosy-deploy/Osaurus-Intel-RC-UpstreamBatches-2026-09-26.zip`
  (58 MB), SHA-256
  `e8e39c78a7159560557d6f0a564eeea68eedcd8b45374102a8a7b212dd3745ef`.
- Round-trip checked: ZIP valid, macOS 13.0 minimum, canonical `~/.osaurus`,
  Sparkle key `bYYJJqFx…`, six framework symlinks kept, strict codesign passes
  with the stable Intel certificate requirement.
- Rosy's build number is now `57` (then `58` with the follow-up candidate).
  The next public release must use a higher `BUILD_NUMBER` (see `UPSTREAM_SYNC.md` → Public release 1.0.55).

## Before you start

- [x] Quit Osaurus. Optional safety copy: duplicate `~/.osaurus` to an
      external disk or another folder first. The Router billing ledger
      upgrades itself on first launch (it only adds two columns).
- [x] Install the candidate over `/Applications/osaurus.app` and launch it.
      If macOS asks for keychain access, choose **Always Allow**.
- [x] Existing chats, agents, projects, Memory and Credits history are all
      still there.

Items marked **(paid)** send a real provider request that may spend credits.
Items marked **(optional)** need something you may not have set up; skip them
and write "skipped" rather than forcing them.

## 1. Update checks start from launch

Before these ports, Intel only checked for updates when Settings was opened.

- [x] Quit Osaurus. In Terminal, note the last check time:
      `defaults read com.dinoki.osaurus SULastCheckTime`
      (an error just means it never checked).
- [x] Launch Osaurus and use only a chat window for a minute. Do **not**
      open Settings.
- [x] Run the same command again: the time is now recent (within the last
      couple of minutes).

## 2. Tool approval prompts (safety)

Needs a tool whose permission is **Ask** (Settings → Tools; any MCP or
plugin tool set to Ask works).

- [x] Open two chat windows. In both, quickly ask for something that uses
      the Ask tool, so both want approval at about the same time.
- [x] Only **one** approval panel is visible at a time; the second appears
      after you answer the first.
- [x] Press **Enter** once on the first panel: only that tool runs. The
      second still waits for its own answer.
- [x] Repeat, but choose **Always Allow** on the first panel: if the second
      request is for the same tool, it runs without asking again.
- [x] Press **Esc** on a panel: that tool is not run and the chat says so.

## 3. MCP tools

**(optional)** Needs a connected MCP server.

- [ ] Call an MCP tool with an integer argument of `0` or `1` (a page,
      offset, or limit): it works instead of failing with a type error.
- [ ] A tool that takes no arguments can be called without the provider
      rejecting the request.
- [ ] Tool descriptions for prefixed tools begin with
      "Exposed as `server_tool` (server name `tool`)".
- [ ] **(optional)** A tool that returns an image or audio: the chat shows
      a short note naming the media type and size, and the reply does not
      contain a wall of base64 text.

## 4. Chat windows and drafts

- [x] Open a saved chat in one window, then try to open the same chat from
      a second window: the first window comes forward; no second copy opens.
- [x] Type a message without sending, switch to another chat, then come
      back: the unsent text is still there.
- [x] Type in a blank new chat under agent A, switch to agent B, then back
      to A: the draft comes back for A only.
- [x] Open a saved chat, close all chat windows, then open chat from the
      dock or the global hotkey: that chat reopens (once). Doing it again
      with no chat closed in between gives a blank chat.
- [x] Open a project's page, then pick an agent from the toolbar (including
      the one already active): the project page closes and the chat shows.

## 5. Chat saving

- [x] **(paid)** Start a reply that takes a while. While it is still
      streaming, rename the chat in the sidebar (or pin/archive it).
- [x] After the reply finishes, quit and relaunch: the chat has the new
      name **and** the full last reply.

## 6. Schedules

- [x] **(paid)** On a schedule, press **Run Now**, then press it again
      while it is still running: the second press says it is already
      running; only one run happens.
      - Rosy: I can't actually press "Run now" because the button becomes inactive when it's runnin. A win is a win, though.
- [ ] **(paid, optional)** Create a daily schedule a couple of minutes
      ahead. After it fires once, quit and relaunch: it does not fire again
      for the same day.

## 7. Watchers

- [x] **(paid, optional)** Trigger a watcher: its chat shows your watcher
      instructions only, not "Changes were detected in the watched
      folder…" or the "If all files are already properly organized…"
      footer.
      - Rosy: Little detail: both the toast and the menu bar icon popu say "CHecking"instead of "Checking"

## 8. Memory

- [x] **(paid)** Normal distillation still works with your usual Memory
      model.
- [ ] **(paid, optional)** In Settings, set the Core Model to a model id
      no provider serves (then set it back afterwards). Trigger
      distillation: it completes using your chat model, and Memory
      diagnostics show the chat model was used.

## 9. Credits, Router and prompt caching

- [x] Credits opens without errors and old activity rows are intact
      (ledger upgrade check).
      - Rosy: Warning! The "Recent activity" box has a button all in white.
- [x] **(paid, optional)** In one chat on the Router with an OpenAI-backed
      model, send two or three messages. After the usage list refreshes,
      the Credits usage center shows a **Cached input** figure and rows
      show "N cached". If it never appears, record the model used; not
      every upstream model caches.
- [x] A DeepSeek or other non-allowlisted provider chat still works
      normally (no new request fields are sent there).

## 10. Models

- [x] **(optional, Codex sign-in)** The Codex model list includes
      `gpt-6-astra` and `gpt-5.6` variants when the catalog offers them.
- [x] **(optional)** For a GPT-6 model, the reasoning options are Low,
      Medium, High and Extra High (no Minimal).
      - Rosy: Warning! The "Thinking" does not appear anymore - but I guess it's because newer models no longer expose their reasoning
- [ ] **(paid, optional)** With an OpenAI reasoning model (o-series or
      GPT-5) as Core Model, chat titles generate without a "temperature"
      error.
      - Rosy: These models are no longer avialable

## 11. Themes

- [ ] In the theme editor, drag the colour picker: it moves smoothly and
      does not jump, even for dark or grey colours.
      - Rosy: Warning! The theme editor window has a lot of buttons with text in white, pickers that do not display text, and toggles that become almost invisible when the window is inactive.
- [ ] Type a hex value slowly (`#FF00` … `#FF0000`): the colour does not
      reset while typing, and leaving the field with an incomplete value
      restores the previous colour.
      - Rosy: Warning! The colour changes as I type it's number, is that what's supposed to happen? Also, there's no blinking indicator that text is being edited.
- [x] Set a colour with transparency (for example `#FF000080`), save,
      reopen the editor: the same colour and transparency come back.
- [x] Edit the Raw JSON, then change a control: a stale-JSON warning
      appears instead of silently losing either change.

## 12. Attachments and links

- [x] The attach picker accepts a `.md` and a `.txt` file.
      - Rosy: It also accepts PDFs.
- [x] **(paid)** Send a message with an attached document, quit and
      relaunch, reopen the chat and send a follow-up: the model can still
      see the document's text.
      - Rosy: Warning! When I send the message with the attachment, the little bubble with the attachment above the message does not display any icon, although it has the exact space for displaying an icon
- [x] Click a link in a chat reply: it opens without the app freezing.
- [x] Select text in a long reply: no freeze.

## 13. Folders

- [x] Pick a working folder with the folder chip, then right-click the
      chip: **Recent Folders** lists it (and earlier picks, up to five).
- [x] Choosing a recent folder switches to it.
- [x] Rename or move one of the listed folders in Finder, then choose it:
      a "Folder not found" message appears and it drops off the list.

## 14. Settings and windows

- [x] Settings opens fully on screen. **(optional)** With a scaled display
      (System Settings → Displays → Larger Text), both the Settings and chat
      windows fit and the composer is visible.
- [x] Creating an agent: type a name, open the model picker, click **Add
      Provider**: a "Leave without creating this agent?" warning appears;
      **Keep Editing** keeps your draft.
- [ ] Settings → General → Chat → Typing → **Check Spelling While Typing**: when on,
      misspelled words in the chat input are underlined with right-click
      suggestions; nothing is corrected automatically. Turning it off
      removes the underlines.
      - Rosy: Warning! There are buttons and text not showing in the Settings -> General window
- [x] **(paid, optional)** Ask the Orchestrator how to add a Knowledge
      collection: if it quotes a shortcut, it is **⌘,** (Settings…), never ⌘⇧M.

## 15. Regression spot checks

- [x] **(paid)** A normal DeepSeek chat, a Router chat, and one tool call
      work as before.
- [x] **(paid)** The Orchestrator can still list its admitted targets and
      delegate one bounded task.
- [ ] Deleting a chat still removes it for good (it does not come back
      after relaunch).

## Result

**2026-09-26, candidate `1.0.56` (`57`) on Rosy.** Every behavioural change in
the three batches passed where it was exercised: update check from launch, one
approval panel at a time, drafts and chat reopen, chat saving during a stream,
Run Now single-flight (the button disables while running, which is stronger
than the planned "already running" message), watcher framing, Memory
distillation, the Router ledger upgrade, **prompt caching** (Router Venice
`qwen-3-8-max` rows show "N cached"), the GPT-6 reasoning options, theme
transparency and stale-JSON warning, attachments across relaunch, links and
selection without freezes, Recent Folders, Settings fit, the Add Provider
warning, the ⌘, answer, and the regression spot checks.

Not exercised (optional or unavailable): §3 MCP tools, the daily-schedule
relaunch check, the Core Model fallback, the reasoning-title check (the old
OpenAI reasoning models are gone from Rosy's providers), and deleting a chat.

Failures, all Ventura rendering rather than behaviour:

- Settings → General: the Capability Search segmented picker was blank and
  the Tools / Memory / Clipboard / Chat Titles / Greetings checkboxes had no
  labels, so the spell-check toggle could not be tested.
- Credits → Recent activity: the **Export diagnostics** button was a blank
  white box.
- Theme editor: white button text, blank Syntax Theme and font menus, switches
  near-invisible when the window is inactive, no text caret in the hex fields.
- Sent document chips (`.txt`/`.md`) had an empty icon slot.
- GPT-6 answers showed no Thinking.

Notes that need no code change: "CHecking" in the watcher toast and menu is the
watcher's own name (rename it in Watchers). The hex field changing colour while
typing was by design (any complete 3-, 6- or 8-digit value applied), but it is
now tightened below. The attach picker also accepting PDFs is expected.

Root causes and repairs are recorded in `UPSTREAM_SYNC.md` → "Ventura
themed-control sweep". The Sparkle file found on the Desktop
(`sparkle_sig.txt`) is the **1.0.1 release signature**, not the old private key;
the `bYYJJqFx…` key stays in use.

## Follow-up retest (next candidate)

Candidate `1.0.57` (`58`), built from `5132047c8` on 2026-09-26:
`build/rosy-deploy/Osaurus-Intel-RC-VenturaControls-2026-09-26.zip` (58 MB),
SHA-256 `6a89f273ec28135bf05bae3cc6a4deda3219a782fc42f0ef9250621a2fdc27b4`.
Round-trip checked as for `57` (ZIP valid, thin x86_64, macOS 13.0, canonical
root, `bYYJJqFx…` key, six symlinks, strict codesign). Gate: 1,164 tests in 179
suites, x86_64 build, no new missing localization keys. The next public release
needs `BUILD_NUMBER` ≥ 59.

- [ ] Settings → General: Capability Search shows Off/Default/… segments with
      readable text; the five checkboxes show their labels and tick marks.
- [ ] Settings → General → Chat → Typing → **Check Spelling While Typing**
      (the §14 item that could not be tested).
- [ ] Every Settings switch stays visible (accent when on, grey track when
      off) after clicking into a chat window so Settings is inactive.
- [ ] Settings → Tools: each tool's Auto / Ask / Deny control is readable.
- [ ] Credits → Recent activity: **Export diagnostics** has a visible label.
- [ ] Theme editor: Cancel / Save / Replace Image / gradient buttons readable;
      Mode, Background and Fit segments readable; Syntax Theme and font menus
      show the current value; switches visible when the editor is inactive.
- [ ] Theme editor hex field: a caret blinks while editing. Typing `#FF0000`
      no longer flashes yellow at `#FF0`; typing `#F00` then Enter applies it.
- [ ] Send a `.txt` and a `.md` attachment: the chip shows a document icon.
- [ ] **(paid, optional)** GPT-6 via Codex without touching the reasoning
      picker: a Thinking section appears. If not, pick Medium explicitly and
      try again, and record both results.
- [ ] Spot check a few icons that were swapped for Ventura-safe symbols:
      Permissions → Accessibility, Identity keys, Agent network/sandbox rows,
      theme editor image buttons, Credits diagnostics.
- [ ] Delete a chat, relaunch: it stays deleted (carried over from §15).

## Private agent database (B4/B5 Release 1)

Added 2026-09-28; needs a candidate built after `5c1fa2778`. Details are in
[`AGENT_DATABASE_INTEL_PLAN.md`](AGENT_DATABASE_INTEL_PLAN.md). Use a **test
agent** (create one, for example "Librarian") so nothing important is touched.
Items marked **(paid)** send real provider requests.

Setup and switches

- [ ] Right after installing, every existing agent shows the Database ability
      **off**, even one that had it on before (one-time reset).
- [ ] Test agent → Abilities → Autonomy & Data → **Database** on: a note says
      the table layout and any rows the agent reads or writes go to its cloud
      provider. Configure → **Private Database** shows the same state.
- [ ] The built-in agent's Database tab says it has no private database, and
      its Database rows cannot be switched on.
- [ ] Test agent → Database tab: Overview / Tables / Saved Views / History
      appear. Turning the ability off shows "Give this agent its own database";
      **Enable Database** there turns it back on.

The agent at work

- [ ] **(paid)** "Create a table for books I've read: title, author, rating."
      (It may confirm the columns first.) Tables lists `books`, and Overview
      shows it.
- [ ] **(paid)** Add three books in one message: they appear in Tables without
      reopening the tab.
- [ ] **(paid)** "Which books did I rate 5?" gets the right answer.
- [ ] **(paid)** Ask it to delete one book: Tables → **Deleted** shows it. Ask
      it to restore the book: it is back under **Active**.
- [ ] **(paid)** Ask it to save a view called "Top rated": Saved Views lists
      it. Pin it and it appears on Overview.
- [ ] **(paid)** Ask it to use raw SQL to change every rating by one author.
      An **approval panel** appears: Deny leaves the data unchanged, and a
      second try with Allow changes it.
- [ ] **(paid)** With the ability **off**, ask it to list its tables: it has
      no database tools (says it can't) and nothing changes.

History and editing

- [ ] Edit a cell yourself in the Tables grid: the value saves. History →
      **Chat & manual edits** lists that edit and the agent's chat changes.
- [ ] **(paid)** Give the test agent a schedule whose instructions add a row
      (for example "Add a book titled Scheduled Test by Rosy, rating 3"), then
      press **Run Now**. History shows a **Schedule** run, and selecting it
      shows that insert.

Files: import and export (Release 2)

- [ ] In the test agent's Tables tab, **Import** (down-arrow button) a small
      `.csv`: the rows land in the selected table, and a banner reports how
      many. Dragging a `.json` or `.xlsx` file onto the Tables screen does the
      same.
- [ ] **Export** (up-arrow button) saves a CSV of every matching row, not just
      the rows on screen. Open it in Numbers or TextEdit.
- [ ] **(paid)** Choose a working folder with the chat's Folder button, put
      `books.csv` in it, and ask the agent to import it into a table: one tool
      call, and the rows appear in Tables.
- [ ] **(paid)** Ask it to export the top-rated books to `top.xlsx` in the
      working folder: the file opens in Numbers or Excel with numbers as
      numbers.
- [ ] **(paid)** Ask it to export to a file that already exists: it refuses
      unless told to overwrite.
- [ ] **(paid)** With no working folder selected, ask it to import a file: it
      asks you to pick a folder instead of failing silently.

Agent bundles (Release 3)

- [ ] Database → Overview → **Export Bundle**: choose a folder and a
      passphrase (8+ characters, typed twice). A `.osaurus-agent` file appears
      there. The passphrase fields and buttons are readable, with a blinking
      cursor.
- [ ] **Import Bundle** with a wrong passphrase: a clear "wrong passphrase"
      error, and nothing changes.
- [ ] Import it with the right passphrase: the review shows the agent's name,
      table and view counts, "Replaces your existing agent …" (because it
      still exists), and what it arrives with (for example "Database is on").
      **Discard** changes nothing.
- [ ] Delete the test agent, then import the bundle and **Activate**: the
      agent comes back with its tables, rows and saved views.
- [ ] **(optional)** Copy the bundle to another Mac (M4) and import it there:
      same result.

Deleting and persistence

- [ ] Quit and relaunch: tables, rows, saved views and History are intact.
- [ ] Overview → **Delete All Data…** asks for confirmation. After confirming,
      tables and History are empty, and the agent can create a new table.
- [ ] Delete the test agent: no error. **(optional)** Its folder
      `~/.osaurus/agents/<id>/` is gone.

Ventura rendering

- [ ] Tables grid, the Rows/Columns and Active/Deleted/All controls, all
      buttons, the Saved Views list and the History split view are readable,
      with no blank icons or white-on-white text, also after clicking into a
      chat window so Settings is inactive.

- [ ] **(optional, back up `~/.osaurus` first)** Settings → Storage → rotate
      the storage key while the test agent's database is open: rotation
      succeeds, and the Tables tab still reads the data afterwards.

## Settings search (upstream #49)

Added 2026-09-28; needs a candidate built after this commit.

- [ ] Type "spelling" in **Search Settings**: a results page lists **Check
      Spelling While Typing** under General. Click it: the General page opens,
      scrolls to that switch, and it glows briefly. The search box clears.
- [ ] Try "hotkey", "temperature", "recovery phrase", "api key", "toast": each
      lists sensible results grouped by page, and clicking one opens the right
      page.
- [ ] A nonsense word shows "No settings match …".
- [ ] While results are showing, clicking a page in the sidebar leaves search
      and shows that page.
- [ ] Results and glow read well on Ventura (no white-on-white text).

## Agent descriptions (upstream #157/#158)

- [ ] Agents → any custom agent → Configure: with an empty description, a hint
      explains why it helps. **(paid)** **Suggest from instructions** fills the
      field with a one-line purpose you can edit; it saves like typed text.
- [ ] With empty instructions, the Suggest button is disabled.
- [ ] Create a new agent: the sheet has an optional **Description** field
      (with the same Suggest button), and creating without one still works.
- [ ] Orchestrator → Delegation: allowed agents show their description, or an
      orange "No description yet" note.
- [ ] **(paid)** Ask the Orchestrator which agent suits a task that matches
      one agent's description: it picks that agent (or says none fits).

## Audit leftovers (#49, #68, #25) and Duplicate

- [ ] **(paid)** Ask the Orchestrator "where do I turn on spell check?": it
      answers with **General › Chat › Check Spelling While Typing** (and ⌘,),
      not a made-up menu.
- [ ] **(paid)** Ask the Orchestrator to change its own settings: the review
      appears **centered** with the chat dimmed behind it; Esc cancels and
      Return applies.
- [ ] Chat with a custom agent, pick a folder, right-click the folder chip:
      **Use as Default for <agent>**. Start a new chat with that agent: it
      opens in that folder. A new chat in a project with its own folder uses
      the project's folder instead.
- [ ] Agents › Configure › **Default Working Folder** shows the same folder;
      Choose… and Clear work, and "Stop Using a Default Folder" in the chip
      menu clears it.
- [ ] Agents → a card's **Duplicate**: the copy really appears (before this
      fix it said "Duplicated as …" but saved nothing).

## Context compaction (upstream #136)

- [ ] **(paid)** In a long chat, type `/compact` (or right-click the token
      counter › **Compact Conversation**): a toast says how many earlier
      messages were compacted and roughly how many tokens were freed. The
      chat on screen doesn't change, and the token counter drops.
- [ ] **(paid)** Ask about something from early in the chat: the model still
      knows the gist (from the summary).
- [ ] Quit and relaunch: the compacted chat keeps its lower token count.
- [ ] **(paid, optional)** Set Settings › General › Chat › Context Length
      low (for example 8,000), chat until the orange "This chat is getting
      long…" notice appears above the composer, and press **Compact**. Reset
      Context Length afterwards.
- [ ] A short chat (one or two exchanges) says there's nothing to compact yet.

## Rich folder formats (upstream #91)

Use a chat with a working folder (Folder button) and any tool-capable model.
All items are **(paid)**.

- [ ] "Write a short meal plan to plan.docx": a real Word file appears and
      opens in Pages/Word with headings and bullets. Same for plan.pdf.
- [ ] "Put this shopping list in list.xlsx: …": opens in Numbers/Excel with
      numbers as numbers.
- [ ] "Read report.pdf / slides.pptx / budget.xlsx and summarize": the agent
      reads the actual content (no pandoc or "I can't read binary files").
- [ ] Put a screenshot of some text (or a scanned PDF) in the folder and ask
      what it says: the text is recognized.
- [ ] "Find 'lentils' in my folder": matches inside Word/PDF files show a
      page or paragraph.
- [ ] Ask for a PowerPoint: it explains it can't make .pptx and offers a
      .docx/.pdf outline instead.
- [ ] Ask it to overwrite list.xlsx, then undo the file change: the original
      workbook comes back intact.

## Native Apple apps, Release 1

Use a **test agent** (never the built-in one) and a tool-capable model. Items
that talk to the model are **(paid)**. Use a throwaway calendar/list or
delete what you create afterwards.

- [ ] Agents › your test agent › Overview: an **Apple Apps** section lists
      Calendar, Reminders, Contacts, Notes and Shortcuts with switches that
      render on Ventura (not blank). The built-in agent shows a note instead.
- [ ] Switch on Calendar: macOS asks for Calendar access (once). If you deny
      it, the row says Osaurus doesn't have Calendar access, and **Allow
      Access…** opens the system prompt or System Settings.
- [ ] **(paid)** "What's on my calendar tomorrow?": the agent lists real
      events with the right day (no approval card for reading).
- [ ] **(paid)** "Add 'Dentist' next Tuesday at 3pm": an approval card
      appears before anything is created; after Allow, the event is in
      Calendar at the right time and the agent repeats the title and time.
- [ ] **(paid)** Ask it to delete that event: the card appears and has **no
      Always Allow** button. Ask it to delete another one: the card appears
      again.
- [ ] **(paid)** Reminders: "remind me to buy lentils tomorrow" (approval
      card), then "mark it done".
- [ ] **(paid)** Contacts: "what's my own phone number?" / look someone up.
- [ ] **(paid)** Notes: "make a note called Pantry with rice and lentils":
      macOS asks once to let Osaurus control Notes; the note appears.
- [ ] **(paid)** Shortcuts: "list my shortcuts", then run a harmless one
      (approval card first).
- [ ] Switch Calendar off and ask about your calendar again **(paid)**: the
      agent no longer has calendar tools (it says it can't, instead of
      calling one).
- [ ] Quit and relaunch: the switches keep their state.
- [ ] If you ever installed the old osaurus-tools Calendar/Reminders/
      Contacts/Notes plugins: after the first launch a toast says they're
      built in now, agents that used them already have the app switched on,
      and the toast does not come back on the next launch.

## Native Apple apps, Release 2 (Mail, Maps & Location, Music)

Same test agent. Items that talk to the model are **(paid)**. Mail sends go
to a real address, so use your own.

- [ ] Overview › Apple Apps now also lists Mail, Maps & Location and Music.
- [ ] Switch on Maps & Location: macOS asks for Location access and the app
      waits for your answer. If you already denied it, **Allow Access…**
      opens System Settings › Location Services.
- [ ] **(paid)** "Where am I?" and "How long to drive to <a nearby place>?"
      return sensible answers.
- [ ] **(paid)** "Find cafés near <a place in your city>": results are local
      (not in another state). Ventura has no strict region option, so this
      checks the Intel distance filter.
- [ ] **(paid)** Mail: "list my last 5 emails" (macOS asks once to let
      Osaurus control Mail), then "draft a reply to the newest one": an
      approval card appears, then a draft opens in Mail and nothing is sent.
- [ ] **(paid)** "Send a test email to <your address>": the card appears and
      has **no Always Allow**. Choose Always Allow on a later *draft*, then
      ask it to send one: the send still shows a card.
- [ ] **(paid)** Music: "what's playing?", "pause", "play <a playlist>"
      (macOS asks once to let Osaurus control Music; changes ask first).
- [ ] If the old osaurus-tools Mail/Maps/Music plugins were installed: one
      toast after the first launch names only the new apps; agents that
      used their tools have them switched on.

## Native Apple apps, Release 3 (Messages)

Same test agent. Items that talk to the model are **(paid)**. Send only to
yourself (your own phone number or Apple ID email).

- [ ] Overview › Apple Apps now lists all nine apps, including Messages.
- [ ] Switch on Messages without Full Disk Access: the row says Osaurus
      doesn't have Full Disk Access yet, and **Allow Access…** opens System
      Settings › Privacy & Security › Full Disk Access. Add Osaurus there
      (macOS may ask to quit and reopen it).
- [ ] **(paid)** "Show my latest conversations" and "any unread messages?"
      return real conversations (no approval card for reading).
- [ ] **(paid)** "Text <yourself>: test from Osaurus": macOS asks once to
      let Osaurus control Messages, then an approval card with **no Always
      Allow** appears; after Allow, the message arrives.
- [ ] **(paid)** Ask it to send a second message: the card appears again.
- [ ] If the old osaurus-tools Messages plugin was installed: one toast after
      the first launch names Messages; agents that used it have Messages
      switched on.

## Upstream batch 2026-09-29

Use a **custom test agent** and a tool-capable model. Items that talk to the
model are **(paid)**.

- [ ] **(paid)** New chat with **no** folder: "Write a short packing list to
      packing.md". The folder picker opens as a sheet on the chat window and
      its message is the agent's reason. Pick a throwaway folder: the chat
      continues on its own, the file appears, and the folder chip shows it.
- [ ] **(paid)** Same again but press **Cancel**: the agent says no folder
      was attached and gives the list in the chat instead (no loop of
      pickers). The Orchestrator (built-in agent) never opens the picker.
- [ ] **(paid)** With a folder: ask it to change one line of a file that
      uses tabs, phrasing the old text with spaces: the edit applies, the
      tabs stay tabs. Ask it to replace a word that appears several times:
      it either asks for more context or uses "replace all".
- [ ] **(paid)** Put a Windows-style (CRLF) text file in the folder and ask
      for line 10: the agent quotes the same line your editor shows as 10.
- [ ] Every finished reply's stats row starts with "Worked for …" (for
      example "Worked for 8.4s"); a reply with tool steps counts all of them.
      Old chats show it too after relaunch.
- [ ] Scroll up during a long reply and wait for it to finish: the view
      stays where you were reading (no jump to older messages).
- [ ] In a very long chat (100+ messages) the collapsed minimap on the right
      fits without being cut off; hovering still expands it into the list.
- [ ] Settings › Server › Advanced HTTP › Max Request Body (MB): select the
      value and type `0`, then `64`. The field shows what you typed while
      editing (it used to snap to the clamped value), and after leaving it
      shows the saved number (`64`; a lone `0` becomes `1`). Put the old
      value back afterwards.

## Agent-loop tools (todo, complete, clarify, current time)

Custom test agent with tools on and a tool-capable model; all **(paid)**.

- [ ] "Plan a three-day trip to Lisbon, step by step": a checklist appears
      above the composer and its boxes tick as the agent works; it answers
      once at the end (no loop of checklist rewrites).
- [ ] "Help me pick a laptop — ask me what you need to know first": a
      question card with option chips appears at the bottom; picking a chip
      (or typing an answer) continues the chat with that answer.
- [ ] "What's the date and time right now?": correct local date/time and
      time zone.
- [ ] Re-test `prompt_working_folder` from the "Upstream batch 2026-09-29"
      section: the picker must now actually open (the first build refused).
- [ ] Turn the agent's Tools off: none of these appear, and the agent just
      answers in text.

## Self-scheduling

Custom test agent, tools on, a tool-capable model; model items are **(paid)**
and each self-scheduled wake is another paid run.

- [ ] Agents › test agent › Overview › Autonomy & Data: **Self-scheduling**
      is a switch (not "unavailable"). Turning it on asks once for macOS
      notification permission; Configure › Scheduling then shows Ambient,
      Reactive and Project cards with Ambient selected. The built-in agent
      shows a note instead of a switch.
- [ ] Pick **Reactive** (as often as every 5 minutes). **(paid)** In a chat:
      "In 5 minutes, check the time and send me a notification with it."
      The Next Run panel at the top of the agent shows the scheduled wake.
- [ ] About 5 minutes later a new background run appears for the agent and
      a macOS notification "<agent> · …" arrives; clicking it opens the agent.
- [ ] Schedule another wake, then turn Self-scheduling **off**: the pending
      wake disappears from the Next Run panel and never runs.
- [ ] With the switch off, **(paid)** asking the agent to schedule itself: it
      says it can't (the tools aren't offered).

## Agent description filler (opt-in)

- [ ] Settings › General › Chat › **Agent Descriptions**: "Fill in missing
      agent descriptions" is **off** by default.
- [ ] With it off, create an agent with instructions but no description:
      its card says "No description" and nothing is generated.
- [ ] **(paid)** Turn it on and save: within a few seconds that agent's card
      shows a one-line purpose (the description field itself stays empty).
      The Orchestrator's delegation settings list shows the same purpose.
- [ ] Type your own description: the card shows yours. Clear it again: the
      generated purpose returns without a new request. Edit the instructions:
      **(paid)** a new purpose replaces the old one.

## Chat export

- [ ] Right-click a chat in the sidebar (and also its "…" button): **Export…**
      is back, between Change Project and Archive.
- [ ] Export as **Markdown**, **PDF** and **Zip**: each opens a save panel;
      the files open in TextEdit/Preview/Finder and contain the conversation,
      including tool calls. The zip also carries any attachments.
- [ ] On the options page, turn on timestamps and token usage: the Markdown
      shows times and "tok / tok/s" next to replies.

## file_copy

With a working folder, **(paid)**:

- [ ] "Make a copy of report.pdf called report-draft.pdf": the copy opens in
      Preview and is identical; the agent used `file_copy` (not `cp`).
- [ ] Ask it to copy another file over an existing one: it asks/uses
      overwrite; then undo the file change: the original file comes back.

## In-place document editing

Working folder with a Word file, a spreadsheet, a slide deck and a PDF
(make them with the agent if needed). All **(paid)**.

- [ ] "In plan.docx, change Q3 to Q4 everywhere": the file keeps its fonts,
      headings and images; only the text changed. Undo the file change: the
      original returns.
- [ ] "Show me the structure of budget.xlsx" then "set B2 to 1200 and B3 to
      =B2*1.1": the workbook opens in Numbers/Excel with the new value and a
      working formula.
- [ ] "Make a 3-slide deck about pantry planning as deck.pptx": it opens in
      Keynote/PowerPoint with 3 slides. Then "change slide 2's title to
      Shopping": only that title changes.
- [ ] PDF: "delete page 2 of report.pdf" and "rotate page 1": correct in
      Preview.
- [ ] **PDF form (important on Ventura):** a PDF with text fields, a checkbox
      and a **radio group** — "fill the form: Name Ada, Agree yes, Plan Pro":
      open it in Preview and check the **radio button** shows Pro selected
      (macOS 27's PDFKit loses it; Ventura's may not). Note the result.
- [ ] Ask for a preview first ("dry run"): nothing changes until confirmed.

## Voice

Manual: [`VOICE_INTEL.md`](VOICE_INTEL.md). Use headphones for the speech
checks. Items marked **(paid)** use the chat model.

**First, the unknown (please record the answer):**

- [ ] Voice → Recognition: allow Speech Recognition when macOS asks. Note
      which languages show **"On this Mac"** (at least English and German).
      If none do, note it: voice then needs *Use Apple's servers when needed*
      and VAD Mode stays unavailable — both are expected in that case.

Setup and settings:

- [ ] The sidebar lists **Voice** under General (after Settings), and it opens.
- [ ] Setup tab: Microphone → Grant, Speech Recognition → Allow; both tick.
      Tap the big mic, say a sentence: the text appears live. The footer says
      "All processing happens on your Mac" (or, with Apple's servers on,
      "Speech is sent to Apple for recognition").
- [ ] Recognition tab: switch the language to German, speak German, then back.
      Turning *Use Apple's servers when needed* on/off changes the status line.
- [ ] Audio Input: pick another microphone (or System Audio with Screen
      Recording allowed); dictation still works.

Chat microphone:

- [ ] In a chat, tap the mic, speak, pause: the countdown appears and the
      message sends by itself **(paid)**. Manual stop mode: it waits for Stop.
- [ ] Deny microphone access once (System Settings) and tap the mic: the
      "microphone access" alert explains how to fix it; re-allow and it works.

Transcription Mode (dictate anywhere):

- [ ] Speech To Text tab: turn on Transcription Mode, set a hotkey, allow
      Accessibility when asked. In TextEdit press the hotkey, speak, pause: the
      text is pasted into TextEdit. Esc cancels without pasting.
- [ ] *Clean Up Transcription* is **off** by default. Turn it on and dictate
      "uh I I went to the store" **(paid)**: the pasted text is tidied. Turn it
      off again.

VAD Mode (wake word):

- [ ] VAD Mode tab: enable it for one agent. Close **all** chat windows, say
      "Hey <agent name>, …": that agent's chat opens and listens. Opening a
      chat window yourself pauses listening; closing the last one resumes it.
- [ ] With Apple's servers as the only option for the language, VAD Mode
      refuses to start and says why.

Speaking:

- [ ] Voice → Text To Speech: engine *On This Mac (System Voices)*, voice
      *Automatic*; Preview plays. Change voice and speed; Preview follows.
- [ ] Speaker button on a German reply and on an English reply: Automatic picks
      a matching voice for each. Tap again to stop.
- [ ] Agent → Configure → Voice: turn on Auto Speak and pick a voice; the next
      reply is read in that voice **(paid)**.
- [ ] Agent → Abilities → Output → **Speak Tool** on, then "read your answer
      aloud" **(paid)**: the `speak` call shows a spinner while it plays and a
      check after. With the switch off the agent has no speak tool.
- [ ] Optional, if you run a TTS server (e.g. openai-edge-tts in Docker):
      engine *OpenAI-Compatible Server*, Test Connection → Connected, Preview
      plays.
- [ ] Quit Osaurus while something is playing or the mic is on: it quits
      cleanly and the mic indicator goes off.

## Automatic tool discovery

Manual: [`TOOL_DISCOVERY_INTEL.md`](TOOL_DISCOVERY_INTEL.md). Needs at least
one plugin (osaurus-tools) or MCP provider connected. All **(paid)**.

- [ ] Agent → Tools: **Auto-discover relevant capabilities** on. Ask something
      a plugin/MCP tool answers (e.g. "what's the weather in Lisbon?" with a
      weather tool): the chat shows a `capabilities` call, then the real tool
      call, then the answer — in one turn.
- [ ] Ask "what tools can you load?": it answers from its Enabled capabilities
      list (or a bare `capabilities` call) without inventing names.
- [ ] Next message in the same chat uses that tool again without another
      `capabilities` call (it stayed loaded).
- [ ] Turn a tool off in that agent's Tools list, then ask for it in a new
      chat: it is not loaded, and the agent says it isn't enabled.
- [ ] Switch the agent to Manual (Auto-discover off): the enabled tools are
      used directly, no `capabilities` call.
- [ ] The Orchestrator (built-in agent) behaves as before.
- [ ] Skills: Skills tab → create a skill ("Always answer in haiku"). In chat
      type `/` — the skill is listed; pick it and send: the reply follows it.
      With Auto on, ask for something the skill covers: the agent may load
      `skill/<name>` and follow it.

## Knowledge writing

Manual: [`KNOWLEDGE_WRITE_INTEL.md`](KNOWLEDGE_WRITE_INTEL.md). Use a test
collection folder (a copy, not your real notes) granted to a custom agent.
Items marked **(paid)** use the chat model.

- [ ] "Add a document how-to-bake.md with a short recipe" **(paid)**: the
      approval card lists the path as a new document with a diff (not raw JSON)
      and is wide enough to read. Allow: the file appears in the folder and the
      agent can find it with a search.
- [ ] "In how-to-bake.md change 200°C to 180°C" **(paid)**: it uses
      `edit_knowledge`; the card shows a one-line diff; only that line changes.
- [ ] Deny a write on the card: nothing changes and the agent says so.
- [ ] "Delete how-to-bake.md" **(paid)**: the card appears and has **no**
      Always Allow; after allowing, the file is gone.
- [ ] Knowledge → a **History** tab has appeared, listing those runs. Revert the
      edit: the file returns to 200°C. Revert the delete: the file is back.
- [ ] Edit a file by hand after an agent wrote it, then try to revert that
      agent write: it refuses and says the document changed.
- [ ] Folder watcher: edit or add a markdown file in the collection folder with
      another app; within ~10 s a search finds the new text (no Re-index click).
- [ ] An agent without a grant to the collection cannot write to it.
- [ ] Relaunch: History is still there.
- [ ] Tickets: ask the agent to "flag pantry.md as out of date: prices changed"
      **(paid)**. Knowledge shows it under **Curation**. **Fix in a chat** opens
      a chat with the briefing filled in; send it and approve the edit. Then
      **Dismiss** another ticket: it disappears.
- [ ] Clickable paths: ask "which document covers soup?" **(paid)**; a path in
      the reply (like `Recipes/soup.md`) is underlined. Click opens it;
      right-click shows Open / Open With / Show in Finder / Copy Path.
- [ ] Git (only if you have a collection folder that is a git repo): its card
      shows a **git** label and **Sync**. Sync reports "up to date" or what
      changed; with no network it says it needs attention instead of hanging.
- [ ] Types: a collection with subfolders (e.g. `recipes/`, `notes/`) — ask
      the agent to list documents of type `recipes` **(paid)**; files without a
      frontmatter `type` in that folder are included.
- [ ] Upgrade: your existing collections still search normally after updating
      (the index upgrades in place; no rebuild needed).

## Upstream batch 2026-09-30

Audit: [`UPSTREAM_AUDIT_2026-09-30.md`](UPSTREAM_AUDIT_2026-09-30.md). Items
that talk to the model are **(paid)**.

- [ ] Settings › Orchestrator with at least one custom agent on a cloud model
      but **none** allowed: a warning says none of your agents is allowed and
      shows **Add all agents**. Click it: every listed agent's switch turns on.
      The warning says their models must still be admitted (the button does not
      admit models). Put your switches back afterwards.
- [ ] Search Settings for "add all agents": the result opens Orchestrator.
- [ ] **(paid)** Ask the Orchestrator "where do I turn off memory?": it quotes
      the Memory setting's path (it used to find nothing for that wording).
- [ ] **(paid)** Ask the Orchestrator to "remove every agent from delegation":
      the review card shows a red **High risk** line above the changes. Press
      **Cancel**; nothing changes.
- [ ] Open a custom agent's chat, then open a **new chat window** (menu bar or
      global hotkey): it opens on the Orchestrator, not on that custom agent.
- [ ] **(paid)** Ask the Orchestrator "make new chats open with <one of your
      agents>": the review card shows `new_chat_agent`. Apply, open a new chat
      window: it opens on that agent. Then ask it to open new chats on the
      Orchestrator again, and check a new window does.
- [ ] **(paid, only if Claude Code is set up)** A Claude Code reply that ends
      with a long paragraph shows the whole ending (the last output is no
      longer cut off when the process exits).

## Settings redesign

Manual: [`SETTINGS_REDESIGN_INTEL.md`](SETTINGS_REDESIGN_INTEL.md). Check on
Ventura in **both** light and dark themes, with the window active and inactive.

### Step 1 — grouped layout and header

- [ ] Every Settings page header: a smaller, non-rounded title with no
      separate coloured band behind it; it fades in when you open the page.
- [ ] Settings › Voice, Orchestrator, Web Search, a cloud provider's edit
      sheet: each section has a plain title **above** one rounded box, and
      the rows inside are separated by thin lines. No row text is cut off or
      overlaps its switch.
- [ ] Switches in those boxes are visible and clickable in dark mode and
      while the window is inactive.
- [ ] A switch row without a description has its title vertically centred
      with the switch.
- [ ] Header buttons that are unavailable look greyed out (for example a
      Save button with nothing to save, where a page has one).
- [ ] Search Settings for a switch inside a section (e.g. "voice input"):
      the page scrolls to it and it glows as before.

### Step 2 — General and Conversation

- [ ] The sidebar's first group reads General, **Conversation**, Voice, …;
      **Storage** is gone from it.
- [ ] General: sections General, Core Model, Notifications, a collapsed
      **Advanced** row, then Reset. There is no Save button.
- [ ] Change the global hotkey, then switch tabs and come back: it kept the
      new value, and the hotkey works. Same for Start at Login (check System
      Settings › Login Items) and the Core Model.
- [ ] Notifications: turn toasts off and on; change Toast Position; **Test
      Toast** shows a toast in the new position. Open Advanced: Default
      Timeout, Max Visible Toasts and Max Concurrent Tasks are there and take
      effect.
- [ ] Advanced › Data & Storage shows the encryption status and the backup /
      rotate actions (what the old Storage tab showed). Export a plaintext
      backup to a throwaway folder: it works as before.
- [ ] Conversation: Appearance, Behavior, Greetings, Folder Tool Permissions,
      Advanced. Every switch keeps its value after leaving and reopening the
      tab and after relaunch (compare with what General used to show).
- [ ] **(paid)** Turn **Disable Tools** on: a new chat with a folder offers
      no tools. Turn it off again.
- [ ] Greetings: the personality editor appears only while AI-Generated
      Greetings is on.
- [ ] Folder Tool Permissions: set Run Shell Commands to Deny, run a shell
      request in a folder chat **(paid)**: it is refused. Reset All to
      Default puts it back to Ask.
- [ ] Conversation › Advanced › System Prompt: with the Orchestrator's own
      prompt empty (Orchestrator › Restore Defaults), text typed here changes
      how the Orchestrator answers **(paid)**.
- [ ] Developer Tools › Server › Overview has the **Command Line Tool** card
      with a terminal icon; Install CLI reports where it installed.
- [ ] Search Settings for "temperature", "toast timeout", "backup",
      "command line": each opens the right page, expands Advanced where
      needed, scrolls to the control and it glows.
- [ ] What's New "Storage" action (if a release note shows one) opens General
      with Advanced expanded at Data & Storage.

### Step 4 — Voice tabs

- [ ] Voice tabs read Setup, **Chat Voice**, **Transcription**, Text To
      Speech, **Wake Word**, Recognition.
- [ ] Chat Voice: the switch turns the chat microphone button on and off;
      **Open Transcription** jumps to the Transcription tab.
- [ ] Transcription: Transcription Mode switch, its hotkey, and Stop Behavior
      & Cleanup (cleanup, stop mode, pause, confirmation delay, silence
      timeout). With cleanup on, the text says each transcript goes to the
      Core Model's provider. The Stop Mode picker is readable on Ventura.
- [ ] Before speech access is granted, the Transcription and Wake Word tabs
      list "Speech Recognition Allowed" and a language step (not "Speech
      Model Downloaded"); clicking them asks for access / opens Recognition.
- [ ] Text To Speech: with speech on and system voices, the Voice card shows;
      **Advanced** holds the Engine menu; choosing OpenAI-Compatible Server
      shows the server fields there, and speech still plays after switching
      back.
- [ ] Wake Word: the switch, agent list, Custom Phrase and sensitivity work
      as before VAD Mode was renamed.
- [ ] Search Settings for "wake word", "stop mode", "voice input", "tts
      engine": each opens the right Voice tab.

### Step 5 — Commands editor

- [ ] Capabilities › Commands › **New Command**: a real editor opens (icon
      grid, name, description, template), not an "Apple Silicon only" panel.
      Save a command, then use it in a chat by typing `/` and its name
      **(paid)**.
- [ ] Edit that command: **Save** stays disabled until you change something;
      the change shows in the list and in chat.

### Step 3 — Tools & MCP

- [ ] Capabilities shows **Tools & MCP** (not Tools); it opens on **Services**.
      The tabs are Services, All Tools, Plugins. An **Add Service** button sits
      in the header on Services.
- [ ] Services: your MCP services as before, with "N connected · N tools"
      beside the title; below them a **Directory** list. Search it for
      "github"; click a service: the add sheet opens straight on its setup.
      **Custom Server** opens the custom editor.
- [ ] All Tools: **Auto-Allow All Tool Calls** at the top. Turning it on asks
      for confirmation first. Below: filter menus, service cards, plugin
      cards, and a Built-in list that now includes Knowledge, Database,
      Apple apps and Orchestrator tools. Switching a tool off or changing
      Auto/Ask/Block updates just that row. Advanced diagnostics at the bottom
      exports a report file.
- [ ] **(paid)** With Auto-Allow on, a tool set to Ask runs without the card.
      Asking the agent to delete a Knowledge document **still** shows the
      card. Turn Auto-Allow off again.
- [ ] Plugins: your native plugins with Installed / Browse, update, settings
      (gear) and uninstall, without a second page title. The Plugins sidebar
      tab still works.
- [ ] **(paid)** In a chat, collapsed tool rows read "Reading a file" /
      "Read a file" (not `file_read`); expanding one shows the raw name. A
      failed call reads in the past tense as failed.
- [ ] Search Settings for "auto-allow", "add service", "mcp directory":
      each opens the right Tools & MCP sub-tab.

## Chat tabs (`W-chat-tabs`)

Manual: [`CHAT_TABS_INTEL.md`](CHAT_TABS_INTEL.md). Start from a build with a
few saved chats under two agents.

- [ ] The toolbar reads: sidebar button, agent pill, tabs, "+", Settings
      gear. With the sidebar open, the pill and tabs start at the chat
      column's left edge; hiding the sidebar slides them left. Dragging the
      sidebar wider moves them when you let go.
- [ ] Resize the window fast, narrow and wide: the tabs never draw over the
      sidebar or the gear; with many tabs a "N ▾" menu appears and lists the
      rest.
- [ ] "+" or ⌘T opens a new blank tab. Sidebar **New Chat** on a blank tab
      stays in it; on a conversation it opens a new tab.
- [ ] Click a sidebar chat: it opens in the current tab. Right-click it ›
      **Open in New Tab**: it opens in a new tab (or reuses a blank one).
      Clicking a chat that is already in another tab jumps to that tab.
- [ ] **(paid)** Send a long request, switch to another tab while it
      replies, come back: the reply kept going, and the tab's avatar showed
      a spinning ring meanwhile.
- [ ] **(paid)** Close a tab while it is still replying (×), then reopen
      that chat from the sidebar before it finishes: the reply is still
      streaming in, not frozen, and the final text is saved once.
- [ ] Pick another agent in the pill: the strip shows only that agent's
      tabs (or one blank tab). Pick the first agent again: its tabs are back
      and the blank tab you left is gone.
- [ ] ⌃Tab / ⌃⇧Tab and ⇧⌘] / ⇧⌘[ cycle through this agent's tabs only.
- [ ] Drag a tab left and right: it reorders, the others slide over.
- [ ] ⌘W closes the active tab; on the last conversation it leaves a blank
      chat; on a lone blank tab it closes the window. ⇧⌘T brings closed
      tabs back in their old place.
- [ ] Right-click a tab: Rename (the tab and sidebar update), Pin, Move to
      Project (a folder glyph appears on the tab; clicking it opens the
      project page), Export…, Archive, Delete (asks first; the tab closes),
      Close Tab, Open in New Window.
- [ ] Each tab remembers where you were reading: scroll halfway up in a
      long chat, switch tabs, come back — same place, and the text doesn't
      visibly re-wrap. A tab left at the bottom is still at the bottom.
- [ ] Open 7+ saved chats as tabs, then click the oldest: its transcript
      shows straight away (it was put to sleep to save memory).
- [ ] Rename or pin a chat in the sidebar while it is open in a background
      tab: after switching to that tab and sending, the new name/pin stays.
- [ ] Quit with several tabs open (two agents), relaunch, open chat: the
      tabs are back and the window shows the chat you were reading. Menu
      bar **Ask AI** with no window open: the tabs come back too, but you
      land in a new blank chat.
- [ ] Menu bar **Ask AI** with the window open: a new tab (or the blank one)
      opens instead of only focusing the window.
- [ ] First launch after updating from a pre-tabs build: the chat you last
      had open comes back once.
- [ ] Ventura: the tab chips, × buttons, the "+" and the overflow menu all
      render (no blank squares); right-clicking a tab shows the chat menu,
      not the toolbar's "Icon and Text" menu.

## Chat window layout (navigator + inspector)

Manual: [`CHAT_WINDOW_LAYOUT_INTEL.md`](CHAT_WINDOW_LAYOUT_INTEL.md). This
changes the chat window's look; the "Chat tabs" section above still applies,
except that agents are now picked in the sidebar, not a toolbar pill.

- [ ] Toolbar: sidebar button, tabs, then a right-panel button and a pin.
      No agent pill, no Settings gear in the toolbar.
- [ ] Left sidebar has **Agents | Projects** at the top, a count with a "+"
      (New Agent / New Project), a search field, and **Settings** at the
      bottom (opens Settings).
- [ ] Agents: one row per agent, the current one highlighted. Clicking an
      agent shows its tabs (same rules as the tabs checklist). Hover a row:
      a "+" starts a new chat with that agent in a new tab. Right-click: New
      Chat, Open Settings.
- [ ] **(paid)** While an agent replies (in any tab, or a schedule/watcher
      run), its row shows the spinning ring and "Working…"; hover shows a
      Stop button that stops it.
- [ ] Drag a custom agent row up or down: the order sticks after relaunch.
      The Orchestrator/Default stays first. On first launch of this build,
      agents you never reordered appear alphabetically.
- [ ] "+" on Agents opens Settings › Agents with the Create Agent sheet
      already open. Create an agent: its row shows a "New" pill until you
      click it.
- [ ] Projects: project rows; "+" creates a project and opens its page;
      clicking a row opens the project page; right-click: Rename, Edit
      Instructions, Delete (asks first, keeps the chats).
- [ ] Right-panel button opens **History** on the right: the current agent's
      chats, with "N chats", search, a filter button (origin, projects,
      plugins, others, archived), New Chat and Import. Clicking a chat opens
      it in the current tab; the panel stays open. Right-click a chat: Open
      in New Tab / New Window, Rename, Pin, Move to Project, Export,
      Archive, Delete. ⌘/⇧-click selects several.
- [ ] Search finds chats by words inside their messages, not just titles.
- [ ] For the Default agent, History lists every chat (as the old sidebar
      did), including old ones saved without an agent.
- [ ] Switching agents changes History to that agent's chats and clears
      its filters.
- [ ] Drag the inner edges of both side panels: they resize, the cursor
      shows left-right arrows, and the widths are kept after relaunch.
- [ ] Narrow the window with both panels open: the left sidebar steps
      aside; the sidebar button then brings it back by closing History.
      The tabs never run under either panel.
- [ ] Pin Window: the chat window stays above other apps' windows; click
      again to unpin.
- [ ] ⌘N in the chat window opens a new tab (staying in the current
      project); on the project page ⌘N keeps its menu meaning.
- [ ] ⌘B still toggles the left sidebar.
- [ ] Ventura: the lens bars, rows, search fields, filter popover and resize
      seams render and respond; no blank squares or clipped corners.
- [ ] Open a project from Projects: the middle shows the project's name,
      "N chats", New Chat and Add Chats, and its chats (search, right-click
      menu as in History). The right panel shows **Project Settings**:
      instructions (saved as you type), knowledge collections, working
      folder, shared memory, default agent. The toolbar's right-panel button
      now reads "Hide project settings"; Pin is hidden.
- [ ] Edit the instructions of project A, click project B in the sidebar,
      come back to A: A's text is intact and B's is its own (the old
      "instructions moved between projects" bug stays fixed).
- [ ] New Chat on a project page starts a chat in that project (its folder
      and default agent apply). Add Chats moves existing chats in.
- [ ] The project's "…" menu renames and deletes (delete asks and keeps
      the chats).
- [ ] **(paid)** With a chat window open, let a schedule or watcher run
      (Run Now works): a tab for it appears under its agent without taking
      focus; that agent's sidebar row shows the working ring. Click the
      agent: the run's tab is there, streaming.
- [ ] **(paid)** Close the run's tab while it runs: it keeps running (ring
      stays, menu-bar card updates). Reopen it from History: the reply is
      still streaming in. After it finishes, closing its tab is just
      closing a chat.
- [ ] **(paid)** The menu-bar card's run row (or a notification's View)
      jumps to the run's tab instead of opening another window.
- [ ] Delete a running scheduled chat from its tab's right-click menu: the
      run stops and the chat is gone.
- [ ] First chat window after updating: a three-step tour spotlights the
      sidebar's Agents | Projects bar, the tabs, then the right-panel button.
      Next / Back / Done work; Esc skips; it never comes back on its own.
      It waits if a dialog is open.
- [ ] Help ▸ **Chat Layout Tour** replays it.
- [ ] A new chat window opens filling the screen under the pointer; resize
      it, close it, open another: the new one uses your size. A second
      window cascades and stays on screen.
- [ ] Full screen (green button): the toolbar is replaced by a themed row
      with the sidebar button, tabs and the right-panel/pin buttons; no grey
      system strip. Leaving full screen brings the normal toolbar back.


## Per-chat file history (`W-file-history`)

Manual: [`FILE_HISTORY_INTEL.md`](FILE_HISTORY_INTEL.md). Use a throwaway
working folder (a copy, not real work). Items marked **(paid)** need a model
call.

- [ ] **(paid)** In a chat with a working folder, ask the agent to create a
      file, edit it, and copy it. The right-panel button shows a count; open
      the panel: **File Changes | History**, File Changes lists three
      entries under your message ("Write file", "Edit file", "Copy file").
- [ ] Expand an entry, then a file: the diff shows added/removed lines with
      the changed words highlighted. "Open before / Open after" open the
      versions in their default app. For a .docx or .xlsx the diff says
      "Showing changed paragraphs/cells".
- [ ] **Files** chip: one row per file with Created/Modified/Deleted; hover
      shows Reveal in Finder and Revert File.
- [ ] Revert one entry: the file goes back, the entry reads "Reverted", a
      toast offers **Undo**; Undo puts the change back.
- [ ] Revert All: a dialog lists every file with what will happen ("back to
      before this chat", "will be deleted"); confirm, and the folder matches
      how it was before the chat. Folders the chat created are removed too.
- [ ] Edit one of the agent's files yourself (TextEdit), then Revert All:
      the dialog flags it "edited since" and offers Skip Edited Files /
      Overwrite Edited Files. Skip leaves your edit; Overwrite replaces it
      and can still be undone.
- [ ] Roll Back to Before This (on an older entry) undoes it and everything
      after it.
- [ ] **(paid)** Ask for a shell command that moves or deletes a file
      (`mv a.txt b.txt`, `rm`): after approving shell, the tool row shows
      "N files changed"; clicking it opens File Changes on that entry, which
      shows the rename. Revert brings the file back.
- [ ] **(paid)** Under the agent's reply: "N files changed · View changes"
      opens File Changes on the first change of that reply.
- [ ] **(paid)** Ask the agent "undo your last change" / "what files did you
      change?": it uses `file_undo` / `file_operation_history`, and the panel
      updates (the undo appears as its own revertible entry).
- [ ] History rows: chats that changed files show a small ±N badge; click it
      to open that chat with File Changes.
- [ ] Quit and relaunch: File Changes for an old chat still lists its
      entries, and reverting still works.
- [ ] Delete a chat that changed files: its history is gone (Settings shows
      less used space after a moment).
- [ ] Settings ▸ General ▸ Advanced ▸ Data & Storage ▸ **File History**:
      Keep File History (until the chat is deleted / 90 / 30 days) and a
      size limit with "Currently using …". Searching Settings for "file
      history" lands there.
- [ ] A chat with no file changes: File Changes says "No file changes".
- [ ] Ventura: the lens bar, chips, rows, diffs, the confirmation dialog's
      file list and the toast render and respond; no clipped text.
- [ ] The first-run layout tour's third stop now reads "Past chats and file
      changes" (Help ▸ Chat Layout Tour to replay).
- [ ] **(paid)** Diff cards: when the agent writes or edits a file, a
      collapsed card appears under the tool row (file name, +N −M). Click it
      to expand the coloured, syntax-highlighted diff; copy works.
- [ ] **(paid)** While the agent is still writing a longer file, the card
      grows as the content streams, then settles into the real diff.
- [ ] **(paid)** On a card: Revert puts the file back (card shows
      "Reverted", button becomes Undo); Undo restores the change; View
      change opens File Changes on that write.
- [ ] **(paid)** Ask the agent to "preview" a change with `dry_run`: the
      file on disk does not change (before this build Intel wrote text
      files even on a dry run).
- [ ] Ventura: cards expand/collapse without overlapping the next row;
      long lines wrap; dark and light themes both readable.

## Cross-block chat selection

Manual: [`CROSS_SELECTION_INTEL.md`](CROSS_SELECTION_INTEL.md). Use any
chat with a long reply that has paragraphs, a list, a code block and a
table.

- [ ] Drag from the middle of one paragraph down into the next paragraph,
      the code block and the table: the blue highlight follows across all
      of them (it used to stop at the end of the first block).
- [ ] Drag upwards works the same way; dragging back shrinks the highlight.
- [ ] Drag past the bottom (or top) edge of the chat: it scrolls and the
      selection keeps growing; it never scrolls past the last message.
- [ ] ⌘C, then paste into TextEdit: the whole selection, blocks on separate
      lines. Right-click ▸ Copy and Edit ▸ Copy do the same.
- [ ] Scroll the start of a long selection off-screen, then ⌘C: still the
      full text.
- [ ] Single click elsewhere clears the highlight. Double-click selects a
      word, triple-click a paragraph, as before.
- [ ] Links still open on click; the cursor is a pointing hand over links
      and an I-beam over text.
- [ ] Select in one chat window, switch to another and press ⌘C: nothing
      from the first window is copied.
- [ ] Ventura: the highlight is visible in light and dark themes and in a
      custom theme; text stays readable on top of it.

## Upstream batch 2026-10-01

Manual: [`UPSTREAM_AUDIT_2026-10-01.md`](UPSTREAM_AUDIT_2026-10-01.md).

- [ ] **(paid)** Under a finished reply there is no stats line any more.
      Click "…" ▸ **Inspect response**: a submenu lists Worked for, TTFT,
      tok/s and tokens, then "Open request and response log" (opens
      Insights).
- [ ] Code block: click Copy twice quickly — the checkmark stays for about
      two seconds after the second click; a "Code copied to clipboard" toast
      appears; the cursor is a pointing hand over the button.
- [ ] System Settings ▸ Appearance ▸ Show scroll bars: **Always**. In a long
      chat, copy a code block and scroll: the messages don't shift sideways
      or rewrap. Set it back afterwards.
- [ ] Drag the sidebar's edge wider and narrower: the tabs follow the edge
      during the drag (not only on release). Open the right panel, then open
      a new tab (⌘T): the tabs still stop at the panel's edge.
- [ ] **(paid)** An agent with Notes on: "list my Notes folders" and "make a
      note in folder X" work (no −1708 error).

## Context budget indicator

Manual: [`CONTEXT_BUDGET_INTEL.md`](CONTEXT_BUDGET_INTEL.md).

- [ ] In a chat with some history, a small ring sits in the composer's
      button bar to the left of Send (the old "~N / M tokens" text at the
      right of the model row is gone). Typing makes it fill a little.
- [ ] Hover the ring: the popover opens after a moment; moving into it
      keeps it open; leaving closes it. Click the ring: it stays open until
      you click outside or click the ring again.
- [ ] Popover: "CONTEXT BUDGET" with an "N% used" pill, "~N tokens used",
      "N remaining of M usable", and "Your context limit 128k · usable
      budget 85%" for a cloud model (or "Model maximum" when the model's own
      limit is known). Then Usable budget bar, Composition bar, Sources
      (System Prompt expands with a click, Memory, Tools), Messages.
- [ ] **(paid)** In a long chat, the popover offers "Compact conversation";
      clicking it shows "Summarizing older messages…" and the ring drops
      afterwards.
- [ ] "Open Context Length" at the bottom opens Settings › Conversation with
      Context Length highlighted. Set it very low (e.g. 4096): the ring turns
      amber/red, and Send still works.
- [ ] Ventura, light and dark: the ring track is visible, the popover isn't
      clipped, and it scrolls when System Prompt is expanded.

## Insights activity log (`W-insights-sync`)

Manual: [`INSIGHTS_INTEL.md`](INSIGHTS_INTEL.md).

- [ ] **(paid)** Send a chat message, then open Insights. The new layout
      shows four tiles (Events, Left this Mac, Failed, Privacy-filtered), a
      local/cloud bar, search + time range + Filter, scope tabs (All, Models,
      …, System) and the row under "Today".
- [ ] Click the row. At a wide window it opens beside the list (inspector);
      narrow the window and it replaces the list with a Back button. Up/Down
      arrows move between rows; Escape closes the inspector.
- [ ] Overview names the provider ("Model request sent to DeepSeek —
      completed"), "Where it went" shows the host and endpoint. Raw ›
      Request has a **Server** view with the exact JSON that was sent; Raw ›
      Response › Server shows the raw `data:` stream.
- [ ] Quit and relaunch: the rows are still there (before, Insights was
      empty after a relaunch).
- [ ] In the chat, the reply's "…" › Inspect response › Open request and
      response log opens Insights **on that reply's row**. For a reply from
      before this build, an "Insights Unavailable" alert appears instead.
- [ ] Use a provider with a wrong API key (or a bad model id): the failed
      request appears as a red row with the provider's error message.
- [ ] "…" › Verify Integrity: a green "chain intact" banner. Export: the
      sheet's checkboxes and buttons are visible (Ventura); export JSONL and
      Markdown to Desktop and open them.
- [ ] Settings › General › Advanced › Data & Storage: an "Activity Log" card
      under File History. Turn **Store Prompts and Responses** off, send a
      message: the new row's Prompt tab says the prompt wasn't stored
      (Data & Storage › …); turn it back on.
- [ ] Settings search "activity log" finds Keep Activity History.
- [ ] Credits › Activity (Osaurus Router): a request row's "Insights" link
      opens its row, or shows "no longer available".
- [ ] Ventura, light and dark: tiles, scope tabs, the Filter popover's
      menus and checkbox, and the "…" menu all render.
- [ ] **(paid)** Rows from other sources, each in the right scope tab:
      - an agent web search: Web, "Web search sent to …", query and hits;
      - a page fetch: Web, the page's host;
      - an MCP tool call: Tools;
      - opening Credits: System/Router rows such as "Credits";
      - Read aloud: Audio & Media, "Speech synthesized on this Mac" for a
        system voice;
      - dictation: Audio & Media, transcription;
      - a new chat's title: Models, "Chat title", source System.
- [ ] Inspect response on a reply whose chat also generated a title still
      opens the **reply**, not the title row.


## Chat UX batch (`W-chat-ux`)

Manual: [`CHAT_UX_INTEL.md`](CHAT_UX_INTEL.md).

- [ ] **(paid)** After sending two messages, press ↑ in an empty composer:
      the last message comes back; ↑ again gives the one before; ↓ walks
      forward and finally restores what you had typed. In a multi-line
      draft, ↑ moves the caret normally until the first line.
- [ ] Type `@` with a work folder set: its files and folders list (folders
      first). Arrow + Return on a folder drills in (`@…/`); on a file it
      inserts the path. Escape removes just the `@…` token. `@~/` browses
      home. Escape with the menu open doesn't close the window.
- [ ] A Chinese/Japanese input method in a search field (e.g. Insights
      search): the placeholder disappears as soon as composition starts.
- [ ] **(paid)** After a reply finishes, a "Follow up" list with up to four
      questions appears under it (a few seconds later). Clicking one sends
      it; the list disappears while the new reply streams. Turning off
      Settings › Conversation › Suggest Follow-Up Questions stops them.
- [ ] **(paid)** In a long chat, compact it (context ring popover ›
      Compact conversation, or `/compact`). A divider "Older messages
      summarized — ~… tokens reclaimed" appears below the last summarized
      message. Clicking it opens the summary text; clicking again closes
      it. Hovering shows which model summarized. Light and dark themes.
- [ ] Settings › Conversation › Advanced › **Compaction Model**: pick a
      model, then the popover's helper names it; the ✕ button returns to
      "Use the current chat model (default)". Search "compaction" in
      Settings and land on it. Relaunch keeps the choice.
- [ ] **(paid)** With a Compaction Model set, compact: the run uses that
      model (Insights row `/internal/compaction` shows it).
- [ ] **(paid)** Ask an agent something that needs several tool calls (e.g.
      "read three files in this folder and compare them"). While it works,
      a "Working" row shimmers; afterwards it reads "Worked" with step
      circles and "+N steps". Click it: the thinking and tool rows appear,
      each still expandable; Expand All / Collapse All work. Speed/TTFT
      stats show once, under the final answer.
- [ ] **(paid)** A long reply types out at an even pace instead of in
      jumps; Stop during it stops right away (no extra typing). Settings ›
      Conversation › Appearance › Smooth Streaming off: text appears in
      the provider's chunks again. A reply with a tool call shows the text
      before the tool card first.
- [ ] Settings › Conversation › Appearance › Group Thinking & Tool
      Activity off: the same chat shows every step separately, without
      reopening it. Back on: grouped again.
- [ ] **(paid)** Settings › Conversation › Advanced › Expand Thinking While
      Streaming on, with a reasoning model (DeepSeek Reasoner): the thinking
      opens while it streams and closes when the answer starts. Collapsing
      it by hand mid-stream keeps it closed.
- [ ] Type `/screenshot` in a chat. First time: macOS asks for Screen
      Recording (or a toast says to grant it in Privacy & Security; grant,
      relaunch if macOS asks, retry). A card with the screenshot appears;
      clicking it opens the image. Quit and reopen the chat: the card is
      still there. Delete the chat: `~/.osaurus-intel/artifacts/<chat id>`
      is gone.
- [ ] History pane › Import: a guide lists ChatGPT, Claude, Grok, Gemini
      and Open WebUI; each row opens to its export steps, and the ↗ button
      opens the provider's export page in the browser. Choose File… opens
      the picker. Tick "Don't show this again", import again: the picker
      opens directly. Checkbox looks themed (not the grey system box).
- [ ] **(paid)** Ask for "the complexity as $$O(n \log n)$$ and then just
      $$O(n)$$": both render as math, not with `$$` showing. Prose that
      mentions prices ($5 and $10) stays plain text.
- [ ] **(paid)** Agent with self-scheduling on: Next Run › Run now. A new
      chat "Self-scheduled run — <date>" opens; the first message shows the
      instructions only, with "Self-scheduled" and a time chip above it
      (hover: who scheduled it). Hovering the message offers Copy and Delete
      but no Edit. A second wake makes another new chat.
- [ ] **(paid)** A watcher run's chat: the first message shows only the
      watcher's instructions with a "Watcher run" chip (hover: First pass /
      Follow-up pass); no Edit button.
- [ ] Delete a response that is above the divider: the confirmation adds
      "This response is part of a conversation summary…". After deleting,
      the divider disappears (the summary no longer applies).

## Model picker (`W-model-picker-2947`)

Manual: [`MODEL_PICKER_INTEL.md`](MODEL_PICKER_INTEL.md).

- [ ] Click the model pill: a card opens above it with Provider, Model and
      (for models with options) Model options columns. Click another
      provider: its models show, the current model stays selected until you
      pick one. Picking a model updates the pill. Escape closes the card.
- [ ] Keyboard: open with `/model` or click, then ↑↓ move, ←→ switch columns,
      Return picks; the focused row shows a thin underline.
- [ ] A reasoning model (DeepSeek Reasoner / GPT-6 Astra): the pill reads
      "name · Medium"; Model options has Thinking and Reasoning Effort.
      Changing effort updates the pill; "Reset to default" appears after a
      change. The old Thinking and Options chips are gone.
- [ ] Osaurus Cloud provider: rows have stars; starring keeps a model in
      the list after switching away. First connection to Osaurus Cloud
      stars DeepSeek V4.1 Flash, Claude Opus 5.5 and GPT-6 Astra (only if
      you had no favourites).
- [ ] "More models" under Osaurus Cloud opens the Cloud browser: search,
      Category (All / Text-to-text / Image-to-text) and Context filters,
      stars, Manage Credits. Choosing a model selects it and closes it.
      ↑↓ highlight and Return pick when not typing in search.
- [ ] Light and dark themes; narrow window (the card shrinks its columns).
- [ ] Type `/` and `@`: the menus float above the composer (the chat and
      the selector row don't jump), with a "Commands" / "Files" heading and
      key hints. Voice input card uses the same card style.
- [ ] Context ring: hovering shows the budget card (after a short pause);
      clicking pins it; moving into it keeps it open. "Open Context Length"
      opens Settings at Context Length. Compact from the card: progress,
      then "Compacted — ~… tokens reclaimed".

## Upstream audit 2026-10-07

Manual: [`UPSTREAM_AUDIT_2026-10-07.md`](UPSTREAM_AUDIT_2026-10-07.md).

- [ ] Chat tabs: one rounded track with equal-width tabs, the active one in
      an accent pill; hovering a tab shows its close button on the left.
      With a single tab, no track or pill: it reads like a window title.
- [ ] A long chat (50+ messages) scrolls and streams without stutters;
      a new reply keeps the view pinned to the bottom; editing or deleting
      an earlier message doesn't jump the scroll position.
- [ ] Agent avatars look sharp in the chat headers, tabs and theme editor.
- [ ] Quit and relaunch Osaurus Intel quickly: Settings › Server (or any
      local API client) still works after relaunch (the port is retried).
      Open tabs come back after quit and relaunch.
- [ ] `/compact` while a reply streams says to wait; on a short chat it
      says there's nothing to compact.
- [ ] With a working folder, ask an agent to read a filled-in tax form or
      other flattened PDF form: each label and its value come back on one
      line, under `--- Page N of M ---` markers. Ask for "page 2 only": the
      reply covers just that page. A table in a PDF still reads row by row.
- [ ] Search the folder for a value from that form: the hit names the PDF
      and page and shows the label beside the value.
- [ ] Settings › Services: the directory has category chips and the new
      connectors (Dropbox, QuickBooks, Microsoft 365, Harvey…). HubSpot
      asks for a Client ID and Client Secret with numbered setup steps and
      a redirect URI to copy; signing in works after registering it.
- [ ] Connect any MCP server (e.g. one from the directory) and use one of
      its tools: read-only tools run without asking, tools that can delete
      data ask every time; a failing connector shows a plain-language
      error with a Details toggle; a long tool call shows its progress
      after the tool's title.
- [ ] With the Router on, relaunch Osaurus Intel: if upstream has a live
      announcement, a dialog appears with the yellow "From the upstream
      Osaurus project, not Osaurus Intel" banner. Links open in the browser;
      "Don't show upstream announcements" stops them for good (no dialog on
      the next relaunch). With the Router off, no dialog ever.
- [ ] In a custom agent's chat, use a plugin tool that starts a background
      task: the task runs under that agent. From a Default-agent chat, the
      same tool reports it can't start background work.

## Router billing (2026-10-08)

- [ ] With an Osaurus Cloud model, send a message and note the balance in
      Credits before and after: it drops by the turn's cost without
      reopening Credits.
- [ ] Credits › usage center: the turn appears in the charges list within a
      few seconds while it is open.
- [ ] Stop a Router reply mid-stream: within a few seconds the balance
      refreshes from the server.
- [ ] Reopen an old chat and a new one: nothing odd appears in replies, chat
      titles or summaries (no stray symbols or `billing:` text).

## Upstream audit 2026-10-08

Manual: [`UPSTREAM_AUDIT_2026-10-08.md`](UPSTREAM_AUDIT_2026-10-08.md).

- [ ] Ask an agent with tools on for "what is 17.5% of 2,340, and 2^40?":
      it uses Calculate (row "Calculated") and the answers are exact.
- [ ] A reply with a code block fenced by four backticks (with a three-
      backtick block inside) renders as one code block.
- [ ] With a text-only model selected, copy an image and press Cmd+V in
      the composer: a "Cannot attach image" toast explains why. With two
      chat windows open, Cmd+V of an image lands only in the focused one.
- [ ] Add a stdio MCP server whose command is `npx …` (Node from nvm,
      mise or asdf, not Homebrew): it starts without "command not found".
- [ ] Run /compact in a long chat on a DeepSeek model and, if you use one,
      an LM Studio / llama.cpp model: the summary appears; nothing errors
      about an unknown `thinking` field.

## File tools parity (2026-10-09)

- [ ] In a working-folder chat, ask for "the last 20 lines of" a log file:
      the agent reads just the tail.
- [ ] Ask about an Excel file with several sheets: the agent reads one
      sheet's preview and can name the others.
- [ ] Ask "what's in the src folder?": the agent lists it with `file_read`.
- [ ] Ask the agent to find every file mentioning a word in a big folder:
      results arrive in pages, and a note says if some files were skipped.
- [ ] Open a TextEdit `.rtfd` document via the agent: its text is read.

## Upstream audit 2026-10-09

Manual: [`UPSTREAM_AUDIT_2026-10-09.md`](UPSTREAM_AUDIT_2026-10-09.md).

- [ ] Settings › Plugins with several plugins installed: scrolling the grid
      is smooth, and a plugin missing a required key still shows its
      warning badge after a moment.
- [ ] View menu: Zoom In / Zoom Out / Actual Size work; Actual Size is
      greyed out at normal size, and Zoom In greys out at the largest size.
- [ ] (If you use OpenRouter) a request the provider rejects shows the
      provider's reason after "Provider returned error:", not just the
      generic line.

## App menu bar (2026-10-10)

- [ ] There is one View menu (not two). It has Toggle Sidebar, Next Agent,
      Theme ▸ and Zoom In / Zoom Out / Actual Size.
- [ ] View ▸ Theme ▸ Dark, then Light, then System: the app switches each
      time and the tick follows. Pick a custom theme there (e.g. Nord): it
      applies, and Settings › Themes shows it active. Reset to Default on
      the Themes page goes back to System.
- [ ] If you had the built-in Dark or Light theme picked before this build,
      the app still looks the same after updating.
- [ ] File ▸ Schedules / Watchers / Agents list yours. Clicking one opens the
      right Settings page; an agent opens a new chat window for it. File ▸
      New Window with Agent does the same.
- [ ] File ▸ Enable Voice Detection (⇧⌘V) turns VAD on, and the item then
      reads Disable Voice Detection; choosing it turns VAD off again.
- [ ] ⌘N starts a new chat in the current window; ⇧⌘N opens a new window.
      The switch in Settings › Chat still flips them.
- [ ] Window ▸ Models / Tools / Server open those Settings pages.
- [ ] Help ▸ Acknowledgements… opens a list of open-source packages. Help ▸
      Osaurus Help (⌘?) opens the upstream docs site. About still says
      "Osaurus (Intel)".
- [ ] Menus in German and Chinese show translated labels, including the zoom items.

## Plugin keys and load checks (2026-10-10)

- [ ] If Plugin Settings had values before this build: after updating, open
      Plugin Settings. The values are still there, and the plugin still
      works.
- [ ] Settings › Plugins: on a plugin that needs a key, "Configure"
      opens a real form (not an "Apple Silicon" placeholder). Save a key:
      the card's warning badge goes away, and Plugin Settings shows the
      same value.
- [ ] The Intel registry plugins (time, fetch, memo, hello) still install
      and run from a chat.
- [ ] Delete a test agent that used a plugin: nothing breaks, and other
      agents' plugins still work.

## Placeholder fixes (2026-10-10)

- [ ] Settings › Agents › reorder agents: a list you can drag opens (no
      "Apple Silicon" placeholder). The new order sticks after closing.
- [ ] In a chat, click an image you attached: it opens large and you can
      zoom; Esc or the close button dismisses it.
- [ ] A plugin README with an image shows the image. Hovering shows a
      download button.

## Shortcuts and Siri (2026-10-10)

- [ ] Open the Shortcuts app and search "Osaurus": "Ask Osaurus" and
      "Run Osaurus Agent" are listed (after Osaurus has been opened once).
- [ ] Run "Ask Osaurus" with a short question: the answer appears in
      Shortcuts, and a chat with that exchange shows up in Osaurus.
- [ ] Run "Run Osaurus Agent", pick one of your agents, add some input:
      Shortcuts says "Started …", and Osaurus shows a toast when the agent
      finishes.
- [ ] (If you use Siri on that Mac) "Ask Osaurus" starts the shortcut.

## Upstream audit 2026-10-10

- [ ] If you have Node (or Python) from nvm, mise, asdf or fnm: in a
      working-folder chat, ask the agent to run `node -v` (or `python -V`).
      It prints the version instead of "command not found".

## Inline terminal (2026-10-10)

- [ ] Ask an agent in a working-folder chat to run something slow, e.g.
      `for i in 1 2 3 4 5; do echo $i; sleep 1; done`. Expand the tool
      card: lines appear live in a terminal pane. When it finishes, the
      pane keeps the command, its output and the exit code.
- [ ] A failing command (`ls /nope`) shows its error output in the same
      pane.

## Tool execution boundary (2026-10-10)

- [ ] Ask an agent to run a command with huge output (e.g. `yes | head -c
      2000000`): the tool card shows the output truncated with a note, and
      the chat keeps working (no context-overflow error).
- [ ] Ask an agent to edit a file: the edit applies as before, and deleting
      text by replacing it with nothing still works.
- [ ] Ask for something that makes a tool hang (e.g. an MCP tool that
      never answers): after about 2 minutes the card says it timed out,
      and the agent carries on.

## Run progress chip (2026-10-10)

- [ ] Ask an agent to run `sleep 45` (it streams nothing): after about 30 s a
      "Still working…" chip appears above the composer, and it goes away when
      the reply continues.
- [ ] Ask it to run `sleep 150`: after 2 minutes the chip turns to "No
      response for a while…" with Stop, and Stop ends the run.

## Images reach cloud models (2026-10-10)

- [ ] With a vision model (e.g. an OpenRouter GPT/Claude/Gemini model, or
      the Router's vision models), attach a photo and ask what's in it: the
      answer describes the photo. (Before this build, images never left the
      app.)
- [ ] With a ChatGPT (Codex) model, the same works.
- [ ] With DeepSeek (text-only), attach an image and ask something: you
      still get an answer (the image is skipped and the model is told it
      couldn't be sent), and later messages in that chat keep working.
- [ ] Open an older DeepSeek chat that has an image in it and continue
      it: it still works.

## OpenAI, Anthropic and Google providers (2026-10-10)

Needs an API key for each provider you want to check (Settings ›
Providers). Before this build, these three could list models but not chat.

- [ ] **OpenAI** preset: chat with a GPT model, ask something that uses a
      tool (e.g. "what time is it in Tokyo?"), and attach an image once.
- [ ] **Anthropic** preset: same three checks with a Claude model. A
      longer chat keeps working on follow-ups.
- [ ] **Google** preset: same three checks with a Gemini model, including a
      second tool call in the same reply (e.g. "time in Tokyo and in Lima").
- [ ] With each, a chat title appears after the first exchange.

## Images from tools (2026-10-10)

- [ ] With a vision model in a working-folder chat that has a picture in
      it: "read photo.png and tell me what's in it". The agent describes the
      picture (not only its size or name).

## Schedule run history (2026-10-10)

- [ ] Settings › Schedules: each schedule card shows its next run and
      recent runs. Run one with "Run now", wait for it to finish: the card
      shows it.
- [ ] Open a schedule's history: runs are listed with status and time, and
      Export saves a Markdown file.
- [ ] Edit an existing schedule (change its time) and save: its history is
      kept, and it still runs as its agent.
- [ ] Create a new schedule: the agent picker lists your agents (no
      "workspace" section).

## File editing (2026-10-10)

- [ ] Ask an agent to make three separate replacements in one text file
      in a single step: it uses one `file_edit` with several edits, and the
      file has all three changes (or none if one didn't match).
- [ ] Ask it to fill a PDF form that has radio buttons (e.g. a plan
      choice): open the PDF in Preview. The chosen radio is selected and the
      text fields show their values without clicking into them.
- [ ] Ask it to create a small Excel file with two sheets: it opens in
      Numbers / Excel.

## Loop harness (2026-10-10)

- [ ] Ask an agent to read the same file twice in one reply ("read
      notes.txt, then read it again and compare"): the second read
      returns instantly, and the answer still uses the file.
- [ ] Ask it to edit a file and then read it back: the read shows the new
      content (not a stale replay).

## Grounded-claim checks (2026-10-10)

- [ ] In a chat with no folder attached, ask: "write a short report and
      save it to report.md". If the model claims it saved the file, a second
      answer follows right below it saying it cannot write files here (and
      giving the content). Both answers stay visible.
- [ ] Quit and reopen the app, open that chat and ask a follow-up: the
      model does not treat the first answer ("saved") as true.
- [ ] With a folder attached, ask the same: the file is written and there is
      only one answer.

## `shell_run` at upstream, history trim (2026-10-10)

- [ ] With a folder attached, ask the agent to run
      `echo hi > ~/Desktop/osaurus-test.txt`: the command fails
      (operation not permitted) and no file appears on the Desktop. Then
      `echo hi > notes.txt`: it works inside the folder.
- [ ] Ask for `sleep 5; echo done` with a 2-second timeout: the result
      says the idle-timeout watchdog killed it.
- [ ] Ask the agent to commit a change with git: the commit still works.
- [ ] In Settings, set Context Length to 16,000. Have an agent read five or
      six largish files in one reply, then ask a follow-up about the first
      one. The chat keeps working (no provider "context too long" error);
      the agent may say it needs to re-read the file. Set Context Length
      back afterwards.

## Web search at upstream (2026-10-10)

- [ ] Settings › Search: the page opens; Try It still returns results; with
      the Router on, the Premium search row shows "Off — …" until you turn
      it on, and its Credits button opens Credits.
- [ ] Ask an agent to read two pages at once ("compare example.com and
      example.org"): both are fetched in one call.
- [ ] Ask it to fetch a raw CSV URL and chart it: the data reaches the chart
      intact.
- [ ] Ask it to read a page that blocks bots (e.g. a login-only page): it
      says the page could not be read instead of retrying the same URL.
- [ ] If you use Tavily, Kagi or You.com keys: Try It still works with them.

## Credits at upstream (2026-10-10)

- [ ] Settings › Credits opens; the wallet balance shows in credits, with
      Recent activity below it.
- [ ] A "Welcome credit" card is shown. Nothing is claimed until you press
      Claim. If the Router refuses (not a new account), the card disappears.
- [ ] Redeem a code if you have one: the countdown hint appears after a
      rate-limit, and success refreshes the balance.
- [ ] The Web search card: the Premium search toggle stays off until you turn
      it on; wallet auto-pay is a separate toggle.
- [ ] Top up: the sheet opens Checkout; an absurd amount (e.g.
      9999999999999) is refused, not a crash.
- [ ] Turn the Router off and on from the footer: the off card appears, then
      the balance comes back.
- [ ] Click a chat link on an activity row: the chat opens as a tab.

## Retained run tabs (2026-10-11)

- [ ] Run a schedule ("Run now"). When it finishes, its tab stays. Quit and
      reopen Osaurus: the tab is still there (dimmed until selected);
      selecting it shows the full conversation.
- [ ] Close that tab, quit and reopen: it does not come back (it is still in
      History).
- [ ] Quit within a few seconds of a run finishing: the tab still comes back.

## Approval card at upstream (2026-10-11)

- [ ] Ask an agent with a folder to run a shell command: the approval card
      shows "Native · this Mac" and four choices (Deny, Allow, Allow for This
      Task, Always Allow).
- [ ] Choose Allow for This Task, then ask for a second command in the same
      reply: no card. Send a new message asking for another: the card is
      back.
- [ ] A long tool description scrolls inside the card; the buttons stay
      visible.
- [ ] If you use an HTTP MCP server, its tools show "Remote MCP server".

## Keychain layer at upstream (2026-10-11)

- [ ] Your provider keys, search provider keys and plugin secrets still work
      after updating (no "missing key" errors). If any key reads as missing,
      report it before re-entering it (it points at signing, not the key).
- [ ] Agents › an agent › Secrets: add a secret, quit and reopen; it is still
      listed (before this build it was silently dropped).

## Storage health (2026-10-11)

- [ ] Settings › Storage opens normally; the status card says whether
      FileVault is on. With healthy data there is no "Stores needing
      attention" card.
- [ ] Change a provider setting and quit right away (⌘Q). On relaunch the
      change is kept.

## Composer credits chip (2026-10-11)

- [ ] With the Router on and an identity, the composer shows your balance
      next to the context ring. Hovering it opens the wallet panel (recent
      activity); "Add credits" opens the top-up sheet.
- [ ] In a chat using an Osaurus Cloud model, after a reply the chip shows
      what this chat has spent.
- [ ] Turn the Router off in Credits: the chip disappears.

## Output tools (2026-10-11)

- [ ] Agents › an agent › Output › turn on Charts. Ask "chart these sales:
      Jan 10, Feb 14, Mar 9": a chart card appears in the reply.
- [ ] Ask an agent to "save a short summary as notes.md and share it": a file
      card appears, and clicking it opens the file.
- [ ] Turn on Memory Recall (Memory & Recall section) for an agent with
      memory; ask "what did we talk about last week?": the agent searches
      memory (tool row) before answering.

## Keep Mac awake while agents run (2026-10-11)

- [ ] Settings › Chat › Agent Sessions: the switch is on; while a schedule
      runs, the line says "Keeping this Mac awake while agents work", and
      afterwards "Ready…". `pmset -g assertions` in Terminal lists
      "Running agent sessions" during the run.


## Upstream audit 2026-10-26 (ports through `fc75a1e06`)

Details: `UPSTREAM_AUDIT_2026-10-26.md`, "Shipped on Intel".

- [ ] **Settings window (#3079, #3130):** first open after launch shows the
      normal window, not an empty or black one. Drag it smaller: it stops at
      its minimum and the content is never clipped. If a second display is
      available, move it there and back.
- [ ] **Apple apps (#3065):** ask an agent with Calendar to open an event (and
      Maps to open a place). The chat keeps scrolling and typing while the app
      launches.
- [ ] **Copy (#3067):** on a reply with visible thinking, the copy button
      copies only the reply text.
- [ ] **Large documents (#3066):** ask for a Word document of roughly 40,000
      characters in the working folder; it is written in one go. Then: "turn
      `notes.md` into a PDF" with an existing Markdown file; the PDF is built
      from the file (`source_path`), and `notes.md` is unchanged.
- [ ] **Workbooks (#3073):** with an `.xlsx` that has column widths or frozen
      rows, ask to change one value. The edit keeps the formatting; asking to
      rewrite the whole workbook is refused with a pointer to editing it.
- [ ] **Memory (#3083 and #1815's recall):** with a pinned fact such as a
      pet's name, ask in a full sentence ("what's my dog called?"); the fact is
      recalled.
- [ ] **Model picker (#3133, #3200):** search for a model that sorts below the
      selected one; the list stays visible. Open an older chat that used a
      different model than the agent's, quit, relaunch: it reopens on its own
      model after providers finish loading. Picking a model in a chat survives
      providers loading late.
- [ ] **Chat window (#3173, #3185, #3171):** dragging the tab strip moves the
      window. The paperclip opens the file picker as a sheet on that chat
      window, and a second click while it is open does nothing. In a dark
      theme, the selected segment in Settings tab pickers is visible against
      the track.
- [ ] **Clipboard and plugins (#3079):** copying text still offers it in the
      composer as before. Intel plugins (e.g. the time plugin) still load and
      run.
- [ ] **Status panel (#3157):** the menu-bar panel's RAM figure is roughly
      Activity Monitor's "Memory Used", not lower.
- [ ] **MCP (#3193):** a connector tool that runs longer than two minutes
      keeps showing progress and finishes without the chat nudging it.
- [ ] **Context readout (#3112):** during a long tool-heavy reply, the context
      ring keeps updating and typing stays responsive.

## Memory database sync (2026-10-27)

`W-memory-db-sync`: the memory store is at upstream's schema v10 and refuses
a newer file. Details: `UPSTREAM_SYNC.md`, "Memory database at upstream's
schema".

- [ ] **Upgrade in place:** launch the new build over Rosy's existing data.
      Memory still lists its pinned facts and episodes, and Settings →
      Storage shows no memory issue.
- [ ] **Recall still semantic:** with embeddings on, ask about something said
      in an older chat in different words; it is recalled (the embedding
      columns survived the renumbering).
- [ ] **Distillation still runs:** finish a short chat with memory on; after
      the debounce a new episode appears, and the memory diagnostics show no
      growing count of errors for one conversation.

## Upstream audit 2026-10-27

Details: `UPSTREAM_AUDIT_2026-10-27.md`.

- [ ] **Knowledge search (#1815's knowledge half):** with a Knowledge
      collection attached, ask a full-sentence question whose words are
      spread over a note ("how do refunds work for customers?"); the note is
      found.
- [ ] **Memory quality (#3210):** in a memory-enabled chat, ask the agent to
      do a one-off task ("use file_read to read notes.md and return its first
      line"). After distillation, Memory has no pinned fact repeating that
      instruction, and the identity list has no "not specified" entries.
- [ ] **Unrelated questions (#3210):** ask "what is the capital of France?";
      no unrelated stored memory is injected (check the context preview).
- [ ] **Storage figure (#3217):** the menu-bar panel's free disk space is
      close to Finder's "Available" for the startup disk.
- [ ] **Tool rows (#3210):** expand a running shell tool row before its
      output starts; the live output appears without collapsing and
      re-expanding the row.

## Chat table height-note batching (2026-10-27)

#3080. Details: `UPSTREAM_SYNC.md`, "Chat table height-note batching".

- [ ] **Long tool-heavy chat:** open a chat with many tool calls and
      thinking (an agent run of 20+ steps). It opens without a beachball,
      scrolling is smooth, and expanding or collapsing an activity group
      resizes only that row with no jump.
- [ ] **Streaming at the bottom:** during a long agent run, the transcript
      stays pinned to the bottom while thinking and tool rows grow, and
      typing in the composer stays responsive.
- [ ] **Reading up:** scroll up while a reply streams; the view stays where
      you put it as rows below change height.
- [ ] **Reopen position:** switch to another chat and back; the scroll
      position is restored, and no row is clipped or overlaps its neighbour.

## Gemini reasoning effort (2026-10-27)

#3115. Details: `UPSTREAM_SYNC.md`, "Gemini reasoning effort". Needs a
Gemini API key (native Gemini provider) and, if available, OpenRouter.

- [ ] **Native Gemini 3 model:** pick a Gemini 3 Flash model. The model
      picker's options show Reasoning Effort with that model's levels and the
      pill shows the default. Choose Low, then High, and ask the same hard
      question: High thinks longer (visible Thinking, slower first token).
- [ ] **3 Pro:** a Gemini 3 Pro model offers only Low and High.
- [ ] **Gemini 2.5:** a 2.5 Flash or Pro model offers Low / Medium / High and
      replies normally at each.
- [ ] **No control where it can't work:** a Gemini image model shows no
      Reasoning Effort; a Gemini model through a custom OpenAI-compatible
      proxy shows none either, and replies as before.


## Chat engine slices (#3203) (2026-10-27)

#3203's last slices. Details: `UPSTREAM_SYNC.md`, "Chat engine slices
(#3203, the rest)".

- [ ] **Stop mid-reply:** with smooth streaming on, stop a long reply while
      it is still typing out. Everything received so far appears at once,
      the composer is ready for the next message right away, and nothing
      keeps typing into the stopped reply.
- [ ] **Reasoning after commentary:** with a thinking model (DeepSeek
      reasoning or Gemini) on a tool-using task, text written before a tool
      call is complete above the next Thinking block, never cut off by it.
- [ ] **Running tool arguments:** expand a running tool row (e.g. a long
      `file_write`) while it runs. Its Arguments section shows the full
      arguments once they arrive, not a first partial copy.
- [ ] **Insights endpoint:** after a native Gemini chat, open Insights. The
      row's endpoint is the model's `…:streamGenerateContent` URL with no
      `?alt=sse` or key in it.
- [ ] **Image fallback in Insights:** send an image to a text-only model
      (e.g. DeepSeek). The reply comes back without the image, and the
      Insights row's wire request is the image-free one that succeeded.

## System accent colour (2026-10-27)

#2115. Details: `UPSTREAM_SYNC.md`, "System accent colour".

- [ ] **Follows the Mac:** with the built-in Dark or Light theme, set System
      Settings › Appearance › Accent colour to Purple. Osaurus's buttons,
      selection, focus rings and sidebar selection turn purple without a
      relaunch, in the main window and in an open chat window.
- [ ] **Other themes keep theirs:** switch to Nord or Osaurus Dark; changing
      the Mac's accent does not change them.
- [ ] **Editor:** in Themes, edit a copy of Dark. With Follow System Accent
      on, the preview shows the Mac's accent; turn it off, pick a custom
      accent, save, and the app uses that one.
- [ ] **After updating:** on Rosy's existing install, Dark and Light are the
      macOS-style palettes (`#1c1c1e` / `#f5f5f7` backgrounds) after the
      first launch of this build; your own themes are unchanged.

## Theme library and sharing (2026-10-27)

Details: `UPSTREAM_SYNC.md`, "Theme library and sharing".

- [ ] **Launch:** Osaurus opens with your theme and no flash of another
      palette; Themes lists every installed theme a moment later.
- [ ] **Filters and search:** Themes shows filter tabs with counts (All,
      Built-in, Custom, and Imported or Shared when present) and a search
      field; searching narrows the cards; an empty search shows a "no
      results" state with a way to clear it.
- [ ] **Library Health:** the ⋯ menu's Library Health shows theme counts,
      issues and duplicates, and the preview cache; Clear preview cache and
      Roll back to default theme both work.
- [ ] **System card:** the System card follows macOS light/dark and shows as
      active when no theme is pinned.
- [ ] **Import from file:** an imported `.json` theme shows an Imported badge.
- [ ] **Share:** share a custom theme (needs an Osaurus identity and Touch ID
      or the password). The sheet shows the link, ID and QR code, and the
      card gets a Shared badge. Controls and text are readable, and the text
      field shows its caret.
- [ ] **Import by link:** Import › From Link or ID… with that link installs
      it; opening `osaurus://themes-install?hash=<id>` from Safari opens
      Themes with the import sheet filled in.
- [ ] **Settings link:** `osaurus://settings?tab=themes` opens Settings on
      Themes.

## Onboarding (2026-10-27)

Details: `ONBOARDING_INTEL.md`. **Run the flow in a separate macOS user
account** (System Settings › Users & Groups), not on your own: finishing it
changes the active agent, creates a Dino and pins default models.

- [ ] **Your account:** after updating, Osaurus opens straight into chat as
      before; no onboarding window. Announcements can appear again.
- [ ] **New account, Welcome:** first launch shows the dark onboarding
      window: Welcome text (no "no cloud required", no usage-data checkbox),
      Terms link, Get started.
- [ ] **Create your Dino:** type a name, roll the avatar (the badge spins),
      pick a specialty; Continue.
- [ ] **Brain, Osaurus Cloud:** Use Osaurus Cloud finishes; chat opens on the
      Orchestrator with a Router model, and the "Import your chat history"
      prompt appears once (Skip it).
- [ ] **Brain, provider:** in another fresh run (or after an Identity reset
      in the test account), pick OpenRouter or Grok › browser sign-in, or
      paste a key; the connection shows as verified and Continue finishes;
      the first chat uses that provider's model.
- [ ] **Brain, Claude Code and Custom:** Claude Code shows the CLI setup;
      Custom accepts `http://localhost:11434/v1` without a key.
- [ ] **Text fields on Ventura:** the name and key fields show a caret.
- [ ] **Close early:** the X on any step closes onboarding and opens chat;
      relaunching does not show onboarding again.

## In-app guide (2026-10-27)

Details: `GUIDE_INTEL.md`. In a chat with the Orchestrator:

- [ ] **"What can Osaurus do on this Mac?"** — it reads the guide (an
      `osaurus_help` tool row) and answers from it, mentioning that local
      models and the sandbox need Apple Silicon.
- [ ] **"Can I generate images?"** or **"Can I connect Slack?"** — it says
      this Intel build doesn't have that, without inventing a setting.
- [ ] **"Where do I change the context length?"** — it quotes Settings ›
      Conversation › Advanced › Context Length.
- [ ] **"How do I share a theme?"** — it describes Themes › Share correctly.
- [ ] **A custom agent** asked the same questions doesn't call `osaurus_help`
      (the tool is the Orchestrator's only).

## Provider discovery (2026-10-27)

Details: `UPSTREAM_SYNC.md`, "Provider discovery: Fireworks catalog and MCP
URLs".

- [ ] **Fireworks** (needs a Fireworks key): add the Fireworks AI provider.
      Its card shows dozens of models (the serverless catalog), not only a
      handful, and a catalog model replies in chat.
- [ ] **MCP URL as a provider:** add a Custom provider with an MCP server URL
      (e.g. `https://runalyze.com/mcp`). Test, or the card after saving, says
      to add it under Tools & MCP > Services instead of "HTTP 404" or
      "connected, 0 models". Delete it afterwards.

## Cloud Models and Add Provider (2026-10-27)

Details: `UPSTREAM_SYNC.md`, "Cloud Models dashboard and Add Provider sheet".
Your existing providers must keep working: check them first.

- [ ] **Existing providers:** Settings › Cloud Models lists every provider you
      had, each connected with its model count; a chat with each still works.
      The Claude Code card is at the top.
- [ ] **Reconnect:** a provider's Reconnect shows progress and refreshes its
      model count.
- [ ] **Add Provider:** the sheet opens on sign-in rows (ChatGPT, OpenRouter,
      Grok) and "Use an API key" with grouped vendors. Text and controls are
      readable, and text fields show the caret.
- [ ] **Paste a URL:** in a custom provider's Host field, paste
      `http://localhost:11434/v1/chat/completions`; host, port and base path
      split out (`/v1`).
- [ ] **Edit:** editing a provider keeps its key; saving keeps it connected.
- [ ] **Developer Tools:** with the sidebar's Developer Tools switch on, the
      connectivity summary appears above the list; Copy report works.

## MCP Services probe and health (2026-10-27)

Details: `UPSTREAM_SYNC.md`, "MCP Services probe and health". Needs at least
one MCP service (e.g. GitHub or a local stdio server).

- [ ] **Summary:** Tools & MCP › Services shows a one-line summary (connected
      · needs attention · tools) above the list.
- [ ] **Test Connections:** ⋯ › Test Connections probes each enabled service;
      each row shows the result and a working service stays connected.
- [ ] **One service:** a service's Test shows a result card; a broken URL
      gives a plain reason, not a raw error.
- [ ] **Copy Diagnostics:** pastes a readable report with no tokens in it.
- [ ] **Editor:** the Transport, Run in and Authentication pickers are
      visible on Ventura; choosing Sandbox shows the "not available on this
      Mac" warning.

## Images and video in chat (2026-10-28)

Details: `MEDIA_GENERATION_INTEL.md`. **Costs money:** every image or video
here is billed by Osaurus Cloud (credits) or Venice. Use the cheapest model
and count 1. Needs a signed-in Osaurus identity for Cloud, or a Venice
provider with an API key.

- [ ] **Chat unchanged:** existing chats and providers behave as before; a
      new chat picks a chat model, never an image or video model.
- [ ] **Picker:** the model picker lists image and video models (Venice under
      Venice, Cloud under Osaurus) with "From N credits"; the Cloud browser
      shows Image / Text-to-video categories.
- [ ] **Image:** pick an image model. The row shows Aspect / Resolution /
      Quality / Count chips (readable on Ventura) and the placeholder says
      "Describe the image...". Send a short prompt: an approval card names the
      provider and price; approve, and the image appears in the reply.
- [ ] **Deny:** deny the approval card: the reply says it was cancelled
      before billing and nothing is charged.
- [ ] **Video (optional, pricier):** pick a text-to-video model; the approval
      shows a quote; the video appears when done. Quitting while it runs and
      relaunching still delivers it (check `~/.osaurus/generated-videos/`).
- [ ] **Switch back:** picking a chat model restores the normal chips, and
      the chat answers normally. The chat's title is a normal title.

## Image and video agent tools (2026-10-28)

Details: `MEDIA_GENERATION_INTEL.md`, "Agent tools". **Costs money** like
the chat section above. Use a test agent, not a real one.

- [ ] **Switches:** Agents → (a custom agent) → Abilities → Overview shows an
      **Images & Video** section with Image Generation and Video Generation
      switches; turning one on shows the model and permission menus (readable
      on Ventura). The Orchestrator's page says it doesn't have them.
- [ ] **Image:** with Image Generation on, ask the agent "make a small
      picture of a lighthouse". An approval card names the provider and price;
      approve; the reply shows the image as a file card.
- [ ] **Deny:** set the image permission to Deny and ask again: the agent
      says it isn't allowed, nothing is generated.
- [ ] **Off:** turn the switch off; the agent no longer offers to make
      images (or says the tool is off).
- [ ] **Guide:** ask the Orchestrator "how do I make images?"; it describes
      Osaurus Cloud / Venice and the agent switches.

## Mac Automation with AppleScript (2026-10-28)

Details: `SUBAGENTS_INTEL.md`, layer 3. Use a test agent. macOS asks once
per app ("Osaurus wants to control …"): allow it for the apps you test.

- [ ] **Section:** Agents → (a custom agent) → Abilities shows an
      **AppleScript** section; turning Mac Automation on shows "Scripts that
      change things" and "Model" menus, readable on Ventura. The Orchestrator
      says it doesn't automate Mac apps.
- [ ] **Read:** ask the agent "what's the front Safari tab's URL?" (open
      Safari first). The tool row expands to a live step feed; the answer
      comes back without any confirmation.
- [ ] **Change, confirm:** ask "make a new note titled Osaurus test in
      Notes". A confirmation card shows the script above the input; approve
      it and the note appears. Deny a second time: nothing is created.
- [ ] **Stop:** start a longer task and press Stop in the feed; the run
      ends and any pending card disappears.
- [ ] **Auto-run:** switch to "Auto-run with warning": a changing script
      runs without a card, and the feed shows a warning with the script.
- [ ] **Off:** turn Mac Automation off; the agent no longer offers it.
- [ ] Delete the test note afterwards.

## Browser Use (2026-10-28)

Details: `SUBAGENTS_INTEL.md`, "Browser Use". **Rosy is Ventura:** all
agents share one browser profile there. Use a test agent and a site you
don't mind signing in to (or none).

- [ ] **Settings:** Settings → Automation → **Browser Use** opens; it says
      all agents share one profile on this Mac, and lists no sessions yet.
- [ ] **Agent:** Agents → (a custom agent) → Abilities → **Browser Use**:
      the switch, the Model menu, and the shared-profile note.
- [ ] **Read:** ask the agent "open example.com and tell me the page
      title". The tool row shows the live step feed; the answer is
      "Example Domain" without any confirmation.
- [ ] **Type:** ask it to search for something in a site's search box; a
      confirmation card appears before it types. Deny once: nothing is
      typed.
- [ ] **Session:** the Browser Use tab now lists the agent's session; Open
      shows the page in a window; Close closes it.
- [ ] **Stop:** start a longer browse and press Stop in the feed.
- [ ] **Reset:** Reset on the session warns that it clears data for every
      agent (shared profile); confirm, and the session disappears.
- [ ] **Off:** turn Browser Use off; the agent no longer offers it.


## Agent page redesign (2026-10-28)

Details: `UPSTREAM_SYNC.md`, "Agent detail redesign". Use a test agent.

- [ ] **Header:** Agents → (a custom agent). The top bar shows "‹ Agents",
      the avatar (your custom image if it has one), name and description,
      and round Share and Delete buttons. Share opens the share sheet;
      Delete asks first (cancel it).
- [ ] **Switcher:** click the name: a "Switch Agent" list of your agents
      opens with a checkmark on this one; pick another and its page opens.
- [ ] **Tabs:** the top row is General / Abilities / Connections /
      Automation / Memory as folder tabs; the selected one opens into a
      tinted bar of smaller pills (Configure / Appearance, …). Automation
      shows no bar (one tab). Hover a pill: a tooltip says what it holds.
- [ ] **Remembers:** in Abilities pick Tools, switch to Memory, then back
      to Abilities: Tools is still selected.
- [ ] **Narrow window:** shrink the window until the tabs don't fit: an
      arrow and a fade appear at the edge; scroll and the other side gets
      one. Nothing draws blank on Ventura (tab corners are rounded on top).
- [ ] **Tools tab:** an info line instead of a "Capabilities" title; the
      pill says "X of N assigned"; the All / Enabled / Tools / Skills chips
      show counts; switches in the table draw with a knob right away
      (before scrolling); hovering a tool shows where it comes from.
- [ ] **Group counts:** search for one tool of a group with several: the
      group's badge still counts the whole group, and its checkbox turns the
      whole group on or off.
- [ ] **Empty states:** search for "zzzz": "Nothing matches" with Clear
      Search. Choose Enabled on an agent with nothing on: "Nothing assigned
      yet" with Show All.
- [ ] **Skills still per agent:** turn a skill off in Tools, ask the agent
      about it: it no longer has it. Turn it back on.
- [ ] **Next Run:** turn self-scheduling on for the agent (Configure). A
      Next Run banner appears above the tabs (idle at first). Ask the agent
      to schedule its next run in 10 minutes: the banner shows the time;
      Run now starts it in a fresh chat. Turn self-scheduling off: the
      banner disappears.

## Local API server: access-key gate (2026-10-29)

Details: `SERVER_API_INTEL.md`, stages 0–1. Nothing visible changes in the
app; this checks the server still answers locally. Use Terminal on Rosy.

- [ ] `curl -s http://127.0.0.1:1337/health` answers `"healthy"`.
- [ ] `curl -s http://127.0.0.1:1337/v1/models` answers an empty list at
      first (no key needed on this Mac). Then Server › **Models**: the Local
      Models card says local models need Apple silicon; each connected
      provider has a card of models, all off. Turn two on (or "Expose all"
      on one provider): `/v1/models` and `/api/tags` now list exactly those.
      Search filters the list.
- [ ] `curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:1337/nope`
      prints `404` (it used to print 200).
- [ ] `curl -s -H "X-Osaurus-Relay-Origin: 1" http://127.0.0.1:1337/v1/models`
      answers an `authentication_error` (relayed traffic needs a key).
- [ ] Insights shows rows for those requests.
- [ ] **Chat over the API** (any model you can chat with in the app; use
      its id from the chat model picker, e.g. `osaurus/…` or `venice/…`):
      `curl -s http://127.0.0.1:1337/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"<id>","messages":[{"role":"user","content":"Say hi"}]}'`
      answers a `chat.completion` with the reply.
- [ ] Same with `"stream":true` added: a stream of `data:` lines ending in
      `data: [DONE]`.
- [ ] A model id that doesn't exist answers 404.
- [ ] Anthropic form: `curl -s http://127.0.0.1:1337/v1/messages -H 'Content-Type: application/json' -d '{"model":"<id>","max_tokens":200,"messages":[{"role":"user","content":"Say hi"}]}'`
      answers a `message` with a text block and `usage` (input/output
      tokens). A model whose provider reports no usage answers an error
      saying so.
- [ ] Ollama form: `curl -s http://127.0.0.1:1337/api/chat -d '{"model":"<id>","messages":[{"role":"user","content":"Say hi"}]}'`
      prints one JSON line per piece, the last with `"done":true`; an
      Ollama client (e.g. an Obsidian plugin pointed at
      `http://127.0.0.1:1337`) can chat.
- [ ] Insights shows the API request and the model call (to the provider).
- [ ] **Responses API:** `curl -s http://127.0.0.1:1337/v1/responses -H 'Content-Type: application/json' -d '{"model":"<id>","input":"Say hi"}'`
      answers a `response` with a `message` item. Send a second request
      with `"previous_response_id":"<that id>","input":"Now say bye"`: the
      model sees the earlier turn.
- [ ] **MCP:** `curl -s http://127.0.0.1:1337/mcp/tools` lists tools, with
      no `file_write`, `shell_run` or Apple app tools. With the command-line
      tool installed, an MCP client configured with `osaurus mcp` (e.g. Claude
      Desktop) lists and calls Osaurus tools; a tool set to Ask is refused
      with a message saying to set it to Auto.
- [ ] **Embeddings:** `curl -s http://127.0.0.1:1337/v1/embeddings -H 'Content-Type: application/json' -d '{"model":"potion-base-8M","input":"hello"}'`
      answers 256 numbers (the first call may take a moment to download
      the model). `"model":"potion-base-4M"` answers an error naming
      `potion-base-8M`.
- [ ] **Transcription:** record a short voice memo, then
      `curl -s http://127.0.0.1:1337/v1/audio/transcriptions -F file=@<memo.m4a> -F model=whisper-1`
      answers `{"text":"…"}` (macOS may ask for speech-recognition access
      the first time). Insights shows one row for it, not two.
- [ ] `curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:1337/v1/completions -d '{"model":"x","prompt":"hi"}'`
      prints 404 (raw completions need Apple silicon).
- [ ] **Agents over the API** (`SERVER_API_INTEL.md` stage 4a):
      `curl -s http://127.0.0.1:1337/agents` lists your agents, the
      Orchestrator included, each with its model and memory count.
- [ ] Create one: `curl -s http://127.0.0.1:1337/agents -H 'Content-Type: application/json' -d '{"name":"API Test","description":"Made over the API"}'`
      answers its `id`; it appears in the Agents list at once, with every
      capability off.
- [ ] Rename it: `curl -s -X PATCH http://127.0.0.1:1337/agents/<id> -H 'Content-Type: application/json' -d '{"name":"API Test 2","memory_enabled":true}'`
      answers `{"ok":true}`; the Agents list shows the new name and Memory on.
- [ ] Change its model: `curl -s -X PUT http://127.0.0.1:1337/agents/<id>/model -H 'Content-Type: application/json' -d '{"model":"<a model id>"}'`
      answers that `effective_model`; the agent's chat uses it.
- [ ] `curl -s http://127.0.0.1:1337/agents/<id>/tools` lists tools with
      `policy` and `remote_safe`; Apple app tools say `remote_safe: false`.
- [ ] Trying to rename the Orchestrator
      (`-X PATCH …/agents/00000000-0000-0000-0000-000000000001`) answers
      `agent_not_editable`.
- [ ] Delete the test agent: `curl -s -X DELETE http://127.0.0.1:1337/agents/<id>`
      answers `{"ok":true}` and it leaves the Agents list.
- [ ] **Background task over the API** (stage 4b): pick a custom agent's
      id from `curl -s http://127.0.0.1:1337/agents`, then
      `curl -s http://127.0.0.1:1337/agents/<id>/dispatch -H 'Content-Type: application/json' -d '{"prompt":"What is 2+2?","title":"API task"}'`
      answers `"status":"running"` and a `poll_url`. A background task
      toast appears in the app.
- [ ] `curl -s http://127.0.0.1:1337/v1/tasks/<task id>` shows it running,
      then `completed` with a `summary` and `output`.
- [ ] Dispatch a longer prompt, then `curl -s -X DELETE http://127.0.0.1:1337/tasks/<task id>`:
      the task stops (toast says cancelled; status says `cancelled`).
- [ ] A made-up agent id (`/agents/00000000-0000-0000-0000-00000000abcd/dispatch`)
      answers `agent_not_found` and starts nothing.
- [ ] **Streamed agent run** (stage 4c): with a custom agent that has a
      model set,
      `curl -N http://127.0.0.1:1337/agents/<id>/run -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"What time is it? Use a tool."}]}'`
      streams `data:` chunks: the answer's text, plus `osaurus_agent_tool`
      chunks with `"phase":"started"` then `"phase":"completed"` (same
      `call_id`, with a `label` and the tool's `result`), then `[DONE]`.
      No odd escape characters appear in the text.
- [ ] The same with `/agents/default/run` runs the Orchestrator.
- [ ] Add `"stream_options":{"include_usage":true}`: the last chunk before
      `[DONE]` carries `usage` (only for providers that report it, e.g.
      DeepSeek).
- [ ] An agent with a tool set to **Ask**: asking it to use that tool in a
      run shows no approval card; the tool's result says it needs approval
      in the app.
- [ ] Stop `curl` (Ctrl-C) during a long answer: the run stops (Insights
      shows the request ended).
- [ ] `curl -s http://127.0.0.1:1337/runs/abc/events` answers
      `run_not_found`.
- [ ] **Phone cards** (stage 4d): `curl -s http://127.0.0.1:1337/approvals`
      answers `{"approvals":[]}`; `/config/approvals` the same;
      `/secrets/prompts` and `/computer-use/prompts` answer
      `{"prompts":[]}`. (They fill only for runs from the paired phone,
      retested with `W-identity-mobile`.)
- [ ] `curl -s -X POST http://127.0.0.1:1337/approvals/00000000-0000-0000-0000-000000000001 -H 'Content-Type: application/json' -d '{"decision":"allow"}'`
      answers 400; with `"deny"` it answers 404 `approval_not_pending`.
- [ ] Regression: an Ask tool in a Mac chat still shows the approval card,
      and an Ask tool in a `curl` run is still refused without a card.
- [ ] Regression: ask the Orchestrator in a Mac chat to change its
      settings (e.g. "set the new-chat agent to the Orchestrator"); the
      review card still appears in that chat and Apply works.
- [ ] **Memory ingest** (stage 4e): with Memory on, pick a custom agent
      whose memory distillation is **on** (agent settings) and run
      `curl -s http://127.0.0.1:1337/memory/ingest -H 'Content-Type: application/json' -d '{"agent_id":"<agent id>","conversation_id":"rosy-ingest-1","turns":[{"user":"I keep three beehives on my roof and harvest about twenty kilos of honey a year.","assistant":"Lovely, noted."}]}'`
      — after the model answers, the reply has `"distillation":"distilled"`
      and an `episode_id`, and Memory shows a new episode about beehives
      for that agent.
- [ ] Run the same command again: Memory still shows **one** episode for
      that conversation, not two.
- [ ] The same with an agent whose distillation is **off**: the reply says
      `"distillation":"skipped:distillation_opted_out"` and no episode
      appears (nothing is sent to the model).
- [ ] Use the Orchestrator's id (from `curl -s http://127.0.0.1:1337/agents`)
      as `agent_id`: the reply is 403. With Memory turned off in Settings,
      any agent answers 503 `memory_disabled`.
- [ ] **Chat history** (stage 5a): `curl -s http://127.0.0.1:1337/sessions`
      lists your chats newest first (title, agent, pinned, archived) — the
      same as History in the app, without archived ones.
      `curl -s 'http://127.0.0.1:1337/sessions?q=<a word from inside a chat>'`
      finds that chat by its message text.
- [ ] `curl -s http://127.0.0.1:1337/sessions/<id>` shows that chat's turns
      with their text, thinking and tool calls. For a chat where you
      attached a photo, the turn lists `images`, and
      `curl -s -o /tmp/turn.jpg http://127.0.0.1:1337/sessions/<id>/turns/<turn id>/images/0`
      saves the photo (open it to check).
- [ ] With that chat **open in a window**:
      `curl -s -X PATCH http://127.0.0.1:1337/sessions/<id> -H 'Content-Type: application/json' -d '{"title":"Renamed by curl","pinned":true}'`
      — the window's title and the sidebar update at once, and the new
      title survives sending another message in that chat.
- [ ] Pick a scratch chat with at least two exchanges and copy the id of
      its last user turn from the `/sessions/<id>` output, then
      `curl -s -X POST http://127.0.0.1:1337/sessions/<id>/truncate -H 'Content-Type: application/json' -d '{"from_turn_id":"<turn id>"}'`
      — the reply says how many turns went, and the chat (open or closed)
      ends before that turn. While the chat is still answering, the same
      call answers 409 `session_busy`.
- [ ] `curl -s -X DELETE http://127.0.0.1:1337/sessions/<scratch id>` with
      that chat open: the window moves off it and it disappears from
      History; reopening the app doesn't bring it back.
- [ ] `curl -s http://127.0.0.1:1337/projects` lists your projects and
      installed plugins.
- [ ] **Model picker** (stage 5b): `curl -s http://127.0.0.1:1337/models/picker`
      lists the same chat models as the composer's picker, Osaurus first,
      each with its `tab_title`, and `favorites` matches your hearted models.
- [ ] `curl -s -X PUT http://127.0.0.1:1337/models/favorites -H 'Content-Type: application/json' -d '{"key":"<a favorite_key from the picker>","favorite":true}'`
      — the model shows a heart in the composer's picker; `false` removes it.
- [ ] Open a chat on a model with a Thinking switch (a Qwen3 model) and run
      `curl -s -X PUT http://127.0.0.1:1337/models/options -H 'Content-Type: application/json' -d '{"model":"<its id>","option":"thinking","value":true}'`
      — the composer's Model Options shows Thinking on without reopening
      the chat; `"value":null` puts it back to default.
- [ ] **Router spend** (security): Credits page, Osaurus Router on. With
      "Allow local API access without a key" **off**, a chat completion on
      an Osaurus model is refused:
      `curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:1337/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"<an Osaurus model id from the picker>","messages":[{"role":"user","content":"hi"}]}'`
      prints `403`, and no credits are spent. Turn the switch **on** and
      the same call answers (and spends a little). Turn it off again.
- [ ] With the switch off: a chat in the app on that Osaurus model still
      answers, and Memory still distils (Settings › Memory, "Distill
      pending"), so in-app use is never refused.
- [ ] `curl -s http://127.0.0.1:1337/credits/balance` answers 403
      `credits_access_not_authorized` with the switch off, and your balance
      with it on.
- [ ] **Images and video** (stage 6). These spend credits or Venice money;
      each paid step says so. `curl -s http://127.0.0.1:1337/models/picker`
      now also lists the Osaurus Cloud and Venice image models with
      `"kind":"image"` and a `cloud` block (its `target`, aspect ratios and
      a `price_label` such as "From 4 credits"). Video models are not in
      the picker list.
- [ ] Copy one image model's `cloud.target` and send it **without**
      permission to spend:
      `curl -s -X POST http://127.0.0.1:1337/v1/images/generations -H 'Content-Type: application/json' -d '{"prompt":"a red apple","target":<the target>}'`
      — 403, "requires allow_remote_media_spend=true", nothing spent.
- [ ] **Paid:** the same with `"allow_remote_media_spend":true` and
      `"response_format":"b64_json"` added: after a few seconds the reply
      holds `data[0].b64_json`. Without `response_format` it holds a
      `file://` URL under `~/.osaurus/generated-images/`; open it. Insights
      shows the request with the model and size.
- [ ] **Paid:** add `"stream":true` instead: the reply is `data:` lines — a
      `queued` event with a `job_id`, then `completed` with the image, then
      `[DONE]`.
- [ ] `curl -s -X POST http://127.0.0.1:1337/v1/images/generations -H 'Content-Type: application/json' -d '{"prompt":"a red apple","model":"flux"}'`
      (a bare model name means an on-device model) answers 501 "needs an
      Apple Silicon Mac". So do `/v1/images/edits` and `/v1/images/upscale`
      with an image, and `curl -s http://127.0.0.1:1337/v1/images/models`
      lists no models.
- [ ] **Video quote (free):** with a Venice or Osaurus Cloud video model
      (its target from Cloud Models / the composer:
      `{"backend":"osaurus_cloud","model":"<id>"}` or
      `{"backend":"remote_provider","provider_id":"<Venice provider id>","model":"<id>"}`):
      `curl -s -X POST http://127.0.0.1:1337/v1/videos/quote -H 'Content-Type: application/json' -d '{"prompt":"waves at sunset","duration":"5s","target":<target>}'`
      answers `quote_usd`, a `quote_token` and `expires_at`.
- [ ] Sending that to `/v1/videos/generations` with the `quote_token` but
      without `allow_remote_media_spend` answers 403; with a made-up
      token and the flag it answers 400 about the quote. **Paid, optional:**
      with the real token and the flag it answers 202 with a job `id`;
      `curl -s http://127.0.0.1:1337/v1/videos/jobs/<id>` shows its status,
      and once `completed`,
      `curl -s -o /tmp/clip.mp4 http://127.0.0.1:1337/v1/videos/jobs/<id>/content`
      saves the video. A token works once.
- [ ] **Admin** (stage 7): `curl -s http://127.0.0.1:1337/admin/cache-stats`
      answers `"status":"ok"` with empty `models` and a `storage_locations`
      block whose `active_root` is your `~/.osaurus`.
      `curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:1337/admin/runtime-settings`
      prints `501`.
- [ ] **Expose to Network, after updating:** Settings › Server › Settings ›
      Connection shows **Expose to Network** off, even if it was on before
      (Intel never honoured it; this update turns a saved "on" off once).
      `curl -s http://127.0.0.1:1337/health` still answers.
- [ ] Turn **Expose to Network** on and save. The Server tab's address
      changes to Rosy's network address (`http://192.168.…:1337`). From the
      phone's browser or another computer on the same Wi-Fi,
      `http://<that address>:1337/health` answers. `…/v1/models` from
      there answers 401 without an access key, and lists the models with
      `Authorization: Bearer <a key from Access Keys>`.
- [ ] While it's on, `curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:1337/v1/models`
      on Rosy itself prints `401` (local callers need a key too). An
      Osaurus action in Shortcuts still works.
- [ ] Quit and reopen Osaurus: the switch is still on (the one-time reset
      doesn't come back) and the other device still reaches `/health`.
- [ ] Turn it off and save: the other device can't connect any more, and
      the key-less local curl to `/v1/models` answers 200 again.
- [ ] Optional: on an agent's page, turn **Local Network Discovery** on.
      Expose to Network turns itself on (the warning under the switch says
      so). Turn discovery off, then turn Expose to Network off by hand.
- [ ] **Use with Codex CLI** (stage 8): Server › Overview shows the card
      under Command Line Tool. Its Model menu lists the same ids as
      `curl -s http://127.0.0.1:1337/v1/models` (the models switched on in
      Server › Models); with none switched on it says so. Picking a model
      updates the snippet (`model = "…"`, and `model_context_window` when
      the catalog knows it).
- [ ] With an Osaurus Router model picked and Credits' "Allow local API
      access without a key" off, the card shows the note about Credits;
      with a Venice (or other) model it doesn't.
- [ ] **Copy** puts both files and `codex --profile osaurus` on the
      clipboard. If Codex CLI is installed: the Add to `~/.codex` button
      reports what it wrote; `~/.codex/config.toml` keeps everything that
      was there plus an `osaurus managed` block, and a second click replaces
      that block instead of adding another. `codex --profile osaurus`
      answers a short prompt on a non-Router model.

## Release candidate 1.0.61 (build 62) — smoke pass (2026-10-30)

Candidate for public release 1.0.61 (to be cut as build 63 once this passes).
It carries everything since 1.0.60: the 10-26 / 10-27 upstream audits, the
memory database at schema v10, themes, onboarding, providers, image and video,
Mac Automation, Browser Use, the agent page redesign and the local API server
(stages 0–5b). The sections above hold the full checks; this pass covers what
would hurt most if a release broke it.

- Candidate: `1.0.61` build `62` (Debug, thin x86_64, macOS 13.0 minimum,
  built with Xcode 27.2 / SDK 27.2), from `f5fc5ab00`.
- Archive: `build/rosy-deploy/Osaurus-Intel-RC-1.0.61-62-2026-10-30.zip`
  in the main checkout (85,901,868 bytes), SHA-256
  `4bc39c1f95c06ef759e235a9b07e4a097af851e60337f5a8d1ec8914a4d572be`.
- Checked on the build Mac: ZIP valid, six framework symlinks kept, strict
  codesign passes with the stable Intel certificate, canonical `~/.osaurus`,
  Sparkle key `bYYJJqFx…`. **Not launched there:** the build Mac runs a macOS
  27.2 beta that crashes any binary built with the 27.2 SDK
  (`TEST_STORAGE_SAFETY.md`, "2026-10-30 gate crash"). Rosy (Ventura 13)
  takes the inlined code path and is the first launch.
- Rosy's build number becomes `62`; the public release must use `63` or
  higher.

Before installing: quit Osaurus. Optional safety copy of `~/.osaurus`
(the memory database upgrade below is one-way).

- [ ] **Launch:** the app opens without a crash; no storage or memory warning
      on Settings → Storage.
- [ ] **Memory upgrade:** Memory still lists your pinned facts and episodes;
      ask something you told it in an older chat and it is recalled.
- [ ] **Chat:** a chat on an Osaurus Router model and one on another provider
      both answer; an image attached to a vision model is described.
- [ ] **Approval card:** set a tool to Ask (e.g. `file_write`), ask for it in
      a chat with a folder: one card appears, Allow runs it.
- [ ] **Onboarding** shows only on a fresh profile; on Rosy's existing data it
      does not appear.
- [ ] **Credits:** the page shows "Allow local API access without a key"
      under the Router switch, off; chatting on a Router model still works.
- [ ] **Local API:** `curl -s http://127.0.0.1:1337/health` answers;
      `curl -s http://127.0.0.1:1337/sessions` lists your chats.
- [ ] **Quit and relaunch:** tabs and the open chat come back.

Result (2026-11-01, Rosy on Ventura 13.7.8): launch, memory upgrade,
approval card, onboarding, Credits switch, local API and tab restore
**passed**. Chats on `e2ee-qwen3-8-27b` and `venice-uncensored-1-2` (both
Router), a Nano Banana 2 Lite image and responsiveness **failed**; release
held. Causes and fixes: `UPSTREAM_SYNC.md`, "Rosy candidate 1.0.61 (build
62): results and fixes". Next candidate: build 63.

## Release candidate 1.0.61 (build 63) — retest of the failures (2026-11-01)

Build 62 plus the fixes in `UPSTREAM_SYNC.md`, "Rosy candidate 1.0.61
(build 62): results and fixes" (Router output cap, memory block on the user
message, Venice provider settings).

- Candidate: `1.0.61` build `63` (Debug, thin x86_64, macOS 13.0 minimum),
  from `c41913be6`.
- Archive: `build/rosy-deploy/Osaurus-Intel-RC-1.0.61-63-2026-11-01.zip` in the
  main checkout (85,912,927 bytes), SHA-256
  `d51f53ed996e93ee44e1002aea064deb323e43c905e783180253fe87731fa348`.
  ZIP valid, six framework symlinks kept, strict codesign passes.
- Rosy's build number becomes `63`; the public release needs `64` or higher.

- [ ] **Qwen on the Router:** in a new chat on `e2ee-qwen3-8-27b`, ask two or
      three questions in a row. Every turn answers with visible text (it may
      still be slow while the model thinks); none says "no visible text", and
      the footer's token count goes above 1,024 when the answer is long.
- [ ] **Long answer on a Router model:** ask a DeepSeek model on the Router for
      something long ("explain X in detail, with examples"); the answer
      finishes instead of stopping mid-sentence.
- [ ] **Venice Uncensored on the Router:** a new chat, three different
      questions; each gets its own answer, with no paragraph repeated from the
      previous turn.
- [ ] **Memory and the clock still reach the model:** ask "what time is it?"
      in a chat with an agent that uses Apple apps (or "what's in my
      database?" with an agent database); the answer knows. Ask something you
      told it in an older chat; it still remembers.
- [ ] **Image turn:** attach a photo and ask about it; it is described.
- [ ] **Slowdown:** after the chats above, if the app feels slow, Activity
      Monitor screenshots: CPU tab (sorted by % CPU) and Memory tab with the
      Memory Pressure graph.
- [ ] **Image generation (server check):** Nano Banana 2 Lite. If it still
      fails with "provider returned invalid image media", try the same model
      in the regular app on the M4 Mac; the same error there confirms it is
      the Router's.

## Release candidate 1.0.61 (build 64) — memory gate and traffic lights (2026-11-01)

Build 63 result: Qwen answers every turn (no Thinking block shown yet);
Venice Uncensored answered old chats from the memory block; traffic lights
had no hover symbols and red closed a tab; Conversation settings gaps (also
in 1.0.60, backlog `W-settings-ventura-gaps`). Fixes: `UPSTREAM_SYNC.md`,
"Rosy candidate 1.0.61 (build 63): results and fixes".

- Candidate: `1.0.61` build `64` (Debug, thin x86_64, macOS 13.0 minimum),
  from `54cc3ae15`.
- Archive: `build/rosy-deploy/Osaurus-Intel-RC-1.0.61-64-2026-11-01.zip`
  (85,919,371 bytes), SHA-256
  `3fb081d0588d83f5abec9b7e3b43137e5e307c1b2f2f0207b44f2bea6cae40cf`, also on
  the build Mac's Desktop. ZIP valid, six framework symlinks kept, strict
  codesign passes.
- Rosy's build number becomes `64`; the public release needs `65` or higher.

- [ ] **Venice Uncensored:** a new chat with "Hello!" then two unrelated
      questions; each answer is about what you asked, not about another chat.
- [ ] **Memory when asked:** "what's my name?" and "do you remember what we
      said about <something from an older chat>?" are answered from memory;
      a plain "hello" doesn't bring up old topics.
- [ ] **Traffic lights:** hovering over the three buttons shows ×, − and +
      (also on an inactive window); red closes the whole chat window, and the
      tabs come back when you open a new one; ⌘W still closes just the tab.
- [ ] **Qwen:** still answers every turn. In Insights, for one Qwen turn,
      Copy ▾ → Copy response (server), and send it (for the missing Thinking).
- [ ] **Sunny with memory on:** a normal chat still feels like Sunny (persona
      and recent context intact).

Result (build 64, 2026-11-01): memory, traffic lights and Qwen **passed**.
Qwen's missing Thinking and Venice's persona are Router/model behaviour (see
`UPSTREAM_SYNC.md`, "Rosy candidate 1.0.61 (build 64): results"). Settings
layout issues (Behavior overlap, Folder Tool gaps) predate 1.0.61; backlog
`W-settings-ventura-gaps`.

## Paired iPhone: pairing (2026-11-02)

`W-identity-mobile` stage 1 (`IDENTITY_MOBILE_INTEL.md`). Needs the Osaurus
iPhone app (TestFlight) on a phone on the same Wi-Fi as Rosy. On this stage
the phone pairs but **can't chat yet** (that's stage 2, the Secure Channel);
the steps stop at pairing.

- [ ] Settings shows a **Mobile** tab between Credits and Identity. It has
      "Pair an iPhone", "Paired iPhone" and "Availability" with only **Keep
      Mac Awake for Paired iPhone** (no "Reach From Anywhere" yet, and no
      "On This Mac" section).
- [ ] With **Expose to Network** off, the page says "This Mac only accepts
      connections from itself…" with an **Allow** button, and **Generate
      Pairing Code** is disabled. **Allow** turns it on and the button
      enables
      (Server › Settings › Connection now shows it on).
- [ ] **Generate Pairing Code** shows a 6-digit code (`123 456`) and
      "Expires in 4:59" counting down. `curl -s http://127.0.0.1:1337/pair/hello` answers
      `"pairing":true` while it shows, `false` after **Cancel**.
- [ ] In the iPhone app, find the Mac (Bonjour lists it by Rosy's name; if
      not, the app probes the network or takes a typed address) and type a
      **wrong** code: the app says the code is wrong, and the Mac's code
      stays up. Five wrong tries end the code.
- [ ] Generate a new code and type it correctly: the app reports it's
      paired, the Mac's code disappears, and **Paired iPhone** shows the
      phone's name, the pairing date and "access until" about 90 days out.
      Settings › Identity › Access Keys lists a "Mobile" key.
- [ ] `~/Library/Logs/Osaurus/mobile-connect.log` exists and records the
      code, the pairing and the phone's requests, but never the code
      digits or the key.
- [ ] Pair again from the phone with a fresh code: still one paired
      phone, and the previous "Mobile" key shows as revoked.
- [ ] **Unpair** (with its confirmation) clears Paired iPhone; the
      "Mobile" key is revoked.
- [ ] With Keep Mac Awake on and a phone paired, `pmset -g assertions`
      lists an Osaurus "keep this Mac reachable" assertion; after Unpair
      (or with the switch off) it's gone.

## Paired iPhone: Secure Channel (2026-11-03)

`W-identity-mobile` stage 2 (`IDENTITY_MOBILE_INTEL.md`). Same phone and
Wi-Fi as the pairing section above; pair first. Stage 3 adds resuming
after the app goes to the background, so keep the app in front while a
reply streams.

- [ ] Agents: the app lists Rosy's agents (or the built-in one) without a
      "Connection unavailable", "Update Osaurus" or "Upgrade required"
      message.
- [ ] Chat: send a message to an agent and watch the reply stream in. The
      model and the reply match what the same agent gives on the Mac.
- [ ] Chat history: the app's history lists Rosy's chats, and opening one
      shows its messages.
- [ ] Models: the app's model picker lists the same models as the Mac's
      picker.
- [ ] Approvals: give an agent a tool that asks first (for example
      Folder writes set to Ask), ask it from the phone to use the tool,
      and approve the card on the phone. The run continues. Deny it once
      too: the run reports the tool was declined.
- [ ] Insights (Settings › Insights) lists the phone's requests as
      `/secure/session` and the inner paths (`/agents`, `/sessions`, …)
      with bodies shown as `[sealed, N bytes]`, never the message text.
- [ ] With Expose to Network on, from Terminal on another machine,
      `curl -s -o /dev/null -w '%{http_code}' -X POST http://<Rosy LAN IP>:1337/secure/session -d '{'`
      prints `400` (the handshake route answers on the network and refuses
      a bad body), and
      `curl -s -o /dev/null -w '%{http_code}' http://<Rosy LAN IP>:1337/sessions`
      prints `401` (no plaintext chat history without a key).
- [ ] Unpair on the Mac: the app's next request fails (it asks to pair
      again).


## Paired iPhone: replies in the background, voice calls (2026-11-03)

`W-identity-mobile` stage 3a (`IDENTITY_MOBILE_INTEL.md`). Same phone and
Wi-Fi; pair first. Continuing a Mac chat on the phone is not in this build
(stage 3b).

- [ ] Background: ask an agent something with a long answer (for example
      "write a 600-word story"). Once it starts streaming, switch to
      another app on the phone for about 30 seconds, then come back. The
      reply has carried on: the text written while you were away is there,
      and the rest keeps streaming.
- [ ] Locked phone: same, but lock the phone instead for about a minute.
      Unlocking shows the finished (or still-streaming) reply, not an
      error or an empty bubble.
- [ ] Stop: start another long reply and tap Stop on the phone. It stops
      within a second or two, and Insights shows a `/runs/…/stop` request.
- [ ] Voice call: start a voice call with an agent in the app and ask a
      question ("what's a good name for a cat?"). The spoken answer is one
      to three plain sentences: no "bullet point" or "asterisk" read out,
      no long list.
- [ ] Thinking: pick a reasoning model for the agent, turn its Thinking
      off in the app's model picker, and send a message: the reply comes
      without a thinking section. Turn Thinking back on: the next reply
      shows its thinking again. The Mac's chat picker shows the same
      choice for that model.

## Paired iPhone: continuing Mac chats (2026-11-03)

`W-identity-mobile` stage 3b (`IDENTITY_MOBILE_INTEL.md`). Same phone and
Wi-Fi; pair first. Sending images from the phone is not in this build
(stage 3c).

- [ ] Continue a Mac chat: on Rosy, have a short chat with an agent ("my
      cat is called Miso"). On the phone, open that chat from its history
      and ask "what's my cat called?". The answer uses the earlier
      messages (Miso), and the phone's question and the answer appear in
      the chat on Rosy, in order, without any memory text in the question.
- [ ] Window open: repeat with that chat open in a Rosy window. The new
      messages show up in the window as the phone's reply ends.
- [ ] Tool steps: from the phone, ask something that uses a tool (for
      example "what time is it?"). On Rosy, the chat shows the tool call as
      finished with its result, not as still running.
- [ ] New chat from the phone: start a new chat on the phone and send a
      message. Rosy's History gains a chat titled from that message, with an
      iPhone badge and "via iPhone"; opening it shows a tab labelled
      "via iPhone". Reopen it on the phone and send another message: it
      stays one chat on both.
- [ ] Held send: start a long reply from the phone in a chat that is open
      on Rosy, then send a message in that chat on Rosy straight away. It
      waits (shown as queued) and goes once the phone's reply is in, below
      it. History shows the chat as running while the phone replies.
- [ ] Continue Phone Chats on This Mac (Settings › Mobile, on): lock Rosy,
      use a chat on the phone, then unlock Rosy. That chat comes to the
      front. Turn the switch off and repeat: nothing opens.
- [ ] Voice call in a chat: start a voice call from a chat on the phone,
      ask one question, end the call. On Rosy the chat shows the question
      and the short answer, with no "[Voice call]" text in the question.

## Paired iPhone: images from the phone (2026-11-03)

`W-identity-mobile` stage 3c (`IDENTITY_MOBILE_INTEL.md`). Same phone and
Wi-Fi; pair first. Needs a cloud image model (Osaurus Cloud or Venice)
picked in the app; it spends credits, so use one image per step.

- [ ] Image in a chat: from a chat on the phone, ask the image model for
      "a watercolor fox". The image arrives on the phone, and on Rosy the
      chat shows the prompt and the image below it.
- [ ] Background: ask for another image and switch to another app on the
      phone right away for about 30 seconds. Coming back, the image is
      there (or still generating, then arrives). Rosy's Insights shows one
      `/images/generations` request for it, not two.
- [ ] New image chat: start a new chat on the phone whose first message is
      an image prompt. Once the image is in, Rosy's History has a new chat
      with an iPhone badge holding the prompt and the image.
- [ ] Stop: ask for an image and stop it on the phone before it arrives.
      The phone shows it as stopped; no image is added to the chat.

## Paired iPhone: Reach From Anywhere (2026-11-03)

`W-identity-mobile` stage 4 (`IDENTITY_MOBILE_INTEL.md`). Pair first. Turning
this on connects Rosy to the Osaurus relay (`agent.osaurus.ai`).

- [ ] First launch of this build: Settings › Mobile shows **Reach From
      Anywhere** off, and Settings › Server › Relays shows every agent's
      relay off, even if they were on before.
- [ ] Turn **Reach From Anywhere** on. Under it a status row appears and,
      within a few seconds, says the relay is connected (not an error).
      The Relays section in Settings › Server shows the phone's agents on
      and connected.
- [ ] Away from home: turn the phone's Wi-Fi off (mobile data only) and
      open the app. Agents load, a chat streams a reply, and the chat
      shows up on Rosy as with Wi-Fi.
- [ ] Quit and reopen Osaurus with Reach From Anywhere on: the relay
      reconnects by itself (status row green again), and the phone on
      mobile data works again.
- [ ] Turn **Reach From Anywhere** off: the status row goes away, the
      Relays section shows the agents off, and the phone on mobile data can
      no longer reach Rosy (it says it can't connect).
- [ ] Agent with a long name (40+ characters) and Bonjour on, with Expose
      to Network on: the phone on Wi-Fi still finds it when pairing.

## Owner redeem on `/pair-invite` (2026-11-03)

`W-identity-mobile` stage 5 (`IDENTITY_MOBILE_INTEL.md`). Owner redeem
seals keys with HPKE, which needs macOS 14, so on Rosy (Ventura) it is
expected to refuse. From Terminal on Rosy, with the server running:

- [ ] `curl -s -X POST http://127.0.0.1:1337/pair-invite -H 'Content-Type: application/json' -d '{"owner_redeem":{"v":1,"agent_address":"0x00000000000000000000000000000000000000aa","device_id":"test"}}'`
      prints `{"error":"Owner redeem needs macOS 14 or later on this Mac"}`.
- [ ] `curl -s -X POST http://127.0.0.1:1337/pair-invite -H 'Content-Type: application/json' -d '{"team_redeem":{"v":1}}'`
      prints the "aren't available on this Mac yet" error.
- [ ] Insights lists both `/pair-invite` requests with `device_id` shown as
      `<redacted>`.
- [ ] Pairing the iPhone with the 6-digit code (earlier sections) still
      works: owner redeem is an extra way in, not a replacement.

## Osaurus ID (2026-11-03)

`W-identity-mobile` stage 6 (`IDENTITY_MOBILE_INTEL.md`). Needs the Osaurus
Router on (the card's **Open Router settings** button goes there) and an
identity. A claim is permanent, so
only claim a handle you want to keep.

- [ ] Settings › Identity starts with an **OSAURUS ID** card above the
      master address.
- [ ] If your account already has an Osaurus ID (claimed on the M4), the
      card shows that `@handle`, and the page header reads
      "@handle · Your identity is active".
- [ ] If not: type a handle. Below the field it says whether it is
      available, taken, reserved or not allowed as you type. Claiming asks
      you to confirm first. (Skip the claim itself if you don't want one.)
- [ ] With a handle: **Edit** the display name and bio, save, quit and
      reopen Osaurus: the edits are still there.
- [ ] Turn the Osaurus Router off: the card shows one quiet line with a way
      to turn it back on, no error.

## Agent keys: device-scoped addresses (2026-11-03)

`W-identity-mobile` stage 7 (`IDENTITY_MOBILE_INTEL.md`). Existing agents keep
their addresses; new and rotated ones get an address tied to this Mac.

- [ ] Settings › Identity › Agent Addresses lists the same addresses as
      before the update for every existing agent, and no drift banner
      appears.
- [ ] The paired iPhone still lists and chats with your agents, and Reach
      From Anywhere (if on) still connects: their addresses didn't change.
- [ ] Create a new agent and give it an address: it gets one. Edit and
      save the agent (change its description), then reopen Identity: still
      no drift banner, same address.
- [ ] Generate an agent-scoped access key for that new agent and use it:
      `curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer <key>" http://127.0.0.1:1337/agents`
      prints `200`.
- [ ] Rotate that agent's key in Identity: it gets a new address, the old
      access key stops working (`401`), no drift banner.
- [ ] Export that agent as a bundle and import it on the M4: the import
      review says the address was created on another device and keeps it.

## Release candidate 1.0.62 (build 66) — smoke pass and new sections (2026-11-03)

Candidate for public release 1.0.62. It carries everything since 1.0.61:
`W-server-api` stages 6–8 (images and video over the API, admin routes,
Expose to Network, Use with Codex CLI) and all of `W-identity-mobile` (the
paired iPhone, stages 1–7).

- Candidate: `1.0.62` build `66` (Debug, thin x86_64, macOS 13.0 minimum,
  SDK 27.2), from `5a5789a05`.
- Archive: `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-66-2026-11-03.zip`
  in the main checkout (87,475,678 bytes), SHA-256
  `681db193e65e97eb4a295937c5bd51a94836566671621264382d8487614e64e1`.
- Checked on the build Mac: ZIP valid, six framework symlinks kept, strict
  codesign passes (stable Intel certificate), canonical `~/.osaurus`,
  Sparkle key `bYYJJqFx…`. **Not launched there** (macOS 27.2 beta, see
  `TEST_STORAGE_SAFETY.md`, "2026-10-30 gate crash"). Rosy is the first
  launch.
- Rosy's build number becomes `66`; the public release must use `67` or
  higher.

**On first launch, once:** a saved "Expose to Network" is turned off, and
every saved per-agent relay tunnel is turned off. Turn them on again if you
want them. Reach From Anywhere starts off.

Smoke pass first (what would hurt most if a release broke it):

- [ ] **Launch:** opens without a crash; Settings › Storage shows no warning.
- [ ] **Chat:** a Router model and another provider both answer.
- [ ] **Identity:** Settings › Identity shows the same master and agent
      addresses as before, no drift banner, and the Osaurus ID card on top.
- [ ] **Local API:** `curl -s http://127.0.0.1:1337/health` answers.
- [ ] **Quit and relaunch:** tabs and the open chat come back.

Then the sections added since 1.0.61, in this order (the iPhone ones need
the phone on the same Wi-Fi):

1. "Local API server: access-key gate": the **Images and video** (stage 6),
   **Admin** (stage 7) and **Use with Codex CLI** (stage 8) items.
2. "Paired iPhone: pairing".
3. "Paired iPhone: Secure Channel".
4. "Paired iPhone: replies in the background, voice calls".
5. "Paired iPhone: continuing Mac chats".
6. "Paired iPhone: images from the phone" (spends a few credits).
7. "Paired iPhone: Reach From Anywhere" (connects Rosy to the relay).
8. "Owner redeem on `/pair-invite`" (expected to refuse on Ventura).
9. "Osaurus ID" (skip the claim unless you want to keep the handle).
10. "Agent keys: device-scoped addresses".

## Plugin host safety (2026-11-04)

`W-plugin-reliability` stage 2a (`UPSTREAM_SYNC.md`, "Plugin host safety").
Not in candidate 66. Plugins' web requests now go through upstream's checks.
Needs the `fetch` plugin from Settings › Plugins and a custom agent with its
tool on.

- [ ] Ask the agent to fetch `https://example.com` with the fetch tool: it
      returns the page.
- [ ] Ask it to fetch `http://github.com` (redirects to https): it still
      returns the page.
- [ ] Ask it to fetch `http://127.0.0.1:1337/health`: the tool result says
      `ssrf_blocked` and the request is refused. Same for
      `http://192.168.1.1/`.
- [ ] Settings › Insights › **Tools** scope: the fetches appear as plugin
      call rows (`/host-api/http → <url>`), the refused ones with an error
      status.
- [ ] Plugins still load after a relaunch, and the plugin's Configure sheet
      still shows its saved keys.

## Plugin database (2026-11-05)

`W-plugin-reliability` stage 2b (`UPSTREAM_SYNC.md`, "Plugin database").
Not in candidate 66. Plugin data moves from a plaintext file into an
encrypted one on the plugin's first use. Needs the `memo` plugin and a
custom agent with its tools on. If memo was already used on Rosy, do the
first item **before** anything else touches memo.

- [ ] Before updating, if memo has saved memos: note what `memo_list`
      returns. After updating, ask the agent to list memos: the same memos
      come back.
- [ ] Finder › `~/.osaurus/Tools/memo-intel/`: `plugin.db` is gone and
      `data/data.db` exists. (If memo was never used, there is no
      `plugin.db` and `data/data.db` appears after the first memo.)
- [ ] Save a new memo, quit, relaunch, list memos: it's there.
- [ ] Clear memos with `memo_clear`, then list: empty.
- [ ] Settings › Storage shows no key-mismatch warning.

## Plugin dispatch and task events (2026-11-05)

`W-plugin-reliability` stage 2c (`UPSTREAM_SYNC.md`, "Plugin dispatch and
task events"). Not in candidate 66. No Intel registry plugin starts
background tasks or listens for task events, so there is nothing new to
see. This is a regression pass:

- [ ] Each installed plugin's tools still run from a chat (`time`, `hello`,
      `fetch`, `memo`).
- [ ] A schedule or a background agent run still starts, finishes, and
      shows its toast and menu-bar row.
- [ ] Quit while a plugin is loaded: no crash on quit or on the next
      launch.

## Plugin inference (2026-11-05)

`W-plugin-reliability` stage 2d (`UPSTREAM_SYNC.md`, "Plugin inference").
Not in candidate 66. Only the `memo` plugin calls a model (its `ask_model`
tool). Needs `memo` installed and a chat agent with a working model.

- [ ] In a chat, ask: "Use memo's ask_model to ask the model what the
      capital of France is." The tool card's result is a JSON reply with
      `"object":"chat.completion"` and the answer in `choices`; the chat's
      reply uses it.
- [ ] A new chat appears in the sidebar with the memo badge, holding that
      question and the model's answer. It does not include the agent's
      system prompt or a `[Memory]` block.
- [ ] Settings → Insights → Tools: a `POST /host-api/chat/completions` row
      for memo, with the request and reply.
- [ ] While `ask_model` runs, the notch shows memo's activity, and it
      clears when the call ends.
- [ ] Regression: `memo_save`, `memo_list`, `time`, `hello` and `fetch`
      still work from a chat.

## Plugin loading, step 1 (2026-11-05)

`W-plugin-reliability` stage 2e-1 (`UPSTREAM_SYNC.md`, "Plugin loading,
step 1"). Not in candidate 66. Plugins now load as upstream's plugin
object. Needs the Intel registry plugins (`time`, `hello`, `fetch`,
`memo`) installed.

- [ ] Settings… → Plugins → Installed: the four plugins are listed as
      before; opening one shows its version, description and tools.
- [ ] In a chat, ask for the time. The `get_current_time` call shows an
      **approval card** first (new: upstream asks before a plugin tool
      runs). Approve it; the answer arrives. Choose **Always Allow** and
      ask again: no card.
- [ ] `memo_save` then `memo_list` from a chat (approve each): the saved
      note is listed. `hello` and `fetch` still work.
- [ ] Settings → Agents → a custom agent: a **Memo** tab is new. It
      shows memo's instructions; edit them for this agent and save. In a
      chat with that agent where memo's tools are used, Prompt Inspector
      (or the system prompt view) shows the edited text under "Plugin
      Instructions"; another agent still gets memo's own text.
- [ ] Settings → Plugins: no plugin shows a load error. If one does, the
      message says why (for example a wrong `plugin_id` or a newer
      Osaurus needed); note it.
- [ ] Uninstall `hello` and reinstall it: its tool disappears from the
      Tools tab after the uninstall and comes back after the reinstall,
      without restarting, and still answers in a chat. Same for
      **Update** on any plugin that offers one: no crash, and the new
      version answers.
- [ ] Regression: the Apple app tools and web search still work (the
      retired `search-intel` plugin stays unloaded).

## Plugin loading, step 2 (2026-11-06)

`W-plugin-reliability` stage 2e-2 (`UPSTREAM_SYNC.md`, "Plugin loading,
step 2"). Not in candidate 66. A plugin that crashes Osaurus while loading
is set aside on the next launch.

- [ ] Launch with the four Intel plugins installed: all load as before
      (Settings… → Plugins → Installed), and `~/.osaurus/Tools` holds no
      `.currently_loading` or `.quarantine` file afterwards
      (`ls -a ~/.osaurus/Tools`).
- [ ] Simulated crash: quit Osaurus, run
      `printf time-intel > ~/.osaurus/Tools/.currently_loading`, launch.
      Time shows "Plugin quarantined after a crash during load" with
      **Retry** and **Uninstall**; asking for the time in a chat has no
      plugin tool. The other plugins work.
- [ ] Click **Retry**, confirm: Time loads again and answers in a chat.
- [ ] Create a custom agent, then delete it: no error, and the other
      agents' plugins still work.
- [ ] Regression: the retired search plugin stays unloaded; web search
      and the Apple app tools still work.

## Plugin loading, step 3 (2026-11-06)

`W-plugin-reliability` stage 2e-3 (`UPSTREAM_SYNC.md`, "Plugin loading,
step 3"). Not in candidate 66. Upstream's per-agent plugin settings
screen. No Intel plugin declares settings yet, so most of this is a
regression check.

- [ ] Settings… → Plugins: the header has no gear button any more (it
      opened Intel's old settings sheet). The four plugin cards have no
      **Settings** button (none of them has keys).
- [ ] With the fake crash from "Plugin loading, step 2" (quarantined
      `time-intel`): **Installed** now lists Time with a red error and
      the failure message; opening it shows **Retry** and **Uninstall**.
      Retry brings it back to a normal card.
- [ ] Settings → Agents → a custom agent → **Memo** tab: instructions
      only, no "Configuration" section and no "Apple Silicon only"
      placeholder.

## Plugin loading, step 4 (2026-11-06)

`W-plugin-reliability` stage 2e-4 (`UPSTREAM_SYNC.md`, "Plugin loading,
step 4"). Not in candidate 66. The out-of-process plugin host is off by
default and no Intel plugin uses it, so this is a packaging check.

- [ ] The build script's summary shows `helper:` with an x86_64 binary
      (not "not embedded"), and
      `ls osaurus.app/Contents/Helpers` lists `osaurus-plugin-host`.
- [ ] The app launches normally (the helper is inside the signed bundle;
      `codesign --verify --deep osaurus.app` reports nothing).
- [ ] Regression: `time`, `hello`, `fetch` and `memo` tools still work.

## Plugin routes, web apps and the tunnel (2026-11-06)

`W-plugin-reliability` stage 2f (`UPSTREAM_SYNC.md`, "Plugin routes, web
apps and the tunnel"). Not in candidate 66. No Intel plugin has routes or
a web app yet, so this is mostly a regression and safety check.

- [ ] Terminal: `curl -s -o /dev/null -w '%{http_code}\n'
      http://127.0.0.1:1337/plugins/time-intel/x` (use the port from
      Settings → Server) prints `401` (no agent). With
      `-H "X-Osaurus-Agent-Id: <any agent id>"` it prints `404` (Time has
      no routes).
- [ ] The relay and Expose to Network stay off unless you turned them
      on; nothing in this change turns them on.
- [ ] Regression: the local API (`/health`, `/models`, chat completions
      with a key) and the four plugins' tools work as before.

## Plugin publishing, signed (2026-11-06)

`W-plugin-reliability` stage 2g-2 (`INTEL_PLUGIN_PUBLISHING.md`). Do this
after Renée has run `intel-plugins/publish-signed.sh` and pushed the plugin
repo. Works with the current build (66): it still installs the raw dylibs,
which are now built for macOS 13.

- [ ] Before reinstalling: Settings… → Plugins shows whether `time`,
      `hello`, `fetch` and `memo` loaded. A load error mentioning
      "macOS 26" (or a newer macOS) confirms the old dylibs couldn't load
      on Ventura; note what it says.
- [ ] Uninstall and reinstall each of the four. They load with no error.
- [ ] In a chat: the time (approve the card), `hello`, `fetch` on a page,
      `memo_save` then `memo_list`. All answer.

## Plugin installer on upstream's code (2026-11-06)

`W-plugin-reliability` stage 2g-3 (`UPSTREAM_SYNC.md`, "Plugin installer,
step 3"). Not in candidate 66. Needs the signed plugin repo published
first (`INTEL_PLUGIN_PUBLISHING.md`).

- [ ] First launch with plugins installed by an older build: Settings… →
      Plugins → Installed still lists them. In Terminal,
      `ls ~/.osaurus/Tools/time-intel` shows a `1.0.0` folder, a `current`
      link and (if Time had data) `data/`; the old `plugin.dylib` is no
      longer at the top.
- [ ] Browse lists the Intel plugins (no Apple Silicon-only catalog).
      Uninstall `hello`, then Install it: it installs without an error and
      answers in a chat. `ls ~/.osaurus/Tools/hello-intel/1.0.0` shows
      `plugin.dylib`, `receipt.json`.
- [ ] Settings… → Plugins: no plugin shows "No valid version directory
      found" or "requires a minisign signature".
- [ ] Regression: memo's notes saved before the update are still listed
      (`memo_list`).

## Background runs queue (2026-11-06)

`W-background-runs-sync` stage 1 (`UPSTREAM_SYNC.md`, "Background runs,
stage 1"). Not in candidate 66. Runs over the concurrency limit now wait
in line instead of being dropped.

- [ ] Settings… → General, Notifications section: note the current
      **Max Concurrent Tasks** value, then set it to 1.
- [ ] Create two schedules for a custom agent a minute apart, or run one
      schedule twice with Run Now. The second shows a toast "… queued a
      task" and the menu-bar card says "Queued — waiting for a free
      slot". When the first finishes, the second starts on its own and
      finishes.
- [ ] Cancel a queued run from its tab: it shows Cancelled and never
      starts, even after the running one finishes.
- [ ] A run that fails (for example a schedule on a model that errors)
      shows Failed on the menu-bar card and in its tab, not Completed.
- [ ] Set **Max Concurrent Tasks** back to the value you noted (empty
      uses the default).


## Background runs, stage 2-1 (2026-11-06)

`W-background-runs-sync` stage 2-1 (`UPSTREAM_SYNC.md`, "Background runs,
stage 2-1"). Not in candidate 66. Mostly internal; these are the visible
parts.

- [ ] Before updating: leave at least one finished schedule run open as a
      tab. After updating and relaunching, the tab is still there and opens
      its conversation.
- [ ] Start a schedule with Run Now, open its tab, and press Stop in the
      chat while it runs. The menu-bar card says "Stopped" (it used to stay
      on "Running…"), and the run's tab shows Cancelled.
- [ ] Start another run and close its tab's × (or cancel it from the
      sidebar) while it runs: the card says "Stopped".
- [ ] A schedule whose prompt makes the agent ask a clarifying question
      (for example "Ask me which file to summarize, then summarize it"):
      the card says "Waiting for your answer". Answer in the run's tab: the
      card goes back to "Running…", then "Finished".
- [ ] Close a chat window while its reply is still streaming and choose
      **Continue in Background**: the reply finishes, and the conversation
      comes back as a tab with the full answer.

## Background runs, stage 2-2 (2026-11-06)

`W-background-runs-sync` stage 2-2 (`UPSTREAM_SYNC.md`, "Background runs,
stage 2-2"). Not in candidate 66. Running chats that lose their tab are now
kept by the same manager as schedules.

- [ ] Ask a long question, and while it is still replying, close its tab
      (keep the window). In the sidebar the chat still shows as working.
      Click it: it opens in a tab with the reply still arriving.
- [ ] Do the same, but click the sidebar's Stop on that chat instead: the
      reply stops, and the chat keeps what had arrived.
- [ ] Close a tab mid-reply and wait for the reply to finish. Open a new
      chat window (or quit and relaunch): the finished chat comes back as
      a tab. Close that tab: it stays closed after another relaunch.
- [ ] Ask something that makes the agent ask you a question, then close the
      tab before answering. Reopen the chat from the sidebar: the question
      is still there, and answering it continues the run.
- [ ] Quit while a closed tab's chat is still replying: Osaurus quits
      normally (no hang), and after relaunch the chat has what arrived
      before the quit.
- [ ] Quit while a custom agent's schedule is running (Run Now, then quit
      right away). After relaunch, the agent's run history (Agents → the
      agent → Database → History) shows that run as cancelled, not still
      running.
- [ ] Open three tabs, rearrange them, and quit right away (⌘Q). After
      relaunch, the window opens with the same tabs in the same order.

## Coverage re-audit fixes (2026-11-07)

`W-cov-reaudit` stage 2 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage 2").
Not in candidate 66.

- [ ] Ask a question and press Stop right away, before any text appears.
      The reply row says "Interrupted — stopped before a response was
      produced." Quit and relaunch: the conversation still shows it.
- [ ] Ask a long question and press Stop mid-reply: the partial reply
      stays, with no "Interrupted" line.
- [ ] A custom agent with the Data Visualizer skill: ask it to "chart these
      numbers: 3, 7, 2, 9". It loads the skill and draws a chart (no
      "tool not found" loop).
- [ ] Skills → open a skill, add a reference file, then check it appears
      in the skill's file list and opens.
- [ ] If you have a second display: move a chat window and Settings onto
      it, close both, unplug the display, and reopen them. Both appear on
      the remaining screen.

## Remaining-rows re-audit (2026-11-08)

`W-cov-reaudit` stage 3f (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3f"). Not in candidate 66.

- [ ] Give an agent a Default Working Folder. Create a schedule for it
      with no folder and run it now: its chat works in that folder (ask it
      to list files).
- [ ] With an MCP server that returns screenshots (or any image), and a
      vision model: call the tool; the model describes the image. The tool
      card shows no base64.
- [ ] Delete two agents in a row from the agent list: the confirmation
      appears both times.
- [ ] In a folder chat, ask "list the files here": the tool card shows a
      readable list, not JSON.
- [ ] In an existing chat, send a message and quit Osaurus while it's
      still replying; reopen: your message is there.
- [ ] Plugins page at its narrowest window width: cards stay readable
      (one column).
- [ ] On a Mac running macOS 26: the header buttons have the glass circle;
      on Ventura they look as before.
- [ ] (Only on a spare install) Settings › General › Factory Reset: the
      overlay lists each step and Osaurus quits.

## Hang re-audit (2026-11-08)

`W-cov-reaudit` stage 3e (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3e"). Not in candidate 66.

- [ ] Have a long chat (hundreds of messages), send one more and let it
      finish: no beach ball at the end. Quit right away and reopen: the last
      reply is there.
- [ ] Rename, pin and archive that chat, quit at once, reopen: all three
      stuck.
- [ ] Schedules: create, edit, disable and delete a schedule; each change
      shows at once. Quit right after creating one and reopen: it's there.
- [ ] Settings with the resource monitor visible: CPU, memory and disk
      values update every couple of seconds; the disk figure matches
      Finder's (decimal GB).
- [ ] Paste a very long text (several pages) into a message and send it:
      the bubble appears without a stall.
- [ ] Settings › Server: set and clear a global proxy; tools that go online
      use the new setting right away.
- [ ] Pair or revoke a device, quit at once, reopen: the change stuck.

## Knowledge re-audit (2026-11-08)

`W-cov-reaudit` stage 3d (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3d"). Not in candidate 66.

- [ ] Knowledge with no collections: the subtitle reads "Folders of
      documents your agents can search and read on demand" and the empty
      state lists the supported formats.
- [ ] Add a collection: right after saving, a "Grant "…" to agents" sheet
      opens. Agents that already use Knowledge are ticked; pick one more and
      press Grant Access. The toast says how many agents got it, and that
      agent's Abilities › Knowledge shows the collection. Skip closes it.
- [ ] Use a folder with a `recipes/` subfolder of markdown files without
      `type:` lines, a root `notes.md` without one, and a PDF. The card's
      chip counts only `notes.md` as uncategorized. Hover: the tooltip says
      categories are optional. Click: an alert lists `notes.md`.
- [ ] Give a markdown file `review:` with indented `owner: sam` and
      `due: 2026-09-01`, plus `aliases: [a, b]`. Ask an agent to read it
      with `read_knowledge`: the output shows `review: due: 2026-09-01,
      owner: sam` and `aliases: a, b`.
- [ ] Add a large folder (thousands of files) and ask an agent to search it
      while it's still indexing: the search answers within seconds (a
      "still indexing, retry" reply is fine), not after a 120 s timeout.

## Hidden-rows re-audit (2026-11-08)

`W-cov-reaudit` stage 3c-3 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3c-3"). Not in candidate 66.

- [ ] Steering: ask a custom agent with folder tools for a multi-step job
      ("read every file and summarise each"). While it works, type "also
      count the lines in each" and press Return: the chip shows Queued, and
      after the current tool finishes your message appears in the
      transcript after that tool's result (not above it) and the agent
      takes it into account without being stopped. Queue a message with an
      attachment instead: it waits until the run ends.
- [ ] Not-offered tools: in a chat with no folder, ask a custom agent to
      "write hello into notes.txt". The run doesn't fail with "requested a
      tool that was not offered": the model is told a folder is needed
      (and may open the folder picker) and answers.
- [ ] With an Auto-mode agent whose plugin tools aren't loaded yet, ask for
      something only a plugin tool does: it loads it with `capabilities`
      and continues (no turn-ending error).
- [ ] Thinking: with a model that has a Thinking switch, start a long tool
      run, then flip Thinking in the picker mid-run. The rest of that run
      keeps the setting it started with; the next message uses the new one.
- [ ] Memory: with memory on, send two messages in a chat with an
      Anthropic or OpenAI model. In Insights, the second request still
      carries the first message's `[Memory]` block (unchanged) and the
      second message has its own. Reopen the chat after relaunching: same.
- [ ] Skills: edit a custom skill; the editor has a Keywords field. Add
      "lint" and save. Ask an Auto-mode agent "find a capability for
      lint": the skill is offered. Its references and folder survive the
      edit.
- [ ] Context popover with a folder mounted: one "Working Directory" row
      and one "Grounding" row.

## Prompt re-audit (2026-11-08)

`W-cov-reaudit` stage 3c-2 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3c-2"). Not in candidate 66.

- [ ] Settings › Conversation: there is no Greetings section. Search
      Settings for "greeting": no AI-Generated Greetings result.
- [ ] An agent's Customization › Empty State shows Greeting, Message and
      the Action Bar directly (no AI / Custom picker). Set a greeting and a
      message, open a new chat with that agent: both show in the empty
      chat. Clear them: the time-of-day greeting and "How can I help you
      today?" come back.
- [ ] Open the context budget popover in a chat with a custom agent that
      has a folder mounted: the rows include Working Directory, Model
      Family Guidance, Grounding (once), Code Style, Risk-Aware Actions,
      Agent Loop and Folder Tool Use. With Disable Tools on, none of them
      appear except Working Directory.
- [ ] With DeepSeek and a folder mounted, ask "what files are in this
      folder?": it calls `file_tree` (or `file_read`) and lists real names;
      it doesn't describe a plan or invent files.
- [ ] With a GPT model, ask an agent with folder tools to change one line
      in a file: it edits just that line and confirms the change took
      effect, and doesn't ask permission first.
- [ ] Skills: there is no "Sandbox Plugin Creator" skill.

## Agent loop re-audit (2026-11-08)

`W-cov-reaudit` stage 3c-1 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3c-1"). Not in candidate 66.

- [ ] Settings › Conversation › Advanced: set Max Tool Attempts to 3. Ask
      a custom agent with folder or web tools for a job that needs many
      steps ("read every file in this folder and summarise each"). After 3
      tool rounds the reply is a short honest status that says what is
      unfinished, not "Error: Tool-call limit reached". Set it back after.
- [ ] Same limit, but first ask the agent to keep a todo list ("make a todo
      list, then …"). At the limit the reply says the step limit was reached
      with N todo items unfinished.
- [ ] Ask a custom agent "what is today's date and time?" with no tools
      needed: it answers with the right date and your time zone. Ask
      "remind me tomorrow at 9" to an agent with Reminders: the reminder is
      due tomorrow at 9 local time.
- [ ] A task that ends with `complete` while todo items are still unchecked:
      the banner says "Blocked" (orange), not "Done".
- [ ] A reasoning model (e.g. DeepSeek with Thinking on) asked something
      that needs a tool: if it ever stops after only thinking, the chat
      retries once on its own and then answers (or shows "The model ended in
      reasoning…"), never a thought bubble with nothing under it.
- [ ] A multi-step tool run that fails mid-way (e.g. switch the network off
      after the first tool card): the error appears under the tool cards,
      and the model's first reply above them is unchanged.

## Model pickers re-audit (2026-11-07)

`W-cov-reaudit` stage 3b-3 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3b-3"). Not in candidate 66.

- [ ] Agents → an agent → its default model picker: hover a model, click
      the heart. A Favorites tab appears first; the heart stays filled.
      In Favorites, clicking the heart removes it.
- [ ] Same picker, All tab or a search: each row names its provider.
- [ ] If you use ChatGPT sign-in (Codex): pick a GPT-5.6 model in the chat
      picker. The options column offers the catalog's levels (e.g. up to
      Ultra) with descriptions on hover, and the pill shows the default.
      Send a message at a non-default level: no error.
- [ ] With an OpenAI API key (Responses): GPT-6 Astra offers Light to Max
      (no None); a GPT-5.x model offers only levels the API accepts.
- [ ] A Gemini 3 model through OpenRouter or Google shows its own levels;
      through a custom proxy it shows no effort control.

## Transcript re-audit (2026-11-07)

`W-cov-reaudit` stage 3b-2 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3b-2"). Not in candidate 66.

- [ ] In a long chat, press Cmd+F and type a word that appears several
      times in one long reply. The counter counts every occurrence (not
      messages); Enter and the chevrons step through them, the current one
      is highlighted differently, and the view scrolls to its line.
- [ ] With the find bar open, click in the chat, then press Cmd+F again:
      the cursor is back in the find field.
- [ ] Type quickly in the find field: the view doesn't jump on every
      keystroke; results land after a short pause.
- [ ] Click the minimap: it jumps to that message (also for replies in the
      middle of a tool run).
- [ ] Generate an image (Venice or Osaurus Cloud): "Generating image…"
      shimmers, and clicking the finished image opens it full screen.
- [ ] Ask a long question to a fast cloud model and keep the chat scrolled
      to the bottom: the text stays in view while it streams (it doesn't
      grow below the window).
- [ ] With a thinking model, finish a reply: the thinking row says "Thought
      for …s". Tool rows show "· 1.2s". Both survive quitting and reopening
      the chat.
- [ ] Scroll a chart out of view and back: it doesn't redraw or replay its
      animation.
- [ ] Ask for a code block while it streams: the code appears without
      stalls and gets colors when finished.
- [ ] Make the chat window narrow: the Auto-speak / Paste / Folder chips
      shrink to icons instead of wrapping; a chosen folder keeps its name.

## Composer and message actions re-audit (2026-11-07)

`W-cov-reaudit` stage 3b-1 (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage
3b-1"). Not in candidate 66.

- [ ] Edit one of your messages (pencil), then press Esc: the edit is
      cancelled and the window stays open. Start editing again, click the
      empty part of the chat, press Esc: same.
- [ ] Ask an agent something that makes it ask a clarifying question; when
      the card appears press Esc. The card closes, the question stays in
      the chat as a message, the window stays open, and you can type an
      answer straight away.
- [ ] Close a chat that's still answering so the "Keep this chat running?"
      alert appears, then press Esc: only the alert closes.
- [ ] With nothing open, Esc still closes the chat window.
- [ ] Hover one of your messages → "…": it shows when you sent it and
      Inspect response. A reply's "…" menu starts with its time.
- [ ] Ask for a chart, then use the download button on the chart card:
      it saves a PNG and shows "Chart saved" with Reveal in Finder. The
      chart-type icons all show.
- [ ] Settings → Themes → edit a theme → Borders & Effects → Input Box →
      Shadow: the preview and the chat's input box get a soft shadow.
- [ ] A plugin with one tool shows "1 tool" (not "1 tools").
- [ ] If you have a second display: put a chat window on it, then change
      its resolution (or unplug it): the window ends up fully on screen.

## Providers re-audit (2026-11-07)

`W-cov-reaudit` stage 3a (`UPSTREAM_SYNC.md`, "Coverage re-audit, stage 3a").
Not in candidate 66.

- [ ] In a chat on a Router model, open the context ring's popover: the
      limit row says "Provider model maximum" with the model's real window
      (not 128K or your Context Length setting).
- [ ] Turn Wi-Fi off, quit and relaunch Osaurus, wait a few seconds, then
      turn Wi-Fi back on. Within a few seconds the providers' models appear
      in the picker without opening Settings → Providers.
- [ ] With Wi-Fi off, Settings → Providers shows the providers with an
      error (not "connected" with 0 models).
- [ ] If you use Grok sign-in: the picker offers grok-4.6 (default),
      grok-4.5, grok-4.3, grok-build-0.1 and the grok-4.20 models.

## Translations (2026-11-11)

`W-cov-reaudit` stage 4 (`COV_REAUDIT.md`, "Stage 4, translations";
`LOCALIZATION.md`, "Intel fork"). Not in candidate 67. Each check needs
the Mac's language changed in System Settings → General → Language &
Region (move the language to the top, relaunch Osaurus), then set back.

- [ ] Korean (한국어): Settings, the chat window, the Agents tab and the
      menu bar popover are in Korean, with no English labels mixed in
      except brand names (Osaurus, Venice, OpenRouter, Claude Code …).
- [ ] Russian (Русский): the same screens are in Russian. Counts read
      like "Инструментов: 3" (count after a colon).
- [ ] Traditional Chinese (繁體中文): most screens are in Traditional
      Chinese; a few Intel-only strings may still show in English (expected:
      only upstream's Traditional Chinese is used).
- [ ] Simplified Chinese (简体中文): agents are called 智能体 (not 代理) and
      the app says 你 (not 您), e.g. Agents → "刷新智能体".
- [ ] German: the Knowledge tab's buttons (Add Collection, Sync, Re-index,
      Edit) and the plugin cards' menus (View Details, Uninstall …) are in
      German now; the menu bar popover's tooltips (hover the server dot and
      the copy button) are German.
- [ ] German: macOS's speech-recognition permission prompt (first use of
      voice input after a reset) is in German; in Korean or Russian it is
      in that language.

## Chat storage re-audit (2026-11-11)

`W-cov-reaudit` stage 5a (`COV_REAUDIT.md`, "Stage 5"). Not in candidate 67.

- [ ] Agents → a custom agent you've chatted with → its history list: each
      chat shows its real number of turns (not "0 turns").
- [ ] Chat normally, quit and relaunch: chats are all still there (the save
      path changed slightly). No yellow "History isn't saved yet" bar
      appears above the composer during normal use.

## Classic fixes (2026-11-11)

Not in candidate 67. Details: `UPSTREAM_SYNC.md`, "Classic fixes, 2026-11-11".

- [ ] Send a long prompt and let the reply stream: the chat keeps scrolling to
      the newest text without you touching it.
- [ ] Attach a working folder and send a message: no "Follow up" rows appear
      while the turn is still running; they show only after it ends.
- [ ] Settings → Chat → "Collapse Long Pastes": turn it off and paste a long
      text, it stays as text; turn it on, it becomes a chip with an "Insert as
      Text" button that puts the text back in the composer.
- [ ] Open a model card in the model manager: paragraphs reflow to the window
      width instead of breaking at the source's line ends.
- [ ] Insights → a request's detail: "Input tokens" and "Output tokens" say
      Reported or Estimated, and a request rate is shown (no made-up output
      limit).
- [ ] Insights → export CSV: the file has truncation columns and token-source
      columns.
- [ ] Re-pair the iPhone: every agent is still reachable over the relay, not
      just one. Stopping a phone reply keeps the text written so far.
- [ ] Create, rename and delete an agent: the File and Agents menus update
      without a relaunch.
- [ ] A Claude Code agent with the shell tool off cannot run Bash; its
      Claude effort picker offers levels.
- [ ] Anthropic models in the picker offer reasoning levels (and Off).
- [ ] Ask an agent to read several files at once with `file_read`: all come
      back, and one missing file does not fail the rest.
- [ ] A very long tool result shows a short preview and the agent can page the
      rest with `file_read`.
- [ ] Agents → Abilities → Built-in Tools (non-Default agent): the calculator,
      checklist, clarify and artifacts switches take effect.
- [ ] A schedule set across a daylight-saving change (the repeated hour) fires
      once and the app does not hang.
- [ ] Ask an agent to read an image or a scanned PDF with text recognition: it
      returns the text and the app does not crash.

## Anthropic thinking replay and per-agent generation settings (2026-11-12)

`W-anthropic-thinking-replay`, `W-agent-generation-overrides` (backlog rows). Not in candidate 67.

- [ ] Anthropic provider, a thinking-capable Claude model, reasoning above Off, a tool on (web search or a folder tool). Ask something that needs the tool: the Think panel, the tool card and a final answer appear, with no "thinking block … signature" error.
- [ ] Quit and reopen, open that chat, ask a follow-up that uses the tool again: no API error about thinking blocks. Switch the chat to an OpenAI-compatible model and send: a normal reply.
- [ ] Agents › a custom agent › Generation Overrides: set Temperature Custom 0.3, Top P Custom 0.9, a stop sequence `END`, save; reopen the agent: the values stay. Typing `abc` shows a red error and isn't saved.
- [ ] Chat with that agent on DeepSeek or OpenRouter: it works, and Insights' request body shows temperature, top_p and stop. Set Min P Custom 0.05 and switch to an Anthropic model: the send stops with a message naming `min_p`.
- [ ] Set reasoning effort Custom, then pick a model without effort levels: the composer chip says "Choose reasoning"; set it back to Inherit and sending works.

## Shared skills library and prompt basics (2026-11-12)

`W-tools-tab-sync`; `W-cov-reaudit` 5b slices 1–3 (`COV_REAUDIT_STAGE5B_COMPOSER.md`). Not in candidate 67.

- [ ] Skills: no on/off switches; the list shows the eight new built-ins (no Research Analyst); All / Custom tabs work; searching "calendar" finds Personal Organizer.
- [ ] Create a skill with a Keywords value, reopen it with Edit: Save Changes stays disabled until you change something; shrink the window and the sheet's Save button stays on screen.
- [ ] A custom agent's Tools tab lists only tools (chips All / Assigned) and says skills come from the shared library; tool toggles persist after reopening. In a chat, ask for something a skill covers ("research X on the web"): it loads the skill (or type `/web-researcher`).
- [ ] With old data: a skill you had switched off is available again, and old agents open without errors.
- [ ] A custom agent with an empty system prompt answers "what is your role?" as a Mac chat agent, not a blank assistant. In a project with instructions ("Always answer in French"), replies follow them on the first and a later turn.
- [ ] Give the agent a knowledge collection and ask something it answers: it searches knowledge first. With a cloud image model on, ask for a picture: it calls `image` instead of saying it's text-only.
- [ ] With AppleScript on, open a document in TextEdit, switch to Osaurus and say "summarize the document": it uses AppleScript on that app instead of asking for a path.

## Context readout and per-chat prompt freeze (2026-11-12)

`W-cov-reaudit` 5b slices 4–5. Not in candidate 67.

- [ ] Agents › a custom agent › Abilities: a "Context" capsule with `~N` and a Low/Moderate chip sits at the right end of the sub-tab bar (also on the Tools tab). Switch Tools off: the figure drops and a `-N` chip shows briefly. Click the capsule: the popover lists Agent instructions, Enabled abilities, Tool descriptions and Memory, and "N of M abilities on". With a small-window model the chip turns High.
- [ ] New chat with a custom agent (Auto tools, one plugin installed): open the context popover before sending. It lists Platform, Persona, the discipline sections and Enabled Capabilities, with a non-zero Tools rail.
- [ ] Send two messages in one chat, then toggle Image (or Speak) for that agent in Abilities and send a third: the new tool is offered on the third message. Installing or removing a plugin between messages doesn't break the chat.
- [ ] Switch the agent chip mid-chat: the reply uses the new agent's persona and tools.

## Lean prompt for custom agents (2026-11-12)

`W-cov-reaudit` 5b slice 6 (upstream #2250; Renée chose to follow upstream). Not in candidate 67. **Watch tool calling on weaker models here.**

- [ ] Default agent, no folder, a cloud model: the context popover shows Grounding, Code Style (with file tools) and Agent Loop.
- [ ] Custom agent (Auto tools): the popover shows only Platform and Persona (plus Enabled Capabilities with plugins); the agent still calls tools when asked (todo, share_artifact, capabilities).
- [ ] **Weak model:** custom agent + working folder + DeepSeek. Ask "list the files in this folder and show me README.md", then "create notes.txt with three bullet points". Expect real file tool calls, not typed-out listings or fake `ls` output. Repeat with the Default agent + folder. Report any reply that describes a tool call instead of making it.
- [ ] Disable Tools with a folder attached: the "Folder tools are disabled" notice, no tool calls.

## Skill import, GitHub skills and Claude plugins (2026-11-12)

`W-skills-plugins-import`. Not in candidate 67.

- [ ] Skills › Import: pick a `.zip` with `SKILL.md` and a `references/` folder: an "Imported" toast and the skill in the list. Import it again: "Replace Existing Skill?", and Replace overwrites it.
- [ ] Export a custom skill that has files as `.zip`, then import it under a new name: the files come back.
- [ ] The link icon (import from GitHub): a public repo with `SKILL.md` folders lets you pick skills to import. A repo with `.claude-plugin/marketplace.json` shows an install summary (stdio MCP servers listed as blocked).
- [ ] Claude Plugins tab: the catalog loads (add a GitHub token if rate limited); install a plugin, open it (update, configure, uninstall); uninstalling removes its skills.
- [ ] Type `/` and pick one of your own skills, then ask "change this skill's instructions to also …": an approval card for `update_skill` appears and the skill file changes (built-in skills can't be edited this way).

## Router billing key and engine slice 1 (2026-11-13)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md`). In candidate 68.

- [ ] Chat on an Osaurus Router model with a tool-heavy request: Insights' run row shows input/output tokens summed over all rounds (larger than the last round alone), and Credits' activity shows one charge per round (no doubled charges on a retried round).
- [ ] Ask a model with a small Max Tokens to write a long file: instead of a raw "exhausted its output limit" error, it retries once with smaller chunks.

## Engine slice 2: Deny, Stop and mid-reply errors (2026-11-18)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md` rows 15, 18, 21). Not in candidate 68.

- [ ] Set `file_write` to Ask and ask for two files at once ("create a.txt and b.txt"). Deny the first card: no second card appears, the second call shows as skipped, and the same batch is not asked again.
- [ ] Same prompt, Allow the first: the second card still appears normally.
- [ ] Press Stop mid-reply: your message and the partial text stay, with no "Error:" line.
- [ ] Turn Wi-Fi off mid-reply: the text already shown stays and "Error: …" appears below it, not instead of it.
- [ ] With a local model or gateway that reuses `call_0` for parallel calls (if one is at hand), each call gets its own tool row and result.

## Declarative config stage 1 (2026-11-18)

`W-declarative-config` stage 1: the config model and the Yams package only; nothing to click yet. Not in candidate 68.

- [ ] The app launches and every Settings tab still opens (the new package must not break startup).
- [ ] Add a cloud provider with an API key and chat once with tools on: the provider and tools still work.
- [ ] Ask the Orchestrator to change a setting: the approval card still appears and nothing changes until you approve.

## Engine slice 3: announce nudges and stop on Deny (2026-11-18)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md` rows 5–9). Not in candidate 68.

- [ ] With a small or weak model in a folder chat, ask for a long file. If it says "Let me write the file:" and stops, the chat nudges it into making the call; after two failed nudges it shows a short, honest status instead of ending on the promise.
- [ ] Ask for a 3-step task (it keeps a todo). If the model asks "Shall I continue?", it carries on without you replying. With no todo open, its question to you stands.
- [ ] Set `file_write` to Ask, run a task that uses it and Deny: the run ends with "The requested action was not completed." and you are not asked again.
- [ ] A research task that keeps hitting a blocked URL ends with a status message saying the source is blocked, not a bare error.
- [ ] Stop mid-run still ends quietly (no closing line).

## Engine slice 4: out of credits (2026-11-18)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md` rows 13–14). Not in candidate 68. Needs a Router account with an empty or nearly empty balance.

- [ ] Send with an `osaurus/...` Router model while out of credits: the reply reads "Error: You're out of credits. Add credits to continue." (no raw 402 JSON) and a "You're out of credits" notice shows your balance.
- [ ] "Not now" closes it and the error line stays. "Add credits" opens the usual top-up sheet and nothing is charged until you pay there.
- [ ] After topping up (or redeeming a code) in Settings → Credits, back in the chat a "Credits added" notice offers Retry, which regenerates only the blocked reply; "Later" sends nothing.
- [ ] If you sent another message before topping up, no "Credits added" notice appears.
- [ ] A failure on a non-Router model shows the plain "Error: …" line and no credits notice.

## Declarative config stage 2 (2026-11-18)

`W-declarative-config` stage 2: planner, applier and the new approval window, not yet used by the Orchestrator. Not in candidate 68.

- [ ] Ask the Orchestrator to change a setting (e.g. its model): Intel's review card still appears; Cancel changes nothing, Apply changes exactly what it listed.
- [ ] With the paired iPhone, make the same request from the phone: the plan is listed there, and applying or cancelling from the phone works.
- [ ] Add a provider with a key and chat once with tools: still works.

## Engine slice 5: API and plugin run recovery (2026-11-18)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md` rows 40–41). Not in candidate 68. Needs the local API on (it stays off by default; turn it on only for this test and off afterwards).

- [ ] POST `/agents/default/run` with a model that returns an empty reply (or Max Tokens very low): a retry happens, then an error event with upstream's wording, no `finish_reason: stop`.
- [ ] A long conversation on a small-context model through the same endpoint answers instead of failing with the provider's context error (history trim).
- [ ] A plugin `complete` call with tiny Max Tokens returns `{"error":"output_token_limit"…}`.

## Credential sheet and network retries (2026-11-18)

Declarative config stage 3 and `W-cov-reaudit` 5c slice 6 (rows 11–12). Not in candidate 68.

- [ ] Turn Wi-Fi off, send a chat message, turn Wi-Fi back on within about a second: the reply still arrives. With Wi-Fi off longer you get a normal network error, not a hang.
- [ ] With a provider that rate-limits (or a key with a tiny quota), send quickly: the error reads "…rate-limited this request (HTTP 429). Retry in about Ns." (or "Retry shortly.").
- [ ] On a flaky connection, ask for a tool task: a call cut mid-stream is retried quietly instead of showing a half-built tool card or running broken arguments.
- [ ] Router: after a retried message, Credits activity shows one charge for it.
- [ ] Settings → Providers still adds and edits providers as before (the new key sheet is only used by declarative config, which has no UI entry yet).

## Orchestrator uses `osaurus_config` (2026-11-18)

`W-declarative-config` stage 4. Not in candidate 68. This replaces the old Orchestrator review card, so earlier checks that mention that card now mean the "Review configuration changes" window.

- [ ] In the Orchestrator chat, say "set your model to …": the "Review configuration changes" window shows the diff. Cancel changes nothing; Apply changes Settings → Orchestrator → model.
- [ ] Ask it to let a custom agent be delegated to: the window lists `spawnable_agents`, and after Apply that agent is allowed in Settings → Orchestrator → Delegation. If the agent's model isn't admitted, the reply says it still can't be used.
- [ ] Ask for something risky (an auto policy for a tool): the window marks it high risk, and Cancel leaves it unchanged.
- [ ] Ask it to "expose to network": it doesn't turn it on and points you to Settings.
- [ ] Ask it to add a provider without giving a key: the secure key sheet opens and no key appears in the chat.
- [ ] With the paired iPhone, repeat the first check: the plan appears on the phone, and Cancel there applies nothing.
- [ ] A scheduled task that asks to change settings is refused and nothing changes.

## Engine slice 7: parallel tool calls (2026-11-18)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md` row 17). Not in candidate 68. Watch Rosy's CPU and fan during these: it has only two cores.

- [ ] Ask an agent to read three different files at once (with a model that batches calls): all three show as running together, then complete, and the answer uses all three.
- [ ] Ask it to write `a.txt` and edit `a.txt` in the same turn: the final file contains the edit.
- [ ] Set `file_write` to Ask, request two writes in one turn and Deny the first: the second shows as skipped, the run ends with the rejection message, and no second prompt appears.
- [ ] Start a batch with a slow command plus a read and press Stop: the run ends, no further model request is sent, and no error line appears.
- [ ] Ask it to load a capability and use it in the same turn: it still works.

## Engine slice 8: desktop automation failures (2026-11-18)

`W-cov-reaudit` 5c (`COV_REAUDIT_STAGE5C_ENGINE.md` row 30). Not in candidate 68.

- [ ] Ask for an AppleScript that macOS refuses (choose Don't Allow on the Automation prompt): the turn ends with "The requested action was not completed." and the model doesn't start a second automation attempt.
- [ ] A later message in the same chat works normally.
- [ ] Ask a Mac question through `mac_query` with Automation allowed: a normal answer.
- [ ] An AppleScript request with missing arguments gets one correction turn and the run continues.

## Declarative config stage 5 (2026-11-18)

`W-declarative-config` leftovers. Not in candidate 68. The local server must be running; leave Expose to Network off except for the one check that says otherwise. Use the port shown in Settings.

- [ ] With a chat window open, run `curl -s -X POST localhost:<port>/admin/config/apply -H 'Content-Type: application/json' -d '{"yaml":"version: 1\ndelegation:\n  budget_max_tokens: 2048\n"}'`: the "Review configuration changes" window appears, and Cancel changes nothing.
- [ ] Close every chat window and repeat: it answers 409 at once and nothing changes.
- [ ] `curl localhost:<port>/admin/config/export` returns YAML with no keys or tokens in it.
- [ ] `curl -H 'Origin: https://example.com' localhost:<port>/admin/config/export` answers 403.
- [ ] From another computer, with Expose to Network temporarily on, `/admin/config/export` answers 403. Turn Expose to Network back off.
- [ ] Create a watcher on a folder and drop two files in: its run names the folder and both files. Delete the folder and trigger it again: the run says the folder could not be read, not that it is empty.
- [ ] Ask `osaurus_help` (or the Orchestrator) how configuration or automation works: the answer only mentions things this build has.

## Provider slice 1: Router billing (2026-11-19)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 1–5). Not in candidate 68.

- [ ] With a Router model, start a new chat: after the title appears, Settings → Credits activity shows the title request, and the balance moves without waiting for a refresh.
- [ ] Insights for a Codex or OpenAI (API key) chat shows input and output tokens as Reported, not Estimated.
- [ ] With a nearly empty Router balance, a long answer fails with the out-of-credits notice instead of stopping short with no error.
- [ ] If a provider sends an error mid-stream, the chat shows that error once, with no silent retries; Credits shows no extra charges for it.
- [ ] A Claude model that refuses a request shows "Anthropic refused this request…" with its explanation, not an empty reply.

## Agent templates (2026-11-19)

`W-agent-templates`. Not in candidate 68.

- [ ] Agents → Templates lists Cloud Agent, Local Agent and Sub Agent. Use Template on Cloud Agent: the sheet shows the new agent and "Based on template: Cloud Agent"; nothing is created until you click Create Agent.
- [ ] Export File on a template, then Import Template with that file: the review shows the name, the signature line and the requirements, and Import saves it. A file with a broken `agent:` key gives an error and saves nothing.
- [ ] Save an agent that has a working folder as a template: the file contains no absolute path outside your home folder, and Use Template on it shows a folder note instead of attaching the folder silently.
- [ ] In the Orchestrator chat, "Make me an agent from the Cloud Agent template called Test Bot": the "Review configuration changes" window appears, and Cancel creates nothing.
- [ ] Hide from Orchestrator and Delete work on a library template.

## Bundles (2026-11-19)

`W-osaurus-bundles`. Not in candidate 68. The `osaurus import` command is not in Rosy builds yet (see the command-line section below); use the in-app sheet.

- [ ] Make a bundle folder: `osaurus-bundle.json` with `format` `osaurus.bundle`, `format_version` 1, `id` `com.example.test`, a name, version `1.0.0`, one skill `{ "name": "notes", "path": "skills/notes" }` and one agent `agents/helper.json` (`{ "name": "Helper", "system_prompt": "Be brief." }`), plus `skills/notes/SKILL.md`.
- [ ] Agents → Bundles → Choose Bundle Folder: it is validated and queued, and nothing is applied yet. Remove from Queue works.
- [ ] Queue it again and Apply: the result shows `skill/notes: done` and `agent/Helper: done`; Helper is in Agents and notes in Skills. Applying the same folder again shows `unchanged`.
- [ ] Add a stdio MCP server to the manifest (`"mcp_servers": [{"name":"Echo","transport":"stdio","command":"/usr/bin/true"}]`) and queue it: a red line says it launches a local process. Remove it from the queue: Settings → MCP has no "Echo".
- [ ] `curl -s -X POST http://127.0.0.1:<port>/admin/import/plan -d '{}'` answers 415; with `-H 'Content-Type: application/json'` it answers 400 asking for `bundle_path`; with `-H 'Origin: https://example.com'` it answers 403.

## Command-line tool builds again (2026-11-19)

`W-cli-build`. Not in candidate 68. **Rosy builds up to 71 do not ship the `osaurus` command.** Since 2026-11-28 `build_rosy.sh` embeds it (`Contents/Helpers/osaurus`): run these from the first build after 71. First press Settings → Developer Tools → Server → Command Line Tool → Install CLI.

- [ ] `osaurus version` and `osaurus doctor` run and describe this Intel install.
- [ ] With the app quit, `osaurus serve` starts the Intel app (not anything from Homebrew).
- [ ] `osaurus import validate --from <bundle folder>` validates the test bundle from the Bundles checks without applying anything.


## Provider slice 2: wire safety (2026-11-19)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 6–8, 15, 33, 34). Not in candidate 68.

- [ ] With an MCP server or plugin whose tool schema has a top-level `anyOf` or `enum` enabled, chat with a Router, Claude and OpenAI model: each answers instead of failing with `invalid_function_parameters`.
- [ ] A local or compatible server (for example LM Studio or llama.cpp) streams replies normally, and two tool calls in one turn stay two separate calls with their own arguments.
- [ ] A provider error shows its message (no raw page of HTML or JSON longer than a line or two).
- [ ] A provider with a custom header still works; a header value containing a line break is dropped rather than sent.

## Provider slice 3: OpenAI Responses and Codex (2026-11-19)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 9–14). Not in candidate 68. **The first check is release-critical:** the Codex Lite request shape changed to upstream's.

- [ ] Codex sign-in with a GPT-5.6 (Lite) model: ask something that needs a tool (list files), then a follow-up, then attach a screenshot and ask about it. Each answers; no 400 in the error notice.
- [ ] The same with a non-Lite Codex model (for example GPT-5.5).
- [ ] OpenAI (API key) preset, a non-reasoning model: with Max Tokens set low (about 50) the answer stops at the limit, and Temperature is respected. A normal tool-using chat works.
- [ ] A custom OpenAI-type provider pointing at a server with only `/chat/completions` works from the first message (no 404 or 405).
- [ ] Insights for Codex and OpenAI turns shows Reported tokens and no extra requests per turn.

## Provider slice 4: discovery and connect (2026-11-19)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 16–18, 28, 43). Not in candidate 68.

- [ ] Add a provider with a wrong API key: it shows the provider's error (for example "invalid API key"), not "connected" with 0 models.
- [ ] A Gemini key lists only chat models, with names like `gemini-2.5-flash` (no `models/` prefix).
- [ ] Launch the app offline with the Router set up, then go online: the Router connects by itself, and Settings shows a real error while offline.
- [ ] Disconnect a provider: its models disappear from the picker.
- [ ] With SuperGrok signed in, after its token expires (or the next day), chats still work without signing in again; if the sign-in is revoked, it asks you to sign in.

## Provider slice 5: proxy and timeout (2026-11-25)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 19–20). Not in candidate 69.

- [ ] Set a global proxy (Settings → network/proxy) to a proxy you control: chat requests go through it. Remove it and chat works directly again.
- [ ] Set a provider's Timeout to its maximum and ask for a long answer from a slow model: the reply isn't cut off early. With Disable Timeout on, a very slow reply still finishes.
- [ ] With an unreachable proxy, chat fails with a network error instead of hanging.

## Subagents: spawn_agent (2026-11-25)

`W-subagents` stage 3. Not in candidate 69. Cloud-model children only.

- [ ] Settings → Orchestrator: allow one custom agent and admit its cloud model. In a chat, ask for a small research task to be delegated: a permission card appears (Ask), and the child's result comes back in the reply.
- [ ] Choose Deny on the card: the agent reports the refusal and no child run starts. Choose Always Allow: the next delegation doesn't ask again.
- [ ] Remove the model's admission, or the agent from the allowlist, and try again: the refusal names Settings → Orchestrator and no model call is made.
- [ ] Set one of the target agent's tools to Ask: the delegated run asks before using it instead of running it silently.
- [ ] A delegation requested through an external or HTTP chat is refused.

## Provider slice 6: API parameters (2026-11-25)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 21–22). Not in candidate 69. Needs the local API on (turn it off afterwards).

- [ ] `POST /v1/chat/completions` with `"temperature": 0` twice gives near-identical answers; with `"stop": ["\n"]` the answer ends at the first line.
- [ ] `"response_format": {"type": "json_object"}` (asking for JSON) returns valid JSON with an OpenAI, Gemini or Router model.
- [ ] App chat answers the same as before (its sampling comes from the agent settings).

## Subagents stage 4 (2026-11-25)

`W-subagents` stage 4. Not in candidate 69.

- [ ] Ask the Orchestrator "what agents and providers do I have?": it answers from `osaurus_inspect` and shows no keys or tokens.
- [ ] Create an agent from a template that needs setup and try to delegate to it: `spawn_agent` refuses and says the setup isn't finished.
- [ ] Through the Orchestrator, set a delegation budget (for example a lower max turns) and approve it: the next delegated run respects it.
- [ ] Creating a new agent through the Orchestrator doesn't make it delegable on its own; it still has to be allowed in Settings → Orchestrator.

## Provider slice 7: local and compatible endpoints (2026-11-25)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 23–26, 35). Not in candidate 69. Each needs that provider; skip the ones you don't use.

- [ ] DeepSeek with thinking on: a multi-turn tool chat keeps working after the first tool call (no 400 about `reasoning_content`).
- [ ] MiniMax: thinking appears in the thinking block, not in the answer text.
- [ ] Mistral: replies with images or structured content show normally.
- [ ] A local model that writes tool calls inline in its text (for example some Qwen or Hermes builds on LM Studio or llama.cpp): the call runs as a tool call instead of appearing as raw text.
- [ ] Setting reasoning effort to None on a model that supports it gives a fast reply with no thinking block, and no provider error.

## Provider slices 8–9: Gemini, gateways and images (2026-11-26)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 27, 29–32). Not in candidate 69.

- [ ] Gemini with a low Max Tokens: a long answer stops with the "output limit" handling, not a silent cut.
- [ ] A Gemini image model (for example an "image" variant): asking for a picture returns an image in the chat.
- [ ] Router model with vision: attach a large photo (over 4 MB or wider than 2048 px) and ask about it: it answers. A Router model without vision says it can't see images instead of failing.
- [ ] Any cloud model: a large screenshot attachment still works (it is resized before sending).
- [ ] OpenCode (if used): chats keep their context across turns.

## Settings search and a Ventura spacing fix (2026-11-26)

`W-settings-ux-2950` / `W-settings-ventura-gaps`. Not in candidate 69.

- [ ] Settings search finds "pairing", "Browser Use", "Osaurus ID", "Web Search", "Codex" and voice options, and each result lands on its control.
- [ ] Settings → Chat → Folder Tool Permissions: the gaps between rows are even. **Take a screenshot** of this list for comparison with the old one.
- [ ] Still uneven anywhere else in Settings (for example the Behavior rows)? Screenshot it too.

## Provider slice 10: Insights detail (2026-11-26)

`W-cov-reaudit` 5d (`COV_REAUDIT_STAGE5D_PROVIDER.md` rows 36–38). Not in candidate 69.

- [ ] Insights for a reply that hit Max Tokens shows finish reason `length`; a reply that called a tool shows `tool_calls`; a normal reply shows `stop`.
- [ ] Add a provider with a wrong key: Providers shows a "Request evidence" row with the request and response, with the key hidden. Fix the key: the row goes away.

## Subagents stages 5–6: settings, Delegations, background spawn (2026-11-26)

`W-subagents` stages 5–6. Not in candidate 69. **Take screenshots** of the new settings and the Delegations list.

- [ ] Settings → Orchestrator shows the delegation section (allowed agents, admitted models, permission, budgets); an agent's Abilities tab has a delegation switch. Nothing there can admit a cloud model or raise a budget past upstream's limits.
- [ ] Ask for two independent research tasks at once: two delegations run in one wave (with a permission card each unless Always Allow), and both results come back.
- [ ] Ask for a background delegation: the reply continues, the worker shows in Activity, and its result is reported back into the chat when done.
- [ ] Press Stop while a background worker runs: the worker stops too, and no new reply starts on its own afterwards.
- [ ] The Delegations list shows past runs, and opening one replays its log.

## Background runs stage 3: unattended approvals (2026-11-26)

`W-background-runs-sync` stage 3. Not in candidate 69.

- [ ] A schedule whose agent uses a tool set to Ask: the run doesn't hang waiting for a card; it reports that the tool needs approval and nothing ran.
- [ ] With the global auto-allow setting on, the same schedule runs the tool (as before).
- [ ] A watcher run that would change settings through the Orchestrator is refused, and nothing changes.

## Seatbelt sandbox tools (2026-11-26)

`W-seatbelt-sandbox` stage 3. Not in candidate 69. No UI switch yet: opting an agent in needs declarative config (`autonomous_exec`) through the Orchestrator, approved in the review window.

- [ ] An agent that has NOT opted in has no `sandbox_*` tools (ask it to list its tools).
- [ ] Opt one agent in: ask it to run `ls` in its sandbox: an approval card appears, then the result. Ask it to write a file there: a card again.
- [ ] Ask the opted-in agent to read a file outside its sandbox (for example your Documents folder): it's refused.
- [ ] Ask it to `curl` a website: it fails (network off). Nothing else in the app changes.

## Stage 6 batches C–D: plugins, peers, small fixes (2026-11-26)

`COV_REAUDIT_STAGE6_DECLINED.md`. Not in candidate 69.

- [ ] With two or more plugins outdated, Plugins shows an "Update all" banner; clicking it updates them one after another through the signed installer, and nothing updates without the click.
- [ ] When the paired iPhone calls an agent, the Mac shows a small toast.
- [ ] Model picker: hovering rows highlights them, including the bottom rows.
- [ ] Local API `/v1/chat/completions` with `stream_options.include_usage` reports `cached_tokens` for a provider that caches (for example a repeated long prompt on OpenAI or Anthropic).

## Stage 6 batches A–B: agent data and tool fixes (2026-11-26)

`COV_REAUDIT_STAGE6_DECLINED.md`. Not in candidate 69. **Use a throwaway agent:** these delete data.

- [ ] Make a test agent, chat with it, pin a fact. Its General tab has a "Delete all data" card: run it; its chats and pinned facts are gone, and other agents' chats and facts are untouched.
- [ ] Delete another throwaway agent: the confirmation says its chats and memory will be deleted too, and afterwards they're gone. Other agents are untouched.
- [ ] Duplicate an agent with manual tools chosen: the copy has the same tool selection.
- [ ] Settings no longer has a global "Disable Tools" switch; if it was on before, tools work again.
- [ ] Ask a model to "web_fetch" a page: it uses `search_and_extract` instead of failing on an unknown tool.

## Seatbelt sandbox stages 4–5: switch, plugins, background processes (2026-11-26)

`W-seatbelt-sandbox` stages 4–5. Not in candidate 69. **Take screenshots** of the agent's sandbox settings.

- [ ] An agent's settings have a sandbox switch, off by default. Turning it on asks for approval and shows what it allows; network stays off unless you also turn it on.
- [ ] With it on, ask the agent to start a long-running command in the background, then press Stop: the command ends too. Quit the app: no leftover process (Activity Monitor).
- [ ] Turning on sandbox network or plugin creation through the Orchestrator shows as high risk in the review window.
- [ ] Delete that agent: its sandbox plugins and background jobs are gone.

## Computer Use stage 4 (2026-11-26)

`W-computer-use` stage 4. Not in candidate 69. **Optional and careful:** it can act on the real screen. No UI switch yet; enabling needs the Orchestrator (declarative config) and approval. Use a throwaway agent and close sensitive apps first.

- [ ] Without enabling it, no agent offers `computer_use`.
- [ ] Enable it for one throwaway agent (Accessibility must already be granted in System Settings): ask it to open TextEdit and type "hello". Each action shows a confirm card; declining stops it.
- [ ] Ask it to type a password into a password field, or to click Allow on a system dialog: it refuses (hard stop), with no card.
- [ ] Press Stop mid-run: it stops after the current step.
- [ ] A scheduled task that asks for Computer Use is refused.

## Local server: browser requests refused (2026-11-26)

Owner decision 1 (`UPSTREAM_SYNC.md`). Not in candidate 69. The local server must be running; use the port shown in Settings.

- [ ] `curl -s localhost:<port>/sessions` lists chats (a local tool without an Origin still works).
- [ ] `curl -s -H 'Origin: https://example.com' localhost:<port>/sessions` answers 403, and so do `/agents` and `/mcp/tools`.
- [ ] `curl -s -H 'Host: evil.example' localhost:<port>/sessions` answers 403.
- [ ] Settings shows "Require an access key for local apps", off. Turn it on: `curl localhost:<port>/sessions` without a key is refused; turn it off again.
- [ ] The paired iPhone still lists and opens chats.
- [ ] Press Stop on a background delegation: its result still arrives in the chat afterwards (as upstream).

## Dev-Mac pass fixes (2026-11-27)

`DEV_MAC_UI_PASS_2026-11-27.md`. Not in candidate 70; in candidate 71.

- [ ] Fresh launch, Settings → (Developer Tools) Sandbox without chatting: no "Unavailable"; status and the Start button show.
- [ ] The sidebar lists only Local Models under "Not Available on This Mac".
- [ ] After setting the sandbox up once, quit and reopen: it reads Running without chatting; agents that never opted in still have it off.
- [ ] With Claude Code signed in and another provider added, a new chat starts on the other model. With Claude Code only: "Select Model"; Return opens the picker and keeps the text. A chat or agent you already set to Claude Code stays on it.
- [ ] A schedule with no model and only Claude Code available ends with "Choose a model…" (nothing is billed).
- [ ] An agent's General tab ends with one "Delete All Data" card (throwaway agent if you use it).
- [ ] Cloud Models → Claude Code → Configure: the title is readable in a dark and a light theme.
- [ ] Settings search "access key" → "Require an access key for local apps" opens Server → Settings and highlights the row.

## Computer Use stage 5: settings and switch (2026-11-27)

`W-computer-use` stage 5 (`W_COMPUTER_USE_PLAN.md`). Not in candidate 71. **Close sensitive apps first; use a throwaway agent.**

- [ ] Settings → Computer Use opens without any macOS permission prompt. The Permission Doctor shows Accessibility and Screen Recording as they really are.
- [ ] Only pressing a Grant button opens the macOS permission prompt or System Settings.
- [ ] A throwaway agent's Abilities has a Computer Use switch, off. Turn it on, then ask it to open TextEdit and type a word: a confirm card appears before acting, and it works on Ventura. **Screenshot** the settings page and a card.
- [ ] Press Stop mid-run: it stops at once. Start again and quit Osaurus: nothing keeps moving the mouse.
- [ ] Ask it to type a password into a field: refused.

## Sandbox secrets (2026-11-27)

`W-seatbelt-sandbox`, `sandbox_secret_set`. Not in candidate 71. Throwaway sandbox agent; use a fake key (e.g. `test-123`).

- [ ] Ask the agent to store an API key called DEMO_KEY: a secure card appears in the chat. Cancel: nothing is stored and the agent says so.
- [ ] Ask again and type `test-123` in the card: the agent's Sandbox tab lists DEMO_KEY.
- [ ] Ask it to run `echo $DEMO_KEY`: the output shows it masked, not `test-123`.
- [ ] Search the chat and Insights for `test-123`: it appears nowhere.

## Computer Use stage 6: screen context (2026-11-27)

`W-computer-use` stage 6. Not in candidate 71. Throwaway agent; nothing private on screen.

- [ ] The agent's Abilities has a screen context option, off. With it off, a chat sends no screen text (check Insights' request).
- [ ] Turn it on and open the preview: it shows what would be sent, from the app in front. It says the text is not redacted.
- [ ] Start a chat with TextEdit in front: the reply knows what TextEdit shows. A second message in the same chat doesn't capture again.

## Claude Code and Pi as agent runtimes (2026-11-27)

`W-harness-runtimes` stages 4–5 (`W_HARNESS_RUNTIMES_PLAN.md`, which has the full on-screen list). Not in candidate 71. **Important if you use Claude Code.**

- [ ] After updating, an agent that used a Claude Code model shows "Claude Code · Sonnet" (or its alias) in the composer and still answers; an old chat continues.
- [ ] A new chat on any other agent does not start Claude Code. The picker has a Claude Code column; nothing runs until you pick a row.
- [ ] Settings → Agents → Runtimes lists Claude Code; its Test button reports signed in (on Rosy: the x64 or npm `claude`).
- [ ] In an agent's editor, set Runtime to Claude Code and back to Built-in: chats follow the choice.
- [ ] Ask a Claude Code agent to use an Osaurus tool (for example list your agents): it works, and an "Ask" tool still asks.

## Runtimes in config documents and bundles (2026-11-27)

`W-harness-runtimes` stage 6 (`0de8104d7`). Not in candidate 71.

- [ ] Ask the Orchestrator to add a Pi runtime and an agent on it: the review window shows the executable, arguments, environment and high-risk lines. Cancel: Settings → Agents → Runtimes is unchanged.
- [ ] Do it again and Apply: the runtime and agent appear; nothing starts until you chat with that agent.
- [ ] A document naming an unknown runtime is refused (not run on the built-in loop); an `OSAURUS_X` environment key is refused.
- [ ] Export config: it contains `harness_runtimes` and `runtime:`; planning that export shows no changes.

## Privacy filter wired into sending (2026-11-27)

`W-privacy-filter` stage 3 (`914bd0a55`). Not in candidate 71. The filter is off by default and has no switch in Settings until stage 4, so for now check only the off path:

- [ ] With the filter off (default), a cloud chat containing an email address replies normally, and Insights shows the real address in the request body.
- [ ] Router, Codex and a tool-using agent still work as before (no new errors).

## Apple apps as groups in the Tools picker (2026-11-27)

Upstream #2835 picker part (`8cab57439`). Not in candidate 71.

- [ ] A custom agent's Abilities → Tools lists one group per Apple app; the Overview has no separate Apple Apps card.
- [ ] Turn Calendar on: macOS asks for access. After a denial, "Permission needed" opens System Settings.
- [ ] The built-in agent's Tools tab shows no Apple groups.
- [ ] Create Agent → Customize…: turn Notes on and save; the summary lists it and the new agent has Notes on.

## Privacy settings and review window (2026-11-27)

`W-privacy-filter` stage 4 (`8694699c1`). Not in candidate 71. Use synthetic data only (a made-up email such as alice@example.com).

- [ ] Settings → General → Privacy exists; the filter is off on your profile.
- [ ] Models tab: both detectors say "Incompatible: needs an Apple Silicon Mac", no Install button; the AI toggle on the Filter tab is greyed and off.
- [ ] Rules tab: toggle a pattern, leave and come back: it stayed. Add a custom rule; "Test Your Rules" finds a made-up email and phone number.
- [ ] Turn the filter on, send a made-up email to a cloud model: the review window appears and is readable. Approve: Insights shows `[EMAIL_1]`, the chat shows the real address underlined. Cancel (or Esc): nothing is sent, no error.
- [ ] Turn the filter off again: sends go out unchanged, no window.
- [ ] Search "custom rules": opens Privacy on the Rules tab.

## New plugin and MCP tools reach existing agents (2026-11-27)

`W-tool-list-growth` (`4894bde89`). Not in candidate 71. The first launch after updating only records the tools that exist; growth starts from the second launch.

- [ ] After a relaunch, install a plugin or connect an MCP server: its tools appear on an existing Auto-mode agent's Tools tab and work in chat.
- [ ] Switch one of those tools off on that agent, quit and reopen: it stays off.
- [ ] A Manual-mode agent's tool list does not change when you install something.
- [ ] A newly created agent lists your plugin and MCP tools (before, it started with none).

## Redaction tools and phone privacy choice (2026-11-27)

`W-privacy-filter` stage 5 (`046f1ea54`). Not in candidate 71. Use a throwaway folder with made-up data.

- [ ] A custom agent with a working folder: no `detect_pii` / `redact_file` until Agents → Built-in Tools → "Redaction Tools" is on. The Default agent never has them.
- [ ] "Redact the emails in note.txt": the file gets placeholders; `file_undo` restores it. A path like `../x` is refused.
- [ ] Paired iPhone, filter on, cloud model: the call offers review / auto / off; the choice applies to that call only and the next call asks again.

## Screen context chip in the composer (2026-11-27)

Computer Use composer chip (`f0a49c7c4`). Not in candidate 71.

- [ ] Agent with Computer Use and "Share screen context" on, Accessibility granted: a new chat shows a small viewfinder line with the app you were last using; it follows when you switch apps.
- [ ] After the first message it disappears. With the option off, Computer Use off or Accessibility revoked: no chip and no macOS prompt.
- [ ] The chip doesn't shift the composer row (sidebar open, and with voice input active it hides).
- [ ] Settings → Computer Use → Screen context preview with the Privacy Filter on: Refresh on a window with a made-up email shows "~N items would be masked".

## Privacy filter: Computer Use masking, highlights, phone reviews (2026-11-27)

`W-privacy-filter` stage 6 (`127dd9f11`). Not in candidate 71.

- [ ] Settings → Computer Use → Cloud vision: "Mask only detected sensitive text" is off; turning it on changes the caption and the diagnostics row to "attention".
- [ ] Toggle on, cloud vision allowed: a Computer Use task on a window with a made-up email covers only the email; the feed says "masked N sensitive region(s)". Toggle off: all text is covered.
- [ ] Filter on: a reply that restores an email shows highlights in the reply, in an expanded thinking block and inside an activity group.
- [ ] Paired iPhone: a privacy review can be answered from the phone (cancel one, redact one).

## Image and video as subagents (2026-11-27)

Image / video subagent kinds (`c3c401633`). Not in candidate 71. **Costs money:** use the cheapest model and decline when you only check the card.

- [ ] Agent with Images on and a Venice or Osaurus Cloud model: ask for an image. The billing card appears; Decline spends nothing; Approve shows a feed row, then the image card.
- [ ] Image permission Deny: refused with no card.
- [ ] A 5 s video: quote card; Approve shows a feed row with queue state and ETA; Stop mid-wait ends the row without error.
- [ ] An unsupported duration: a clear error and no quote.
- [ ] Abilities → Images & Video: "On-device image model" is dimmed with "requires Apple Silicon".

## Forced first tool for redaction and named tools (2026-11-27)

`ForcedToolChoiceGate` (`42088324c`). Not in candidate 71. Made-up data only.

- [ ] Redaction Tools on, cloud model: "Redact the emails and phone numbers in note.txt": the first tool card is `redact_file`; later rounds use other tools freely. Ask/Deny on `redact_file` still shows its card.
- [ ] Redaction Tools off, same prompt: no forcing.
- [ ] "Replace the column names in data.csv with lowercase" and "Explain how to redact emails without running any tool": not forced.
- [ ] DeepSeek or a Claude 5.x model with the redaction prompt: no 400 error.
- [ ] "Read notes.txt" in a folder chat: a tool is called first (upstream's `required` rule); a plain "hello" is normal.

## Spreadsheet and slide plugins (2026-11-28)

`osaurus.xlsx` / `osaurus.pptx` for Intel (`5d6890b14`). Not in candidate 71; needs the signed plugin publish first (`INTEL_PLUGIN_PUBLISHING.md`). Any build with the signed installer.

- [ ] Settings → Tools & MCP → Plugins lists XLSX and PPTX; both install with no load error on Ventura.
- [ ] Chat with the Document Builder skill available: "Make a spreadsheet of three fruits and prices": the file card appears and the .xlsx opens in Numbers.
- [ ] "Make a three-slide deck about cats": the .pptx opens in Keynote with three slides.
- [ ] "Change the price of apples to 2 in that spreadsheet": the existing file is edited in place (formatting kept), not replaced by `save_xlsx`.

## Agent setup wizard (2026-11-28)

`W-agent-templates` setup wizard (`939fcb7da`). Not in candidate 71. Throwaway agents only.

- [ ] Agents → Templates: the "What is a template?" card shows; closing it keeps it closed after reopening.
- [ ] Use Template on Local Agent: the Set Up Agent wizard opens; Cancel creates nothing. Finish it: Create Agent adds the agent, and its card says "From the Local Agent template".
- [ ] A template that asks for knowledge shows a dimmed Knowledge step with a reason; the model step shows a dimmed "Download a model" note.
- [ ] Remove the model from a template-made agent: the card shows "Needs setup"; opening its chat shows "Finish setting up …"; Set Up Now opens the wizard, Later dismisses it.
- [ ] Open MCP Servers from the Tools step, then go back to Agents: the wizard comes back with your draft.
- [ ] A library template's More menu → Rename… renames it; built-in templates have no Rename.
- [ ] Settings → Server: Expose to Network and the relay are still off after creating an agent from any template.

## Build 72 round 1 fixes (2026-11-28)

Not in candidate 72.

- [ ] Paper theme, Tools & MCP → All Tools: "All Sources", "All Statuses" and each row's "Allowed" pill have readable text, and each opens its menu. Same for the two filters under Advanced diagnostics.
- [ ] New chat with the model that kept the first message as title: a short generated title appears after the first reply.

## Ventura control sweep and share sheet (2026-11-28)

`af0c2068c`. Not in candidate 72. Paper theme, then a few screens in a dark theme.

- [ ] Agents → Templates: header and row buttons and "More" are readable; Save an Agent as Template and Import Template sheets are readable.
- [ ] Settings → General: File History pickers show their values; Toast Position and Keep Activity History show an arrow and open.
- [ ] Settings → Computer Use: Advanced and Diagnostics show arrows; the two app-name fields show hints.
- [ ] An agent's Claude Code Options: both pickers show their values; off and disabled switches read as switches.
- [ ] Insights: header "…" and a detail's "Copy" are readable.
- [ ] Agent page share icon: the sheet closes with Done and with Esc.
- [ ] A dark theme: open two or three sheets; text and switches are readable.

