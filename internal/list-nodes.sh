#!/bin/bash
# Usage: ./internal/list-nodes.sh SUBSCRIPTION_NAME
# Lists node names only; does not print node definitions.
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
sub="${1:-}"
[ -n "$sub" ] || die "Usage: ./list-nodes.sh SUBSCRIPTION_NAME"
matches="$(mktemp)"
resolve_subscription "$sub" > "$matches" || true
[ -s "$matches" ] || { rm -f "$matches"; die "Subscription not found: $sub"; }
failed=0
while IFS=$'\t' read -r uid sname file flag; do
  echo "# ${sname}  uid=${uid}  file=${file}  ${flag}"
  if ! "$PYTHON" "$LIB/extract_node.py" --file "$CLASH_PROFILES/$file" --list-names; then
    failed=1
  fi
  echo
done < "$matches"
rm -f "$matches"
# Sync the snapshot and detect renames (re-read the latest subscriptions; do not rely on a stale cache)
set +e
delta="$(refresh_nodes_now 2>/dev/null)"
set -e
if [ -n "$delta" ] && ! printf '%s' "$delta" | grep -q "No nodes were added, removed, or renamed"; then
  echo "# Changes since the last snapshot:"
  printf '%s\n' "$delta"
fi
[ "$failed" = "0" ] || exit 2
