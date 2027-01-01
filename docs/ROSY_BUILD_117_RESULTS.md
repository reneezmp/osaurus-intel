# Rosy: build 117 (1.0.68) results, 2027-01-01

Test plan: [`ROSY_BUILD_117_SHORT_LIST.md`](ROSY_BUILD_117_SHORT_LIST.md). Run by the Rosy session; the M4 session opened both pictures.

**All five checks passed, nothing stayed busy.** Option-click on the green button had passed before (Renée).

- Installed over 116; chats, agents and projects were there.
- Permissions descriptions are whole; the Insights tiles sit two by two with each number on one line.
- Server, Runtimes, Skills and Keys open in under 2 seconds and are quiet.
- Window buttons are clear of the sidebar button, narrow and wide, in Settings and in the chat.

Seen in the Insights picture: `GET /credits/usage` failed after 78 ms, status 0, error "cancelled". The credits panel under the message box loads the
balance, then usage, then the rest, and closing it cuts off the call that is running; the order and times fit that (not watched happening). The server did
not refuse anything. Fixed after 117: such a call stays in the log as cancelled, not failed (`RequestLog.isError`), and no longer leaves "cancelled" as an
error on the Credits page (`OsaurusRouterAccountService.noteLoadError`). Test: `closingWhileLoading_isNotAnError`. Rows logged before the fix
stay marked as failed. Behaves the same on both Macs, so it needs no check on Rosy.
