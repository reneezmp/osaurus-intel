# Rosy build 82 short list (not cut yet)

Adds to `ROSY_BUILD_81_SHORT_LIST.md` (and 79/80). Back up first: `cp -Rp ~/.osaurus ~/osaurus-backup-before-82`. Use a throwaway Test Space or profile first for the Keys rounds, then the real one.

## Keys slice 2

- **A.** Settings > Keys, Show on a set row: asks for the login password (Rosy has no Touch ID), shows the value, hides after about 10 s. Cancel the prompt: "could not confirm" line, no value.
- **B.** Copy: value on the clipboard; after 60 s it is gone, unless you copied something else meanwhile (then that stays). Replace and Remove ask for the password first.
- **C.** First launch: note every Keychain prompt ("wants to use your confidential information stored in ...") for `ai.osaurus.mcp.intel`, `ai.osaurus.tools`, `ai.osaurus.agent-secrets`; screenshot, choose Always Allow. No prompt for `ai.osaurus.credentials.intel`. Second launch: no prompts.
- **D.** MCP servers with a token / header / env secret still connect; plugins with secrets still show them configured; agent secrets still listed and used. Edit one on its owner page, the Keys page shows the new value; remove one, still removed after relaunch.
- **E.** Turn "Keep MCP, plugin and agent keys in one store" off: everything still works from the old items (an edit made while on is not seen, by design); turn it on again: back.
- **F.** Test Space: add a key there, delete the Space; in Keychain Access `ai.osaurus.credentials.intel.space.<id>` is gone and Default's items are untouched.
