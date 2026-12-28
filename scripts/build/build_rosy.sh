#!/usr/bin/env bash
set -euo pipefail

# Build a Rosy-ready Osaurus.app — the Intel fork, x86_64, ad-hoc signed for
# local install on Rosy (MacBook Retina 12-inch, 2017, Intel Core m3,
# MacBook10,1; macOS Ventura 13, which it supports natively — macOS 14+ would
# need OpenCore Legacy Patcher). The build Mac is a MacBook Air M4.
#
# The key difference from a dev build: this app carries
# `OsaurusCanonicalData = true` in its Info.plist, so it owns the canonical
# `~/.osaurus` instead of the dev-isolated `~/.osaurus-intel`. On Rosy the fork
# is the ONLY Osaurus, so there's no production install to protect.
#
# Usage:   VERSION=1.0.41 BUILD_NUMBER=42 scripts/build/build_rosy.sh
#          CONFIG=Release VERSION=1.0.41 BUILD_NUMBER=42 scripts/build/build_rosy.sh

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-Release}"
DERIVED="build/rosy-deploy"
: "${VERSION:?Set VERSION to the intended marketing version (for example 1.0.49)}"
: "${BUILD_NUMBER:?Set BUILD_NUMBER to the intended integer build number}"

[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || {
  echo "✗ VERSION must contain 2 or 3 numeric components (got '$VERSION')" >&2
  exit 2
}
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || {
  echo "✗ BUILD_NUMBER must be a positive integer (got '$BUILD_NUMBER')" >&2
  exit 2
}

echo "→ Building osaurus.app (Intel x86_64, $CONFIG)…"
# -skipPackagePluginValidation: swift-secp256k1 0.23.2 (which this fork pins so
# the project compiles under Swift 6.4 — see docs/UPSTREAM_SYNC.md) ships a
# SharedSourcesPlugin build-tool plugin. Xcode refuses to run an unvalidated
# plugin from the CLI, so without this flag the build dies at
# "Validate plug-in SharedSourcesPlugin" before compiling a single file.
xcodebuild \
  -workspace osaurus.xcworkspace \
  -scheme osaurus \
  -configuration "$CONFIG" \
  -arch x86_64 \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  -derivedDataPath "$DERIVED" \
  ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  build | tail -3

APP="$DERIVED/Build/Products/$CONFIG/osaurus.app"
[ -d "$APP" ] || { echo "✗ build product not found at $APP"; exit 1; }
PLIST="$APP/Contents/Info.plist"

# Killable out-of-process plugin host (`W-plugin-reliability` stage 2e-4;
# Services/Plugin/PluginProcessHost.swift), embedded in Contents/Helpers as
# upstream's Makefile does. Osaurus only uses it when the hidden
# `pluginProcessHostEnabled` setting is on (off by default, as upstream), so a
# failure here warns instead of stopping the build: plugins then simply stay
# in-process. Must run before the re-sign below (`--deep` signs the helper).
echo "→ Building plugin host helper (osaurus-plugin-host)…"
HELPER="$DERIVED/Build/Products/$CONFIG/osaurus-plugin-host"
if xcodebuild \
     -workspace osaurus.xcworkspace \
     -scheme osaurus-plugin-host \
     -configuration "$CONFIG" \
     -arch x86_64 \
     -skipPackagePluginValidation \
     -skipMacroValidation \
     -derivedDataPath "$DERIVED" \
     ONLY_ACTIVE_ARCH=NO \
     CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
     build | tail -3 && [ -x "$HELPER" ]; then
  mkdir -p "$APP/Contents/Helpers"
  cp "$HELPER" "$APP/Contents/Helpers/osaurus-plugin-host"
  chmod +x "$APP/Contents/Helpers/osaurus-plugin-host"
else
  echo "⚠ plugin host helper not built; plugins stay in-process (the default)."
fi

# The `osaurus` command-line tool, embedded as Contents/Helpers/osaurus the way
# upstream's build_arm64.sh does (Settings → Server → Command Line Tool links
# to it). Rosy builds up to 71 shipped without it (`W-cli-build` follow-up).
# A failure stops the build, as upstream: a missing CLI was the original bug.
# Must run before the re-sign below (`--deep` signs it).
echo "→ Building command-line tool (osaurus-cli)…"
CLI_SRC="$DERIVED/Build/Products/$CONFIG/osaurus-cli"
xcodebuild \
  -workspace osaurus.xcworkspace \
  -scheme osaurus-cli \
  -configuration "$CONFIG" \
  -arch x86_64 \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  -derivedDataPath "$DERIVED" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  build | tail -3
[ -x "$CLI_SRC" ] || { echo "✗ CLI binary not found at $CLI_SRC"; exit 1; }
mkdir -p "$APP/Contents/Helpers"
cp "$CLI_SRC" "$APP/Contents/Helpers/osaurus"
chmod +x "$APP/Contents/Helpers/osaurus"
# Built for macOS 13, the CLI loads Swift back-deployment libraries (for
# example libswiftCompatibilitySpan) through @rpath. The app carries them in
# Contents/Frameworks, which the standalone binary doesn't search: on Rosy
# build 72 it died with "Library not loaded". The build Mac's own /usr/lib/swift
# hides this, so it is checked below instead of by running the tool here.
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/Helpers/osaurus"
for helper in "$APP"/Contents/Helpers/*; do
  for lib in $(otool -L "$helper" | awk '$1 ~ /^@rpath\// {print $1}'); do
    [ -e "$APP/Contents/Frameworks/${lib#@rpath/}" ] \
      && otool -l "$helper" | grep -q "path @executable_path/../Frameworks " \
      || { echo "✗ $(basename "$helper") can't load $lib from Contents/Frameworks"; exit 1; }
  done
done

echo "→ Baking OsaurusCanonicalData = true (use ~/.osaurus on Rosy)…"
/usr/libexec/PlistBuddy -c "Set :OsaurusCanonicalData true" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :OsaurusCanonicalData bool true" "$PLIST"

# Re-sign with the stable self-signed identity (editing Info.plist invalidated
# the signature). A STABLE identity — not ad-hoc — is what makes macOS Keychain
# remember "Always Allow" across app updates: the keychain ACL pins to the
# signature's designated requirement, which for ad-hoc is the per-build cdhash
# (changes every build → re-prompts forever), but for this cert is a constant
# `identifier "com.dinoki.osaurus" and certificate leaf = H"<cert>"`.
# Create once with: scripts/build/make_signing_identity.sh
SIGN_IDENTITY="${OSAURUS_SIGN_IDENTITY:-Osaurus Intel Code Signing}"
echo "→ Re-signing with '$SIGN_IDENTITY'…"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"

echo ""
echo "✅ Rosy deploy build ready:"
echo "   $APP"
echo "   arch:      $(file "$APP/Contents/MacOS/osaurus" | sed 's/.*: //')"
echo "   helper:    $( [ -x "$APP/Contents/Helpers/osaurus-plugin-host" ] && file "$APP/Contents/Helpers/osaurus-plugin-host" | sed 's/.*: //' || echo "not embedded")"
echo "   cli:       $(file "$APP/Contents/Helpers/osaurus" | sed 's/.*: //')"
echo "   canonical:$(/usr/libexec/PlistBuddy -c 'Print :OsaurusCanonicalData' "$PLIST")"
echo ""
echo "Next: copy osaurus.app to Rosy's /Applications and launch it."
echo "On first run it will create + own ~/.osaurus (look for the log line:"
echo "  '[Osaurus] data root: isIntel=true canonical=true → ~/.osaurus')."
echo "If Gatekeeper blocks it: right-click → Open, or 'xattr -dr com.apple.quarantine osaurus.app'."
