# Rosy build 86 short list (cut 2026-12-04)

Archive: `Osaurus-Intel-RC-1.0.62-86-2026-12-04.zip` (Desktop of the build Mac), SHA-256 `77447496c5536fd483b09df285f94cbfa2f8207ccea956e9599e402f86973a97`, from `dcc7588f2`. All build checks passed (x86_64, minos 13.0, Sparkle key match, codesign before/after unzip, CLI 1.0.62 (86), `mcp --tools` hits 5).

Build 86 = build 85 (all passed except A) plus the second Advanced-rows fix. If A passes, release 1.0.63 as build 87 (`BUILD_NUMBER=87 scripts/release/cut_intel_release.sh 1.0.63 "$(cat docs/RELEASE_NOTES_INTEL_1.0.63.md)"`, run by Renée: it signs with her Sparkle key).

- **A.** Settings > Conversation > Advanced: Expand Thinking While Streaming and Compact Long Chats Automatically are as tall as their text, with even space above and below; no text over a line.
- **B.** Quick glance: Settings > Privacy rows, and any other page with switches (General, Server), look the same as before (no new gaps).

## Rosy result (2026-12-04)

A passes (screenshot: every Advanced row as tall as its text, even spacing). Lesson recorded in `VENTURA_UI_GUIDELINES.md`. Release 1.0.63 approved by Renée.
