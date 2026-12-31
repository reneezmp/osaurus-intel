# Checks in the app on the M4 for 1.0.68

What behaves the same on both Macs is checked here, in the test copy of the app with its own data
(`scripts/test/run_dev_app.sh`), before the Rosy build. Rosy's own list: `ROSY_BUILD_112_SHORT_LIST.md`.
Earlier results are in `AUTOMATIONS_INTEL.md`, `CHAT_LOOK_PORT_3962.md`, `SERVER_SETTINGS_PORT_3846.md` and
`THEME_DESIGNER_PORT_3843.md`.

## Automations while Osaurus is closed
- [x] A schedule due while closed: ran once after the restart, not twice (2026-12-31, `AUTOMATIONS_INTEL.md`).
- A feed across a restart needs the real Keychain: on Rosy's list.
- [ ] A folder: quit, add a file, open: nothing runs. Add another: it runs once.

## Server: unsaved changes
- [ ] Change the port, then: another Settings page, Settings search, Chat, Command-W, the red button, quit. Go Back
      returns to the edit, Discard drops it, Save keeps it.

## Chat steps
- [ ] Thinking, a tool, a changed file and a group glide open and closed; the header stays put; interrupting one is clean.

## Action Bar starters
- [ ] The sparkles button opens an Osaurus chat with the request typed and not sent. Sending it shows an approval card;
      approving adds the starters and keeps the old ones.
- [ ] Up brings back the last sent message only from an empty field.
- [ ] A new agent starts with a mascot.

## Projects in Settings
- [ ] List, create, edit, archive, delete; the project's page in chat shows the change. Narrow window and traffic lights.

## Japanese (beta)
- [ ] App started in Japanese: chat, Settings, an approval card and the menu bar show Japanese, nothing is cut off, and
      Settings, General shows the beta note. In English the note is absent.
