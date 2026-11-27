#!/bin/bash
# One-click restore: close the dedicated node for only the Chrome account you select. Does not replace Script.js as a whole.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../使用说明.md" ]; then
  ROOT="$(cd "$HERE/.." && pwd)"
else
  ROOT="$HERE"
fi
export TOOLKIT_ROOT="$ROOT"
# shellcheck source=/dev/null
if [ -f "$ROOT/internal/lib/toolkit.sh" ]; then
  source "$ROOT/internal/lib/toolkit.sh"
elif [ -f "$ROOT/内部/lib/toolkit.sh" ]; then
  source "$ROOT/内部/lib/toolkit.sh"
else
  source "$ROOT/lib/toolkit.sh"
fi

TARGET_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --account|--id) TARGET_ID="${2:-}"; shift 2 ;;
    --noninteractive) TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_NONINTERACTIVE; shift ;;
    --skip-prompt) TOOLKIT_SKIP_PROMPT=1; export TOOLKIT_SKIP_PROMPT; shift ;;
    --test-mode) TOOLKIT_TEST_MODE=1; TOOLKIT_SKIP_PROMPT=1; TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_TEST_MODE TOOLKIT_SKIP_PROMPT TOOLKIT_NONINTERACTIVE; shift ;;
    -h|--help)
      echo "Usage: double-click Restore-Selected-Account.command, or ./internal/restore-selected-account.sh [--account ACCOUNT_ID]"
      exit 0
      ;;
    *) die "Unknown argument: $1" ;;
  esac
done

list_restore_targets() {
  local disable_cmd
  disable_cmd="$(first_existing_file "$HPCJOEY_DIR/Disable-Restore-Defaults.command" "$HPCJOEY_DIR/关闭-恢复默认.command" 2>/dev/null || true)"
  if [ -d "$HPCJOEY_DIR" ] && [ -x "$disable_cmd" ]; then
    printf '%s\t%s\n' "hpcJoey" "hpcJoey (separate folder; only this account is closed)"
  fi
  "$PYTHON" - <<PY
import json
from pathlib import Path
accounts = Path("$ACCOUNTS")
seen = set()
metas = list(accounts.glob("*/internal/meta.json")) + list(accounts.glob("*/内部/meta.json")) + list(accounts.glob("*/meta.json"))
for meta in metas:
    if not meta.is_file():
        continue
    acc = meta.parent.parent.name if meta.parent.name in ("internal", "内部") else meta.parent.name
    if acc in seen:
        continue
    seen.add(acc)
    try:
        m = json.loads(meta.read_text(encoding="utf-8"))
    except Exception:
        m = {}
    aid = m.get("id") or acc
    name = m.get("chrome_profile_name") or aid
    print("%s\t%s" % (aid, name))
PY
}

restore_one() {
  local id="$1"
  if [ "$id" = "hpcJoey" ]; then
    local disable_cmd
    disable_cmd="$(first_existing_file "$HPCJOEY_DIR/Disable-Restore-Defaults.command" "$HPCJOEY_DIR/关闭-恢复默认.command")"
    [ -x "$disable_cmd" ] || die "Could not find the hpcJoey disable script: $disable_cmd"
    if [ "${TOOLKIT_TEST_MODE:-}" = "1" ]; then
      echo "Test mode: the real hpcJoey disable script will not be run. It would have been: $disable_cmd"
      return 0
    fi
    exec "$disable_cmd"
  fi
  [ -f "$(account_meta_path "$id")" ] || die "No configuration was found for account: $id"
  account_disable "$id"
}

targets="$(mktemp)"
list_restore_targets | awk 'NF && !seen[$1]++' > "$targets"
if [ ! -s "$targets" ]; then
  rm -f "$targets"
  die "There is no account to restore yet. Run Install-New-Account first."
fi

if [ -z "$TARGET_ID" ]; then
  if skip_interactive; then
    rm -f "$targets"
    die "In non-interactive mode, pass --account ACCOUNT_ID"
  fi
  labels="$(mktemp)"
  awk -F '\t' '{print $2 "  [" $1 "]"}' "$targets" > "$labels"
  chosen="$(ask_list_safe "Restore defaults" "Choose the one Chrome account to restore to default networking. Only this account will be closed. Script.js will not be replaced as a whole, and other accounts will not be changed." "$labels")" || { rm -f "$targets" "$labels"; die "Cancelled"; }
  TARGET_ID="$(awk -F '\t' -v c="$chosen" '{label=$2 "  [" $1 "]"; if (label==c || $1==c || $2==c) {print $1; exit}}' "$targets")"
  rm -f "$labels"
  [ -n "$TARGET_ID" ] || { rm -f "$targets"; die "Could not recognize the selected account."; }
fi
rm -f "$targets"

restore_one "$TARGET_ID"
