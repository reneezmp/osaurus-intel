# Narrow windows on Intel

The main window goes down to 806 points wide. The rail and the sidebar take about 285, so a Settings page has about 520,
or 460 inside its margins. Longer languages make this tight: check pages in German.

Rules, from the pass on 2026-12-31:

- **Grids:** use `GridItem(.adaptive(minimum: 320))`, never two columns with a fixed minimum of 300. A page that needs more
  than its column used to widen the whole row and push the sidebar over the rail.
- **The page area** (`SidebarNavigation.contentArea`) has `minWidth: 0` and leading alignment, so a page that is still too wide is
  cut at the window's right edge and its title stays readable. Keep both.
- **Tab rows** (`AnimatedTabSelector`) scroll sideways when they don't fit.
- **Buttons at the end of a row** go in an `HStack` with `.fixedSize()`; the text beside them wraps. Without it the button's label
  breaks mid-word ("Teste-n").
- **Name plus tags:** `ViewThatFits`, with the tags on a second line as the fallback (`SkillsView`).
- **Empty pages** (`SettingsEmptyState`) carry their own side margin.

To look: `scripts/test/run_dev_app.sh`, German, then drag the window's right edge left as far as it goes and open every page.
Check the traffic lights too.
