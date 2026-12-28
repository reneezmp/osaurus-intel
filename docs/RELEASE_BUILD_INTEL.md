# Release (optimized) builds on Intel

**State (2026-12-27):** every public Intel version up to 1.0.66 is a *Debug* build
(`cut_intel_release.sh` passes `CONFIG=Debug`, `build_rosy.sh` defaults to it), so the
Swift code ships with `-Onone`. Branch `release-optimized` prepares the switch to
`CONFIG=Release`. The defaults stay Debug until a Release build has passed on Rosy.

## What a Release build changes

- Swift is optimized (whole module). A clean app build takes about 11 minutes on the
  M4 and up to ~5 GB of memory; don't run the test suite beside it.
- The app goes from 458 MB to 289 MB unpacked. There is no `osaurus.debug.dylib`: all code is in
  `Contents/MacOS/osaurus`.
- The product is in `build/rosy-deploy/Build/Products/Release/`, not `Debug/`.
  `cut_intel_release.sh` has the Debug path written out; change both together.
- `#if DEBUG` code goes away. Reviewed 2026-12-27; besides previews and test hooks:
  - **Plugins:** `verifyInstalledDylib` runs before a plugin loads: receipt, SHA-256,
    a valid code signature (ad hoc is enough) and the `.user_consent` marker. Plugins
    moved from the old flat layout have the marker. Plugins installed or updated from
    the registry don't, so **each asks for approval once** (Plugins page, Approve), as
    upstream. Intel's `grantConsent` was an empty stub until this change: in a Release
    build Approve would have done nothing.
  - `ai.osaurus.router.baseURL` is ignored: the Router address can't be redirected.
  - `ChatPerfTrace`, `TTFTTrace` and `MainThreadWatchdog` stop.
    `OSAURUS_TTFT_TRACE=1` covers the callers of `TTFTTrace.makeIfEnabled`, not the
    chat window, which creates its trace under `#if DEBUG`.
  - `OSAURUS_LESSONS_DIR` and `USE_MOCK_MODELS` are ignored.
  - `assert` and `assertionFailure` no longer stop the app.
- The unit tests always run as DEBUG. Code under `#if !DEBUG` needs its own testable
  function, like `verifyInstalledDylib`.

## Incident: prompts written to /tmp (all versions up to 1.0.66)

`ChatView` has upstream's "FULL PROMPT DUMP" under `#if DEBUG`. Because Intel ships Debug
builds, every public version from June 2026 on appended each chat's full prompt (the
conversation, the system prompt with any memory, and tool descriptions) to
`/tmp/osaurus_debug.log`, mode 0644: readable by other accounts and programs on the
same Mac. Nothing was sent anywhere. Upstream's `debugLog` also writes in Release
builds, including the text of cleaned-up dictation. API keys are not written by the
dump itself, but anything typed in a chat is.

Fix: `debugLog` does nothing unless the app is launched with `OSAURUS_DEBUG_LOG=1`; the
file is then created 0600 and links are refused. At launch the app deletes the three
old logs (`osaurus_debug.log`, `osaurus_chat_perf.log`, `osaurus_ttft_trace.log`) when
they are regular files of the same account. Test copies (`OSAURUS_TEST_ROOT`) don't.

**Rule:** when picking upstream code, `#if DEBUG` means "on our users' Macs" for as long
as Intel ships Debug builds.

## Checks

- `CONFIG=Release VERSION=… BUILD_NUMBER=… scripts/build/build_rosy.sh`
- Test copy: the build command in `scripts/test/run_dev_app.sh` with
  `-configuration Release`, then `run_dev_app.sh build/intel-dev/Build/Products/Release/osaurus.app`.
