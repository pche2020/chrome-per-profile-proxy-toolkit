#!/bin/bash
# One-click restore: close the dedicated listener for only the selected Chrome profile. Does not replace Script.js as a whole.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
if [ -f "$HERE/../GUIDE.md" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../setup.sh" ]; then
  ROOT="$(cd "$HERE/.." && pwd -P)"
else
  ROOT="$HERE"
fi
export TOOLKIT_ROOT="$ROOT"
# shellcheck source=/dev/null
if [ -f "$ROOT/internal/lib/toolkit.sh" ]; then
  source "$ROOT/internal/lib/toolkit.sh"
else
  source "$ROOT/lib/toolkit.sh"
fi

ORIG_ARGS=("$@")
TARGET_ID=""
DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --account|--id) TARGET_ID="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; TOOLKIT_DRY_RUN=1; export TOOLKIT_DRY_RUN; shift ;;
    --noninteractive) TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_NONINTERACTIVE; shift ;;
    --skip-prompt) TOOLKIT_SKIP_PROMPT=1; export TOOLKIT_SKIP_PROMPT; shift ;;
    --test-mode) TOOLKIT_TEST_MODE=1; TOOLKIT_SKIP_PROMPT=1; TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_TEST_MODE TOOLKIT_SKIP_PROMPT TOOLKIT_NONINTERACTIVE; shift ;;
    -h|--help)
      echo "Usage: double-click Restore-Selected-Account.command, or ./internal/restore-selected-account.sh [--account ACCOUNT_ID] [--dry-run]"
      exit 0
      ;;
    *) die "Unknown argument: $1" ;;
  esac
done

need_macos
need_tools

if [ "$DRY_RUN" != "1" ] && [ "${TOOLKIT_LOCK_WRAPPED:-}" != "1" ] && [ "${TOOLKIT_LOCK_HELD_ROOT:-}" != "$TOOLKIT_ROOT" ]; then
  exec "$PYTHON" "$LIB/file_lock.py" --toolkit-root "$TOOLKIT_ROOT" -- "$0" "${ORIG_ARGS[@]}"
fi

list_restore_targets() {
  "$PYTHON" - <<PY
import json
from pathlib import Path
accounts = Path("$ACCOUNTS")
seen = set()
metas = list(accounts.glob("*/internal/meta.json")) + list(accounts.glob("*/meta.json"))
for meta in metas:
    if not meta.is_file():
        continue
    acc = meta.parent.parent.name if meta.parent.name == "internal" else meta.parent.name
    if acc in seen:
        continue
    seen.add(acc)
    try:
        m = json.loads(meta.read_text(encoding="utf-8"))
    except Exception:
        m = {}
    aid = m.get("id") or acc
    name = m.get("chrome_profile_name") or aid
    pdir = m.get("chrome_profile_dir") or ""
    label = f"{name} ({pdir})" if pdir else name
    print("%s\t%s" % (aid, label))
PY
}

restore_one() {
  local id="$1"
  local resolved
  resolved="$(find_account_id "$id" || true)"
  [ -n "$resolved" ] || die "No configuration was found for profile: $id"
  account_disable "$resolved"
}

targets="$(mktemp)"
list_restore_targets | awk 'NF && !seen[$1]++' > "$targets"
if [ ! -s "$targets" ]; then
  rm -f "$targets"
  die "There is no configured profile to restore yet. Run ./setup.sh or Install-New-Account.command first."
fi

if [ -z "$TARGET_ID" ]; then
  if skip_interactive; then
    rm -f "$targets"
    die "In non-interactive mode, pass --account ACCOUNT_ID"
  fi
  labels="$(mktemp)"
  awk -F '\t' '{print $2 "  [" $1 "]"}' "$targets" > "$labels"
  chosen="$(ask_list_safe "Restore default networking" "Choose the one Chrome profile to return to default system routing. Only this profile's dedicated port will be removed; all other profiles remain untouched." "$labels")" || { rm -f "$targets" "$labels"; die "Cancelled"; }
  TARGET_ID="$(awk -F '\t' -v c="$chosen" '{label=$2 "  [" $1 "]"; if (label==c || $1==c || $2==c) {print $1; exit}}' "$targets")"
  rm -f "$labels"
  [ -n "$TARGET_ID" ] || { rm -f "$targets"; die "Could not recognize the selected profile."; }
fi
rm -f "$targets"

restore_one "$TARGET_ID"
