#!/bin/zsh
# Print cosine for labelled related/unrelated pairs on potion-base-8M, to
# calibrate MemoryVectorFloors (IntelMemoryFusedRecall.swift).
# Usage: scripts/memory/cosine_probe.sh <dir with potion.f32, vocab.txt, meta.json>
# Runs ONE opt-in test through the safe gate (temp root, keychain off, lock).
# Never downloads a model; the directory is read-only input. Output lines
# start with COSINE_PROBE in /tmp/osaurus-gate/test-cosine-probe.log.
set -e
dir="${1:?usage: cosine_probe.sh <model dir>}"
[[ -f "$dir/potion.f32" && -f "$dir/vocab.txt" && -f "$dir/meta.json" ]] || { echo "not a converted potion-base-8M dir: $dir"; exit 1; }
here="$(cd "$(dirname "$0")/../.." && pwd)"
OSAURUS_COSINE_PROBE_DIR="$dir" REPO="$here" "$here/scripts/test/gate_pty.sh" cosine-probe 'IntelMemoryCosineProbeTests'
grep -a "COSINE_PROBE" /tmp/osaurus-gate/test-cosine-probe.log | sed 's/^.*COSINE_PROBE/COSINE_PROBE/'
