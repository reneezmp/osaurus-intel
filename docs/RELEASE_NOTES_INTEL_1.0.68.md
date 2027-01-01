Automations: one place for everything Osaurus does on its own.

**Not yet tested on macOS Ventura.** This version was tested on macOS Sonoma. It is built to support Ventura, but it has not been run there yet, so some features may look or behave differently. If something is wrong on Ventura, please open an issue.

**New: Automations**
- Schedules and Watchers are now one page, Automations. **Yours move over by themselves**, and the old files stay where they are.
- An automation can start on a schedule, when files in a folder change, when a news feed has something new, when a Mac app opens or quits, when Osaurus starts, or when another automation fails.
- It can run one of your agents, or ask a model for a single answer without tools.
- Each automation keeps a history: what ran, when, how it ended, and why it didn't run.
- Run only when it matters: match words, or file names.
- Export an automation to a file and import it on another Mac. Imported ones start turned off.
- The menu bar has one Automations menu, under File.

Automations run while Osaurus is open. If a scheduled time passes while it's closed, that schedule runs once when you open it again. Files changed while it was closed don't start a run.

**New chat look**
- Replies arrive in a steady flow, and long ones no longer get heavier to draw as they grow.
- **Bold** and *italic* text shows in replies. It was missing before.
- Thinking, tools and file changes line up in one tidy list. A changed file is one row, with View, Copy and Revert.
- Your working folder sits beside the model in the message box.
- Sending a message from further up takes you to it.
- Steps open and close smoothly, instead of popping. With Reduce Motion on, they open at once.
- Home and End take you to the start and the end of a long chat.

- The up arrow brings back your last message only when the message box is empty.

**Conversation starters**
- The sparkles button under an agent's starters asks Osaurus to suggest new ones that fit the agent. You see the request before it is sent, and approve the starters before they are added.

**New app icon**
- The green Osaurus, the same as the official app.

**Settings**
- Server has clearer pages, and says in plain words who can connect to your Mac.
- Leaving the Server page with unsaved changes asks what to do with them. They used to be lost without a word.
- Reset to Defaults on the Server page now resets only the page you see.
- The theme editor has tabs, with the preview always beside them. Its Raw JSON box is readable again in dark themes.

- Projects have their own page: create, edit and delete them, and set their instructions, knowledge, folder and default agent.

**Japanese (beta)**
- Osaurus now speaks Japanese when your Mac does. The translation was made by an AI and nobody has reviewed it yet, so some texts may read oddly. If you find one, please open an issue.

**Fixed**
- Settings, menus and messages no longer mix in English when your Mac is set to another language. About a thousand texts were missing.
- Deleting a chat also removes its text from memory search, so agents can no longer quote it. Anything memory already learned from it stays until you remove it.
- A project's instructions no longer go back to an older text when you change them in two places.
- A plugin's skill can no longer replace one of yours with the same name.
- Command-C copies what you selected last.
- Find goes to the exact line in a long message, not just to the top of it.
- On macOS 13 to 15 the green window button goes full screen again, as does View › Toggle Full Screen.
- Settings stays readable in a small window: the sidebar floats over the page, and buttons move below their text when there is no room.
- With Reduce Motion on, sidebars and panels now appear at once instead of sliding.
- A corrected news feed address is checked right away.
- Insights no longer lists requests as failed when they were only cut off, for example by closing a page while it loads.

**Gone**
- Wrapped and the snow.

Local models still need an Apple Silicon Mac.
