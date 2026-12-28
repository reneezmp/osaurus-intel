A faster Osaurus, and a private log removed.

**Not yet tested on macOS Ventura.** This version was tested on macOS Sonoma. It is built to support Ventura, but it has not been run there yet, so some features may look or behave differently. If something is wrong on Ventura, please open an issue.

**Faster**
- The app is now built with full optimization. On a 2017 MacBook, long replies use about a fifth less processor time and the download is about a third smaller.
- After a reply, chat no longer keeps the processor busy while nothing is happening.

**Privacy**
- Earlier versions of Osaurus Intel wrote the text sent to the model to a log file on your Mac, `/tmp/osaurus_debug.log`. It never left your Mac. This version doesn't write it, and deletes old copies when it starts.

**New**
- Icons in the menu bar menus, a tidier Help menu, and Check for Updates in the Osaurus menu.
- The Wrapped button has a × that hides it, and the snow, until next December.

**Fixed**
- Stop now also ends a shell command that is still running.
- Schedules and watchers left on "Default" never ran and didn't say why. Now you choose one of your agents, and the card says when one is missing. **If you have a schedule or watcher marked "Needs an agent", edit it and choose one.**
- Plugins that wait for your approval say so and have an Approve button. A plugin you already use may ask once.
- Mail waits longer before it says a message is "not confirmed".
- Buttons inside agent, plugin and schedule cards work with VoiceOver.

Local models still need an Apple Silicon Mac.
