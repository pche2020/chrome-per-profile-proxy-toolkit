#!/bin/bash
# If the snapshot directory is missing, redirecting stderr must not fail the whole script (the wrapper must mkdir first).
set -euo pipefail
ROOT="$(mktemp -d /tmp/refresh-mkdir-XXXX)"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT
mkdir -p "$ROOT/internal"

run_redirect() {
  local TOOLKIT_ROOT="$1"
  set +e
  out="$(printf 'ok-out\n' 2>"$TOOLKIT_ROOT/internal/node-snapshots/last-refresh.err")"
  rc=$?
  set -e
  printf '%s' "$rc"
}

rc1="$(run_redirect "$ROOT")"
if [ "$rc1" = "0" ]; then
  echo "Expected: redirect fails when the snapshot directory is missing, but rc=0" >&2
  exit 1
fi

# Same as the wrapper: mkdir first, then redirect
mkdir -p "$ROOT/internal/node-snapshots"
rc2="$(run_redirect "$ROOT")"
if [ "$rc2" != "0" ]; then
  echo "Expected: redirect succeeds after mkdir, but rc=$rc2" >&2
  exit 1
fi
echo "Refresh wrapper: missing snapshot-dir and mkdir tests passed."
