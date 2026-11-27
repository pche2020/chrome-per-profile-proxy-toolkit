#!/bin/bash
# Read-only check that a configured account actually works: marker block, files, port, exit IP, and whether the extension is loaded and enabled.
# Does not edit Script.js, restart Clash, call the Clash API, or read Cookies / Login Data.
# Usage:
#   Double-click Verify-Setup.command
#   ./internal/verify-setup.sh --account ACCOUNT_ID|EMAIL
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
      echo "Usage: double-click Verify-Setup.command, or ./internal/verify-setup.sh [--account ACCOUNT_ID|EMAIL]"
      exit 0
      ;;
    *)
      if [ -z "$TARGET_ID" ]; then
        TARGET_ID="$1"
        shift
      else
        die "Unknown argument: $1"
      fi
      ;;
  esac
done

need_macos
need_tools

list_verify_targets() {
  local enable_cmd
  enable_cmd="$(first_existing_file "$HPCJOEY_DIR/Enable.command" "$HPCJOEY_DIR/开启.command" 2>/dev/null || true)"
  if [ -d "$HPCJOEY_DIR" ] && { [ -x "$enable_cmd" ] || [ -f "$enable_cmd" ] || [ -d "$HPCJOEY_DIR/chrome-extension" ]; }; then
    printf '%s\t%s\n' "hpcJoey" "hpcJoey (separate folder, port 17841)"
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
    email = m.get("chrome_gmail") or ""
    port = m.get("port") or ""
    label = name
    if email:
        label = "%s (%s)" % (name, email)
    if port:
        label = "%s, port %s" % (label, port)
    print("%s\t%s" % (aid, label))
PY
}

if [ -n "$TARGET_ID" ]; then
  resolved="$(find_account_id "$TARGET_ID" || true)"
  [ -n "$resolved" ] || die "Account \"${TARGET_ID}\" was not found. Use a Gmail address or an account id."
  TARGET_ID="$resolved"
else
  targets="$(mktemp)"
  list_verify_targets | awk 'NF && !seen[$1]++' > "$targets"
  if [ ! -s "$targets" ]; then
    rm -f "$targets"
    die "There is no account to verify yet. Run Install-New-Account first."
  fi
  if skip_interactive; then
    n="$(wc -l < "$targets" | tr -d ' ')"
    if [ "$n" = "1" ]; then
      TARGET_ID="$(cut -f1 "$targets" | head -n1)"
    else
      rm -f "$targets"
      die "In non-interactive mode, pass --account ACCOUNT_ID"
    fi
  else
    labels="$(mktemp)"
    awk -F '\t' '{print $2 "  [" $1 "]"}' "$targets" > "$labels"
    chosen="$(ask_list_safe "Verify setup" "Choose the Chrome account to verify. This is a read-only check; it will not enable or disable the node, and it will not change any files." "$labels")" || { rm -f "$targets" "$labels"; die "Cancelled"; }
    TARGET_ID="$(awk -F '\t' -v c="$chosen" '{label=$2 "  [" $1 "]"; if (label==c || $1==c || $2==c) {print $1; exit}}' "$targets")"
    rm -f "$labels"
  fi
  rm -f "$targets"
  [ -n "$TARGET_ID" ] || die "Could not recognize the selected account."
fi

echo "Read-only verification for account: ${TARGET_ID}"
verify_and_announce "$TARGET_ID" status
