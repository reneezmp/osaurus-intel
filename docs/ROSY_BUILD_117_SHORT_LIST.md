# Rosy short list: build 117 (1.0.68)

116 ([all passed](ROSY_BUILD_116_RESULTS.md)) plus three small fixes and the missing translations. Everything that behaves the same on both Macs
was checked on the M4. If this passes, the same code can become 1.0.68.

**The build.** `Osaurus-Intel-1.0.68-117.zip` on the iCloud Desktop, from `@COMMIT@`, SHA-256
`@SHA@`. Check it before unpacking. Keep 116 in a dated folder.

**Pictures.** Checks marked 📷 need a screenshot in `ROSY_BUILD_117_SCREENSHOTS` on the iCloud Desktop, named after the check. The M4 session opens
them before a check counts as passed. Only Osaurus, and no agent names, descriptions, memory text, chats or keys: look at each
picture before saving it, and describe the page instead if it shows any.

**CPU.** "Quiet" means: nobody touches Osaurus and the screenshot tool is idle for 10 seconds, then
`top -l 2 -n 8 -o cpu -stats pid,command,cpu,mem`, second block. Under 5% is quiet. If a page is busy for more than 10 seconds, run
`sample osaurus 10 -file ~/Desktop/osaurus-sample-117.txt`, write it down, and go on with the list.

**Who clicks what.** The Rosy session may press Osaurus's own Allow, Deny and "Don't ask again for this folder" buttons in QA test folders
(Renée, 2026-12-25). Leave macOS pop-ups and settings, passwords, anything that spends Osaurus credits, real mail, plugin Approve
buttons and the Grant buttons on Permissions to Renée. Nothing here needs a model, and nothing needs deleting.

- [ ] 1 Installs over 116 and opens. About shows 1.0.68 (117). Chats, agents and settings are still there.
- [ ] 2 📷 Permissions in a narrow window: every description is whole, not cut after two lines. Quiet.
- [ ] 3 📷 Insights in a narrow window: the four number tiles sit two by two, each number on one line. Quiet. Skip the picture if the
      list below the tiles shows personal text.
- [ ] 4 Server, Runtimes, Skills and Keys open in under 5 seconds and go quiet.
- [ ] 5 Wide window, then narrow: the window buttons are coloured and clear of the sidebar button, in the chat and in Settings.
- [ ] 6 (Renée, unless the Rosy session can hold Option) Option-click the green button in a normal window: the window grows or shrinks, the menu
      bar stays, and it does not go full screen.

**Results:** `ROSY_BUILD_117_RESULTS.md` on the iCloud Desktop, one line per check: passed, failed (what you saw), or not run and why.
Leave chat titles and agent names out.
