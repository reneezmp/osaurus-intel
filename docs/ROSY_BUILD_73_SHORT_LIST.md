# Rosy build 73: short test list

Archive (build Mac): `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-73-2026-11-28.zip`
(copy on the build Mac's Desktop), SHA-256 `aef64e40fcfd0f001ce03f23ae0838ac476565e83fb2621d74cd83ac51a611ea`.

Build 73 rechecks what failed on build 72 and the screens whose controls changed.
Checks that passed on 72 are not repeated. The fix for white and blank controls
touched about 100 screens, so anything that looks different or odd is worth a
screenshot (up to 5 per message).

**Result (2026-11-28): A–M passed.** Cosmetic only: see `W-ventura-polish` in
the backlog.

## Before installing

Quit Osaurus, then run this once in Terminal on Rosy:

```bash
cp -Rp ~/.osaurus ~/osaurus-backup-before-73
```

Also keep the build 72 app (rename it in /Applications).

## 1. Opens

- [ ] A. Build 73 opens; chats, agents, providers and theme are as before.

## 2. What failed on 72

- [ ] B. Settings → Agents → Templates: every button and "More" is readable.
- [ ] C. Use Template on Local Agent: the Set Up Agent wizard opens and its
      buttons are readable. Cancel creates nothing. Run it again and finish:
      the new agent says "From the Local Agent template".
- [ ] D. In Terminal, run this. It prints `Osaurus 1.0.62 (73)`. (If "command
      not found", press Install CLI again under Developer Tools → Server.)

```bash
osaurus version
```

- [ ] E. Settings → General: the File History pickers show their values, and
      Toast Position and Keep Activity History show an arrow. Open one of each.
- [ ] F. An agent's Claude Code Options: both pickers show their values, and
      switches that are off still look like switches.
- [ ] G. Settings → Computer Use: Advanced and Diagnostics show arrows, and the
      two app-name fields show a hint.
- [ ] H. Insights: open an event; "Copy" and the "…" button are readable.
      Tools & MCP → All Tools: the filter and "Allowed" pills are readable.
- [ ] I. Open an agent and press the share icon at the top right: the sheet
      closes with Done.

## 3. Look around

- [ ] J. Use the pages you normally use (sidebar menus, chat menus, Providers,
      Memory, Schedules, Themes). Report anything unreadable, misaligned or that
      no longer opens.
- [ ] K. Switch to a dark theme, open two or three sheets, switch back.

## Optional

- [ ] L. Costs about 2 credits: set General → Core Model to an Osaurus Router
      model, start a chat, and check it gets a short title. Switch back after.
- [ ] M. Install a plugin or add an MCP server: an existing Auto agent gets its
      tools without editing the agent.
