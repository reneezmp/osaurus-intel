# Rosy short list: build 112 (1.0.68)

**Only what needs Rosy** (Renée, 2026-12-31): its slow processor, its small screen, OpenCore Sonoma, a real Keychain and
real data. Everything that behaves the same on both Macs is checked on the M4 (`M4_CHECKS_1.0.68.md`).

**Who clicks what.** The Rosy session may press Osaurus's own Allow, Deny and "Don't ask again for this folder" buttons
in QA test folders (Renée, 2026-12-25). Leave macOS permission pop-ups and settings, passwords, anything that spends
Osaurus credits, real mail and plugin Approve buttons to Renée. Use a cheap model that is already set up (deepseek-flash).

**The build.** `Osaurus-Intel-1.0.68-112.zip` on the iCloud Desktop, from `4841c2034`, SHA-256
`1c8486b5bd543ab0f548761b227d5d0bd0b2169c0d90808b429028a24a948a48`. Check it before unpacking.

## 0. Before installing
- [ ] Write down the version that is installed now. If it isn't 1.0.67, say so and compare with that version instead.
- [ ] Measure section 2 on the installed version first. Afterwards it is gone. Same model, same request, same chat.
- [ ] Keep the installed app: move it to a dated folder, don't delete it.

## 1. Install over 1.0.67
- [ ] First copy `~/.osaurus/schedules` and `~/.osaurus/watchers` to a dated folder outside `~/.osaurus`.
- [ ] It opens without a Keychain question it didn't ask before. Chats, agents, keys, theme and memory are all there.
- [ ] The icon is green in the Dock, Finder, About and the menu bar panel.
- [ ] Sections 1, 2 and 3 of [`ROSY_AUTOMATIONS_TEST_LIST.md`](ROSY_AUTOMATIONS_TEST_LIST.md): moving over, history after
      a restart, and a feed across a restart.

## 2. Speed on the Core m3 (compare with 1.0.67, same model, same request)
- [ ] A long reply (about 60 short sections): total processor time of Osaurus from sending to the end, and whether the
      text flows or stutters. On the M4 the new chat used 11.0 s against 12.7 s.
- [ ] Scroll a long finished chat with the trackpad, then Home, End, and find: no stalls, lands where it should.
- [ ] Osaurus idle for 2 minutes with a chat open: processor use like 1.0.67's.
- [ ] Section 4 of the Automations list.
- [ ] Opening Settings, Server, Themes and Projects: no pause you would notice.

## 3. Reduce Motion (on, as Rosy is set)
- [ ] Opening a thinking step, a tool, a changed file and a group happens at once, with no flash and no jump.

## 4. The 12-inch screen and OpenCore graphics
- [ ] Traffic lights show, are coloured, and are clear of the items beside them: chat, Settings, Automations, Server,
      Projects, the theme editor; normal, narrow, full screen, sidebar hidden; light and dark.
- [ ] The theme editor's footer, the automation editor's Save and the project editor's buttons are on screen.

- [ ] The narrowest window: the icon strip and the sidebar stay side by side on every Settings page.

## After
Remove the QA automations and chats made here, and write the results in this file.
Ventura is still untested: see `VENTURA_TEST_LIST.md`.

**Lesson from this run (2026-12-31):** a batch of clicks that deleted 39 test chats also deleted one of Renée's own. In future plans: put test chats in their own QA agent or project, delete them one at a time after reading the name in the dialog, or leave them for Renée to delete. Never delete by position in the list.
Results: `ROSY_BUILD_112_RESULTS.md`.
