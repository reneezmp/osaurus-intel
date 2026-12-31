#!/bin/zsh
# Launch an Intel dev build on the dev Mac without touching the live
# ~/.osaurus, its preferences, caches or keychain (docs/TEST_STORAGE_SAFETY.md,
# "Dev-Mac rule"). Build first with PRODUCT_BUNDLE_IDENTIFIER=com.dinoki.osaurus.intel-dev
# (see the comment at the end). Usage: scripts/test/run_dev_app.sh [path/to/osaurus.app]
# DEV_SEED=<folder> copies a ready-made setup into the temp data root first
# (scripts/test/dev-seed: a mock and a relay provider, and a QA Test agent).
# Quit the app normally; the script then runs the postflight checks and cleans up.
set -u
DEV_ID="com.dinoki.osaurus.intel-dev"
APP="${1:-build/intel-dev/Build/Products/Debug/osaurus.app}"
cd "$(dirname "$0")/../.." || exit 1
[[ -x "$APP/Contents/MacOS/osaurus" ]] || { echo "no app at $APP"; exit 1; }
APP_ABS="$(cd "$APP" && pwd)"
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
[[ "$id" == "$DEV_ID" ]] || { echo "refusing: bundle id is '$id', not $DEV_ID"; exit 1; }

INTEL_RUN_ROOT="$(mktemp -d /tmp/osaurus-intel-run.XXXXXX)"
if [[ -z "$INTEL_RUN_ROOT" || ! -d "$INTEL_RUN_ROOT" ]]; then echo "no temp root"; exit 1; fi
# Optional ready-made setup (providers/remote.json, agents/*.json; never keys).
if [[ -n "${DEV_SEED:-}" ]]; then cp -R "$DEV_SEED"/. "$INTEL_RUN_ROOT"/ || exit 1; fi
marker="$INTEL_RUN_ROOT/.marker"; touch "$marker"
mdat_before="$(security find-generic-password -s com.osaurus.account -a master-key 2>/dev/null | grep mdat)"

# Sparkle off for the dev domain: the dev build must never update itself.
defaults write "$DEV_ID" SUEnableAutomaticChecks -bool false
defaults write "$DEV_ID" SUAutomaticallyUpdate -bool false

echo "data root: $INTEL_RUN_ROOT  (keychain off, Sparkle off)"
echo "Quit the app (Cmd-Q) when done; cleanup runs after."
# Launched through LaunchServices (open), so the app is visible as a running
# app (computer-use tools can target it); --env passes the safety variables.
L=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$L" -f "$APP_ABS"
# OSAURUS_DRAWN_TRAFFIC_LIGHTS=1 before the script: use the window buttons and menu item of macOS 13 to 15.
open -n -W --env OSAURUS_TEST_ROOT="$INTEL_RUN_ROOT" --env OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS=1 \
  --env OSAURUS_DRAWN_TRAFFIC_LIGHTS="${OSAURUS_DRAWN_TRAFFIC_LIGHTS:-0}" \
  --stdout "${INTEL_RUN_ROOT}.log" --stderr "${INTEL_RUN_ROOT}.log" "$APP_ABS"
echo "app exited ($?)"
"$L" -u "$APP_ABS" 2>/dev/null

mdat_after="$(security find-generic-password -s com.osaurus.account -a master-key 2>/dev/null | grep mdat)"
[[ "$mdat_before" == "$mdat_after" ]] && echo "mdat unchanged" || echo "MDAT CHANGED: $mdat_before -> $mdat_after"
echo "files changed under ~/.osaurus while it ran (expect only the upstream app's own writes):"
find ~/.osaurus -newer "$marker" -type f -exec stat -f '%Sm %N' {} \; 2>/dev/null | head -20
rm -rf "$INTEL_RUN_ROOT"
defaults delete "$DEV_ID" >/dev/null 2>&1
rm -rf "$HOME/Library/Caches/$DEV_ID"
echo "cleaned up: temp root, $DEV_ID defaults and caches"

# Build command used (2026-11-26):
# xcodebuild -workspace osaurus.xcworkspace -scheme osaurus -configuration Debug \
#   -arch x86_64 -skipPackagePluginValidation -skipMacroValidation \
#   -derivedDataPath build/intel-dev ONLY_ACTIVE_ARCH=NO \
#   PRODUCT_BUNDLE_IDENTIFIER=com.dinoki.osaurus.intel-dev \
#   CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build
# Then give the resource bundle its own name back. With the app's name it
# loads pictures from the app's catalogue, and agents show a letter instead of
# their dino (2026-12-31; real builds don't pass PRODUCT_BUNDLE_IDENTIFIER):
# /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier osauruscore.OsaurusCore.resources" \
#   build/intel-dev/Build/Products/Debug/osaurus.app/Contents/Resources/OsaurusCore_OsaurusCore.bundle/Contents/Info.plist
