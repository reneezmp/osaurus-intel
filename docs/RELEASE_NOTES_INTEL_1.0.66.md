A new look, from Osaurus 1.x.

**Not yet tested on macOS Ventura.** This version was tested on macOS Sonoma. It is built to support Ventura, but it has not been run there yet, so some features may look or behave differently. If something is wrong on Ventura, please open an issue.

**New look**
- **One window**: chat and Settings share the main window. Switch with the buttons on the left, or press ⌘, for Settings.
- **New sidebar**: your chats sit under each agent, with pinned chats and projects in the same list. All chats opens the History panel.
- **Redrawn chat**: message box, replies, question cards and a message map to jump around long chats.
- **Redrawn Settings pages**, all in the same style.
- **Eight new themes** from Osaurus 1.x, next to the ones you know. Your current theme stays as it is.
- **A new short tour**, also under Help.
- In small windows the side panels float over the chat, and Esc closes them.

**Also new**
- Import a chat exported as Markdown or Zip.
- Attach text files with any extension.
- The Tasks page shows how many tasks are active, and when one waits for you.
- The local API accepts structured output (`json_schema`).

**Fixed**
- Mail tools say "sent" only once the message is in your Sent mailbox.
- Mac Automation edits the document you name, and a script that changes something in an app always asks first.
- Stop can no longer let a waiting tool run, and it clears a waiting question.
- Google sign-in for MCP services no longer expires after an hour.
- A provider without a usable key no longer looks connected.
- Browser Use, plugins and agent runs use the agent's temperature.
- The in-app guide now describes this build correctly.
- Many smaller fixes.

Local models still need an Apple Silicon Mac.
