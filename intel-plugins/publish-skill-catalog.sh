#!/bin/bash
# Check and minisign-sign the Intel skill catalog
# (`skills/skill-catalog.json` in the plugin repo; upstream #3761, Intel's
# signed-index adaptation, see `Services/Skill/SkillCatalog.swift`).
#
# Run it against YOUR checkout of the plugin repo, then review and push that
# checkout yourself:
#
#   intel-plugins/publish-skill-catalog.sh ~/Developer/osaurus-intel-plugins
#
# It:
#   1. checks the index against the rules the app applies (version 1; repo,
#      path, commit and sha256 shapes; size limits; no duplicates) and refuses
#      any entry with `runsCode` other than false;
#   2. downloads each SKILL.md at its pinned commit and checks its SHA-256
#      and `name` (skipped with OFFLINE=1);
#   3. signs the index with minisign (legacy Ed25519, the format Osaurus
#      checks; minisign asks for your key's password) and verifies the
#      signature before putting `skill-catalog.json.minisig` next to it.
#
# The app trusts the signature and `runsCode`; it never looks at the skill's
# folder. Before adding or re-pinning an entry, open the folder at that commit
# and check that it holds only SKILL.md (and a LICENSE or README), and read
# the SKILL.md: agents will follow it.
#
# Environment (all optional):
#   MINISIGN_KEY   secret key  (default ~/.minisign/osaurus-intel-plugins.key)
#   MINISIGN_PUB   public key  (default ~/.minisign/osaurus-intel-plugins.pub)
#   OFFLINE        1 = don't download and compare the SKILL.md files
#   DRY_RUN        1 = do the checks only: no signing, nothing written

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TRUST="$HERE/../Packages/OsaurusCore/Resources/SkillCatalog/skill-catalog-trust.json"
REPO="${1:?Usage: $0 <path to your osaurus-intel-plugins checkout>}"
REPO="$(cd "$REPO" && pwd)"
INDEX="$REPO/skills/skill-catalog.json"
MINISIGN_KEY="${MINISIGN_KEY:-$HOME/.minisign/osaurus-intel-plugins.key}"
MINISIGN_PUB="${MINISIGN_PUB:-$HOME/.minisign/osaurus-intel-plugins.pub}"
OFFLINE="${OFFLINE:-0}"
DRY_RUN="${DRY_RUN:-0}"

fail() { echo "✗ $*" >&2; exit 1; }

[ -f "$INDEX" ] || fail "no index at $INDEX"
[ -f "$TRUST" ] || fail "no trust file at $TRUST"
if [ "$DRY_RUN" != "1" ]; then
  command -v minisign >/dev/null || fail "'minisign' not found. (brew install minisign)"
  [ -f "$MINISIGN_KEY" ] || fail "secret key not found at $MINISIGN_KEY (see docs/INTEL_PLUGIN_PUBLISHING.md)."
  [ -f "$MINISIGN_PUB" ] || fail "public key not found at $MINISIGN_PUB."
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The app only accepts signatures from the key it was built with.
if [ -f "$MINISIGN_PUB" ]; then
  pubkey="$(sed -n 2p "$MINISIGN_PUB" | tr -d '[:space:]')"
  bundled="$(/usr/bin/python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["minisignPublicKey"])' "$TRUST")"
  [ "$pubkey" = "$bundled" ] \
    || fail "$MINISIGN_PUB is not the key bundled with the app ($TRUST)."
fi

# Sign exactly the bytes that were checked.
cp "$INDEX" "$WORK/skill-catalog.json"

echo "→ Checking $INDEX"
/usr/bin/python3 -I - "$WORK/skill-catalog.json" "$OFFLINE" <<'PY'
import hashlib, json, re, subprocess, sys

index_path, offline = sys.argv[1], sys.argv[2] == "1"
MAX_INDEX, MAX_SKILL = 2_000_000, 256_000

def fail(message):
    sys.exit("✗ " + message)

def matches(pattern, value):
    return isinstance(value, str) and re.fullmatch(pattern, value) is not None

def is_path(value):
    if not isinstance(value, str) or not value or len(value) > 300:
        return False
    return all(s not in (".", "..") and matches(r"[A-Za-z0-9_.-]+", s) for s in value.split("/"))

def slug(name):
    # Same steps as Skill.agentSkillsSlug.
    s = name.lower().replace(" ", "-").replace("_", "-")
    s = "".join(c for c in s if c.isalnum() or c == "-")
    return s.replace("--", "-").strip("-")

with open(index_path, "rb") as f:
    raw = f.read()
if len(raw) > MAX_INDEX:
    fail("the index is larger than the app reads")
try:
    index = json.loads(raw.decode("utf-8"))
except ValueError as error:
    fail(f"the index is not valid JSON: {error}")

if not isinstance(index, dict) or type(index.get("version")) is not int or index["version"] != 1:
    fail("version must be 1")
if not isinstance(index.get("generatedAt", ""), str):
    fail("generatedAt must be a string")
entries = index.get("entries")
if not isinstance(entries, list) or not entries:
    fail("entries must be a non-empty list")

seen_ids, seen_names = set(), set()
for number, entry in enumerate(entries, 1):
    if not isinstance(entry, dict):
        fail(f"entry {number} is not an object")
    where = f"entry {number} ({entry.get('name', '?')})"
    for key in ("repo", "path", "name", "summary", "publisher", "commit", "sha256"):
        if not isinstance(entry.get(key), str) or not entry[key].strip():
            fail(f"{where}: {key} is missing")
    for key in ("category", "license"):
        if key in entry and not isinstance(entry[key], str):
            fail(f"{where}: {key} must be a string")
    keywords = entry.get("keywords")
    if not isinstance(keywords, list) or not all(isinstance(k, str) for k in keywords):
        fail(f"{where}: keywords must be a list of strings")
    if entry.get("runsCode") is not False:
        fail(f"{where}: runsCode must be false (Intel never adds skills that run code)")
    if not matches(r"[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}", entry["repo"]) or ".." in entry["repo"]:
        fail(f"{where}: repo must be owner/name")
    if not is_path(entry["path"]):
        fail(f"{where}: path must be a plain folder path")
    if not matches(r"[0-9a-f]{40}", entry["commit"]):
        fail(f"{where}: commit must be a full 40-character lowercase SHA")
    if not matches(r"[0-9a-f]{64}", entry["sha256"]):
        fail(f"{where}: sha256 must be 64 lowercase hex characters")
    entry_id = entry["repo"].lower() + "/" + entry["path"]
    if entry_id in seen_ids or slug(entry["name"]) in seen_names:
        fail(f"{where}: listed twice")
    seen_ids.add(entry_id)
    seen_names.add(slug(entry["name"]))

    if offline:
        print(f"  ✓ {entry['name']} (shape only, OFFLINE)")
        continue
    url = f"https://raw.githubusercontent.com/{entry['repo']}/{entry['commit']}/{entry['path']}/SKILL.md"
    result = subprocess.run(
        ["curl", "-fsS", "--proto", "=https", "--max-time", "30", "--max-filesize", str(MAX_SKILL), url],
        capture_output=True)
    if result.returncode != 0:
        fail(f"{where}: could not download {url}: {result.stderr.decode(errors='replace').strip()}")
    content = result.stdout
    if len(content) > MAX_SKILL:
        fail(f"{where}: SKILL.md is larger than the app allows")
    digest = hashlib.sha256(content).hexdigest()
    if digest != entry["sha256"]:
        fail(f"{where}: SKILL.md hashes to {digest}, the index says {entry['sha256']}")
    parts = content.decode("utf-8", errors="replace").split("---", 2)
    found = re.search(r"^name:[ \t]*[\"']?([^\"'\r\n]+)", parts[1] if len(parts) == 3 else "", re.M)
    if not found or slug(found.group(1).strip()) != slug(entry["name"]):
        fail(f"{where}: the SKILL.md's name doesn't match the listed name")
    print(f"  ✓ {entry['name']} {entry['commit'][:12]} ({len(content)} bytes)")
print(f"  {len(entries)} entries OK")
PY

if [ "$DRY_RUN" = "1" ]; then
  echo "✅ Dry run done: checks passed, nothing signed or written."
  exit 0
fi

# Legacy (non-prehashed) signature, the same flags as publish-signed.sh:
# Osaurus verifies Ed25519 over the bytes.
minisign -S -l -s "$MINISIGN_KEY" -m "$WORK/skill-catalog.json" -x "$WORK/skill-catalog.json.minisig" \
  -t "osaurus skill catalog $(date -u +%Y-%m-%d)"
algo="$(sed -n 2p "$WORK/skill-catalog.json.minisig" | base64 -D 2>/dev/null | head -c 2)"
[ "$algo" = "Ed" ] || fail "signature is prehashed ('$algo'); Osaurus needs legacy 'Ed'. Update minisign."
minisign -V -q -p "$MINISIGN_PUB" -m "$WORK/skill-catalog.json" -x "$WORK/skill-catalog.json.minisig" \
  || fail "signature didn't verify with $MINISIGN_PUB"
cmp -s "$INDEX" "$WORK/skill-catalog.json" || fail "the index changed while it was being signed; run again."
cp "$WORK/skill-catalog.json.minisig" "$INDEX.minisig"

echo ""
echo "✅ Signed: $INDEX.minisig"
echo "   Next: review the changes (git -C \"$REPO\" status; git -C \"$REPO\" diff),"
echo "   then commit skills/skill-catalog.json and skills/skill-catalog.json.minisig"
echo "   together and push the plugin repo yourself."
echo "   Any later edit to the index needs a new signature."
