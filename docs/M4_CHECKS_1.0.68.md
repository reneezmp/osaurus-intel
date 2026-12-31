# Checks in the app on the M4 for 1.0.68

What behaves the same on both Macs is checked here, in the test copy of the app with its own data
(`scripts/test/run_dev_app.sh`), before the Rosy build. Rosy's own list: `ROSY_BUILD_112_SHORT_LIST.md`.
Earlier results are in `AUTOMATIONS_INTEL.md`, `CHAT_LOOK_PORT_3962.md`, `SERVER_SETTINGS_PORT_3846.md` and
`THEME_DESIGNER_PORT_3843.md`.

## Automations while Osaurus is closed
- [x] A schedule due while closed: ran once after the restart, not twice (2026-12-31, `AUTOMATIONS_INTEL.md`).
- A feed across a restart needs the real Keychain: on Rosy's list.
- [x] A folder: quit, add a file, open: nothing runs. Add another: it runs once, and names only the new file (2026-12-31).

## Server: unsaved changes
- [x] Change the port, then: another Settings page, Chat, the red button and quit all ask. Settings search doesn't ask and
      keeps the edit. Go Back returns to it, Discard drops it, Save moves the server to the new port (2026-12-31). The red button
      first closed without asking: the question sat in the class only Apple Silicon builds use, and is now in Intel's.
- [x] Command-W asks too. Quit, then Discard or Save: the app really quits (2026-12-31). It first stayed open: quitting from
      inside a main-queue job deadlocks, see `SERVER_SETTINGS_PORT_3846.md`.

## Chat steps
- [x] A tool, a changed file and a group open and close without moving the header; the changed file was caught mid-glide
      both ways; closing and reopening a group at once is clean (2026-12-31).

## Action Bar starters
- [x] The sparkles button opens an Osaurus chat with the request typed and not sent. Sending it shows an approval card;
      approving adds the starters. An agent without its own starters loses the default four, and the card says so (2026-12-31).
- [x] Up brings back the last sent message only from an empty field.
- [x] A new agent starts with a mascot (2026-12-31).

## Projects in Settings
- [x] Create, write instructions, Open in Chat (they show there), delete; traffic lights clear (2026-12-31).
- [x] Narrow window (806 points, the smallest), empty list, dialog and a project with a long name.

## Every Settings page at the smallest width, in German
- [x] The rail and sidebar stay in place, page titles are readable, buttons keep one line (2026-12-31). Found and fixed: Agents and
      Knowledge pushed the sidebar over the rail (two fixed 300-point columns), Voice's tabs pushed its title out of view, and
      buttons on Permissions and Runtimes broke mid-word. Rules in `INTEL_NARROW_WINDOW.md`.

## Japanese (beta)
- [x] App started in Japanese: chat, Settings, an approval card and the menu bar show Japanese, nothing is cut off, and
      Settings, General shows the beta note (2026-12-31). The menu bar too.
