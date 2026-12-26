# Rosy short list for the next test build (after 1.0.64, build 102)

**Test build 1.0.65 (103), cut 2026-12-26 from `a906ab762`; Rosy results pending, not a release.** `Osaurus-Intel-RC-1.0.65-103-2026-12-26.zip`, 124,099,772 bytes, SHA-256 `97eb6a9da8d705ebe69ee326d96e4fde05f446a7fb85033335edb9dc78b47058`. The next build number must be above 103. What changed and why: [`UPSTREAM_AUDIT_1X_2026-12-26.md`](UPSTREAM_AUDIT_1X_2026-12-26.md). Ventura checks stay in [`VENTURA_TEST_LIST.md`](VENTURA_TEST_LIST.md).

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
- **M.** Help, **Report an Issue…** opens the Intel fork's Issues page. The new forms show only once they are on the repo's default branch (`main` on 2026-12-26).

## Providers
- **N.** OpenRouter with a wrong key: the test and the provider row say so instead of looking connected. The right key works again.
- **O.** Claude through Anthropic: a tool with no arguments (list calendars) runs.
- **P.** Google MCP server, if one is set up: sign in once, still connected after more than an hour.
- **Q.** Browser Use follows the agent's temperature and Max Tokens (Insights shows the request).
- **R.** Local API: `response_format` `json_schema` returns matching JSON on a provider that supports it; the built-in DeepSeek answers 400 with a reason.
