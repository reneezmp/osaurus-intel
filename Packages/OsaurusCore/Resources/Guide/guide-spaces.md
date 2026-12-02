---
title: Test Spaces
summary: A Space is a separate Osaurus (its own chats, agents, settings and saved keys) you switch to from the Dock menu, for trying things without touching your normal setup.
order: 185
---

# Test Spaces

A **Space** is a complete, separate Osaurus on the same Mac. Your normal install is the **Default Space**. Any other Space has its own chats, agents, settings, saved keys and identity, so you can test a setup, a plugin or a first-run flow without risking your real data.

## Using Spaces

Right-click the Osaurus Dock icon. **Space: (name)** is the first item, with a submenu:

- **Switch**: pick another Space. Osaurus asks, then quits and reopens in it; running chats and background runs stop.
- **New Space…**: name it; Osaurus restarts into the new Space and shows setup as on a fresh install.
- **Rename This Space…** and **Reset This Space…**: only inside a Space you made. Reset deletes everything in that Space (chats, agents, settings, saved keys) and restarts into setup; other Spaces are untouched.
- **Delete Space**: removes a Space and everything it owns, including its saved keys. Deleting the one you are in restarts in the Default Space.
- **Show Space in Finder**: opens the current Space's data folder.

The Default Space can't be renamed, reset or deleted from this menu.

## What is separate, and what is not

- Separate: everything Osaurus keeps in its own data folder, its preferences, and the keychain items it creates (provider keys, access keys, the identity). A Space's keys are never visible to another Space, and a new Space starts without any of yours.
- Carried into a new Space: only update settings and the app language.
- Not separate: anything outside Osaurus. Your working folders and files, Calendar, Mail and other Apple apps, and the accounts behind your providers are the same Mac and the same accounts. A Space isolates Osaurus's own data, not the machine.

Spaces are kept outside the normal data folder, so a factory reset of the Default Space does not delete them. There is no second copy of Osaurus running at once: to test beside your real data, switch to a Space, test, and switch back. The menu appears only in a normal app launch.
