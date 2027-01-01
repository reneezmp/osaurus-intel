# Rosy: build 114 (1.0.68) results, 2027-01-01

Test plan: [`ROSY_BUILD_114_SHORT_LIST.md`](ROSY_BUILD_114_SHORT_LIST.md). Run by the Rosy session; the M4 session opened the pictures.

- **Full screen (1a to 1f): passed.** Pictures show the buttons inside the bar, exit arrows on green, yellow grey, and the sidebar button
  clear of green in a normal window, so the overlap seen on the M4 is the test switch on macOS 27. Option and green enlarged the
  window without full screen, done with a tool, not by hand. The tip on green still said "Full Screen" there; fixed after 114.
- **Narrow Settings at about 560 points (2a, 2d): passed** in the pictures of Cloud Models, Keys, Permissions, Model Defaults and Runtimes.
  The ones of Agents, Memory and Server show only part of the page. Chips on Cloud Models broke mid-word; they wrap since.
  The tab rows cut at the edge on Memory and Server scroll sideways by design.
- **Floating sidebar (2b, 2c): works, but failed on speed.** It took 30 seconds or more to settle at 13:06, minutes after the install, and
  about 3 seconds per frame later, with icons and labels drawn over each other. After a relaunch: under 3 seconds.

## The slow sidebar: a layout loop on the Server page

Reproduced by the Rosy session on 114: narrow window, unfold the floating sidebar, type in Settings search, click the first result.
The click took about a minute, then Osaurus used 58 to 86% CPU with nobody touching it, and stopped answering accessibility requests.
`sample` put 98% of the main thread in window layout, and nearly all of the app's own code in it was `AnimatedTabSelector`, being built and
thrown away.

Most likely cause: `ViewThatFits` nested three deep around the Server tabs (header, `ServerScrollingTabs`, `AnimatedTabSelector`; 1.0.68 only).
It builds every version of its content, up to six copies of the tabs here, and swaps them. On macOS 27 the same steps settle
(0.2 s of CPU in the 5 seconds after the click), so **the M4 can't show this**. It is confirmed only when Rosy repeats the steps on build 115.

Upstream met it first: #2522 (`bebc6f3fd`) took `ViewThatFits` away from around this tab selector because on macOS 15 it crashed Settings pages with
header tabs. We had that commit down as covered, as our row was then a plain `HStack`, and brought the problem in with 1.0.68.

After 114:

- The tab row is one copy in `SidewaysScroll`, and the Server header uses the `EndsOrStack` layout
  (`Views/Common/SidewaysScroll.swift`). Neither swaps views.
- **Rule: don't nest `ViewThatFits`,** and prefer a small `Layout` for rows that adapt to the window. Single ones remain in `AdaptiveRow`,
  `NameWithTags`, `ManagerHeader`, Insights, Projects and Skills. `NameWithTags` inside an `AdaptiveRow` is still two deep; look there first
  if another page keeps the CPU busy.
- The theme's `animationQuick/Medium/Slow` and `springAnimation` ignored Reduce Motion, which Rosy has on. They now land at once, like the newer `motion` role,
  so folding the sidebar there is one redraw instead of a slide.

To look for loops on Rosy: leave each page alone for 10 seconds and read the CPU with `top -l 2 -stats pid,command,cpu`; it should be near 0.
If not, `sample osaurus 10 -file ~/Desktop/osaurus-sample.txt`.
