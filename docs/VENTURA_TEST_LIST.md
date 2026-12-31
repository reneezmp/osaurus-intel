# Ventura test list

Waiting for a Mac running macOS 13. Rosy moved to Sonoma on 2026-12-16, so **no
1.0.64 build has been opened on Ventura**. Renée decided on 2026-12-25 to release
1.0.64 after the Sonoma checks, with a note in the release text, and to run this
list later. Until it passes, keep that note in each release and don't write that a
feature "works on Ventura" because it works on Rosy.

One way to run it: start Rosy from an external drive with Ventura (supported by
Apple on MacBook10,1). Use a fresh account or a copy of the data, never the only
copy of `~/.osaurus`. See `VENTURA_UI_GUIDELINES.md` for the known layout traps.

## First: does it work at all
1. Install and open the app. No crash; About shows the right version; the data is there.
2. Update from 1.0.63 through the app's own updater.
3. Send a message with a cloud model. Text streams; Stop works; the reply survives a restart.
4. Open every Settings page once. No overlapping, cut off or empty rows, in light and dark mode.
5. Allow and Deny a `file_write` card.

## Then: what depends on the macOS version
- **Pop-ups and lists (DJ).** The folder pop-up names the folder; "Always Allow for <agent>" names the agent; a deleted pinned fact leaves the list; the model picker card resizes; tabs stay over the chat column in a narrow window with a side panel open. Ventura has only the one-argument `onChange` these fixes work around.
- **Cards (DI).** File card and chart appear and survive a restart.
- **O, AJ.** The Reset to Defaults alert and the "Folders can't be attached" toast fit their text.
- **AE.** The "Save File History" switch is readable, also in an inactive window.
- **BF.** Permissions, Accessibility, Grant opens the right System Settings page.
- **BO.** Agent page: rows on the Advanced tab don't collapse.
- **CO, CU.** Settings search scrolls to "Delete Agent" and it glows; Open Settings opens the right agent.
- **CP.** The first character typed in Settings search and in Temperature is visible.
- **BR, CK.** Lessons window and its rings, light and dark.
- **BQ.** Wrapped story (in season only), or launch with `OSAURUS_WRAPPED_FORCE_SEASON=1`.
- **DA, DB, DE.** A message typed during a run is queued; the notification offers Allow; the "Notifications are off" note opens the right page.
- **AX, AY, BG, BM.** Image gallery, model picker speed and its info cards.
- **U, V, W.** Mail and AppleScript tools (Renée's own mail, so only with her).

## When a build with the interface revamp exists
Run `ROSY_INTERFACE_REVAMP_TEST_LIST.md` on Ventura too. Most likely to differ: the
window buttons in every state, the "+" menu, the floating sidebar in a narrow
window, full screen, and switching themes with a chat open.

Automations (1.0.68): sections 1, 2 and 5 of `ROSY_AUTOMATIONS_TEST_LIST.md`.

Full wording of each item above: `ROSY_BUILD_88_SHORT_LIST.md`.
