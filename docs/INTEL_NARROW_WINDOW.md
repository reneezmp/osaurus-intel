# Narrow windows on Intel

With a docked sidebar the main window went down to 806 points on the M4, but Rosy's (Sonoma) went down to about 600
(build 113), so don't trust 806 as the minimum. At 806 a Settings page has about 520, or 460 inside its margins. Longer languages make this tight: check pages in German.

Below about 804 points (760 beside the rail, `ChatShellLayout.compactUpperBound`) the Settings sidebar folds to icons. Unfolded
there, it floats over the page like the chat's sidebar, and folds when a page is picked, on a click beside it, or on Esc.
Until build 113 it squeezed the page instead, which cut pages off. While searching, the results move over so they stay usable.

Rules, from the pass on 2026-12-31:

- **Grids:** use `GridItem(.adaptive(minimum: 320))`, never two columns with a fixed minimum of 300. A page that needs more
  than its column used to widen the whole row and push the sidebar over the rail.
- **The page area** (`SidebarNavigation.contentArea`) has `minWidth: 0` and leading alignment, so a page that is still too wide is
  cut at the window's right edge and its title stays readable. Keep both.
- **Tab rows** (`AnimatedTabSelector`) scroll sideways when they don't fit.
- **Text with controls at its end:** use `AdaptiveRow` (`Views/Common/AdaptiveRow.swift`); `SettingsRow` already does. When the
  text would get less than about 200 points, the controls move below it. Pass `controlSpacing` for a group of buttons: beside
  the text they keep their labels on one line, below it they wrap. Leave it out for one control that can shrink, like a picker.
- **Name plus tags:** `NameWithTags` in the same file puts the tags below when they don't fit.
- **Page headers** (`ManagerHeaderWithActions`, `ManagerHeaderWithTabs`) put their buttons under the title, and wrap them.
- **Empty pages** (`SettingsEmptyState`) carry their own side margin.

To look: `scripts/test/run_dev_app.sh`, German, then drag the window's right edge left as far as it goes and open every page.
Do it with the sidebar folded first: folded, the M4's window should go below 806.
Check the traffic lights too.

Checked this way on the M4 at 563 points, in German, on 2027-01-01, with the sidebar folded. Before `AdaptiveRow`, Cloud models
showed names one letter per line, Agents cut off its Create button, and Keys, Permissions, Computer Use, Model defaults,
Runtimes, Voice, Memory and Approvals squeezed their text. Insights and the Server page's save bar needed it too: they
sit behind the Developer Tools switch at the end of the sidebar, so turn that on or you'll miss them. `AdaptiveRowTests` covers the row itself.
