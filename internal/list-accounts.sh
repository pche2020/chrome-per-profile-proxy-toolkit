#!/bin/bash
# Aligned status panel of configured profiles, dedicated ports, Script.js presence, listener state, and extension health (no secrets).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -f "$HERE/../Install-New-Account.command" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../setup.sh" ]; then
  cd "$HERE/.."
else
  cd "$HERE"
fi
export TOOLKIT_ROOT="$(pwd)"
# shellcheck source=/dev/null
source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"

"$PYTHON" - <<'PY' "$ACCOUNTS" "$SCRIPT_LIVE" "$CHROME_USER_DATA" "$LIB" "${TOOLKIT_FAKE_LISTEN:-}"
import json, re, socket, sys
from pathlib import Path

accounts = Path(sys.argv[1])
script = Path(sys.argv[2])
chrome_root = Path(sys.argv[3])
lib_dir = Path(sys.argv[4])
fake_listen = {x.strip() for x in sys.argv[5].split(",") if x.strip()}
sys.path.insert(0, str(lib_dir))
import check_extension as ce

text = script.read_text(encoding="utf-8") if script.is_file() else ""

def is_listening(port_val):
    if not port_val:
        return False
    if str(port_val) in fake_listen:
        return True
    s = socket.socket()
    s.settimeout(0.25)
    try:
        s.connect(("127.0.0.1", int(port_val)))
        return True
    except Exception:
        return False
    finally:
        s.close()

rows = []
metas = sorted(list(accounts.glob("*/internal/meta.json")) + list(accounts.glob("*/内部/meta.json")) + list(accounts.glob("*/meta.json")))
seen = set()
for meta in metas:
    acc = meta.parent.parent.name if meta.parent.name in ("internal", "内部") else meta.parent.name
    if acc in seen or not meta.is_file():
        continue
    seen.add(acc)
    try:
        m = json.loads(meta.read_text(encoding="utf-8"))
    except Exception:
        continue
    aid = str(m.get("id") or acc)
    pdir = str(m.get("chrome_profile_dir") or "")
    pname = str(m.get("chrome_profile_name") or "")
    sub = str(m.get("subscription_name") or "")
    node = str(m.get("node_name") or "")
    port = str(m.get("port") or "")
    present = "yes" if re.search(r"^// >>> chrome-dedicated:" + re.escape(aid) + r"\s*$", text, re.M) else "no"
    listening = "LISTEN" if is_listening(port) else "DOWN"
    ext_dir = accounts / acc / "chrome-extension"
    ext_state = "unknown"
    if pdir and (chrome_root / pdir).is_dir():
        info = ce.check_extension(str(chrome_root / pdir), str(ext_dir))
        st = info.get("status")
        if st == "ok":
            ext_state = "OK"
        elif st == "conflict":
            ext_state = "CONFLICT(!)"
        elif st == "disabled":
            ext_state = "DISABLED"
        elif st == "not_loaded":
            ext_state = "NOT_LOADED"
        else:
            ext_state = str(st or "unknown").upper()
    rows.append([aid, pdir or "-", pname or "-", sub or "-", node or "-", port or "-", present, listening, ext_state])

headers = ["ID", "Profile Dir", "Name", "Subscription", "Node", "Port", "Script.js", "Port State", "Extension"]
if not rows:
    print("No Chrome profiles are configured in this toolkit directory yet.")
    print("Run ./setup.sh to bind a Chrome profile, or ./setup.sh doctor for full diagnostics.")
    raise SystemExit(0)

widths = [len(h) for h in headers]
for r in rows:
    for i, cell in enumerate(r):
        widths[i] = min(34, max(widths[i], len(cell)))

def fmt_row(cells):
    out = []
    for i, c in enumerate(cells):
        val = c if len(c) <= 34 else c[:31] + "..."
        out.append(val.ljust(widths[i]))
    return "  ".join(out)

print(fmt_row(headers))
print("  ".join("-" * w for w in widths))
for r in rows:
    print(fmt_row(r))
PY
