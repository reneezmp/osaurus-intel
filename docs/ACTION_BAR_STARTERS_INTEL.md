# Action Bar starters from chat (Intel)

Port of upstream `b0846c021` (#3825), 2026-12-31.

## Behaviour

- `agents[].quick_actions` (`label`, `prompt`, `icon`) is part of the
  declarative document. Exports include an agent's own starters; an agent on
  the defaults exports no key.
- **From a chat** (`osaurus_config` apply, also when approved on the paired
  phone): add only. At most 4 per apply and 8 per agent, duplicates (same label
  and prompt) skipped, nothing removed, replaced or reordered, a hidden bar
  stays hidden. `[]` removes nothing and the note says where starters are
  removed: the agent's page → General → Action Bar.
- **CLI, admin API and agent-template installs**: the list is set exactly;
  `[]` goes back to the defaults.
- **Bundle imports** ignore the document's list; starters are merged by source
  as before. The import preview plans with the same rule.
- Every chat change still goes through the plan approval card, which is built by
  the same function apply uses (`ConfigQuickActions.resolve`).
- **Suggest Prompts** (agent page → General → Action Bar, and the sparkles
  button under the starters in an empty chat) opens an Osaurus chat with the
  request typed in. It is never sent automatically: sending costs model credit.
  The button is off when the agent already has 8 starters, and is not shown for
  built-in agents, remote chats or a hidden bar.
- Up in the message field recalls sent messages only from an empty field or an
  unedited recall, and not while attachments are waiting.
- The New Agent sheet starts with a random mascot. Choosing "Initial" or another
  mascot counts as an edit; the seeded one does not.

## Differences from upstream

| Upstream | Intel |
|---|---|
| Chat icons checked against `SymbolCatalog` (all draw on macOS 15) | Intel has no catalog: an icon is kept if AppKit can draw it on this Mac, else `sparkles`. An icon added on a newer macOS can be blank on Ventura if the config is moved there. |
| History reverts set the list exactly | Intel has no config History. |
| Random mascot on New Agent *drafts* | Intel has no drafts; the New Agent sheet is seeded instead. |
| Arrow-key navigation along the pills (`navigatorKeyboard*`, macOS 14 `onKeyPress`) | Not ported. The buttons are ordinary buttons: reachable with Tab when macOS Keyboard Navigation is on. |
| `SettingsSearchIndex` `declarativeSection` | Field does not exist on Intel. Search opens General of the open (or first) custom agent. |
| Sparkles pill at the end of a wrapping row | Intel's starters are a two-column grid; the pill sits centred under it. |
| `showConversation()` / `newTab` for the draft | `ChatWindowState.openDraft`: reuses the Osaurus agent's untouched chat if its field is empty, else a new tab, so no typed text is lost. |
| OsaurusEvals cases | Skipped (no evals package on Intel). |

## Check by eye

1. Custom agent, empty chat: sparkles pill centred under the starters; also at
   the narrowest window width, and in a light and a dark theme.
2. Click it: a chat with Osaurus, request typed, nothing sent.
3. Send it: the approval card lists `quick_actions: add 4 (…)`. Approve, go
   back to the agent: starters are there, the old ones too.
4. Agent page → General → Action Bar: "Add", "Suggest Prompts", "Reset to
   Defaults" fit on one line (try German).
5. Type text, press Up: the caret moves, the text stays. Empty field, Up: last
   sent message.
6. Settings search "Suggest Prompts" opens the agent's General tab and scrolls
   to it.
7. Agents → New Agent: a mascot is already chosen; Cancel closes without a
   warning.
