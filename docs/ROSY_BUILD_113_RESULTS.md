# Rosy results: build 113 (1.0.68), 2027-01-01

Tested on Rosy against `ROSY_BUILD_113_SHORT_LIST.md`. Installed over 112; data intact.

- **Full screen: PASS.** The green button and View › Toggle Full Screen go in and out, from chat and Settings. At the top edge
  the menu bar and the coloured window buttons slide in over the sidebar's top left, and green leaves. Afterwards the
  buttons are clear, sidebar shown and hidden, light and dark.
  **Corrected by Renée's own screenshot:** the sliding buttons were wrong. They hung over the bar's lower edge, and green
  showed + instead of the exit symbol. The written result said PASS, so from now on visual checks come with a screenshot.
- **Option and green: not certain.** It went full screen twice, clicked through a test tool that may not hold the key.
  After 113 the button also reads the key from the click itself. Try it by hand.
- **Narrowest window (about 600 points): FAIL with the sidebar unfolded.** General, Conversation, Themes, Permissions and Keys
  were cut off at the right; folding the sidebar fixed it. Changed after 113, see `INTEL_NARROW_WINDOW.md`.
- **Project editor: PASS.** All its buttons are on screen.
- **Icon: PASS.** Green in the Dock, Finder (Renée looked) and About.
- **Thinking step with Reduce Motion: not run.** No cheap model that shows its thinking is set up.
