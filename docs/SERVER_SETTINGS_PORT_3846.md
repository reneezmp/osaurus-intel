# Server settings redesign (#3846, `c3cfa865d`) on Intel: scoping

Scoped 2026-12-31 by reading code; nothing built. Paths are under
`Packages/OsaurusCore/`. Line numbers are for `chat-look-b` at `8b861f66e`.

## Verdict

Port the **layout and the plain-language overview**. Upstream splits about 20
sections into drill-in pages; Intel has four (`ServerSettingsSection.swift`:
Connection, Global Proxy, Authentication, Request Limits), and no drill-in
component. Use our header tabs.

## What the owner would see

Today: tabs Overview, Models, Settings, API Reference
(`Views/Settings/ServerView.swift:14`). Settings has a 220 pt side list
(`ServerSettingsTabContent.swift:303`). Overview stacks Status, Access Keys,
Command Line Tool, Codex CLI, Relays.

| Change | Verdict |
|---|---|
| Tabs Overview, Network & Access, Connect Apps, Models, API Reference | **Worth it** |
| Network & Access sub-tabs: Connection, Access Keys, Request Limits, Proxy; no side list | **Worth it**. Our Authentication card is only a pointer to keys (`AuthenticationSection.swift`), so drop it |
| Unsaved dot on a sub-tab | Worth it, small |
| Overview "Who Can Connect" sentence and address list | **Worth it**. Must also mention relays: with one on, "Only this Mac" is false |
| Command Line and Codex CLI move to Connect Apps | Worth it |
| CLI card shows Installed / Reinstall | Small. Upstream counts any `/usr/local/bin/osaurus`; check the link's target (another Osaurus install could own it) |
| "Expose to Network" toggle becomes "Who Can Connect" picker | Optional; owner's call. Same stored value |
| API Reference category tabs with match counts | Optional |
| Short-value inline fields | Little worth without the design library |
| Server On/Off wording, Turn Server Off, menu bar item, uptime, requests now | **Skip**: Intel's `ServerController` stub always reports running, `startServer` does nothing (`IntelDataConformers.swift:4363-4406`) |

Also skip: Generation, Performance, Memory & Power pages, Memory Safety and
Cache redesigns (local engine); Sync text; workflows; Router spend moving from
Credits.

## Files

Edit: `ServerView.swift`, `ServerSettingsTabContent.swift` (Intel branch from
l.270), `ServerSettings/ServerSettingsSection.swift` (add `accessKeys`),
`ConnectionSection.swift` (Intel branch l.111), `GlobalProxySection.swift`,
`AdvancedHTTPSection.swift`, `AuthenticationSection.swift`,
`CommandLineToolSection.swift`, `AnimatedTabSelector.swift` (`marked`),
`SettingsSearchIndex.swift`, `Localizable.xcstrings`. Stop using
`ServerSettingsSidebarNav` on Intel.

Missing upstream: `SettingsPageHeader`, drill-in rows, `ServerSubPage`,
`LibraryRow`, `SettingsStatStrip`, `SettingsValueRow`, `SettingsCallout`,
`LocalRouterSpendSection`, `CLIAccessSection`. Replace with
`ManagerHeaderWithTabs`/`HeaderTabsRow`, `SettingsTitledCard`, `SettingsRow`;
our `CLIAccessRow` already sits in the CLI card.

## Must not change (and what in the commit would)

- **Reset to Defaults** becomes per page. Ours replaces the whole configuration,
  including fields no screen shows (l.388). Recommend per page (narrower, safer);
  it is a behaviour change.
- `HTTPHandler` changes an API error text. Ours has a different one pointing to
  "Server → Overview" (l.1538): changing it changes a response body.
- `CodexCLIConfiguration` changes the comment written into the generated
  profile file.
- `serve` help and `CLIAccessPrompt` wording: text only.
- Port, exposure default (off), CORS, local-key switch (applies at once), proxy,
  body caps, key storage and relays: keep as they are. Keep search `subTab` raw
  values `connection`, `globalProxy`. Keychain is read only on Refresh.

## Stages

1. **Structure.** Tabs, `accessKeys` section, move Access Keys, CLI and Codex,
   remove side list, page-scoped Reset, search routing and breadcrumbs.
2. **Overview.** Status card, Who Can Connect (with relay case), addresses.
   Pure copy helpers in their own file, so it can run parallel to 1 up to the
   final wiring in `ServerView`.
3. **Path text.** Guides (`guide-server-api`, `guide-settings`), in-app "Server →
   Overview" strings (also `PendingImportProcessor.swift:889`), `FEATURES.md`.
   Parallel once tab names are fixed.
4. Optional: unsaved dots, API category tabs.

Size: stage 1 medium, others small; roughly 500-700 lines.

## Tests

Existing: `SettingsSearchIndexTests` (l.176-195 reads `ConnectionSection` and
`focusSettingsTabIfRequested`; update), `RuntimePolicySourceTests` (l.214-217
reads `ServerView.swift` for the Keychain rule; follow the code if moved),
`ServerConfigurationStoreTests`, `IntelHTTPAdminTests`, `CLIAccessStoreTests`,
`IntelVentura*`.

Add (from upstream's `ServerSettingsPagesTests`, Intel cases): every section has
a tab; every search result opens it; Reset touches only its page; dots;
overview copy for off-network, exposed, relay; addresses.

## Ventura and window risks

- `onChangeWithPrevious` or one-argument `onChange`; no `.segmented`/`.bordered`
  (upstream's picker row needs `ThemedSegmentedPicker`).
- Five tabs plus a search field may not fit a narrow window; test 560 pt and
  docked sidebar widths. Unverified.
- Header height changes: check the window buttons and toolbar items in small,
  full-screen and sidebar-hidden states. Keep `settingsPageColumn()`; a page must
  not size the window.
- ⌘S must still save from every sub-tab; hide the Save bar on Access Keys only
  when nothing is unsaved.

## Decisions (lead, 2026-12-31; Renée can change them)

- Reset to Defaults: only the page shown, as upstream.
- "Expose to Network" stays a switch, off by default. No "Who Can Connect" picker; the overview says it in words.
- API error text and the comment in generated Codex profiles name the new pages.
- Stage 4: unsaved dots yes; API category tabs no.

## Status (2026-12-31): stages 1-3 and the unsaved dots built

- **Tabs:** Overview, Network & Access, Connect Apps, Models, API Reference.
  Network & Access has sub-tabs Connection, Access Keys, Request Limits and
  Proxy; the side list and the Authentication pointer card are gone. The pure
  rules (search routing, save/reset/dots, overview wording, command-line link
  check) are in `Views/Settings/ServerSettings/ServerPages.swift`.
- **Draft:** `ServerView` owns it, so tab switches keep edits (since the same day the
  draft is shared and leaving asks, see below). Save writes only the six settings
  the page shows. A setting changed elsewhere while editing is followed unless
  the same setting was edited here.
- **Reset** ("Reset Network & Access") puts back only those six. It is enabled
  only with unsaved edits, as before. The local-key switch applies at once and
  is not reset.
- **Overview:** addresses, and Who Can Connect from the saved exposure switch
  and the number of agents with the relay on (also when the relay is not
  connected: it states what is configured). Relays stay on the Overview.
- **Connect Apps:** the CLI card says "Installed at …" / Reinstall only when
  the first `osaurus` link points at this app.
- API error text: `HTTPHandler`'s "enable it in Server → Overview" is left as
  is. Overview still exists, but Intel has no switch for peer inference
  sharing, there or anywhere.
- Left out: "Who Can Connect" picker, API category tabs, everything marked
  Skip above. A half-typed, invalid port or proxy URL is not kept across a
  sub-tab switch (it could not be saved).
- Tests: `ServerSettingsPagesTests` (new); `SettingsSearchIndexTests` updated
  for `openRequestedPage()`. With the other suites listed above: 110 tests,
  passed. Not checked by eye.

Checked in the running app 2026-12-31 (M4): all tabs, dots, edits kept across tab
switches, saving a port (server rebinds to 127.0.0.1), search landing, widths
1470, 740 and 580 pt, window buttons clear. Not checked by eye: exposure on,
a relay on, light theme.

## Unsaved changes warning (2026-12-31, Intel's own)

Upstream drops unsaved Server edits when the page goes away. Here even a word in
the Settings search did that, because results replace the page. Now:

- `ServerSettingsDraft.shared` holds the edits outside the view, so nothing on
  screen can drop them. It still follows settings changed elsewhere, one by one.
- Another Settings page, back to chat, closing the Settings tab or window, and
  quitting ask first: Go Back, Discard, Save. One place builds the question
  (`askBeforeLeaving`); the callers are `ManagementView.handleTabChange`,
  `ChatWindowState.showMainSurface`, `ChatWindowManager.windowShouldClose` and
  `AppDelegate.applicationShouldTerminate`.
- Tests: `ServerSettingsDraftTests`.

## Quitting after the question (2026-12-31)

Discard and Save run inside a main-queue job. Calling `NSApp.terminate` there hangs: `.terminateLater` waits in a nested
run loop, the main queue can't start another job, and the `Task` that answers never runs. The window keeps working but the
app never quits. Always quit from a run-loop callout: `AppDelegate.terminateFromRunLoop()` (upstream does the same in
`OnboardingService.performFactoryReset`). Unit tests don't catch this; check it in the app.
