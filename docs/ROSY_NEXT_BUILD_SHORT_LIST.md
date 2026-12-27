# Rosy short list for the next test build (after 1.0.64, build 102)

**Builds from the branch `interface-revamp` have their own list:** [`ROSY_INTERFACE_REVAMP_TEST_LIST.md`](ROSY_INTERFACE_REVAMP_TEST_LIST.md).

**Test build 1.0.65 (103), cut 2026-12-26 from `a906ab762`; not a release.** `Osaurus-Intel-RC-1.0.65-103-2026-12-26.zip`, 124,099,772 bytes, SHA-256 `97eb6a9da8d705ebe69ee326d96e4fde05f446a7fb85033335edb9dc78b47058`. Tested the same day, see the results below.

**Test build 1.0.65 (105), cut 2026-12-27 from `9e489fd90`; tested on Rosy the same day (results below); not a release.** `Osaurus-Intel-RC-1.0.65-105-2026-12-27.zip`, 124,141,821 bytes, SHA-256 `4a1370abb28ed7bc761342abfdf1333c797faf4eb34b9ff2bf43291e876aea0d`. Test I3 (in a scheduled run), AC4, AC5, AC6, AC8 and B4 (called M in the plan) below. The next build number must be above 106 (106 is the interface revamp).

**Test build 1.0.65 (104), cut 2026-12-26 from `ac89efd54`; all passed except sending with `mail_reply` (B3); not a release.** `Osaurus-Intel-RC-1.0.65-104-2026-12-26.zip`, 124,130,058 bytes, SHA-256 `61a0799adf05a058734c52a75d1afbc29c0b8328843702c7e926794d545e1677`. Retest L2, I2, A2, Q2, AC, B2, and B3 (`mail_reply` with the Mail tools on). What changed and why: [`UPSTREAM_AUDIT_1X_2026-12-26.md`](UPSTREAM_AUDIT_1X_2026-12-26.md). Ventura checks stay in [`VENTURA_TEST_LIST.md`](VENTURA_TEST_LIST.md).

**Who clicks what.** The Rosy session may click Osaurus's own Allow, Deny and "Don't ask again for this folder" in QA test folders (Renée, 2026-12-25). Left for Renée: real mail, credits and billing, macOS settings, passwords, and deleting anything of hers.

## Test first
- **A. Local server.** With "Require a key" off, `curl` to `/health`, `/models` and `/chat/completions` still works without a key, and so does the `osaurus` CLI. With it on, `/tasks`, `/projects`, `/artifacts` and `/images/jobs` answer 401 without a key and work with one. With `-H "Origin: https://example.com"`, `/tasks` and `POST /images/generations` are refused either way. Don't run a paid generation.
- **B. Mail reply (Renée).** Ask an agent to reply to a mail Renée sent to herself: first as a draft, then sent. The agent's text is there, the original is quoted below it, and the sender is right. Note whether it stays in the same thread; the reply is now a new message, so some mail apps may not group it.
- **C. Schedules and watchers.** Set a schedule two minutes ahead, quit, and reopen just before it is due: it runs. With Wi-Fi off when it is due and back within 20 seconds, it fails once and then runs in a second chat. A normal schedule still runs once.
- **D. Privacy Filter.** Filter on, "always approve" off, a new chat with a made-up email address: one review window only, not one each for the message, title and follow-ups.
- **E. DeepSeek, several tools at once.** Ask for three small lookups in one message. Each tool card shows its own input, and the reply finishes.

## Chat and Settings
- **F.** Plain web addresses in replies, lists and tables are clickable; ones in code are not. Mail, Calendar, Reminders and Contacts links open their apps.
- **G.** Delete a test chat with "Don't ask me again", relaunch, delete another: no question. Settings, Conversation, **Confirm Before Deleting Chats** brings it back.
- **H.** Settings, Memory: the default agent is listed once in both agent menus.
- **I.** Settings sidebar: Tasks shows the number of active tasks, highlighted while one waits on you.
- **J.** Attach a text file with an odd or missing extension: accepted. An app binary: refused, naming the file type. A very long text says "Truncated".
- **K.** Export a chat as Markdown and as Zip and import each: the review sheet lists it, and messages and pictures come back. Another `.md` file and a PDF are refused with a reason.
- **L.** Turn the sandbox on while a run uses a folder: the run finishes with its folder, then the folder chip clears.
- **M.** Help, **Report an Issue…** opens the Intel fork's issue forms (live since `intel-fork` became the default branch, 2026-12-26).

## Providers
- **N.** OpenRouter with a wrong key: the test and the provider row say so instead of looking connected. The right key works again.
- **O.** Claude through Anthropic: a tool with no arguments (list calendars) runs.
- **P.** Google MCP server, if one is set up: sign in once, still connected after more than an hour.
- **Q.** Browser Use follows the agent's temperature and Max Tokens (Insights shows the request).
- **R.** Local API: `response_format` `json_schema` returns matching JSON on a provider that supports it; the built-in DeepSeek answers 400 with a reason.

## Results, build 103 (Rosy session, 2026-12-26)

- **Passed:** install, A (without a key), C1, C2, D, E (3 of 3), G, H, I, J, K, R, and F's rendering.
- **Fixed after 103, in build 105:**
  - **L2.** Sandbox on, the agent asks for a folder and you pick one: the Sandbox chip turns off and the folder stays. In 103 both could stay on (`promptWorkingFolderFromTool` skipped upstream's sandbox step).
  - **I2.** Stop a task that waits on your answer: "Needs your input" goes away at once, and the question stays in the chat as text.
  - **A2.** The text under "Require an access key for local apps" says that model requests don't need a key.
  - **Q2.** Give an agent a custom Temperature and Max Tokens, press **Save generation defaults**, run Browser Use: the run's request in Insights has both. In 103 it had Max Tokens only.
  - **B2 (Renée).** With only Mac Automation on, ask the agent to send an open draft. Either the mail arrives, or the agent says it was not sent. In 103 it only listed Mail's outgoing messages and then said "sent". The lister was classified as an edit (`set a to address of to recipients of m` matched the "set ... of ... to" write pattern), so the helper took it for the requested change, went into read-only verification and blocked everything after it. Now local assignments and lists built in the script are reads, a task that asks to send is not verified or finished until a script that can send has run (else it fails with "Nothing was sent"), a read never ends an action, and the tool result says when nothing was changed (`changed_anything: false`). The same misreading probably used up the steps of the check after the draft; watch that too.
- **B on 103:** the draft reply passed (agent's text on top, original quoted, right sender, same thread). Sending failed as above. A with a key, F's links and M passed too.
- **L (original case) passed on the retest:** folder first, sandbox turned on mid-run, the run finishes and the folder chip clears at the end.
- **Q on the retest:** chat sent both values; Browser Use sent only Max Tokens. Cause: the engine's streaming path sends `explicitSampling` / `callerSampling` and ignores a bare `temperature` field, so any code that builds a request must call `adoptCallerSampling()`. The same gap was fixed for `/agents/{id}/run` (agents without saved generation settings), plugin inference, and one-shots answered through the stream (delegated agents, titles and summaries on Claude, Gemini, Router and Responses providers). A test that only reads the resolved setting does not catch this; check the request body.
- Overrides on the agent page apply only after **Save generation defaults**, and the "Overrides" count includes unsaved edits; the chat title always uses temperature 0.3.
- **N passed:** a wrong OpenRouter key says so and the provider is not added.
- **N with a valid key passed:** the provider is added and connected.
- **C3 (Wi-Fi off) passed:** a Once schedule failed with a clear offline message and nothing hung. Its history shows two runs in the same minute. That fits the #3822 retry, not a double fire: `AutomationRunner` tries once more after 20 s when the provider failed before any text or tool call, and the retry gets its own task and chat. Expect two rows and two chats after an offline run; History does not label the second one as a retry. Exact start seconds were not recorded.
- **B, first attempt:** `mac_query` was also blocked while looping over mailboxes; the classifier fix in B2 may cover that too. Retest.
- **Not run:** O (no Anthropic provider on Rosy), P (no Google MCP server set up).
- **B tested Mac Automation, not `mail_reply`:** QA Test had the Mail tools off, so #3831's rebuilt reply is still untested. Repeat B with the Mail tools on.
- **Approval gap closed after 103 (AC, Rosy session, a QA note or TextEdit document only):** with "Confirm each script", ask the agent to replace the text of an open QA document: a card appears before anything changes. Then ask for the document's name: no card. Inside `tell note 1`, `set body to "x"` looked like a local assignment and ran without a card (inherited from upstream); `move`, `close`, `play`, `print`, `copy ... to <property>`, `set sound volume to` and `run script` were missed too. The classifier now treats any `set` or `copy` target that is not clearly a local variable as a write. Cost: a harmless script with a variable named like a property (`name`, `title`) inside a `tell <object>` block shows a card, and in `mac_query` it is refused with a hint to rename it.

## Results, build 105 (Rosy session, 2026-12-27)

- **Passed:** install, I3 in a scheduled run, AC5 and AC8 (one Deny, no second card), AC4 (window gone 5 s later), and both real mails: `mail_reply` and `mail_compose` with `send: true` each arrived once with one copy in Sent.
- **AC6 partly tested:** the right document changed and the other kept its text, but TextEdit had the named document in front again before the card appeared, twice. The model's script used `front document` behind a check of its name, which stops on a mismatch. The case with the other document in front passed on the dev Mac only.
- **Build 104's `mail_reply` was late, not lost:** its reply shows as sent at 23:59. So Mail can keep a message in Drafts for a while and still send it, and "do not send it again" in the not-confirmed text matters. The 2 s pause and visible window were added for a stuck draft and may not be what helped.
- **Both mail tools returned "sent"**, worked out from the system log: `mail_reply` finished with a 180-character result and `mail_compose` with 152, while any not-confirmed result is at least 227. They finished 19 s and 17 s after the copy's time in Sent.
- **Next build (small, safe as it is):** that is close to `MailScripts.confirmSeconds` (20). A slower send would arrive and still be reported as not confirmed. Consider 40 s, with `confirmTimeout` raised to match.
- **Tool times include the wait for Allow**, both on the step row (1 min 5 s for the reply) and in the log's `[CloudChatEngine] tool '...' finished in` lines (65.2 s and 76.9 s). Keep the chat until a tool's raw result is written down.
- "Result unknown" after 45 s was not triggered (slowest script about 34 s).

## Results, build 104 (Rosy session, 2026-12-26)

- **Passed:** install, L2, I2 (Stop on the Tasks page), A2, Q2, AC 1 to 4, B2 (the mail arrived and "sent" was true), B3 as a draft (text on top, original quoted, right addresses and subject). **Failed:** B3 with `send: true`.
- **Fixed after 104, in build 105:**
  - **I3.** While a chat waits on a question, press Stop on its History row: the card and "Needs your input" go away on the first click. In 104 it did nothing, because `ChatSession.stop()` only ends a stream; both sidebars now go through `SessionActivityMonitor.stop`, which also takes the card down.
  - **AC5.** Deny a script card: the agent says it was declined, not "invalid script call".
  - **B4 (Renée, real mail to themself only).** Mail tools on, Mac Automation off: `mail_reply` with `send: true`, then `mail_compose` with `send: true`. Pass: the mail arrives once and the tool says sent, or it does not arrive and the tool says it is not confirmed. In 104 `mail_reply` returned `sent: true` while the reply sat in Drafts. Mail's `send` returns true when it takes the message, not when it goes out, so the tool now waits up to 20 s for a copy in Sent, then looks in Outbox and Drafts, and otherwise reports the outcome as unknown and not to be retried. Sends are also made visible with a 2 s pause before `send`, like B2's send that worked; that this cures the stuck draft is a guess, not reproduced. If a mail arrives but is reported as not confirmed, note its Sent copy's subject and time.
- **Not explained:** B2's inbox showed two "QA B2 104" mails 36 s apart, with one copy in Sent. Earlier attempts in that run had failed, so one of them may have sent it. Compare the script cards with the times if it happens again.
- **Not explained:** after an approved `close d saving no`, the agent said the TextEdit document was closed, but a check a few seconds later still listed it. TextEdit had also autosaved the approved edit to disk, so "without saving" had nothing to discard. Repeat it once and note how "still open" was checked (window on screen, or a listing).
- **Tried on the dev Mac (2026-12-27, macOS 27, dev app on the fixes):** I3 passed (a normal chat, not a scheduled run). AC5 passed with the mock provider and with deepseek-flash. Closing a TextEdit document passed twice; its window stays listed for a moment while the close animation plays, which may be what Rosy saw. On Rosy these need only one quick look.
- **Found there and fixed, in build 105:**
  - **AC6 (wrong document).** A task to replace the *whole* text of a TextEdit document (or old text with new) took a shortcut that reads and writes `front document`, even when the task named another one, and then reported success. A task that names a document (file name, path, "named ...") no longer takes it, and the TextEdit tips tell the model to address documents by name. Check with two open QA documents, the unnamed one in front: the card names the right file and the other keeps its text. Passed on the dev Mac with deepseek-flash.
  - **AC7 (timeout wording).** A script that passes 45 s cannot be cancelled and may still take effect; it was reported as "stopped". The first script for an app waits on macOS's permission prompt, so a slow answer gives a failure although the change happens later. The message now says the result is unknown.
  - **AC8 (Deny asked twice).** After a Deny the model was told to "try a different approach", and deepseek-flash proposed the identical script. It is now told to finish, and the identical script ends the run without a second card. Unit-tested only.
- The orange dot left on a stopped chat's History row was not looked into; the tester took it for the unread marker.
