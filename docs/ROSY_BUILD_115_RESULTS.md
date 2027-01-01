# Rosy: build 115 (1.0.68) results, 2027-01-01

Test plan: [`ROSY_BUILD_115_SHORT_LIST.md`](ROSY_BUILD_115_SHORT_LIST.md). Run by the Rosy session; the M4 session opened the three pictures.

- **Server page (part 1): passed, so the loop of 114 is gone.** The page is there in 5 to 9 seconds (114: about a minute) and CPU is at 0.0 to 0.2% afterwards,
  also after three repeats, two rounds of full screen and two of narrow and wide. The open tab is in view.
- **Sidebar (part 2): passed.** Five folds and unfolds each in Settings and in the chat, within a second, no slide (114: 2 to 4 seconds).
- **Quiet:** Memory, Computer Use, Cloud Models, Keys. Labels on Cloud Models are whole.
- **Failed: Permissions.** 76% CPU for 20 to 30 seconds after opening it, and bursts of 75 to 100% for 30 to 60 seconds when the sidebar
  unfolds there. It settles by itself.
- **Run later the same day, all passed:** Runtimes and Insights quiet, the tip on the green button, and the check after 31 minutes (Server quiet, 256 MB, sidebar within a second).
- Permissions was also busy for 20 to 60 seconds each time Osaurus came to the front. Nothing extra runs then: the permission check only publishes changes, so
  this is the page being laid out again.

## The busy Permissions page

Cause: the same habit as on the Server page, one level less deep. Each of the 15 rows was an `AdaptiveRow` (`ViewThatFits`, with a `FlowLayout`)
holding a `NameWithTags` (the same again), so every row was built and measured in all its versions. About half of the busy time in the recording
was `FlowLayout` measuring.

Fix after 115: `AdaptiveRow`, `NameWithTags`, the page headers, the project header, the skill rows and the Insights search row all use one
`Layout`, `BesideOrBelow` (`Views/Common/AdaptiveRow.swift`). It measures each view and places it, without second versions.

**This cost shows on the M4 after all**, when timed: 15 such rows in a hosting view, resized 40 times, took 334 to 344 ms before and 36 to 38 ms after
(debug build under Rosetta). Time changes to shared rows like this before asking Rosy. Two `ViewThatFits` remain, both single: the four tiles on Insights and the
prompt card in the chat.

Smaller: a refresh of all permissions published once per permission, and every row observes it; it is one change now.
