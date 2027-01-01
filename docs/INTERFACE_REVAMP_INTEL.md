# Interface revamp (1.x look and layout on Intel)

Started 2026-12-27 on the branch `interface-revamp`. Upstream reference:
`upstream/main` at `a7a95ebcb`. Build 105 (1.0.65) passed on Rosy and stays
on `intel-fork`, unreleased; the revamp does not block an urgent release.

## Renée's decisions (2026-12-27)

- **Look:** 1.x's structure, spacing and components, with cozy colours. The
  user's current theme stays the default; the 1.x themes are offered beside it.
- **Layout:** one window. A narrow rail (Chat, Settings), the chat sidebar, and
  Settings inside the main window. No Home page yet.
- **Chat sidebar:** 1.x's single list (chats under their agent, pinned chats
  and projects together); the Agents | Projects switch goes. The **History
  panel on the right stays**, unlike 1.x, so there is no "All chats" page: its
  sidebar link opens History.
- **Branch:** separate, so `intel-fork` stays releasable.
- macOS 13 stays the target. No workflows, Sync, Spaces or Channels.

## How it fits together

1.x views read colours by role (`theme.surface.canvas`); Intel's themes, theme
editor and about 200 views use Classic's flat names (`theme.primaryBackground`).
`Models/Theme/Roles/ThemeRoleBridge.swift` derives the roles from the flat
theme, so both kinds of view work side by side and show the same colours.

**Do not port `ClassicThemeMigrator`.** Upstream maps a Classic theme to the
nearest 1.x accent and tone, so its colours change. On Intel they must not.

- `ThemeRoles`, `ThemeTokens`, `ThemeStatusInk`, `ThemeTextStyleModifier` and
  `ThemeRoleHelpers` are upstream's, without the design inspector. Upstream's
  `ThemeTypography` is `ThemeRoleTypography` here: Classic owns the first name.
- Only text sizes a theme changed move the 1.x type scale.
- Skip `DevelopmentDesign`, `Inspector*`, `Catalog*` and `design-library.json`:
  they exist for upstream's design tool. Where a ported view calls an
  `Assigned*` control, use the plain control or Intel's themed one.

## Stages

| Stage | Content | State |
|---|---|---|
| 0 | Role vocabulary, bridge, tests | Done 2026-12-27 (90 theme tests) |
| 1 | Shell: rail, Settings in the main window | Built and checked in the dev app 2026-12-27 |
| 2 | Components: `Views/DesignSystem` (31 files, 12k lines), taken as pages need them | Ongoing: Intel's shared Settings kit is restyled in place instead of copied |
| 3 | Chat: sidebar, header, message column, composer, prompt cards | Done 2026-12-27 |
| 4 | Settings pages, one group at a time | Done 2026-12-27 (dev app, dark and light); not seen: agent detail page, loaded plugin/knowledge/schedule lists, hover effects, Rosy |
| 5 | 1.x themes as extra built-ins | Done 2026-12-27; see "1.x themes" |
| 6 | Tour, in-app guide, test lists | Done 2026-12-27; Rosy: `ROSY_INTERFACE_REVAMP_TEST_LIST.md` |

## The shell (stage 1)

- `ChatWindowState.mainSurface` (`chat`, `settings`) picks what the main window
  shows beside `MainNavigationRail`. The chat stays mounted behind Settings, so
  a reply keeps streaming. There is no separate Settings window any more;
  `AppDelegate.showManagementWindow` is the single way in and opens a window
  when there is none.
- Only one window shows Settings at a time: its one-shot requests (open this
  agent, focus this section) would otherwise be taken by the wrong window.
- `ChatWindowManager.showWindow(id:)` always goes back to Chat. State changes
  such as `newTab()` do not: deleting an agent's data from Settings makes a new
  blank chat, which must not close Settings.
- On Settings, ⌘W returns to the chat, ⌘F goes to the settings search, Escape
  never stops the hidden run, and the toolbar's sidebar button folds the list.
- Dialogs use the window's alert scope. Their host sits inside the theme;
  outside it they drew light in a dark window.
- macOS 26 and later: the toolbar takes the space of hidden or transparent
  window buttons (measured on macOS 27: first item at 22 pt instead of 92), so
  the sidebar button was under the replacement strip. The native buttons are
  used there. Older systems keep the strip; re-check on Rosy.

## The chat sidebar (stage 3, first part)

Built and checked in the dev app 2026-12-27.

- `ChatSessionSidebar` is one list: search, All chats, the Orchestrator and its
  chats, Pinned, Agents, one group per project, New Project. Row pieces are in
  `ChatNavigatorRows.swift`, the pure list rules in `ChatNavigatorModel.swift`.
- A chat is listed once: Pinned wins, then its project, then its agent. Five
  chats show per agent or project, plus any running one.
- A chat with no agent (Intel stores a random id) or a deleted agent's is
  listed under the Orchestrator, or nothing would show it.
- History replaces upstream's All chats page: `ChatWindowState.showHistory`
  takes `ChatHistoryScope` (`tabAgent`, `agent`, `everyone`) and a search. The x
  in History's header goes back to the tab's agent. Batch actions stay in
  History, so the sidebar has no selection mode.
- Clicking a closed agent opens it on its new chat, as upstream; Intel reuses
  an untouched tab (`showNewChat(with:)`) so the strip does not fill up.
- Projects keep Intel's own page (folder button). Settings > Projects was added
  beside it on 2026-12-31 ([`PROJECTS_SETTINGS_INTEL.md`](PROJECTS_SETTINGS_INTEL.md)).
  Deleting an agent stays in Settings.
- An agent's group moves as one when reordered (upstream moves only the row).

## Column layout (`ChatShellLayout`, stage 3)

- One pure type decides every column's width. Below 760 pt beside the rail the
  sidebar and the right rail float over the chat, one at a time; Esc or a click
  beside them closes them. From 760 they dock.
- Narrowing closes open panes and folds the Settings list; widening brings back
  what was docked. The remembered choices (`showSidebar`,
  `showProjectInspector`) are never rewritten by a small window.
- Thread, composer, notices and prompt cards share one column, 952 pt of text
  at most (Classic: 1100). Intel's inset is 16, not 20, because the message
  cells already draw 16; `FloatingInputCard` insets itself by the same constant.
- `ChatContentView` sits beside the rail, so it passes `railWidth: 0`, and
  `designMinimumContentSize` is upstream's 560 x 480 less the rail.

## Message column (stage 3)

- Copy, Edit, Delete and "..." sit in a row under the person's bubble, not
  beside it; the row's room is always kept, so hovering moves nothing.
- Turns are 8 pt apart (was 16) and headers have 8 pt above and below (was 12).
- Both bubbles take the theme's own bubble radius (`theme.radius.bubble`, 4 to
  24 pt); Classic drew 10 and 12 whatever the theme said. Colours are unchanged.
- `NativeCellHeightEstimator` holds these numbers once. The cell constraints,
  the live measurement and the estimate read them; changing one alone clips the
  buttons (`UserMessageRowLayoutTests`).

## Prompt cards and message map (stage 3)

- `PromptCard` has 1.x's layout: opaque surface, 24 pt sides, the question as
  the headline, a numbered question as a list. When the card is taller than the
  window, only its middle scrolls. Intel keeps the accent on the pill and as a
  soft tint at the top; the glow around the card is gone.
- Answers are full-width rows, not chips; Cmd-1 to Cmd-9 pick them and win over
  the tab shortcuts while the card is open (as upstream). "1 more question after
  this" counts waiting questions only.
- Not ported: upstream's "This question closes in ..." line (Intel questions have
  no expiry) and the workflow split placement.
- The message map is upstream's: quiet ticks in the side margin, and a panel that
  opens after a short hover. Its open state stays in `ChatView` and the ticks
  stay grouped for very long chats (both Intel fixes from before).
- Practice server: `ASK COLOUR` (one answer), `ASK MANY` (several), `ASK LONG` (a
  card taller than the window). `clarify` takes 6 options of 80 characters.
- Not seen on screen yet: the secret card and the map's open panel (computer use
  cannot hover).

## Message box (`FloatingInputCard`, stage 3)

- One card with everything in a single button row, as in 1.x: "+" on the left,
  then the model chip (quiet style, no outline), and on the right the context
  ring, microphone and Send. Stop takes Send's place while a reply runs, with the
  queue button beside it once there is something to queue.
- **"+" ("Add to chat") replaces the paperclip, "/" and folder buttons**: Add
  folder, Attach files, Slash commands, default folder, recent folders. Typing
  "/" still opens the commands.
- The row above the card shows only when something is on: active folder, sandbox,
  Approvals Off, auto-speak, clipboard, media model options.
- Kept from Classic: the tint and the accent border.
- Not seen on screen: the open "+" menu (computer use refuses native menus), the
  folder and Approvals rows, the microphone, a locked agent's chip.

## Chat header (stage 3)

- Buttons are flat as in 1.x (no glass circle on macOS 26 and later), with a soft
  fill on hover, side by side at 36 pt each.
- **Kept from Classic, dropped by 1.x: the tab strip and Pin.** Renée has not
  asked to remove either. 1.x's Help button is not ported: it shows replies from
  upstream's in-app support, which Intel does not have.
- Checked 2026-12-27: one and two tabs, inspector open, project page and back,
  Settings and back, sidebar hidden, small window, all with the traffic lights.

## Settings pages (stage 4)

The shared kit was restyled in place, so all pages changed together. New or
ported pages use the helpers in `Views/Settings/Shared/SettingsChromeIntel.swift`:

- `.settingsPageColumn()` on the page's content (and on every tab): 24 pt
  insets, at most 952 pt wide, centred. Insights alone fills the width
  (`.settingsPageFillsWidth()`).
- `SettingsTitledCard`: the title sits above the card, buttons on its right.
  Never put the title inside the card.
- `.settingsCardSurface(theme)`, `.settingsControlSurface(theme)` and
  `SettingsButtonStyle(isPrimary:isDestructive:isCompact:)` instead of
  hand-made backgrounds. Titles are sentence case, not uppercase.
- **A Settings page must not size the window.** The main window takes its
  minimum from SwiftUI, and AppKit measures at zero width, where wrapping text
  with a vertical `fixedSize` is one letter per line. The window grew to 1,123
  and then 2,759 points on a 923-point screen (2026-12-27).
  `withoutWindowSizeDemands()` on `SettingsMainDestination` stops it. If a
  window looks oddly tall, compare `app_list_windows` bounds with the screen.
- Example text in fields is drawn with `Text(verbatim: LCached(...))`:
  `LocalizedStringKey` turned example addresses into red links.
- Full screen draws its own header (`ChatFullScreenHeaderView`). Without tabs
  (Settings, project pages) nothing filled the row and the sidebar button moved
  to the middle; a spacer holds it now. Check full screen on those pages too.
- An SF Symbol name that no macOS has draws nothing, without an error (watcher
  editor). `IntelVenturaControlGuardTests` now rejects such names in
  `Image(systemName:)` lines, besides ones newer than Ventura.
- Settings search covers Server's port, Expose to Network, allowed origins and
  proxy; a new setting needs an entry in `SettingsSearchIndex` and an anchor.
- `theme.secondaryBackground` as a card fill looks grey in the light theme; use
  `settingsCardSurface`.
- A list that can match everything (search results) must be a flat `LazyVStack`:
  a lazy stack does not make rows inside a nested `VStack` lazy.

## Theme changes in an open chat

Native chat views redraw their text only when `theme.renderFingerprint` changes
(`ThemeRoleBridge.swift`, upstream's 1.x idea). They used to compare fonts and
sizes, so applying a light theme left the open chat in white text on white
(found 2026-12-27; also in 1.0.64 and earlier). A new colour or size that chat
rows draw with must be added to the fingerprint. Test: `ThemeSwitchRepaintTests`.

## 1.x themes (stage 5)

Eight extra built-ins in `Models/Theme/ModernThemePresets.swift`, listed after
Classic's eight: Osaurus 1.x Light and Dark, Graphite Light and Dark, Nord 1.x
Light and Dark, Paper 1.x (light) and Terminal 1.x (dark). The user's theme is
never switched to one of them.

- The colours are exactly what upstream's generator gives. Never edit them by
  hand: run `scripts/upstream/theme_presets/generate.sh [ref]`. On 2026-12-27 it
  reproduced the file byte for byte. Its line ranges fit `a7a95ebcb`.
- Differences: 1.x changes one theme between light and dark with the system;
  here each is its own theme. They are opaque, without 1.x's frosted side panels
  (see the GPU note in "Watch for").
- `ThemeColors.actionColor` and `actionTextColor` are new and optional: 1.x fills
  buttons with a colour that is not the link colour. Missing means the accent, so
  old and shared themes look as before. The theme editor has no row for them; a
  copied 1.x theme keeps them until its accent is changed.
- **Never write `.white` on a coloured fill.** Graphite Dark's accent is nearly
  white. Use `theme.action.primary.default` for a main button and
  `theme.ink(on: fill)` elsewhere (white from 3:1 contrast, else dark or light).
- **Never pass a theme's font name to `Font.custom` or `NSFont(name:)`.** "SF
  Mono" and "SF Pro" are not installed fonts, and a silent fallback follows:
  Classic's own Terminal theme was never drawn in a typewriter font until
  2026-12-27. Use `theme.font(size:weight:)` or
  `ThemeFontNameClassifier.nsFont(family:...)`. Views with `.font(.system(...))`
  still ignore the theme's font, as before.

## Tour and guide (stage 6)

- The tour has four stops; the new one points at the gear. It has a new
  once-only key (`mainWindowTourCompleted`), so people who took Classic's tour
  see it once more. It leaves Settings and project pages before it starts.
- `Resources/Guide` is what the assistant quotes to users. Texts about the
  paperclip and folder buttons, the Agents | Projects switch and a separate
  Settings window were corrected; check it whenever a control moves.

## Watch for

- **A new chat in the dev copy starts on the default model, which is the real
  DeepSeek relay in the seed.** Read the model chip in its own step before every
  send; on 2026-12-27 a batched send reached the real provider once.

- **Every stage, check the traffic lights and the toolbar items beside them**
  (Renée, 2026-12-27: they break often). Look at position and press each one in:
  chat, project page, Settings, sidebar hidden, right rail open, small window,
  full screen and back, and after switching between those. On 2026-12-27 going
  from a project page to a chat left Pin cut off and "+" overlapped; the
  trailing item now reserves its full width. The same day Settings turned the
  round toolbar buttons light grey for good: its control bridge forced the
  window into light mode. Only the chat's theme sets the main window's
  appearance now (`IntelChatWindowBackingColor`), also on a live theme change.
  Pressing red crashed the app on macOS 26 and later (not on Rosy, which uses
  the drawn strip): our action called `performClose`, which clicks the red
  button again, without end. `closeWindowWithAllTabs` now closes directly.
- Leaving full screen into a narrow window squeezed the tab to its icon until the
  next layout (2026-12-27): `WindowEdgeReader` read the window's new width with
  its own old position. It now measures after the layout pass and again on
  `didExitFullScreen`, and a closed rail never insets the tabs. To repeat: Move &
  Resize Left, Return to Previous Size, at once Enter Full Screen, then exit.
- **Full screen on macOS 13 to 15** (Rosy build 112, 2026-12-31): there was no way in. Our drawn green button only zoomed, and
  macOS didn't add "Enter Full Screen" to the View menu. The green button now goes full screen (Option zooms) and
  View has "Toggle Full Screen" (Control-Command-F) on those versions. macOS 26 and later keep the system's own.
  In full screen macOS moves the titlebar, with our buttons in it, into a window of its own and lowers it: the drawn buttons
  follow the hidden native close button's frame and act on `owner`, never on `window` (fixed after 113).
  To see the older buttons on the M4: `OSAURUS_DRAWN_TRAFFIC_LIGHTS=1` before `scripts/test/run_dev_app.sh` (debug builds).
  With it, macOS 27 puts the sidebar button under our yellow button in a normal window. That is this switch, not a bug.
  Full screen checked this way by Renée on 2027-01-01: buttons inside the bar, exit arrows on green, yellow grey.
- Computer use in the dev copy: if clicks report "raw input on AXGroup" and the
  model picker closes on any click without choosing, restart the copy. Seen once
  on 2026-12-27, in a run where the invisible toast panel existed from launch;
  cause not found, and not seen after the restart.
- A crash of the dev copy can look like a clean quit: `run_dev_app.sh` prints
  "app exited (0)" either way (`open -W` hides the signal) and a stack overflow
  left no crash report. A real quit writes "terminating" in
  `/tmp/osaurus-intel-run.*.log`; `log show` names the signal.
- Keep the display awake (`caffeinate -i -u -d`) for a full test run: with it
  asleep, two `SettingsLandingHostedTests` failed on 2026-12-27 and passed on
  the rerun.
- macOS 14/15 calls in upstream views: two-parameter `onChange` (about 400; use
  `onChangeWithPrevious`), `onKeyPress` (41), `focusEffectDisabled` (23),
  `symbolEffect` (9), `pointerStyle` (3). `IntelVenturaControlGuardTests`
  rejects segmented and bordered system controls.
- Rosy is a Core m3: upstream made the chat window opaque because an idle
  see-through window cost about half the GPU (#3622). Measure on Rosy before
  adding blur, and keep the thread's explicit height (see `ChatContentView`).
- Check every stage in the dev app on the M4 first (`TEST_STORAGE_SAFETY.md`),
  in a light and a dark theme.
