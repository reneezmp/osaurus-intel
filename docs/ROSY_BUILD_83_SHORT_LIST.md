# Rosy build 83 short list (cut 2026-12-03; superseded by build 84 before testing: test 84 and use this list as part of it)

Archive: `Osaurus-Intel-RC-1.0.62-83-2026-12-03.zip` (Desktop of the build Mac), SHA-256 `9e41bbef5270b2e6b3b6ea66b30801f3c3cf0a4015dded3370ee1d4e58ae1129`, from `bab768e6f`. All build checks passed (x86_64, minos 13.0, Sparkle key match, codesign before/after unzip, CLI 1.0.62 (83)).

Build 82 was skipped (never cut). Build 83 contains everything in builds 79, 80 and 81, so test 83 only.

Order: `ROSY_BUILD_79_SHORT_LIST.md`, `ROSY_BUILD_80_SHORT_LIST.md`, `ROSY_BUILD_81_SHORT_LIST.md` (rounds A–AB, incl. Keys slice 1 and chat import Round I: export one throwaway 1.x plaintext backup chat first), then this list. Keys rounds A–F here: do them in a throwaway Test Space first. Back up first: `cp -Rp ~/.osaurus ~/osaurus-backup-before-83`. Use a throwaway Test Space or profile first for the Keys rounds, then the real one.

## Keys slice 2

- **A.** Settings > Keys, Show on a set row: asks for the login password (Rosy has no Touch ID), shows the value, hides after about 10 s. Cancel the prompt: "could not confirm" line, no value.
- **B.** Copy: value on the clipboard; after 60 s it is gone, unless you copied something else meanwhile (then that stays). Replace and Remove ask for the password first.
- **C.** First launch: note every Keychain prompt ("wants to use your confidential information stored in ...") for `ai.osaurus.mcp.intel`, `ai.osaurus.tools`, `ai.osaurus.agent-secrets`; screenshot, choose Always Allow. No prompt for `ai.osaurus.credentials.intel`. Second launch: no prompts.
- **D.** MCP servers with a token / header / env secret still connect; plugins with secrets still show them configured; agent secrets still listed and used. Edit one on its owner page, the Keys page shows the new value; remove one, still removed after relaunch.
- **E.** Turn "Keep MCP, plugin and agent keys in one store" off: everything still works from the old items (an edit made while on is not seen, by design); turn it on again: back.
- **F.** Test Space: add a key there, delete the Space; in Keychain Access `ai.osaurus.credentials.intel.space.<id>` is gone and Default's items are untouched.

## 1.x Batch F: agent controls

- **G.** Settings > Conversation > Advanced, Context Window Cap 8192; a chat on a bigger model: the context popover names "Your context limit" and the total follows 8192. Clear it: back to the model maximum.
- **H.** Ask the Orchestrator to give one custom agent `context_length_cap: 4096` (plan review shows it): its chats say "Agent context limit", other agents unchanged; the tighter cap wins; saving the agent in the editor keeps it.
- **I.** Agents > custom agent with a model > Lock Model on. New chat: fixed lock chip, `/model` shows "Model Locked", saved model unchanged. An older chat of that agent on another model now runs on the locked one. Off: picker back.
- **J.** Lock Model on a model whose provider you disconnect: warning chip, notice with "Open Agent Settings", Send shows an error toast and nothing is sent. Reconnect: notice gone.
- **K.** `POST /agents/<locked id>/run` with `"model":"other"` is refused; without `model` it runs.
- **L.** Template or bundle with main model `strictness: always`: review shows `model_locked: true`, installed agent is locked. Duplicate a locked agent: copy is locked.
- **M.** Chat A: Thinking off. New chat B on the same model and an older chat: Thinking at its default. Relaunch, reopen A: still off. Changing effort in A leaves the agent's settings page unchanged.

## 1.x Batch G: working folder, Stop, small crash fixes

- **N.** Folder agent, `file_search` for `foo|bar` where only `foo` exists: result starts "No literal match ... showing regular-expression matches" and lists the `foo` lines. `C++` or `$100` still match literally.
- **O.** Edit the same file three times in one run: the verification reminder appears once for that file.
- **P.** Stop during a long `shell_run` or `spawn_agent`: the tool card shows the tool's own stopped result (no "CancellationError", no retry).
- **Q.** Working folder on a slow or unplugged external volume, send: after 30 s the message goes without it and a "Working folder is still loading" toast appears; later messages use the folder once loaded.
- **R.** Image attached plus a long tool run: the image stays in context, no slowdown per step; edit/resend sends the new text.
- **S.** File edit in a folder with a few thousand files: `file_undo` and the File Changes panel restore the right bytes.
- **T.** Dictation with a multi-channel USB mic or aggregate device: no crash, level meter moves.
- **U.** Type in the composer, send, press Cmd+Z: no crash. Same in the Skill editor.
- **V.** Default agent, ask for something needing Mail/Calendar with Apple Apps off for it: the run continues and it delegates to a custom agent with the app on, or says which step needs it (before: the run stopped).
