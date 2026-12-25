#!/bin/bash
# Read-only check of a configured profile's local files, Script.js marker block, listening port, HTTPS exit IP, and MV3 extension status.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../setup.sh" ]; then
  ROOT="$(cd "$HERE/.." && pwd)"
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

TARGET_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --account|--id) TARGET_ID="${2:-}"; shift 2 ;;
    --no-network-check) TOOLKIT_NO_NETWORK_CHECK=1; export TOOLKIT_NO_NETWORK_CHECK; shift ;;
    --noninteractive) TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_NONINTERACTIVE; shift ;;
    --skip-prompt) TOOLKIT_SKIP_PROMPT=1; export TOOLKIT_SKIP_PROMPT; shift ;;
    --test-mode) TOOLKIT_TEST_MODE=1; TOOLKIT_SKIP_PROMPT=1; TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_TEST_MODE TOOLKIT_SKIP_PROMPT TOOLKIT_NONINTERACTIVE; shift ;;
    -h|--help)
      echo "Usage: double-click Verify-Setup.command, or ./internal/verify-setup.sh [--account ACCOUNT_ID|EMAIL] [--no-network-check]"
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
  [ -n "$resolved" ] || die "Profile \"${TARGET_ID}\" was not found. Pass a signed-in email, profile directory, or account id."
  TARGET_ID="$resolved"
else
  targets="$(mktemp)"
  list_verify_targets | awk 'NF && !seen[$1]++' > "$targets"
  if [ ! -s "$targets" ]; then
    rm -f "$targets"
    die "There is no configured profile to verify yet. Run ./setup.sh or Install-New-Account.command first."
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
    chosen="$(ask_list_safe "Verify setup" "Choose the Chrome profile to verify (read-only check):" "$labels")" || { rm -f "$targets" "$labels"; die "Cancelled"; }
    TARGET_ID="$(awk -F '\t' -v c="$chosen" '{label=$2 "  [" $1 "]"; if (label==c || $1==c || $2==c) {print $1; exit}}' "$targets")"
    rm -f "$labels"
  fi
  rm -f "$targets"
  [ -n "$TARGET_ID" ] || die "Could not recognize the selected profile."
fi

echo "Read-only verification for profile: ${TARGET_ID}"
verify_and_announce "$TARGET_ID" status
