# Rosy short list: build 115 (1.0.68)

114 plus the fix for the Server page that kept the Mac busy ([results of 114](ROSY_BUILD_114_RESULTS.md)). Only Rosy can confirm it: macOS 27 never
showed the loop. Nothing that passed on 112 to 114 has to be repeated.

**The build.** `Osaurus-Intel-1.0.68-115.zip` on the iCloud Desktop, from `1c17afbc1`, SHA-256
`6f68e348050212b55d7863757b27accf8a7672b95a3a02defe024b94cb8953f0`. Check it before unpacking. Keep 114 in a dated folder.

**Pictures.** Every check marked 📷 needs a screenshot in `ROSY_BUILD_115_SCREENSHOTS` on the iCloud Desktop, named after the check.
The M4 session opens them before a check counts as passed. Show only Osaurus, and no agent names, descriptions, memory text, chats or
keys: look at each picture before saving it. If a page shows such text, describe it instead.

**CPU.** "Quiet" means: nobody touches Osaurus and the screenshot tool is idle for 10 seconds, then
`top -l 2 -n 8 -o cpu -stats pid,command,cpu,mem`, second block. Write down the number for Osaurus. Under 5% is quiet.
If it isn't, run `sample osaurus 10 -file ~/Desktop/osaurus-sample-115.txt` before touching anything, then stop the list and report.

**Who clicks what.** The Rosy session may press Osaurus's own Allow, Deny and "Don't ask again for this folder" buttons in QA test folders
(Renée, 2026-12-25). Leave macOS pop-ups and settings, passwords, anything that spends Osaurus credits, real mail and plugin Approve
buttons to Renée. Nothing here needs a model, and nothing needs deleting.

## 1. The busy Server page
Window as narrow as it goes, on the General page, Developer Tools on.
- [ ] 1a Quiet before you start. Write down the number.
- [ ] 1b The steps that broke 114: unfold the sidebar, type `server` in Settings search, click the first result. How long until the
      Server page is there? (About a minute on 114.)
- [ ] 1c Quiet on the Server page, and Osaurus still answers the click tool.
- [ ] 1d 📷 Search `endpoint`, first result: the API Reference tab is open **and in view** in the tab row, the search field below it.
- [ ] 1e Repeat 1b three more times, then go in and out of full screen twice and narrow and wide twice. Quiet again at the end.
- [ ] 1f 📷 Wide window, Server, API Reference: tabs and search field on one line. Quiet.

## 2. The sidebar
- [ ] 2a Fold and unfold it five times in the narrow window, with the Server page open. Rosy has Reduce Motion on, so it should switch at once,
      without a slide, and never show icons and labels over each other. Write down roughly how long each takes (114: 2 to 4 seconds).
- [ ] 2b The same five times in the chat, in the narrow window.

## 3. Other pages
- [ ] 3a Narrow window, quiet on each of: Cloud Models, Keys, Permissions, Runtimes, Computer Use, Memory, Insights. One number per page.
- [ ] 3b 📷 Cloud Models: "Connected", "Attention" and "Models" are each in one piece.
- [ ] 3c Full screen, pointer on the green button: the tip says "Exit Full Screen".

## 4. At the end
- [ ] 4a After at least 30 minutes open and all of the above: quiet on the Server page, and 2a once more.

**Results:** `ROSY_BUILD_115_RESULTS.md` on the iCloud Desktop, one line per check: passed, failed (what you saw), or not run and why.
Leave chat titles and agent names out.
