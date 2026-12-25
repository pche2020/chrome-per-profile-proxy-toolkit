#!/bin/bash
# Re-read every current subscription, show only the delta since the last snapshot, and auto-update a configured account if its node was renamed within its subscription.
# Does not replace Script.js as a whole, does not restart Clash, and does not print node credentials.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -f "$HERE/../Install-New-Account.command" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../使用说明.md" ]; then
  cd "$HERE/.."
else
  cd "$HERE"
fi
export TOOLKIT_ROOT="$(pwd)"
# shellcheck source=/dev/null
if [ -f "$TOOLKIT_ROOT/internal/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"
elif [ -f "$TOOLKIT_ROOT/内部/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/内部/lib/toolkit.sh"
else
  source "$TOOLKIT_ROOT/lib/toolkit.sh"
fi
need_macos
need_tools
SHOW_ALL=0
DRY_RUN=0
JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --all|--show-all) SHOW_ALL=1 ;;
    --dry-run|--no-apply) DRY_RUN=1 ;;
    --json) JSON_OUT=1 ;;
  esac
done
extra=""
[ "$SHOW_ALL" = "1" ] && extra="$extra --show-all"
[ "$DRY_RUN" = "1" ] && extra="$extra --dry-run"
[ "$JSON_OUT" = "1" ] && extra="$extra --json"

mkdir -p "$TOOLKIT_ROOT/state/node-snapshots" "$TOOLKIT_ROOT/internal/node-snapshots"
chmod 700 "$TOOLKIT_ROOT/state" "$TOOLKIT_ROOT/state/node-snapshots" 2>/dev/null || true
ERR_LOG="$TOOLKIT_ROOT/state/node-snapshots/last-refresh.err"
set +e
out="$(refresh_nodes_now "$extra" 2>"$ERR_LOG")"
rc=$?
set -e
if [ -s "$ERR_LOG" ]; then
  cat "$ERR_LOG" >&2
fi
[ "$rc" = "0" ] || die "Failed to refresh nodes."
echo "$out"
if skip_interactive || [ "$DRY_RUN" = "1" ] || [ "$JSON_OUT" = "1" ]; then
  exit 0
fi
title="Refresh nodes"
if printf '%s' "$out" | grep -q "Click the current subscription on the Clash Verge profiles page"; then
  title="Renamed nodes were updated; click the current subscription"
fi
notify "$title" "${out}

This is a local refresh; no assistant is involved. To preview changes without writing, pass --dry-run; to see the full list, pass --all."
