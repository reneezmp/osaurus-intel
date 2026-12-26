# Upstream 1.x audit, 2026-12-26

**Range:** `120a5960e..upstream/main` (`ee02865d6`, 1.0.25 plus 1.x work to 2026-12-25), 66 commits. The 16 before it (`0fc55fc8d..120a5960e`) are in [`UPSTREAM_AUDIT_1X_2026-12-14.md`](UPSTREAM_AUDIT_1X_2026-12-14.md), Batch 8. #3816 shipped in 1.0.64. `upstream/classic` has nothing new (last commit 2026-12-06).

**How it was checked.** Two read-only Sonnet audits of 28 commits, compared with Intel's compiled code; the lead sorted the rest by the files each commit touches. Nothing was built or run. **V** = the lead confirmed the gap in Intel's live code; the others rest on the audits, so re-check them before porting.

**Status, 2026-12-26:** Port rows 1-9 and 11-14 are done on `intel-fork` (test build 103; tests in [`ROSY_NEXT_BUILD_SHORT_LIST.md`](ROSY_NEXT_BUILD_SHORT_LIST.md)). **Row 10 (#3882) is declined: Renée keeps the Lock Model switch (2026-12-26), so later syncs must not remove it or lock every agent's model.** Open: row 15 and the Pick table (not chosen).

### What was done differently from upstream

- **#3851:** `LocalAPIKeyPolicy.isOpenLocalRoute` is the one list; everything else counts as protected, for the key switch and for the web-page guard. Osaurus Cloud image and video jobs follow the Router's spending rule. "Require a key" stays off by default. A web page can still call `/chat/completions` on the person's own provider keys, as upstream; Osaurus Cloud chat can't be used that way.
- **#3831:** the reply is a new outgoing message with the original quoted, so some mail apps may not thread it. `MailLiveReplyTests` (live Mail) is deliberately not on Intel.
- **#3822:** `Managers/AutomationRunner.swift` and `Managers/TurnWatch.swift` stand in for upstream's Events worker. Schedules, watchers, self-scheduled wakes and delegated agents wait up to 30 s for the provider and try once more after 20 s. Intel is stricter than upstream: no retry once any text or tool call arrived (`ChatSession.providerFailedBeforeOutput`). A provider can still bill the lost attempt. A run stops after 15 min without progress, 2 h of running, or 1 h waiting for an answer; time asleep or queued doesn't count. Upstream's "Needs attention" state belongs to Events and is not ported.
- **#3810:** a 401 marks the provider row but keeps its models, because on Intel a model with no owner falls through to the built-in DeepSeek path. As upstream, a custom provider set to "API Key" with a blank key now shows an error; keyless servers should use no authentication.
- **#3814:** the folder is cleared when the run ends; upstream's "temporarily unavailable" state is not ported.
- **#3826:** as upstream, any UTF-8 file is accepted, including `.pem`, `.key` and `id_rsa`. The Privacy Filter is the only check on their text.

### Done in the same round, not from the audit

- **Privacy Filter:** one send could open three review windows, because the title and follow-up requests carry no session id and each got an empty map. They now run through `IntelPrivacyWire.asHelper`: a throwaway copy of the chat's decisions, never a review; anything new is hidden.
- **Tool calls stuck together (DeepSeek):** two calls under one `index` with different ids are split, and the same object written twice is collapsed. Different objects under one id are refused by name, never guessed. The hang seen on Rosy was **not reproduced**: the old code already ended such a call after two retries, so the hang may have had another cause (a plugin timed out in that session).
- **`json_schema`** on `/chat/completions`, `/responses` and `/messages`; see `SERVER_API_INTEL.md`.
- **Chat import** reads Markdown and Zip exports. A 1.x per-chat Zip holds `chat.md` plus `attachments/`. **Unverified:** the 1.x plaintext backup's `conversation.json` comes from a closed library; a real sample is still needed.
- **Tasks badge**, **Report an Issue**, and the clarify event test that failed on a busy Mac.

## Port

| # | PR | What the person notices | Intel location and what to port | Effort |
|---|---|---|---|---|
| 1 **V** | #3851 (part) | See "Local server" below | `Models/Configuration/LocalAPIKeyPolicy.swift`, `Networking/HTTPHandler.swift` `admit` | S-M |
| 2 **V** | #3842 | Claude models through Anthropic: a tool without arguments (list mailboxes, list calendars) fails with "Arguments could not be parsed" | `Services/Provider/IntelAnthropicMessagesAdapter.swift`: starts `arguments` as `""` and skips an empty delta; `parseArguments("")` is nil. Emit `{}` (or the start block's `input`) when no delta arrived. Check the other adapters | S |
| 3 **V** | #3831 | `mail_reply` can send or draft a reply without the agent's text. Not reproduced here | `AppleApps/Mail/MailService.swift` `reply`: `reply msg`, then `set content`, which upstream says Mail ignores. Port the rebuild, the empty-body refusal and the read-back check; needs `EmailMIME`. Check threading, quoting and sender. Test with Renée only: it can send real mail | M |
| 4 **V** | #3869 | Mail, Calendar, Reminders and Contacts links say "Unsupported Link" | `Services/Chat/ChatLinkResolver.swift` `allowedExternalSchemes`: add `message`, `ical`, `x-apple-reminderkit`, `addressbook` (compare with upstream's list) | S |
| 5 **V** | #3860 | "Don't ask me again" for deleting chats is forgotten at every launch | `Views/Chat/ChatSessionSidebar.swift` `DeleteConfirmationPreference` is memory only. Ship the Settings switch with it | S |
| 6 **V** | #3817 | A plain `https://…` in a reply isn't clickable | `Views/Chat/SelectableTextView.swift`; port `BareURLLinker`. Links still go through `ChatLinkResolver` | M |
| 7 **V** | #3810 | OpenRouter looks connected with no key or a bad one, then chats fail with 401 | `IntelStubConformers.swift` model discovery leaves the key out and still reads the public model list. By hand; a locked Keychain must stay a temporary error | M |
| 8 | #3813 | Google MCP servers ask for sign-in again when the token expires | `Services/MCP/OAuth/MCPOAuthService.swift`: no offline access requested, `scope` sent on refresh | M |
| 9 | #3826 | Text files with unusual extensions are refused | `Utils/DocumentParser.swift` decides by extension. Port content sniffing; keep size limits; binaries must still be refused | M |
| 10 | #3882 | An agent with a model set always uses it; the Lock Model switch goes away | `AgentManager.lockedModel`, `AgentsView`. The one-time migration is essential, or unlocked agents lock by surprise. **Declined by Renée 2026-12-26: Intel keeps the switch** | M |
| 11 | #3822 (parts) | Schedules and watchers fail less right after launch or wake; hung runs stop sooner | `ScheduleManager`, `WatcherManager`. Retry only when no tool ran; a retry can bill twice | M |
| 12 | #3836 (part) | Browser Use ignores the agent's temperature and max tokens | `BrowserUseKind.swift` | S |
| 13 **V** | #3870 | The default agent appears twice in Memory's agent menus | `MemoryConsoleView.swift` (l. 277 and 380) lists it by hand, then every agent, and `AgentManager.agents` already starts with it | S |
| 14 | #3814 (rest) | Switching the sandbox mode during a run can clear its working folder | `FloatingInputCard.swift` toggle, no run check. Low priority: Intel has no sandbox VM | S |
| 15 | #3807, #3883, #2530, #2326 | Better Chinese texts; a few untranslated labels | About 36 zh-Hans values can be copied (Intel still has the old text); about 4 strings need localising | S |

## Local server (#3851)

Read in Intel's code; not reproduced as an attack.

1. **A web page may be able to spend media credits.** `POST /images/generations` and `/videos/generations` aren't browser-guarded, and `allow_remote_media_spend: true` comes from the caller. Chat through the Osaurus Router refuses a caller without a key unless the person opted in (`CloudChatEngine`, `allowsUnkeyedLoopbackSpend`); media has no such check. Upstream leaves these routes open too. A browser's own local-network protection may stop it; don't rely on that.
2. **"Require a key" doesn't cover everything.** `isProtectedRoute` leaves out `/runs`, `/tasks`, `/approvals`, `/config/approvals`, `/computer-use`, `/secrets`, `/privacy/reviews`, `/memory/ingest`, `/projects`, `/artifacts`, `/models/{picker,favorites,options}` and `/images/jobs`. An Intel bug, whatever the default.
3. **Browser guard gaps.** `/projects`, `/artifacts`, `/models/{picker,favorites,options}` and `/images/jobs` accept any web page.
4. **Default.** Upstream now needs proof (app token, approved CLI, or key) for everything but inference and model lists. Intel's switch is off by default, so any program on the Mac can use the rest.

**Recommended first step** (no change for local tools with the switch off): use one default-deny list (upstream's `isOpenLocalRoute`) for both the switch and the browser guard, and require the Router's spending rule on media routes, plus no unlisted `Origin`. Turning the switch on by default is Renée's decision: it can break local scripts, and the `osaurus` CLI must be checked on MCP and import first.

**Never port the removal of the phone routes.** Upstream's iPhone app moved to Sync, which Intel lacks; pairing, phone chats, approvals and voice would stop. If a future iPhone app version drops these routes, Intel pairing breaks: watch for it.

## Pick (Renée chooses)

| PR | What it brings | Effort, notes |
|---|---|---|
| #3825 | Ask the chat for Action Bar starters; a sparkles button; safer Up-arrow history | M-L, uses model credits |
| #3787 | Icons in menus, a tidier Help menu | M; leave out Report a Bug (goes to upstream) |
| #3848 | A × on the Wrapped chip that also stops the snow | S, only useful until January 2 (or next December) |
| #3835 | MiniMax H3 and Krea: images and video with your own key | M, paid generations |
| #3846 | Server settings redesign | L |
| #3843 | Theme Designer polish | L, needs upstream's design library |
| Japanese (#3806, #3821, #3833, #3841, #3854, #3872 and earlier batches) | Intel has Japanese for only 19 of 7,650 strings; 1,031 more could be copied from upstream, which is itself at 2,318 of 15,790. The app would be a mix of Japanese and English | S, by script |
| #3834 | Publish themes to the Osaurus Store | L, public publishing; Intel can already share themes |

## Not for Intel

- **Local-model engine and cache:** the vmlx-swift pins (#3803, #3808, #3811, #3815, #3818, #3820, #3823, #3827, #3828, #3832, #3837, #3849, #3904), download reporting (#2957). App Nap (#3828): background runs already hold an activity.
- **Sync and the Sync-based phone work:** #3802, #3809, #3824, #3844, #3852, #3856, #3859, #3862, #3871, #3880, #3885, #3889.
- **Workflows and Architect:** #3804, #3868. **Channels:** #3853 (deferred). **Packaging:** #3819 (DMG).
- **#3884:** the changed screens aren't on Intel.
