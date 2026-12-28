# Rosy test list: interface revamp

**Test build 1.0.66 (106), cut 2026-12-27 from `e26e1b5a4` on `interface-revamp`;
tested on Rosy the same day (results at the end); not a release.** `Osaurus-Intel-RC-1.0.66-106-2026-12-27.zip`,
124,475,119 bytes, SHA-256
`9d1a051ba435b4d7d29c22a664f44ea458ee62b6f286d5942a369cdd59cb4064`. It is numbered
1.0.66 to keep it apart from the held 1.0.65 (105) on `intel-fork`. The next build
number, on either branch, must be above 106.
 Background: [`INTERFACE_REVAMP_INTEL.md`](INTERFACE_REVAMP_INTEL.md).

**Who clicks what.** The Rosy session may click Osaurus's own Allow, Deny and
"Don't ask again for this folder" in QA test folders (Renée, 2026-12-25). Left for
Renée: real mail, credits and billing, macOS settings, passwords, and deleting
anything of theirs. Read the model chip before every send.

## 1. Window buttons (Renée asks for this after every change)
Rosy draws its own strip of window buttons, so the M4 checks don't cover it.
In each state the red, yellow and green buttons are in their place, all three
work, and nothing beside them is covered, cut off or moved: new chat, chat with
two tabs, project page, Settings, sidebar hidden, inspector open, narrow window,
full screen and back. Also after going from one state to another. Yellow and
green first; red last.

## 2. Speed (Core m3)
- With the window open and idle, note Osaurus's and WindowServer's CPU and GPU in
  Activity Monitor, and compare with build 105.
- A long chat scrolls smoothly, and typing keeps up while a reply streams.
- Going between Chat and Settings feels immediate. Themes may take some seconds.

## 3. First start
- The four-stop tour appears once: list, tabs, inspector, gear. Each frame is
  around the right thing. After a restart it does not come back; Help, Chat
  Layout Tour replays it, also when started from Settings.
- The theme is the one used before, with the same colours.

## 4. Chat
- Sidebar: every old chat is findable (its agent, Pinned, its project, or All
  chats). New chat, rename, pin, delete and move to a project work. Agents can be
  dragged to reorder them; chats can't be dragged (nor in Classic or 1.x).
- "+" in the message box: open it, add a folder, attach a file, open the slash
  commands, pick a recent folder. **Its open menu was not seen on the M4.**
- Send, Stop, queue a message during a run, and Send Now. The Send arrow is
  visible with an empty box too.
- Under a message, Copy, Edit, Delete and "..." appear on hover and nothing moves.
- Message map: hover the ticks at the side; the panel opens and jumps. **Not
  seen on the M4.**
- A question with several answers; one too tall for the window scrolls inside.
- A secret card (an agent asking for a key; cancel it). **Not seen on the M4.**
- Folder row, Approvals Off chip, microphone, a locked agent's model chip.
- Narrow window: sidebar and inspector float over the chat, and Esc closes them.

## 5. Settings
- The gear, Cmd-comma, and links from a chat open Settings in the same window. A
  reply keeps streaming behind it. The speech bubble and Cmd-W go back.
- Open every page, in light and in dark: nothing overlaps, is cut off or empty,
  and the window does not grow. Look closely at pages with real content that the
  M4 copy lacks: an agent's page, schedules, watchers (the eye icon), plugins,
  knowledge, Insights.
- Search finds "port" and "Expose to Network" and jumps there. Don't turn it on.

## 6. Themes
- Settings, Themes lists Classic's eight first, then the eight 1.x ones.
- Apply Osaurus 1.x Light and Dark, Graphite Dark, Nord 1.x, Paper 1.x and
  Terminal 1.x with a chat open. The chat changes at once and every button's text
  is readable. Terminal uses a typewriter font.
- An own or imported theme still looks as before. Go back to the usual theme.

## Results, build 106 (Rosy session and Renée, 2026-12-27)

**Passed:** install and data, About, theme kept, tour once; window buttons in every
state reached, full screen included; "+" menu; message map; typing while a reply
streams; queued message; hover buttons under a message and Move to Project (Renée);
about 23 Settings pages in dark; search and jump; six 1.x themes with a chat open.
Idle load is the same as build 105 (Osaurus about 0%, WindowServer about 6.5%, GPU
0 to 2%).

**Fixed after 106 (check in the next build):**
- Settings search lagged after the first letter (Renée): every match was built at
  once and the index was prepared at that moment.
- The Settings list moved under the pointer after each click. It now moves only to
  show a hidden row, as in 1.x.
- View, Theme listed the themes in disk order; now as on the Themes page.
- Opening Settings during the tour left the tour pointing at the Settings list; the
  tour now closes.

**Not bugs:** a pinned chat moved to a project stays under Pinned (a chat is listed
once). QA Test's hundred tabs are old chats that were never closed. Clicks refused
at the top right were a limit of the session's tool.

**Then checked on the M4 (test copy, 2026-12-27):** the fixes above; Orchestrator,
Runtimes, Web Search, Tools & MCP, Skills, Commands, Computer Use, Permissions and
Cloud Models; fourteen Settings pages in Osaurus 1.x Light; a question with several
answers and one taller than the window; a reply streaming behind Settings; a queued
message and Send Now; the red button and a new window.

**Still open:** the secret card, an own or imported theme.

Full suite on the release code: 8,455 tests in 1,100 suites passed (2026-12-27).

**Released as 1.0.66 (build 107) on 2026-12-27.** Build 107 itself was not run on Rosy
before the release; check there that Settings search no longer lags after the first letter.
