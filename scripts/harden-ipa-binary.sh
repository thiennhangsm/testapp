#!/usr/bin/env bash
# Strip debug symbols and verify secrets are not present as cleartext in the shipped binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${1:-$ROOT/dist-ci/Payload/KratiusProc.app/KratiusProc}"
MARKERS="${ROOT}/scripts/.ipa-leak-markers.txt"

if [[ ! -f "$BIN" ]]; then
  echo "Missing binary: $BIN" >&2
  exit 1
fi

echo "== Harden binary ($(basename "$BIN")) =="

if command -v strip >/dev/null 2>&1; then
  # -x removes local symbols; keeps enough structure for ldid/codesign.
  strip -x "$BIN" 2>/dev/null || strip "$BIN" 2>/dev/null || true
  echo "OK: strip applied"
else
  echo "WARNING: strip not found — skipping symbol strip." >&2
fi

if [[ ! -f "$MARKERS" ]]; then
  echo "Run scripts/generate-obfuscated-secrets.py first (missing $MARKERS)." >&2
  exit 1
fi

while IFS= read -r needle || [[ -n "$needle" ]]; do
  [[ -z "$needle" ]] && continue
  if strings "$BIN" 2>/dev/null | grep -Fq "$needle"; then
    echo "FAIL: cleartext secret still in binary (len=${#needle}). Re-run secret generation and rebuild." >&2
    exit 1
  fi
done <"$MARKERS"

if strings "$BIN" 2>/dev/null | grep -Fq 'api.telegram.org'; then
  echo "FAIL: api.telegram.org URL in binary — use server ios-notify relay only." >&2
  exit 1
fi

echo "OK: no known secret markers in strings(1) output"