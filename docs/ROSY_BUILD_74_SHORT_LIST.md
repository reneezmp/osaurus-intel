# Rosy build 74: short test list

Archive (build Mac): `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-74-2026-11-28.zip`
(copy on the build Mac's Desktop), SHA-256 `d5b716c14127bfc61291744238f48ce60d7a05f03c5f7c1b0a277b6c4dbc3a4b`.

This is the last test build before the public release. Send up to 5 screenshots
per message.

**Result (2026-11-28): passed** (J not tested). B and I showed nothing on screen
because Browser Use is hidden by design.

## Before installing

Quit Osaurus, then run this once in Terminal on Rosy:

```bash
cp -Rp ~/.osaurus ~/osaurus-backup-before-74
```

Also keep the build 73 app (rename it in /Applications).

## 1. Web search (most important; always a new chat)

- [ ] A. With an agent that failed before (Web Search on), ask about something
      from this week. It searches the web and answers.
- [ ] B. Ask it to open one of the results: it reads the page.
- [ ] C. The same with a second agent.
- [ ] D. Turn Web Search off for one agent, new chat: it says it can't search,
      and does not search. Turn it back on.

## 2. The other fixes

- [ ] E. Set General → Core Model to an Osaurus Router model (about 2 credits
      per chat). Start two or three chats: each title is a short real title, or
      your first message. Never the model's thinking. Switch back after.
- [ ] F. Developer Tools → Server: the Command Line Tool card is as wide as the
      cards around it.
- [ ] G. Agents → Templates: "More" on the lowest row opens next to its button;
      its actions work.

## 3. Small fixes from Osaurus 1.0

- [ ] H. Sign in to a provider or MCP server that opens the browser (only if you
      have one to reconnect): the sign-in completes.
- [ ] I. A web search result opens the real page (no bing.com redirect link).
- [ ] J. iPhone, only if re-pairing Rosy won't bother you: the 6-digit pairing
      still finds the Mac.
- [ ] K. Skills → import from a GitHub link ending in `/tree/<branch>`: it
      imports that branch.

## 4. Still normal

- [ ] L. Open, send a chat, use a tool that asks for approval.
