# Test Storage Safety

This repository contains tests for stores that normally read and write
`~/.osaurus`. A test must never be allowed to discover that live location by
accident. Passing tests are not sufficient evidence: the test process must also
leave the user's data byte-for-byte unchanged.

## 2026-09-10 incident

During the Agent Settings repair, early runtime tests changed and saved the
shared `ChatConfigurationStore`. At the same time, other Swift Testing suites
temporarily changed the process-wide `OsaurusPaths.overrideRoot` and later
removed their temporary directories. Swift Testing ran those suites
concurrently.

The operations interleaved as follows:

1. A storage test redirected `OsaurusPaths.overrideRoot` to its temporary root.
2. A runtime test loaded or saved the shared chat configuration while that
   override was active.
3. The storage test restored the global root and removed its temporary folder.
4. Runtime-test cleanup saved its sparse fixture after the root had returned to
   the default, writing the fixture into the live `~/.osaurus/config/chat.json`.

The pre-incident log showed the live configuration using
`deepseek/deepseek-v4-flash` with `maxToolAttempts = 40`. The damaged file was
missing those fields and contained only the small set written by the test
fixture. An interrupted test also left one clearly test-named agent JSON file in
the live agents directory.

Recovery restored only values supported by the earlier log, removed the
test-only agent after inspecting it, and verified that no other test agents
remained. The runtime permission tests now use disposable custom agents instead
of saving the global chat configuration. Search-provider persistence tests use
the shared storage-path lock.

## Mandatory test rules

1. **Never use the default storage root for a test that can write.** Start the
   test process with an isolated `OSAURUS_TEST_ROOT`, or set
   `OsaurusPaths.overrideRoot` inside the shared lock before constructing any
   path-backed store.
2. **Use `StoragePathsTestLock` for the whole critical section.** This applies to
   tests that mutate `OsaurusPaths.overrideRoot` or `StorageKeyManager`, and also
   to tests that read or write path-backed stores while another suite could
   mutate those globals.
3. **Resolve paths after acquiring the lock.** Do not cache a destination URL
   before the root is stable, then write it later.
4. **Prefer local fixtures over shared singletons.** Exercise pure configuration
   values, disposable agents, or stores constructed with an explicit temporary
   URL. Do not call `ChatConfigurationStore.shared.save()` merely to arrange a
   test condition.
5. **If a live-format file must be tested, preserve its exact bytes.** Snapshot
   the original file, restore those bytes in guaranteed cleanup, and verify the
   parent directory still exists. Reconstructing a partial model is not an
   acceptable restore operation.
6. **Do not rely on `@Suite(.serialized)` for process-global safety.** It only
   orders tests inside that suite. Unrelated suites may still execute at the
   same time.
7. **Run the full stateful suite explicitly without concurrency.** SwiftPM's
   displayed defaults have been misleading across toolchain versions, so use
   the flag rather than assuming serial execution:

   ```sh
   TEST_STORAGE_ROOT="$(mktemp -d /tmp/osaurus-tests.XXXXXX)"
   OSAURUS_TEST_ROOT="$TEST_STORAGE_ROOT" OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1 \
     arch -x86_64 /usr/bin/swift test \
     --package-path Packages/OsaurusCore \
     --no-parallel \
     --disable-xctest
   ```

   With Xcode 27.2 this builds and runs arm64 despite `arch -x86_64`; check
   Intel compilation separately (see "2026-10-30 gate crash" below).

   **Never write `export TEST_STORAGE_ROOT=… OSAURUS_TEST_ROOT="$TEST_STORAGE_ROOT"`
   on one line.** The shell expands `$TEST_STORAGE_ROOT` before `export`
   assigns it, so `OSAURUS_TEST_ROOT` is empty and `OsaurusPaths.root()`
   falls back to the live `~/.osaurus` (2026-10-07 incident below). Assign
   `TEST_STORAGE_ROOT` first (its own statement), then pass
   `OSAURUS_TEST_ROOT` as a command prefix as shown. Verify with
   `echo "$OSAURUS_TEST_ROOT"` when in doubt.

   `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1` turns the keychain wrappers into
   no-ops so tests never write the real keychain (added 2026-10-07; before
   that, `CodexOAuthHeadersTests` wrote and deleted fake Codex tokens in the
   real keychain on every run and now uses an in-memory read override).

   `--disable-xctest` also avoids the unrelated empty XCTest runner attempting
   to load the wrong architecture. This package currently uses Swift Testing.
   In the Codex workspace sandbox, SwiftPM's nested macOS sandbox can fail
   before manifest compilation with `sandbox_apply: Operation not permitted`
   (or a denied Clang module cache). Run the same isolated command with
   approved unsandboxed execution; do not remove `OSAURUS_TEST_ROOT` or the
   serial-test flags to work around that failure.
8. **Check for residue after stateful tests.** Confirm the live configuration
   checksum is unchanged, no test-named agent remains under `~/.osaurus/agents`,
   and no test fixture appeared in another live store.
9. **Prove the filter matched real tests.** SwiftPM can finish successfully with
   `No matching test cases were run`. Read the final executed test count and fail
   the validation if it is zero. The Intel define belongs to the production
   target; do not wrap Intel test files in `#if OSAURUS_INTEL` unless the test
   target also defines it, because that silently compiles the tests out.
10. **Delete the test root when the run is done (Renée, 2026-10-10).** After
   the postflight checks pass, `rm -rf "$TEST_STORAGE_ROOT"`. Every run works
   in a brand-new folder and leaves nothing behind. 72 leftover
   `/tmp/osaurus-tests.*` folders (69 MB) were cleared on 2026-10-10.
11. **`ToolsPaths` and `OSAURUS_TEST_ROOT` (2026-11-05, fixed 2026-11-06).**
   Intel's old `OsaurusRepository.ToolsPaths.root()` ignored
   `OSAURUS_TEST_ROOT` and resolved to the live `~/.osaurus` unless
   `ToolsPaths.overrideRoot` was set. Upstream's version (taken in
   `W-plugin-reliability` 2g-1) honours the variable. Keep it that way
   when re-syncing the package, keep Intel's plugin paths on
   `PluginManager.toolsRootDirectory()` (`OsaurusPaths`), and run the
   repository package's XCTest suite (`swift test --package-path
   Packages/OsaurusRepository`, no `--disable-xctest`) with the same
   temp-root prefix as the main gate.
12. **Never write the system pasteboard.** `NSPasteboard.general` is the
   user's real clipboard; a test that calls a view's `copy(_:)` or
   `ChatCrossSelection.copyIfActive` replaces it (happened once on
   2026-10-01 while porting cross-block selection). Assert on the string
   that would be copied, or on menu validation, instead.

## Dev-Mac rule: keep `~/.osaurus`, never touch it (Renée, 2026-10-10)

Decision: Intel keeps `~/.osaurus` as its data root (the `~/.osaurus-intel`
split stays gone). On the dev Mac that folder belongs to the running
upstream app, so **every Intel test run or app launch here works in a
brand-new folder that is deleted afterwards. It never backs up and restores
`~/.osaurus`.** Backup/restore was considered and rejected: the upstream app
writes there continuously (activity log, memory database), so a restore
would roll back its real writes, and copying open SQLite files mid-write can
corrupt them.

- **Tests:** the gate in rule 7, then the postflight checks, then rule 10.
- **Launching an Intel build on the dev Mac** (none so far; Xcode builds
  only compile). The data folder is not the only thing it shares: both apps
  are `com.dinoki.osaurus`, so preferences (UserDefaults), bundle-id caches
  and keychain items are shared too. Procedure:
  1. Build with a dev bundle id: add
     `PRODUCT_BUNDLE_IDENTIFIER=com.dinoki.osaurus.intel-dev` to the
     `xcodebuild` line. That gives it its own preferences, caches and
     Sparkle state.
  2. Assign `INTEL_RUN_ROOT="$(mktemp -d /tmp/osaurus-intel-run.XXXXXX)"`
     as its own statement, check it is non-empty, and touch a marker.
  3. Launch the binary directly with
     `OSAURUS_TEST_ROOT="$INTEL_RUN_ROOT" OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`
     as a command prefix. `OsaurusPaths.root()` honours `OSAURUS_TEST_ROOT`
     in any process, and the flag turns every keychain wrapper into a no-op.
     Identity, provider keys and plugin keys then read as absent, and
     nothing is written.
  4. Quit the app, then run the postflight `find ~/.osaurus -newer marker`
     check and the identity `mdat` check.
  5. Delete `$INTEL_RUN_ROOT`, the dev defaults domain
     (`defaults delete com.dinoki.osaurus.intel-dev`) and
     `~/Library/Caches/com.dinoki.osaurus.intel-dev`. All three are ours.

  Known read-only leak: `DirectoryPickerService.effectiveModelsDirectory()`
  (Intel stub in `IntelDataConformers.swift`) hard-codes `~/.osaurus/models`.
  It only checks whether that folder exists, and never writes.
  **Script (2026-11-26):** `scripts/test/run_dev_app.sh` does steps 2–5
  (refuses any bundle id but the dev one, turns Sparkle off for the dev
  domain, launches, then runs the postflight checks and cleans up after you
  quit). Build command is in its last lines. It launches through
  LaunchServices (`open --env`), otherwise computer-use tools can't see the
  app. First end-to-end launches (2026-11-27): isolated (no open file under
  `~/.osaurus`, `mdat` unchanged, nothing changed there), cleanup worked.
  Beware: the dev app detects a signed-in Claude Code CLI. Builds up to 70 may
  default new chats to it, which spends real usage; later builds never pick it
  on their own (`DEV_MAC_UI_PASS_2026-11-27.md`). Still check the model chip
  before sending.

  **Testing on the dev Mac before a Rosy build (2026-12-27):**
  - `DEV_SEED=scripts/test/dev-seed zsh scripts/test/run_dev_app.sh` starts
    past onboarding with a Mock provider (8765), a Relay provider (8766) and a
    QA Test agent with Mac Automation on. The seed never holds keys.
  - `mock_provider.py` gives scripted replies at no cost (keywords in its
    header; `MOCK_DOC` names the TextEdit file).
  - The dev app cannot store a key (Keychain off). For a real model the key's
    owner runs `key_relay.py` and types the key there; it stays in memory.
  - **Before any Mac Automation test, list the windows of the target app and
    have private documents closed.** Scripts can read any open document and
    send it to the provider. On 2026-12-27 the plugin signing key was open in
    TextEdit; nothing read it.
  - Close the update window it shows; never install from the dev app.
  - Leave to Rosy: install and update, speed, OCLP graphics, macOS prompts,
    Mail and anything else that depends on Sonoma. Ventura stays separate.

## Test Spaces for Rosy testing (2026-12-01, build 78 candidate)

Since build 78 the app has Spaces (`UPSTREAM_SYNC.md` "Test Spaces"). On a
machine where real data must stay untouched (Rosy), use a Space instead of
copying `~/.osaurus` by hand:

1. Dock icon menu, "Space: Default", **New Space...**, name it, confirm. The
   app restarts into the new Space: empty chats and agents, onboarding again,
   no keys. Its data is `~/.osaurus-spaces/<uuid>/data`, its keychain services
   end in `.space.<uuid>`, its preferences are parked separately.
2. Test. Identity items made in a Space are device-only (never iCloud).
3. To go back, **Space: ...**, choose **Default**. Default's root, preferences
   and keychain are not read while the Space is open. **Reset This Space...**
   or **Delete Space** wipes the Space's folder and its keychain services
   (never the bare names).
4. Check before trusting it: `ls ~/.osaurus-spaces` shows the registry and the
   Space folder, and `find ~/.osaurus -newer <marker>` after a Space session
   lists nothing from the Space.

Rules: tests and `OSAURUS_TEST_ROOT` runs always stay in Default (Spaces are
off in test processes, so a test never reads the real registry); the gate and
`run_dev_app.sh` are unchanged. Spaces do not replace the gate: automated
tests still use a temp root, the disabled keychain and delete the root after.
A build older than 78 does not know Spaces: do not point it at
`~/.osaurus-spaces`.

## Preflight and postflight

Before a full or stateful test run:

- Record the current commit and test command.
- Point the process at a fresh temporary test root.
- Hash live configuration files and inventory the live agents directory.
- Confirm the test root is not `~/.osaurus` and is not a parent of it.

After the run:

- Compare the live hashes and agent inventory with the preflight record.
- Search live storage for fixture names such as `test`, `fixture`, or the
  current test UUID.
- Treat any live-data difference as a failed test run even when every assertion
  passed.
- Rebuild only after the storage checks pass, so the delivered app and the test
  evidence refer to the same commit.
- **Time-box any live hit (2026-10-10).** `swift test` compiles for minutes
  before any test code runs, and the upstream app keeps writing meanwhile.
  So record when tests start (the "Test run started" line) and end, and
  print each hit's mtime. A hit outside that window cannot be a test. Pipe
  the run through a loop that writes `date +%H:%M:%S` when it sees
  "Test run started", and print `stat -f %Sm -t %H:%M:%S` for each
  `find` hit. A hit inside the window is a failed run until proven
  otherwise.

  Seen on 2026-10-10, both outside the test window (during the 300 s
  compile) while the upstream app was running:
  - `~/.osaurus/config/chat.json` at 09:20:38 (tests ran about
    09:25:24–09:26:04). Its contents were Renée's real settings in
    upstream's format.
  - `~/.osaurus/memory/memory.sqlite` at 09:33:45 (tests ran
    09:36:37–09:37:13), a checkpoint of the database the upstream app holds
    open.
  - `~/.osaurus/knowledge/knowledge.sqlite` and its `-wal` at 09:50:44
    (tests ran 09:53:14–09:53:47), the upstream app's Knowledge index.

  **The upstream app's hourly storage maintenance** checkpoints *every*
  database within a few seconds and then rewrites
  `~/.osaurus/.storage-maintenance.json`. The hits look alarming:
  `methods/methods.sqlite`, `tool-index/tool_index.sqlite`,
  `knowledge/write_log.sqlite`, `knowledge.sqlite`, `memory.sqlite`, their
  WALs, and `~/.osaurus` itself. Seen 2026-10-10 11:30:21–25, inside a
  short filtered run's window. To identify it, convert `lastCheckpoint` in
  that file (seconds since 2001-01-01) with
  `date -r $(( ${lastCheckpoint%.*} + 978307200 ))`. If it equals the
  burst's first second, it's the maintenance pass. Supporting signs: the
  burst includes databases Intel never compiles (methods, tool index,
  knowledge write log), and `OsaurusPaths.root()` crashes a test process
  that tries to resolve `~/.osaurus`. Intel's own `StorageMaintenance`
  starts only from `AppDelegate`, which tests never run.

  **Inside the window, without maintenance (2026-10-28):** during the
  subagent layer 2 gate (tests 15:26:40–15:27:32) `activity/activity.head`,
  `activity/activity.sqlite-wal` and `knowledge/knowledge.sqlite-wal`
  changed at 15:27:18 while the installed app was running; maintenance had
  last run at 11:52. Attribution: `lsof <file>` right after the run listed
  only the app (`osaurus`, the `/Applications` pid) holding each file, the
  full test log never mentions `/Users/renee/.osaurus`, and the identity
  key's `mdat` was unchanged. These are the app's Insights activity log and
  Knowledge index. Use `lsof` on any in-window hit before concluding; if the
  test helper (or nothing) holds the file, treat it as a failed run.
  **2026-11-05 (plugin 2d gate):** the same three `activity/` files, held
  only by the app pid; that run had also stopped early (no summary line),
  so it was rerun: complete, no live writes.
  **2026-11-08 (`W-cov-reaudit` 3c-3 full gate, marker 12:02:39):**
  `memory/memory.sqlite-wal` changed at 12:03:57, held only by the app pid
  (63553, `/Applications/osaurus.app`); the run completed with its summary
  line and both keychain `mdat`s unchanged. The app's own memory writes.
  **2026-10-28 (agent detail gate):** the app relaunched at 17:26:59 (new
  pid; `ps -o lstart= -p $(pgrep -f /Applications/osaurus.app)`) during
  the build, and its launch wrote ~20 files (`last-exit-verdict.json`,
  `.termination-forensics-active`, chat history, memory, activity, sandbox
  config, `cache/model-sizes.json`) between 17:27:02 and 17:27:45. Tests
  started at 17:28:28 and nothing changed in the test window. The gate
  script prints the "tests started" time: compare each hit's time against
  it before attributing it.

**Intermittent gate hang (2026-10-29):** the full gate hung twice with
every thread idle, both times early in the AppleScript / Apple-apps suites
(details: `SERVER_API_INTEL.md`, "Gate notes"). Cap the run (`timeout 420`
before the gate script) and kill `swiftpm-testing-helper` when it hangs.
The script's cleanup still removes the test root. Attribute any
`~/.osaurus` hits in the window as usual. A hung run proves nothing either
way: re-run before committing.

**Known non-test writer (2026-09-30):** on the dev Mac the installed
`/Applications/osaurus.app` is upstream's arm64 build, which owns `~/.osaurus`
and, while it runs, re-downloads its plugin catalog into
`~/.osaurus/PluginSpecs/` every 4 hours (upstream `PluginRepositoryService`),
plus writes `.storage-maintenance.json`. A `find ~/.osaurus -newer <marker>`
hit on those paths is that app, not a test: confirm with `ps -o lstart= -p
$(pgrep -f /Applications/osaurus.app)` and the test log (no PluginSpecs
mention). Intel code under test writes only to the test root. Any other hit
is still a failed run.
Seen again 2026-11-08 (stage 3c-1 gate): `PluginSpecs/central` (upstream's
`osaurus-tools` registry, not Intel's plugin repo) replaced at 01:17:55,
inside the test window, app pid 63553 running since 2026-11-03; the log has
no mention of `~/.osaurus` and nothing else changed.

**Correction (2026-10-10): Intel's live root is `~/.osaurus`, not
`~/.osaurus-intel`** (kept on purpose, see "Dev-Mac rule" above). The `~/.osaurus-intel` split (`62aec8881`, M11) and
its Info.plist opt-out for Rosy's builds (`02c0871d4`, M7) were dropped from
`OsaurusPaths` by the 2026-06-08 sync port `109d1e3e0`. Nothing has put
them back since. So **an Intel build launched on the dev Mac reads and
writes the same `~/.osaurus` as the upstream app.** Renée decided on
2026-10-10 to keep `~/.osaurus`. Launches here follow the Dev-Mac rule. Stale `~/.osaurus-intel` comments remain in
`AppDelegate`, `IntelManagerConformers`, `IntelPluginExecution` and
`PluginsView`. The `find ~/.osaurus ~/.osaurus-intel` check is still right;
the second path simply doesn't exist.

**Also from that app (2026-10-06):** upstream 0.25.x keeps its activity log
and memory database open, so `~/.osaurus/activity/{activity.sqlite,
activity.sqlite-wal,activity.head}` and `~/.osaurus/memory/memory.sqlite-wal`
change every few seconds while it runs. Verified by watching
`activity.head` change again after the test run had ended (21:15:50, test
log finished 21:15:06), with the app running since 3 October. To rule a hit
in or out, re-check the same paths a minute after the run, or quit the app
before testing.

When that app works in a folder it also writes upstream's file history:
`~/.osaurus/file-history/{objects,pending,tmp,shadows}` plus
`~/.osaurus/chat-history/history.sqlite-wal` (upstream keeps file-history
rows in its SQLite chat history, which Intel doesn't have). Telling it apart
from an Intel leak: Intel's journal would also create
`file-history/history.sqlite` (Intel's own database, absent from upstream's
layout), and in tests the journal's root comes from `OsaurusPaths.root()`,
which `OSAURUS_TEST_ROOT` overrides for the whole process. Seen 2026-10-06:
an `.xlsx` object at 21:55:57 during a test run, with `shadows/` already
touched at 21:43 and no `history.sqlite`.

## 2026-09-14 automation-test residue

The first `ExecutionContextFolderActivationTests` implementation constructed a
real `ChatSession` without `ChatHistoryTestStorage`. Focused runs passed while
silently writing 12 synthetic schedule/watcher chats to the live sessions
directory; a concurrent Xcode run then timed out waiting for one response. The
files were identified by exact test-only prompts/responses and moved intact to
`~/.osaurus/quarantine/2026-09-14-automation-test-fixtures/` rather than deleted.

The test now runs inside `ChatHistoryTestStorage`, and that helper is compiled by
the Intel SwiftPM test target. SwiftPM omits the unavailable upstream
`ChatSessionStore` reset while retaining isolated paths, keys, locking, refresh,
and cleanup. A passing stateful test is invalid if its log says it loaded live
sessions or if a fixture appears under `~/.osaurus/sessions` afterward.

## 2026-10-07 live-data incident (unsafe `export` gate)

**What happened.** Nine test runs between 09:58:47 and 12:06 (upstream audit
2026-10-07 session) used
`export TEST_STORAGE_ROOT="$(mktemp …)" OSAURUS_TEST_ROOT="$TEST_STORAGE_ROOT"`.
In zsh and bash the second assignment expands before the first is made, so
`OSAURUS_TEST_ROOT` was empty and the tests ran against the live
`~/.osaurus`, which the upstream app (`com.dinoki.osaurus` 0.25.19) was
using at the time. Found by the postflight `find -newer` check.

**Damage found (read-only inspection, values not printed):**

- `agents/44A80015….json`, `agents/93CFB693….json`, `agents/B9EB2F03….json`
  (three of the four upstream agents) were rewritten at 10:02:42 by Intel's
  one-time `.intel-agent-database-flag-reset-v1` migration
  (`IntelManagerConformers.resetLegacyDatabaseFlagsIfNeeded`): `dbEnabled`
  forced off, and Intel's `Agent` encoder dropped the upstream-only keys it
  doesn't model: about 20 under `settings` (Apple Script, browser and computer
  use, knowledge, follow-up, image/video, chart, screen context, memory
  search, spawn/subagent budgets, permissions and overrides) and
  `autonomousExec.backgroundProcessEnabled` / `sandboxNetworkEnabled`.
  (Top-level keys such as `avatar`, `chatGreeting` or `themeId` were absent
  too, but Intel models those and omits them only when unset, so those
  agents most likely never had them.) Renée re-saved the three agents from
  the still-running upstream app, which still held the full records. The
  marker file was written too. No backup: Time Machine was not mounted, there are no
  local APFS snapshots, and no other copy exists on disk.
- Test residue: four empty `agents/<uuid>/` folders, a
  `sessions/1C8E9DCD….json` ("Scheduled folder task"), and test content in
  `config/tool-policies.json` (probe tool names), `providers/search.json`,
  `knowledge/agent-grants.json` and `config/activity-log.json`. Whether the
  last four replaced existing user files cannot be told from timestamps
  (atomic writes reset the birth time).
- `memory/memory.sqlite` was modified at 10:12:39, during a run; whether by
  a test or the upstream app's checkpoint is unknown.

**Recovery and cleanup (2026-10-07):** Renée re-saved the three agents
from the running upstream app; all three are back to the full 25 settings
keys with `dbEnabled` restored. Checked against upstream's code first:
`config/tool-policies.json` and `knowledge/agent-grants.json` are Intel-only
(upstream never reads them) and `config/activity-log.json` matched
upstream's default, so those three were deleted along with the marker, the
test chat and the four empty test agent folders. `providers/search.json` was
kept: it is Renée's real upstream search setup (Kagi disabled, premium
search on), loaded and saved back by a test process without losing a field
(same stored properties as upstream). `providers/search-definitions/` is
empty; whether it held custom definitions before is unknown.

**Rules added:** the gate above (no one-line `export`), and the keychain
flag. **Code guards (2026-10-07):** `OsaurusPaths.root()` now stops a test
process (`fatalError`) that has no `overrideRoot` and an empty
`OSAURUS_TEST_ROOT` instead of returning the live root; and Intel's
`AgentManager.persist` keeps every key of an existing agent file that
Intel's model can't round-trip (`preservingUnknownFields`,
`IntelAgentUnknownFieldsTests`), so any Intel save of an upstream agent,
test or real, no longer strips upstream settings.

## 2026-10-09 keychain incident (identity test suite)

**What happened.** `MasterKeyExistsGuardTests` ("MasterKey overwrite guard")
deliberately works against the real login-Keychain slot
`com.osaurus.account` / `master-key`, which is the same identity slot an
installed upstream Osaurus uses: it snapshots the master key, deletes it,
generates test keys, then deletes again and re-installs the snapshot. Its
only gate was a throwaway keychain write probe, so it ran in **every** full
run, with or without `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`, because Intel's
`MasterKey` never honoured that flag (upstream's does). Found while porting
upstream's `existsCached()` memo.

**State found (attributes only, no key material read):** the item exists in
`login.keychain-db`, created and modified 2026-10-09 12:50:11 UTC (09:50 local,
during a full run). The test's cleanup re-creates the item only when it had
read a snapshot first, so an existing item means each run restored the
previous one; the chain should end at Renée's original key. Not verifiable
without reading the key. **Possible side effect:** if the identity was an
iCloud-synced item, each delete also removed the iCloud copy, and the
restore may have landed as a device-only item. Check the Osaurus ID shown in
the upstream app (and on other Macs) against the expected one.

**Fixes:**

- `MasterKey` honours `KeychainQueryHelpers.disablesKeychainForProcess` like
  upstream: `install` throws, `exists` returns false, `getPrivateKey`
  throws, `delete` is a no-op.
- `MasterKeyExistsGuardTests` is skipped under the flag (upstream) and, on
  Intel, runs only with `OSAURUS_RUN_REAL_IDENTITY_KEYCHAIN_TESTS=1`.
- `WhitelistStore`, `RevocationStore`, `APIKeyManager` writes and
  `OnboardingService`'s keychain wipe also skip under the flag (Intel
  addition; upstream has no guard there).
- `IntelMasterKeyKeychainGuardTests` pins the no-op contract.

**Rule:** the gate's `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1` is mandatory, and
a postflight check now includes the identity item's `mdat`
(`security find-generic-password -s com.osaurus.account -a master-key | grep mdat`,
attributes only) before and after a run; it must not change.

**2026-11-03 (`W-identity-mobile` stage 6):** this development Mac's login
keychain also holds an Osaurus ID session token from an upstream build
(service `ai.osaurus.id`, account `session-token`, created 2026-09-24). Intel
now reads that item (`OsaurusIDSessionStore`). Under the keychain flag every
read answers `.disabled`, so tests never see it; the gate script also
compares its `mdat` before and after (attributes only, never the value).
Don't stop a gate by killing its script alone: the `swift test` child keeps
running and its temp root is never removed. Stop the `swift test` processes
too, then delete that `osaurus-tests.*` root by hand.

## 2026-10-30 gate crash: macOS beta older than the Xcode SDK

Not a storage incident, but it stops the gate, so it lives here with the
other gate failures.

- **What happened:** Xcode updated overnight to 27.2 (27B52, macOS SDK
  27.2 build 26B118). The next gate ended at once with
  `swiftpm-testing-helper … exited with unexpected signal code 11`. The
  crash reports (`~/Library/Logs/DiagnosticReports/swiftpm-testing-helper-*.ips`)
  showed `EXC_BAD_ACCESS` at address 0 in `static Date.>= infix`, first from
  a `#expect` in `AgentLoopToolsTests`, then from app code
  (`AppleScriptLoop.run`). A clean rebuild did not help.
- **Cause:** the 27.2 SDK declares `Date.<=` and `Date.>=` as
  `@backDeployed(before: macOS 27.2)`. On older macOS the binary uses the
  inlined copy; on 27.2 and later it calls Foundation's symbol, linked weak.
  This Mac runs a **macOS 27.2 beta (26B5086k)** that reports 27.2 but
  predates the symbol, so the call jumps to address 0. `nm -m` on the test
  binary shows both as `weak external … (from Foundation)`.
- **Who is affected:** only a Mac on a 27.2 beta older than the SDK. Ventura
  and every release before 27.2 take the inlined path; 27.2 final has the
  symbol. Shipped Intel builds are fine. A debug build run on this Mac would
  crash the same way.
- **Fix:** update this Mac to macOS 27.2 final (26B118 or later), or build
  with the previous Xcode. Don't rewrite `Date` comparisons in app code or
  tests for it.
- **If the gate dies with signal 11:** nothing ran past the crashing test;
  the live-data checks still apply as usual. Read the newest `.ips`
  report's faulting thread to find the code, rather than assuming the most
  recent change caused it, and compare `sw_vers -buildVersion` with
  `xcrun --show-sdk-build-version`.
- **Installing the update:** a plain restart did not install it. Software
  Update had macOS 27.2 (26B123) downloaded with "Action: restart", but after
  a restart `sw_vers` still showed 26B5086k. Use **Update Now** in System
  Settings → General → Software Update, then check `sw_vers -buildVersion`.
  A one-file check settles it in seconds:
  `print(Date() <= Date().addingTimeInterval(1))` built with
  `swiftc -target x86_64-apple-macos13.0` exits 139 while the bug is there.
- **Interim gate (used for stage 4c):** build against the Command Line Tools
  27.0 SDK, which predates the `@backDeployed` change. Three things are
  needed, because Xcode 27.2's default build engine (Swift Build) ignores both
  `SDKROOT` and `--sdk`, and the Command Line Tools alone can't compile
  `.xcstrings`:

  ```sh
  P=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr
  TEST_STORAGE_ROOT="$(mktemp -d /tmp/osaurus-tests.XXXXXX)"
  OSAURUS_TEST_ROOT="$TEST_STORAGE_ROOT" OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1 \
    /usr/bin/swift test --package-path Packages/OsaurusCore \
    --build-system native \
    -Xswiftc -external-plugin-path -Xswiftc "$P/lib/swift/host/plugins#$P/bin/swift-plugin-server" \
    --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX27.0.sdk \
    --scratch-path <scratch>/build-sdk27 --no-parallel --disable-xctest
  ```

  The plugin path lets SwiftUI's `@State` macro run (its plugin is arm64
  only). The native engine copies `Assets.xcassets` uncompiled, so
  `IntelUpstreamBatch1007Tests` "Memory pressure empties the avatar bitmap
  cache" fails under it (no image to render); every other test passed
  (4,027 tests, 2026-10-30). Use the normal gate again once macOS is fixed.
- **Keep the Mac awake for the whole gate.** The full run takes a long time
  on the build Mac (MacBook Air M4). On 2026-11-02 the Mac slept partway through and one
  test "ran" for 6,253 seconds before its one-minute time limit fired on
  wake. Wrap the test command in `/usr/bin/caffeinate -i -s` (the same
  `swift test …` arguments). A closed lid still sleeps the Mac, so leave it
  open.
- **A log with no `Test run with N tests` line means the test process
  crashed.** The log just stops after
  `Note: Some test targets reported failures`. Read the newest
  `~/Library/Logs/DiagnosticReports/swiftpm-testing-helper-*.ips` (the
  faulting thread names the culprit), then rerun the suite named last in
  the log with `--filter` to see whether it fails alone or only after
  others. Example (2026-11-02): a main-actor Combine sink on
  `AgentManager.shared.$agents` trapped (`EXC_BREAKPOINT` in
  `dispatch_assert_queue`) because Intel's `AgentManager` publishes from
  any thread. Intel subscribers add `.receive(on: RunLoop.main)`.
- **The gate runs arm64, not Intel.** Found while setting up the interim
  gate: with Xcode 27.2, `arch -x86_64 /usr/bin/swift test` still builds and
  runs the tests as native arm64 (`file` on
  `.build/out/Products/Debug/OsaurusCoreTests.xctest/Contents/MacOS/OsaurusCoreTests`
  says arm64; the crash reports say `ARM-64`, not translated), and
  `swiftpm-testing-helper` is arm64 only, so an x86_64 test bundle can't be
  run by it at all. The gate checks logic, which has no CPU-specific code
  (`OSAURUS_INTEL` is a build define). Intel compilation is checked
  separately with `swift build --package-path Packages/OsaurusCore --arch x86_64`
  (or `--triple x86_64-apple-macosx13.0` under the interim setup), and Intel
  behaviour by Rosy QA.

## 2026-11-11 gate "live hits" were the running Classic app

Several gate runs during the Classic port showed "live hits" under `~/.osaurus`
(memory WAL, chat-history WAL and blobs, activity, file-history manifests,
`memory/vectura/`) while Renée's upstream Classic app
(`/Applications/osaurus.app`) was running and in use. `lsof` showed only that
app holding those files, the writes continued after the tests ended, a rerun of
the same tests was clean, and Intel never writes VecturaKit stores. Conclusion:
app writes, not test leaks. The check stays. A hit inside the test window should
be re-run (ideally with the other app quit, or compared against `lsof` and a
second run) before concluding that a test leaked.

## 2026-11-18: one test run at a time

Two agents ran the gated full suite at the same time in different worktrees.
The runs hung at 0% CPU (`BackgroundTaskAgentGroupCloseTests`, earlier in an
avatar test) or failed tests their changes never touched
(`EditableTextViewSpellCheckTests` "defaults to off",
`FileDiffEngineTests.wordDocumentDiffsByParagraph`), and a full run took
32 minutes instead of 2. Each test process is `swiftpm-testing-helper`, so
concurrent runs share its `UserDefaults` domain and caches even with separate
`OSAURUS_TEST_ROOT`s. Run alone, the same combined tree passed everything
(5706 tests). Feeding the tests `< /dev/null` and using a pty did not prevent
the hang on their own.

Rule: only one gated test run at a time on the machine. The gate wraps
`swift test` in `/usr/bin/lockf -k /tmp/osaurus-test-gate.lock`, so a second
run waits ("waiting for gate lock"). Builds outside the gate may still run in
parallel. Agents must never kill another run's processes (no global `pkill`).

**Correction, same night.** The lock removed the cross-run failures, but the
hang is not fully explained by concurrency: with the lock held by a single run,
a full run stopped again at
`BackgroundTaskAgentGroupCloseTests.closeAgentGroup_cancelsActiveFinalizesAllAndSparesOtherAgents`.
`sample` showed only two threads, the main thread idle in `CFRunLoopRun` and a
`JavaScriptAppleEvents` run-loop thread, with no cooperative-pool worker. The
test body is synchronous, so the test task was never scheduled or its completion
was lost. It happens right after the "Avatar bitmap renderer" suite, more often
while other builds load the machine; the suite passes alone. Root cause unknown
then; found and fixed on 2026-12-01 (last section).

The gate therefore has a watchdog: once "Test run started" appears, if the log
stays silent for 300 seconds it kills only the `swiftpm-testing-helper` of its
own repo path, keeps the log as `<log>.stalled1`, and retries once with a new
temp root. A `STALLED:` line followed by a passing second attempt counts as a
pass, but report it. Two stalled attempts exit 124.

**2026-11-19:** on the provider slice 1 branch the hang hit both watchdog
attempts (and the agent's first run), always at
`closeAgentGroup_cancelsActiveFinalizesAllAndSparesOtherAgents`, about 836
tests in. It did not reproduce with every suite that runs before it (811 tests,
including all `A…` suites, Apple tools and `MockAppleScriptWorld`). Accepted for
that merge: a full run with `'^(?!.*BackgroundTaskAgentGroupClose).*$'` passed
(5779 tests) plus that suite alone (3 tests). Use the same pair when the
watchdog exits 124 on this test, and say so in the report.

**CLI package tests (2026-11-19).** The gate covers `Packages/OsaurusCore` only.
For `Packages/OsaurusCLI` use the same environment (fresh `OSAURUS_TEST_ROOT`,
`OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`, `lockf`, stdin from `/dev/null`) and two
passes: `swift test --arch x86_64 --no-parallel` for XCTest, and a pass without
`--arch` for Swift Testing (the arm64 testing helper cannot load an x86_64
bundle on the build Mac).

## The gate script lives in the repo (2026-11-25)

The session scratchpad copy of the gate was wiped twice. It is now
`scripts/test/gate.sh` (and `gate_pty.sh`, which runs it under a pty and falls
back to plain): `REPO=<worktree> scripts/test/gate.sh <label> [filter]`, logs in
`$GATE_LOG_DIR` (default `/tmp/osaurus-gate`). It keeps every rule above: a
fresh temp root deleted after each attempt, keychain off, `--no-parallel`,
stdin from `/dev/null`, the machine-wide `lockf` lock, the 300-second stall
watchdog with one retry, and the identity mdat and live-folder checks. The
porting agents' shared brief is `docs/AGENT_PORT_BRIEF.md`.

**Live hit, 2026-11-25:** a full run listed about 20 files under
`~/.osaurus/PluginSpecs/central/` changed inside the test window. The whole
`central` folder had been replaced at 19:25:08 by the running upstream app
(1.0.7), which refreshes its central plugin catalog that way. Tests cannot
write there: `ToolsPaths.root()` (OsaurusRepository) follows
`OSAURUS_TEST_ROOT` like `OsaurusPaths.root()`. A stale
`central.staging-…` folder from 2026-05-22 is the app's, too.

**Timing flake, 2026-11-26:** `SkillArchiveProcessRunnerTests.cancellationReapsProcessAndJoinsReaderBeforeThrowing`
failed once in a full run (`.outputDrainIncomplete`) while another agent was
building, then passed 3 of 3 alone on the same tree. Treat a lone failure there
like the `MCPRobustnessTests` one: rerun the suite alone before concluding.
Merge rule: gate on the summary line `Test run with … passed`, never on any
"passed after" line (individual tests print that too; a failed run was merged
once because of it, harmlessly).

**XCTest suites don't run under the gate (2026-11-26).** The gate passes
`--disable-xctest`, so a test file using `import XCTest` compiles but never
runs. The last two (`InsightsImageRedactionTests`, `ComputerUsePromptQueueTests`)
were converted on 2026-11-26 and pass; no XCTest file is left. Port new tests
as Swift Testing (`import Testing`).

**Vision OCR failures on the build Mac (2026-11-26).** Computer Use's
`PerceptionTests` (frame scrubber, `testCloudRouteRequiresConsent`,
`testReturnsScrubbedFrameForValidImage`, `testAllTextMasksAtLeastAsMuchAsPII`)
fail with `TextRecognition.CRImageReaderError` code 1 on plain `intel-fork`,
though they passed earlier the same day: the build Mac's text recognition
refuses the x86_64 test process at times. Not a code regression; rerun later
or on Rosy. (Later the same day the full suite passed again, Vision included.) Follow-up: gate these tests on Vision being usable rather than
failing.


## 2026-12-01: cause of the intermittent gate hang, fixed

**Cause.** An off-main AppleScript stole the main queue's wake-up.
`swiftpm-testing-helper` never creates `NSApplication`. In such a process, a
script that is still running when the scripting component's active proc fires
(`delay`, or a long loop) calls Carbon's `WaitNextEvent` on the script thread.
That thread then waits on the **same Mach port set as the main run loop**, which
contains libdispatch's main-queue port. If it receives the wake-up, it drops it
(it is not the main thread). The queue is already marked non-empty, so
libdispatch never sends another: every later `@MainActor` job and
`DispatchQueue.main.async` block waits forever, the main thread sleeps in
`CFRunLoopRun`, and the process idles at 0% CPU.

**Why it showed up far from the cause.** The scripts run in the early
`AppleScriptExecutor mapping` suite ("heartbeat: a watchdog-abandoned run …"
runs `delay 1`). Nonisolated synchronous tests don't need the main queue under
`--no-parallel`, so the run went on for hundreds of tests and stopped at the next
`@MainActor` one (`BackgroundTaskAgentGroupCloseTests`). It needs a main-queue
wake-up to arrive while the script thread is in its event wait, so it is
intermittent. In the captured full-prefix wedges the oldest stranded job was the
`MainActor.run` in `SystemPermissionService.refreshAllPermissions()`. Load
probably moves such jobs into that window (inferred, not measured). The
2026-11-18 "avatar test" stop was most likely the same hang: without a pty the
log is block-buffered and ends before the real stall point (seen in a repro).
The 2026-10-29 hang in the AppleScript suites fits too, but was not rechecked.
The executor's main-run-loop heartbeat does not prevent it: a timer wakes the
run loop but does not resend the dispatch message.

**Evidence.** In stalled test processes the main queue was `dirty` with queued
jobs, its port held 0 messages, and `DispatchQueue.global`, detached tasks and
`CFRunLoopPerformBlock` still ran. Sending the empty wake-up message by hand
drained the queue and the run passed. A standalone program (async main left in
`CFRunLoopRun`, `NSAppleScript` `delay 1` on a background queue, no test code)
wedged every time, with the script thread in `AEDefaultActiveProc` →
`WaitNextEvent` → `RunCurrentEventLoopInMode` on the main thread's port set.
With `NSApplication.shared` created first it did not wedge (20 of 20 rounds),
and with the fix the test's script thread was not seen waiting on that set
(4 runs, 3 snapshots each). Under `NSApplication.run()`, as in the app, it did not wedge
(5 and 8 rounds), so app users were not affected. Only `delay` and a compute
loop were tried, on macOS 27.2 arm64; Ventura was not tested.

**Reproduce (without the fix).**
`'AppleScriptExecutorMappingTests|BackgroundTaskAgentGroupCloseTests'` stalled
naturally on the third try (24 tests, about 10 s per pass).

**Fix.** `AppleScriptExecutor.run` and `compileCheck` create
`NSApplication.shared` on the main thread before the first script. Regression
test: "the main queue stays served while a script runs off main"; without the
fix it failed 4 of 4 times in its final form when run alone (an earlier version
with slower pings passed by luck). Any new code or test that runs
`NSAppleScript`/`OSAScript` off main must go through the executor, or create
`NSApplication` first. The watchdog and the exclude-and-run-alone workaround
(2026-11-19) should no longer be needed for this test; keep the watchdog.

**If a run idles again**, sample it, then check whether the main queue is the
problem: from inside the process, `DispatchQueue.main.debugDescription` showing
`dirty` while the main thread sleeps, and a message count of 0 on
`_dispatch_get_main_queue_port_4CF()`, is a lost wake-up; look for a second
thread waiting on the main run loop's port set. The 2026-11-27 stall in
`HarnessTokenHTTPTests.revokedOrTamperedTokensAreRefused…` came after the
group-close suite had passed and is not explained by this note.

**The gate runs arm64.** With Xcode 27.2 (Swift 6.4.2),
`arch -x86_64 /usr/bin/swift test` without `--arch x86_64` builds arm64
products and runs the arm64-only `swiftpm-testing-helper` (log line
`Target Platform: arm64e-apple-macos14.0`). The hang is not a Rosetta effect,
and a passing gate says nothing about x86_64 behaviour.

## 2026-12-01: the task ledger lives in `scheduler.sqlite` (`W-task-queue`)

`SchedulerDatabase` is now at schema v2 and also holds `tasks` and
`task_events` (`UPSTREAM_SYNC.md`, "Task queue, 2026-12-01"). Rules for tests:

- Never open `SchedulerDatabase.shared` or call `TaskStore.shared.start()` /
  `track` in a test (reading `TaskStore.shared` for a badge is harmless: it
  only reads UserDefaults until started). Build
  `SchedulerDatabase()` + `openInMemory()` and
  `TaskStore(database:defaults:opensDatabase: false)` with a private
  `UserDefaults(suiteName:)` (see `Tests/Task/TaskLedgerTests.swift`), and an
  isolated manager with `BackgroundTaskManager.makeForTesting(ledger:)`.
- `BackgroundTaskManager`'s `ledger` is nil in a test process, so existing
  suites that dispatch through `.shared` or `makeForTesting()` never touch the
  database. A new suite that needs the ledger injects one; a test that opens
  the file-backed database would write `~/.osaurus/scheduler.sqlite`.
- The pause / max-waiting policy is in UserDefaults
  (`ai.osaurus.tasks.queuePolicy.v1`); a test that used
  `UserDefaults.standard` would leave the queue paused on the dev Mac.

## Vision OCR tests fail on the build Mac, 2026-12-02

From ~15:30 the OCR tests (`ComputerUseEvidencePackTests` cloud-vision cases, `FileReadImageAndFormatContractTests.imageBecomesOCRTextForTextOnlyModels`, `IntelRichFolderFormatsTests` OCR case, `PerceptionTests` OCR cases) failed with `TextRecognition.CRImageReaderError code 1`, alone and in full runs, on every branch including `42cec9bb9` whose code had passed earlier that day. Vision OCR in a plain `swift` script worked. **Cause: the test helper's compiled-model cache `~/Library/Caches/swiftpm-testing-helper/com.apple.e5rt.e5bundlecache/<OS build>/` held empty (0 B) model folders.** Fix: move that folder aside (it is the test runner's cache, not Osaurus data) and re-run; it rebuilds (~136 KB) and the 29 OCR tests pass. Disk space was not the cause (17 GB free). If those OCR tests are the only new failures, check this cache first.


## LocalAuthentication and the pasteboard in tests, 2026-12-03

`CredentialReveal` (Keys Show / Copy) goes through two seams: `CredentialPasteboard` (tests pass a fake) and `CredentialReveal.makeContext` (tests pass a stub `LAContext`). With no stub installed and `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1`, `authenticate` / `confirmOwner` return false instead of opening a system prompt. The unified credential store is OFF in test processes unless a test binds `UnifiedCredentials.withEnabledForTesting` with `CredentialStore._withIsolatedStoreForTesting`. Agents sharing the session scratchpad must use unique output file names (two agents both wrote `gate2.out`); the gate log `/tmp/osaurus-gate/test-<label>.log` is the source of truth.

## 2026-12-14: keychain reads hung the pairing tests

**What happened.** A full gate run stopped at the `rc=124` timeout. `IntelHTTPPairingTests.hello_saysWhetherACodeIsShowing` was the cause:
- `MobilePairingService.cancelCode()` calls `APIKeyManager.delete`.
- That calls `ensureLoadedFromKeychain()`, which calls `SecItemCopyMatching` on the user's real `api-keys` item.
- The call blocked inside securityd's decrypt, apparently waiting on a Keychain prompt, even with `kSecUseAuthenticationUISkip`.

`APIKeyManager`, `RevocationStore` and `WhitelistStore` skipped Keychain **writes** under `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS`, but not the **read** on load. The suite used to pass, so the item probably first appeared, or got an access list that prompts, when the installed 1.x app ran on the build Mac.

**What was done.**
- Fixed in `210f842dc`: all three `load` paths now return early under the flag.
- The hung test process was killed straight away.
- The identity item's `mdat` was unchanged (`20261009125011Z`), so nothing was written.

**Rules.**
- A test-mode guard must cover reads as well as writes.
- If a gate run times out, `sample` the test process before rerunning it. A stack ending in `SecItemCopyMatching` means a store with no read guard: kill the process and add the guard.

## 2026-12-15: in-process guard (#3769)

Tests no longer depend only on the gate's environment. `TestProcessIsolation` (in `OsaurusRepository/`) detects a test process (`XCTestCase` class present or a `.xctest` process name, plus the existing checks) and then: the Keychain is off even without `OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS`; `ConfigDiskWriter` and `EncryptedSQLiteOpener` refuse paths under the real `~/.osaurus` and `~/.osaurus-spaces`; `ToolsPaths.root()` and `SpaceRegistry.directory()` fall back to a per-process temp path; `OsaurusPaths.root()` still `fatalError`s with no override root. Opt-outs exist (`OSAURUS_TESTS_USE_REAL_KEYCHAIN=1`, `OSAURUS_TESTS_USE_REAL_ROOT=1`); never set them in the gate. Keep the gate, the temp root and the mdat check anyway: the guard is a second line, not a replacement.

## Waiting for a run (2026-12-31)

Don't wait with `until grep -q "live hits" <gate output>; do sleep …; done`. In Claude Code's shell `grep` is a wrapper that
skips files it takes for binary, and the gate's output is one, so the loop never ends although the run passed (11 such loops
were left over in one day). `until ! pgrep -f "gate.sh …"` never ends either: it finds itself. Start the gate itself as the
background command and read the result when it exits. To search its output or log, use `/usr/bin/grep -a`.
