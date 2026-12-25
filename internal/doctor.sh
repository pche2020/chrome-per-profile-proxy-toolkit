#!/bin/bash
# Read-only comprehensive health diagnostic (doctor):
# Checks Script.js syntax & orphan blocks, subscription readability & <72h expiry warnings,
# configured profile extension conflicts, port listeners, and backup/snapshot hygiene.
# Never prints subscription URLs, credentials, or real public IPs.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../setup.sh" ]; then
  ROOT="$(cd "$HERE/.." && pwd)"
else
  ROOT="$HERE"
fi
export TOOLKIT_ROOT="$ROOT"
# shellcheck source=/dev/null
source "$ROOT/internal/lib/toolkit.sh"

JSON_MODE=0
for arg in "$@"; do
  case "$arg" in
    --json) JSON_MODE=1 ;;
    -h|--help)
      echo "Usage: ./setup.sh doctor [--json]"
      exit 0
      ;;
  esac
done

need_macos
need_tools

"$PYTHON" - <<'PY' "$TOOLKIT_ROOT" "$CLASH_DIR" "$CHROME_LOCAL_STATE" "$CHROME_USER_DATA" "$LIB" "$JSON_MODE" "${TOOLKIT_FAKE_LISTEN:-}"
import datetime, json, os, re, shutil, socket, stat, subprocess, sys, time
from pathlib import Path

toolkit_root = Path(sys.argv[1])
clash_dir = Path(sys.argv[2])
chrome_local_state = Path(sys.argv[3])
chrome_user_data = Path(sys.argv[4])
lib_dir = Path(sys.argv[5])
json_mode = sys.argv[6] == "1"
fake_listen = {x.strip() for x in sys.argv[7].split(",") if x.strip()}

sys.path.insert(0, str(lib_dir))
import check_extension as ce
import extract_node as en
import list_sources as ls
import refresh_nodes as rn
import script_edit as se

findings = []  # (severity: ok|warn|error, section, message)

def add(sev, sec, msg):
    findings.append({"severity": sev, "section": sec, "message": msg})

def is_listening(p):
    if not p:
        return False
    if str(p) in fake_listen:
        return True
    s = socket.socket()
    s.settimeout(0.25)
    try:
        s.connect(("127.0.0.1", int(p)))
        return True
    except Exception:
        return False
    finally:
        s.close()

# 1. Environment & Script.js check
script_path = clash_dir / "profiles" / "Script.js"
profiles_yaml = clash_dir / "profiles.yaml"
if script_path.is_file():
    script_text = script_path.read_text(encoding="utf-8", errors="replace")
    node_bin = shutil.which("node")
    if node_bin:
        r = subprocess.run([node_bin, "--check", str(script_path)], capture_output=True, text=True)
        if r.returncode == 0:
            add("ok", "Script.js", "Clash Verge Script.js syntax check passed.")
        else:
            add("error", "Script.js", "Clash Verge Script.js FAILED syntax check (do not reload subscription until fixed).")
    else:
        add("warn", "Script.js", "node binary not found; skipped Script.js syntax check.")
else:
    script_text = ""
    add("error", "Script.js", f"Script.js not found at {script_path}")

# 2. Subscriptions & <72h Expiry Check (without reading or logging URLs)
sub_nodes_by_scope = {}
if profiles_yaml.is_file():
    raw_pyaml = profiles_yaml.read_text(encoding="utf-8", errors="replace")
    try:
        parsed_subs = ls.parse_profiles_yaml(raw_pyaml)
        # Extract expire timestamps per uid safely without touching URLs
        exp_by_uid = {}
        cur_uid = None
        for ln in raw_pyaml.splitlines():
            m_u = re.match(r"^\s*-\s*uid:\s*(\S+)", ln) or re.match(r"^\s+uid:\s*(\S+)", ln)
            if m_u:
                cur_uid = m_u.group(1).strip("'\"")
            m_e = re.match(r"^\s+expire:\s*(\d+)", ln)
            if m_e and cur_uid:
                exp_by_uid[cur_uid] = int(m_e.group(1))
        now_ts = time.time()
        for it in parsed_subs.get("items") or []:
            if it.get("type") not in ("remote", "local"):
                continue
            sname = it.get("name") or it.get("uid") or "unnamed"
            suid = it.get("uid") or ""
            sfile = it.get("file") or ""
            fpath = clash_dir / "profiles" / sfile if sfile else Path()
            if not sfile or not fpath.is_file():
                add("warn", "Subscriptions", f"Subscription '{sname}' cache file is missing ({sfile}).")
                continue
            try:
                px = en.iter_proxies(fpath)
                normal, _ = en.split_info_nodes(px)
                sub_nodes_by_scope[suid or sfile] = normal
                add("ok", "Subscriptions", f"Subscription '{sname}' readable ({len(normal)} nodes).")
            except Exception as exc:
                add("error", "Subscriptions", f"Subscription '{sname}' failed YAML parse ({type(exc).__name__}).")
            exp_ts = exp_by_uid.get(suid)
            if exp_ts:
                rem_hours = (exp_ts - now_ts) / 3600.0
                exp_dt = datetime.datetime.fromtimestamp(exp_ts).strftime("%Y-%m-%d %H:%M")
                if rem_hours < 0:
                    add("error", "Expiry", f"Subscription '{sname}' EXPIRED at {exp_dt}.")
                elif rem_hours <= 72:
                    add("warn", "Expiry", f"Subscription '{sname}' expires in {rem_hours:.1f}h ({exp_dt}) — verify renewal!")
    except Exception as exc:
        add("error", "Subscriptions", f"profiles.yaml parse failed: {type(exc).__name__}")
else:
    add("error", "Subscriptions", f"profiles.yaml not found at {profiles_yaml}")

# 3. Orphan marker blocks & configured accounts check
accounts_dir = toolkit_root / "accounts"
configured = rn.list_toolkit_accounts(accounts_dir)
configured_ids = {str(a.get("id")) for a in configured if a.get("id")}
script_ids = set(se.list_account_ids(script_text)) if script_text else set()

for orphan_script_id in sorted(script_ids - configured_ids):
    add("warn", "Orphans", f"Script.js contains marker block 'chrome-dedicated:{orphan_script_id}' with no matching folder in accounts/.")

chrome_dirs = {}
if chrome_local_state.is_file():
    for row in ls.chrome_profiles(chrome_local_state):
        chrome_dirs[row["directory"]] = row

for acc in configured:
    aid = str(acc.get("id") or "")
    pdir = str(acc.get("chrome_profile_dir") or "")
    pname = str(acc.get("chrome_profile_name") or aid)
    port = acc.get("port")
    if aid not in script_ids:
        add("warn", f"Profile:{aid}", f"Account '{aid}' ({pdir}) has no active block in Script.js (currently disabled or not applied).")
    if port:
        if is_listening(port):
            add("ok", f"Profile:{aid}", f"Dedicated port 127.0.0.1:{port} is LISTENING.")
        else:
            add("warn", f"Profile:{aid}", f"Dedicated port 127.0.0.1:{port} is NOT listening (click active subscription in Clash Verge).")
    if pdir:
        if chrome_dirs and pdir not in chrome_dirs:
            add("warn", f"Profile:{aid}", f"Chrome Local State no longer lists directory '{pdir}'.")
        elif chrome_dirs and chrome_dirs[pdir].get("name") and chrome_dirs[pdir]["name"] != pname:
            add("ok", f"Profile:{aid}", f"Chrome profile '{pdir}' was renamed '{pname}' → '{chrome_dirs[pdir]['name']}' (canonical ID '{aid}' unaffected).")
        ext_dir = accounts_dir / aid / "chrome-extension"
        info = ce.check_extension(str(chrome_user_data / pdir), str(ext_dir))
        if info["status"] == "ok":
            add("ok", f"Profile:{aid}", f"MV3 Guard extension enabled in '{pdir}' with no competing proxy extensions.")
        elif info["status"] == "conflict":
            add("error", f"Profile:{aid}", info["message"])
        else:
            add("warn", f"Profile:{aid}", info["message"])

# 4. Also scan ALL Chrome profiles for competing multi-proxy extension risks (read-only advisory)
if chrome_user_data.is_dir() and chrome_dirs:
    bound_dirs = {str(a.get("chrome_profile_dir") or "") for a in configured}
    for pdir in sorted(chrome_dirs.keys()):
        if pdir in bound_dirs:
            continue
        prof_path = chrome_user_data / pdir
        if not prof_path.is_dir():
            continue
        _, competing = ce.inspect_profile_extensions(prof_path, str(toolkit_root / "__none__"))
        if len(competing) > 1:
            add("warn", f"Chrome:{pdir}", f"Unbound Chrome profile '{pdir}' has multiple proxy-capable extensions enabled simultaneously ({', '.join(competing)}), which can cause proxy control contention.")

# 5. Snapshot & Backup hygiene (ensure zero secret URLs in backups/)
backups_dir = toolkit_root / "backups"
if backups_dir.is_dir():
    leaked_pyaml = list(backups_dir.glob("*/profiles.yaml"))
    if leaked_pyaml:
        add("warn", "Hygiene", f"Found {len(leaked_pyaml)} legacy profiles.yaml copy/copies inside backups/ (may contain subscription URLs; remove or chmod 600).")
    else:
        add("ok", "Hygiene", "backups/ contains zero subscription URL files (profiles.yaml excluded).")

snap_path = rn.default_snapshot_path(toolkit_root)
if snap_path.is_file():
    try:
        nodes = rn.load_snapshot(snap_path)
        add("ok", "Hygiene", f"Node snapshot verified secret-free ({len(nodes)} entries at {snap_path.relative_to(toolkit_root)}).")
    except Exception as exc:
        add("error", "Hygiene", f"Node snapshot failed validation: {exc}")

errors = sum(1 for f in findings if f["severity"] == "error")
warns = sum(1 for f in findings if f["severity"] == "warn")
oks = sum(1 for f in findings if f["severity"] == "ok")

if json_mode:
    print(json.dumps({"ok": errors == 0, "errors": errors, "warnings": warns, "passed": oks, "findings": findings}, ensure_ascii=False, indent=2))
else:
    print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
    print("  Chrome Per-Profile Proxy Toolkit v2.0.1 — Doctor Report")
    print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
    icons = {"ok": "✓", "warn": "⚠", "error": "✗"}
    for f in findings:
        print(f"  {icons[f['severity']]} [{f['section']}] {f['message']}")
    print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
    print(f"  Summary: {oks} passed · {warns} warning(s) · {errors} error(s)")
    print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")

raise SystemExit(1 if errors > 0 else 0)
PY
