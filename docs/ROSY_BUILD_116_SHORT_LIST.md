# Rosy short list: build 116 (1.0.68)

115 plus the fix for the busy Permissions page ([results of 115](ROSY_BUILD_115_RESULTS.md)).

**The build.** `Osaurus-Intel-1.0.68-116.zip` on the iCloud Desktop, from `583353cd8`, SHA-256
`4ccecfd59f27899ef72c371dda73e57d7e0162877c08dd8c950990898ee5e452`. Check it before unpacking. Keep 115 in a dated folder.

**Pictures.** Checks marked 📷 need a screenshot in `ROSY_BUILD_116_SCREENSHOTS` on the iCloud Desktop, named after the check. The M4 session opens
them before a check counts as passed. Only Osaurus, and no agent names, descriptions, memory text, chats or keys: look at each
picture before saving it, and describe the page instead if it shows any.

**CPU.** "Quiet" means: nobody touches Osaurus and the screenshot tool is idle for 10 seconds, then
`top -l 2 -n 8 -o cpu -stats pid,command,cpu,mem`, second block. Under 5% is quiet. If a page is busy for more than 10 seconds, run
`sample osaurus 10 -file ~/Desktop/osaurus-sample-116.txt`, write it down, and **go on with the list** unless Osaurus stops answering.

**Who clicks what.** The Rosy session may press Osaurus's own Allow, Deny and "Don't ask again for this folder" buttons in QA test folders
(Renée, 2026-12-25). Leave macOS pop-ups and settings, passwords, anything that spends Osaurus credits, real mail, plugin Approve
buttons and the Grant buttons on Permissions to Renée. Nothing here needs a model, and nothing needs deleting.

## 1. Permissions
Narrow window, sidebar unfolded, Developer Tools on.
- [ ] 1a Type `permissions` in Settings search, click the first result. Seconds until the page is there, and until it is quiet (115: 20 to 30).
- [ ] 1b Unfold and fold the sidebar five times there. Seconds each (115: 30 to 60). Quiet afterwards, and the click tool keeps working.
- [ ] 1c 📷 The page: names, "Granted" or "Not Granted", and buttons below the text where there is no room beside it.
- [ ] 1d 📷 Wide window: buttons beside their text. Quiet.

- [ ] 1e Switch to Finder and back to Osaurus three times with the page open. Quiet within 5 seconds each time (115: 20 to 60).

## 2. Pages whose rows changed
- [ ] 2a Narrow window, seconds to open and quiet on each of: Runtimes, Insights, Skills, Projects, Keys, Cloud Models, Server.
- [ ] 2b 📷 Runtimes, and Insights only if its list shows no personal text.

**Results:** `ROSY_BUILD_116_RESULTS.md` on the iCloud Desktop, one line per check: passed, failed (what you saw), or not run and why.
Leave chat titles and agent names out.
