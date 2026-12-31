---
title: Chat and the Agent Loop
summary: How chat works — plans, tool calls, clarifying questions, artifacts, working folders.
order: 50
---

# Chat and the Agent Loop

Every chat is an agent loop: the model thinks, calls tools, tracks progress, and finishes with a summary. There is no separate "agent mode". The built-in Orchestrator also has its own configuration and delegation tools (see The Orchestrator topic).

## What you'll see in chat

- Todo checklist: for multi-step work the agent posts a live checklist that updates as items complete.
- Tool cards: each tool call renders as a card with its arguments and result; some tools (shell, config changes) show a one-tap approval before running.
- Completed banner: the agent ends a run with a real summary of what it did.
- Clarifying questions: when the agent needs input, a bottom overlay appears (optionally with answer chips); answering resumes the run.
- Artifacts: files, charts, and reports the agent shares appear as cards; artifacts are stored under `~/.osaurus/artifacts/<sessionId>/`.

## Sidebar and inspector

Everything happens in one window. The narrow bar at the far left has two buttons: the speech bubble (**Chat**) and the gear (**Settings**, at the foot). Settings covers the chat; a running answer keeps going, and Chat brings you back to it.

Beside the chat there is a sidebar on the left and an inspector on the right. Both are toggled from the ends of the toolbar (sidebar button on the left, inspector button on the right) and can be resized by dragging their inner edge.

- The **sidebar** (left) is one list. At the top, a search field finds agents and chats, and **All chats** opens History. Below it come the chosen agent with **New chat** and its recent chats (**All … chats** shows the rest), then **Pinned** chats, your other **Agents** (the + creates one), and each **project** with its chats: the folder button opens the project's page, the + starts a chat in it. **New Project…** is at the end.
- The **inspector** (right) is about what is on screen. For a chat, its lens bar switches between **File Changes** (this chat's edits, see below) and **History** — the past conversations of this chat's agent, with search, a **Filter** for source, project and archived chats, and **New Chat** and **Import Conversations** in its header. While a chat has no file changes yet, opening the inspector shows History; File Changes takes over once the first change lands (or when you pick it in the lens bar). Selecting a past chat opens it in the current tab and the rail stays open; the row's actions offer a new tab or window. Switch to a tab with a different agent and History follows.
- Open a **project** with its folder button in the sidebar and the content area shows the project as a folder of chats — the same list and search as History, with **New Chat** and **Add Chats** in its header row — while the inspector shows **Project Settings**: instructions, knowledge collections, working folder, shared memory and the default agent. The same toolbar button shows and hides it, and it keeps the inspector's width. **Settings → Projects** lists every project, with the same settings and Delete.

## Working folder

A working folder grants the current chat access to one folder: file read/write/edit/search, shell, and undo/history tools (plus git tools if it's a repo). Choose one with **+** → **Add folder** in the message box. It then shows beside the model; click it for **Change Folder**, your recent folders, **Refresh Context** and **Remove Folder**. It's per-chat, persists across relaunch, and new chats start folder-less. When a chat has no folder and the agent needs one, the agent can ask for it directly: its `prompt_working_folder` tool opens the same folder picker, with the agent's reason shown in the dialog. Picking a folder attaches it to the chat (and remembers it on the agent, as choosing it yourself does) and the agent continues on its own with the file tools; cancelling leaves the chat folder-less and ends that turn with a short notice, so nothing is written and the picker is not re-opened until you ask again. On the **Orchestrator** the same command sets its working folder, and agents it delegates to work from the text it passes them.

### File formats the folder tools handle

- `file_read` opens any file in the folder: source and text as-is; PDF, Word (`.docx`, `.doc`, `.rtf`), PowerPoint (`.pptx`) and Excel (`.xlsx`, sheet preview) extracted to text; images shown to vision models directly and read via OCR for text-only models (image-only PDFs are OCR'd too). PDF text carries `--- Page N of M ---` markers, pages whose drawing order scrambles the layout (flattened forms that draw every label before every value) are rebuilt from glyph geometry so a label and its value share a line, and `pages: "3-5"` reads a page range. It also lists directories. Legacy/iWork/ODF formats (`.xls`, `.pages`, `.numbers`, `.key`, `.odt`…) are named as unsupported with the nearest working alternative.
- `file_write` creates text and code, and generates documents by extension: `.xlsx` from CSV/TSV or JSON rows, `.docx` and `.pdf` from Markdown or HTML, `.pptx` from Markdown (each `#`/`##` heading starts a slide). Every file change is recorded per chat and undoable with `file_undo` or from the chat's File Changes panel (see below).
- `file_edit` edits `.docx`, `.xlsx`, `.pptx` and `.pdf` in place with `operations`, keeping formatting, styles and media: Word paragraphs, text and table cells; spreadsheet cells, formulas, rows and sheets (references are adjusted when rows or sheets move); slide text and slide order; PDF pages, rotation, merging, form fields, text boxes, notes and highlights. `file_read` with `mode: "structure"` lists the numbered paragraphs, cells, slides or pages to address. Each edit is checked by re-opening the result before the original is replaced. PDF body text can't be rewritten in place, and legacy formats (`.doc`, `.xls`, `.odt`…) are still read, edited as text, and regenerated. The redaction tools work on text only.
- `file_search` finds text as a case-insensitive substring; when that finds nothing and the text is regular-expression syntax (like `a|b` or `foo\(`), it searches again as a regular expression and says so in the result. It matches inside PDF/Word/PowerPoint/Excel content (results carry a page/slide/sheet locator), and `file_copy` duplicates any file, including binaries, undoably.
- `share_artifact` on a `.docx`/`.xlsx`/`.pptx` shows a typed document card; `db_import`/`db_export` accept `.xlsx` alongside CSV/JSON.

### Reviewing and undoing file changes

Every file a chat creates, edits, or deletes is snapshotted before and after the change, so nothing the agent does to your files is final. Three ways in:

- The **inspector** button at the right of the chat toolbar (the mirror of the sidebar button on the left) opens the rail beside the chat; its **File Changes** lens is this chat's edits. While the rail is closed, the button's badge counts the files this chat still has changed. Drag the rail's inner edge to resize it, like the sidebar.
- The **badge on a chat** in the inspector's History shows how many files that chat still has changed; clicking it opens the same panel.
- Under an answer that changed files, **“N files changed · View changes”** opens the panel on that turn, and every file-edit card in the transcript has its own **Revert** / **View change**.

Inside the panel, the header row summarizes “N files changed · M changes” and offers two views as chips: **Timeline** lists every change in order (one row per edit or command, grouped under the request that caused it) — expand a row to see which files it touched and a before/after difference for each. **Files** shows the net result per file: what it was before this chat versus what it is now.

- **Revert** on a Timeline row undoes that one change. **Revert File** on a Files row returns one file to how it was before the chat. **Roll Back to Before This** (inside an expanded row) undoes that change and everything after it. **Revert All** in the pane's header row returns every file the chat touched.
- Anything that touches more than one file asks first and lists what will happen to each file (“back to before this change”, “will be deleted”, “will be recreated”).
- **Edited since** marks a file you (or another app) changed after the chat did. Reverts skip those unless you choose **Overwrite Edited Files**; the overwritten version is kept, so even that is undoable.
- Every revert is itself recorded: use **Undo** in the confirmation toast, or the **Undo** button on the revert's own Timeline row, to put things back.
- Files too large to keep in history are marked “can't be restored”; word documents, spreadsheets, slides and PDFs show changed paragraphs, cells, slides or pages instead of raw file contents.
- While the chat is still running a command, the panel says so and reverts wait until it finishes, so a revert never races the tool that is writing.
- Shell commands are tracked by comparing the folder before and after, leaving out what the folder's `.gitignore` files (and `.git/info/exclude`) exclude and dependency or build folders such as `node_modules`, `Pods`, `.build` and `DerivedData`. A shell command's change to an ignored file can't be reverted; `file_write` and `file_edit` changes to it still can. Read-only commands (`ls`, `cat`, `grep … | head`, `pwd` and the like) never ask about snapshots.
- When what is left of a folder is still over 256 MB, a shell command that may change files asks first because its changes can't be undone. Choose **Don't ask again for this folder…** on that card to stop asking for the folder; its commands are then marked “not tracked” in the Timeline. Remove it under **Folders Without Snapshots** (below) to be asked again.

Settings → General → Advanced → Data & Storage → **File History** controls how long snapshots are kept and lists the **Folders Without Snapshots**; deleting a chat always deletes its history. When retention has trimmed a file's oldest changes, its **Revert File** preview says “back to the oldest change still in history” instead of “back to before this chat”.

## Useful chat extras

- The **+** in the message box adds things to a chat: **Add folder**, **Attach files**, **Slash commands**, and your recent folders (until a folder is set; then they are in the folder menu beside the model). You can also drop or paste files.
- `/screenshot` captures your main display into the chat's artifacts (needs Screen Recording permission).
- `/skill-name` force-loads a skill for one message.
- Voice: the mic button dictates with Apple Speech (see the Voice topic); the speaker button reads replies aloud when text-to-speech is enabled.
- **Export…** (a chat's menu in the sidebar or its tab) saves a chat as Markdown, PDF or Zip. Two optional switches, off by default: **Thinking** (the saved reasoning above each answer) and **Diagnostics** (tool call ids, stop reason and timings). Keys and secrets are never included.
- Clipboard monitoring (Settings → Conversation → Behavior) offers recently copied text as context.
- How much history fits is the model's context window, from the model catalog or, for models the catalog doesn't know, Settings… (⌘,) → Conversation → Advanced → Context Length. The composer Context Budget popover is read-only (it links to that setting). To send less, set **Context Window Cap** in Settings → Conversation → Advanced, or a cap on one agent (`generation_settings.context_length_cap`). The tightest of the agent cap, your cap and the model window wins, and the popover names it ("Agent context limit" or "Your context limit").
- Thinking and effort choices in the model picker apply to this chat only and are saved with it; a new chat starts from the defaults.

## Tips

- Be specific; let the todo list show progress on long tasks.
- Use a working folder for repo and document work and none for plain Q&A. Shell commands run on your Mac and can write only inside that folder and the temporary folders; each one asks first unless you allow it.
- Tool approvals are per-tool; you can grant "always allow" per agent in Permissions.


## Choosing a model in chat

Open the model pill to browse Provider and Model columns: Osaurus Cloud, connected providers, and one column for each agent runtime (Claude Code, Pi, or one you added). Picking a runtime row moves the agent onto that runtime; picking a model row moves it back to Osaurus's own loop. A runtime is never picked for you: with no choice made the pill reads Select Model. While a reply is streaming, rows that would change runtime are disabled. With Claude Code selected, the third column sets its Reasoning Effort. An inactive Osaurus Cloud entry stays available with an Explore action that opens the Cloud model browser. (Local models need Apple Silicon.)

The Cloud shortlist contains favorites plus the current Cloud model. Use the star to add or remove a favorite in either the shortlist or the full browser. More models opens the Cloud model browser.

In the Cloud browser, search by model name or provider and filter by Category or Context. Category tags identify each model’s task; models with available minimum pricing show From credits beneath their name. Selecting a model closes the browser, while starring a model keeps it open. Manage Credits opens your Cloud account controls. An agent with **Lock Model** on always runs on its own model: the picker shows a fixed chip with a lock. If that model isn't available, a notice above the composer says so and Send is refused; Osaurus never switches to another model by itself.

Selecting a model with options reveals an options column beside Provider and Model. When the model exposes a single option the column is named after it (for example Reasoning Effort, whether that's On/Off or Low through Extra High); otherwise it is titled Model options. Every option the model exposes lives there in the same row style: thinking (Default, On, Off), the reasoning level, and any toggles, each with the saved choice or model default checked and a Reset to default link when you have overridden it. Selections keep the card open; click outside or press Escape to close it. There is no separate Model options page.

## Credits in chat

Hover over the Credits button to preview your wallet, or click to keep it open. The arrowless card aligns with the button's trailing edge and stays inside the chat window. If space is limited, scroll to reach the remaining activity and actions. Click outside or press Escape to dismiss it. Add credits opens the top-up dialog; View all opens Credits in Settings.

## Long chats and compaction

Every model has a context window. The context popover shows how full it is, and its Compact button (or the /compact command) summarises the older messages with the Compaction Model, else the chat model. Settings, Conversation, Advanced also has Compact Long Chats Automatically. It is off by default. When on, a chat doing tool work that reaches about 85% of the window is summarised once per run between tool steps; this may send one extra request to the compaction model, which is paid if that is a cloud model. A marker shows where the summary starts and a toast names the model. The full chat stays visible. If compaction fails, the run continues without it.

## Keyboard shortcuts

Every shortcut is in the menu bar, and Help ▸ Keyboard Shortcuts (⌘/, or `/help` in chat) lists them all with a search field.

- Tabs and windows: **New Chat** ⌘N (with **⌘+N Starts a New Chat in the Current Window** off, ⌘N is **New Window** and New Chat has no key), **New Tab** ⌘T, **New Window** ⇧⌘N, **Reopen Closed Tab** ⇧⌘T, **Close Tab** ⌘W, **Show Next Tab** / **Show Previous Tab** ⌃⇥ / ⌃⇧⇥ (⇧⌘] / ⇧⌘[ also work), ⌘1…⌘8 for that tab and ⌘9 for the last one.
- Edit ▸ Find: **Find…** ⌘F, **Find Next** ⌘G, **Find Previous** ⇧⌘G, **Search Chats** ⌥⌘F (opens the History pane on its search field).
- View: **Toggle Sidebar** ⌃⌘S (⌘B still works), **Toggle Inspector** ⌃⌘I, **Zoom In** / **Zoom Out** / **Actual Size** ⌘= / ⌘- / ⌘0.
- Chat menu: **Stop Generating** ⌘., **Focus Message Field** ⌘L, **Next Agent** / **Previous Agent** ⌥⌘↓ / ⌥⌘↑, **Toggle Voice Detection** ⌃⌘V.
- Message field: Return sends, Shift-Return adds a line. ↑ / ↓ move through your text line by line and never replace it. In an empty message field, ↑ recalls the messages you sent in this chat, newest first; keep pressing ↑ for older ones and ↓ to come back to the empty field. Editing a recalled message makes it your draft, so the arrows go back to moving the caret. `/` opens commands and `@` mentions a file. Escape closes the open menu, prompt or panel first, then the window.
