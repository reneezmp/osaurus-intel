More from Osaurus 1.x on the Intel port, and many fixes.

**Not yet tested on macOS Ventura.** This version was tested on macOS Sonoma. It is built to support Ventura, but it has not been run there yet, so some features may look or behave differently. If something is wrong on Ventura, please open an issue.

**New**
- **Better memory**: finds facts by meaning, replaces outdated facts, and an agent can be limited to its own memories.
- **Cards in the chat** for shared files, generated images and videos, and charts.
- **Skill catalog** (off by default): agents can suggest skills from a signed list, and nothing installs without your approval.
- **Image gallery**: step through the images in a chat.
- **Lessons**: short guided tours, under Help.
- **Action Bar starters** you can edit for each agent.
- **Reasoning defaults** for each model, changeable from the picker.
- Allow or deny ordinary tools straight from a notification.
- "Don't ask again" for working folders too large for Osaurus to snapshot.

**Changed**
- Esc no longer closes an idle chat window.
- Plugins can't replace built-in tools.
- The Time plugin is retired, because Osaurus now tells the time itself.

**Fixed**
- A message sent while an agent is working is queued instead of lost.
- Stopping a long database query no longer runs it again with your next message.
- Declined tools are shown as failed, not as done.
- Settings search scrolls to the setting it found.
- Per-agent generation settings are saved.
- Mail tools no longer freeze Mail with large mailboxes.
- Many smaller fixes.

Local models still need an Apple Silicon Mac.
