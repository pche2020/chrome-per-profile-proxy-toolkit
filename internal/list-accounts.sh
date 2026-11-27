#!/bin/bash
# List accounts already configured by this toolkit (no secrets).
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
"$PYTHON" - <<PY
import json, re
from pathlib import Path
accounts = Path("$ACCOUNTS")
script = Path("$SCRIPT_LIVE")
text = script.read_text(encoding="utf-8") if script.is_file() else ""
print("id\tChrome profile\tSubscription\tNode\tPort\tPresent in Script.js")
metas = list(accounts.glob("*/internal/meta.json")) + list(accounts.glob("*/内部/meta.json")) + list(accounts.glob("*/meta.json"))
seen = set()
for meta in sorted(metas):
    acc = meta.parent.parent.name if meta.parent.name in ("internal", "内部") else meta.parent.name
    if acc in seen or not meta.is_file():
        continue
    seen.add(acc)
    m = json.loads(meta.read_text(encoding="utf-8"))
    aid = m.get("id") or acc
    present = "yes" if re.search(r"^// >>> chrome-dedicated:" + re.escape(aid) + r"\s*$", text, re.M) else "no"
    row = [aid, m.get("chrome_profile_name") or "", m.get("subscription_name") or "",
           m.get("node_name") or "", str(m.get("port") or ""), present]
    print("\t".join(str(x).replace("\t"," ").replace("\n"," ") for x in row))
PY
