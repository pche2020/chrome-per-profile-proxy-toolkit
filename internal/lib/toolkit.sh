#!/bin/bash
# Shared helpers for Chrome Per-Profile Proxy Toolkit v2.0.1.
# Never print a node's uuid, password, subscription URL, or other auth fields.
set -euo pipefail

TOOLKIT_VERSION="2.0.1"

toolkit_root() {
  if [ -n "${TOOLKIT_ROOT:-}" ]; then
    cd "$TOOLKIT_ROOT" >/dev/null
    pwd -P
    return
  fi
  local here cand
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
  for cand in "$here/../.." "$here/.."; do
    if [ -d "$cand/accounts" ] \
      || [ -f "$cand/GUIDE.md" ] || [ -f "$cand/Install-New-Account.command" ] \
      || [ -f "$cand/setup.sh" ] || [ -f "$cand/README.md" ]; then
      cd "$cand" >/dev/null
      pwd -P
      return
    fi
  done
  cd "$here/.." >/dev/null
  pwd -P
}

first_existing_dir() {
  local d
  for d in "$@"; do
    if [ -d "$d" ]; then
      printf '%s\n' "$d"
      return 0
    fi
  done
  printf '%s\n' "$1"
}

first_existing_file() {
  local f
  for f in "$@"; do
    if [ -f "$f" ] || [ -x "$f" ]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  printf '%s\n' "$1"
  return 1
}

TOOLKIT_ROOT="$(toolkit_root)"
LIB="$(first_existing_dir "$TOOLKIT_ROOT/internal/lib" "$TOOLKIT_ROOT/lib")"
TEMPLATES="$(first_existing_dir "$TOOLKIT_ROOT/internal/templates" "$TOOLKIT_ROOT/templates")"
ACCOUNTS="$TOOLKIT_ROOT/accounts"
BACKUPS="$(first_existing_dir "$TOOLKIT_ROOT/backups")"
STATE_DIR="$TOOLKIT_ROOT/state"
PYTHON="${TOOLKIT_PYTHON:-python3}"
REAL_USER_HOME="$HOME"
if [ ! -d "$HOME/Library/Application Support/Google/Chrome" ] && command -v "$PYTHON" >/dev/null 2>&1; then
  REAL_USER_HOME="$("$PYTHON" -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)' 2>/dev/null || printf '%s' "$HOME")"
fi
default_app_support_path() {
  local rel="$1"
  if [ -e "$HOME/Library/Application Support/$rel" ]; then
    printf '%s\n' "$HOME/Library/Application Support/$rel"
  else
    printf '%s\n' "$REAL_USER_HOME/Library/Application Support/$rel"
  fi
}
CLASH_DIR="${CLASH_DIR:-$(default_app_support_path "io.github.clash-verge-rev.clash-verge-rev")}"
CLASH_PROFILES="$CLASH_DIR/profiles"
SCRIPT_LIVE="$CLASH_PROFILES/Script.js"
PROFILES_YAML="$CLASH_DIR/profiles.yaml"
CHROME_LOCAL_STATE="${CHROME_LOCAL_STATE:-$(default_app_support_path "Google/Chrome/Local State")}"
CHROME_USER_DATA="${CHROME_USER_DATA:-$(default_app_support_path "Google/Chrome")}"
RESERVED_PORTS_ALWAYS="7890,7895,7898,7899,9097"
RESERVED_PORT_LABELS="7890:Clash mixed-port,7895:Clash redir-port,7898:Clash socks-port,7899:Clash port,9097:Clash external-controller"
PORT_MIN=17801
ALLOC_PORT_MIN=17801
PORT_MAX=17999

die() { echo "Error: $1" >&2; exit 1; }
info() { echo "$1"; }

need_macos() {
  if [ "${TOOLKIT_TEST_MODE:-}" = "1" ]; then
    return 0
  fi
  if [ "$(uname -s)" != "Darwin" ]; then
    die "This toolkit runs on macOS (requires Clash Verge Rev and Google Chrome)."
  fi
}

skip_interactive() {
  [ "${TOOLKIT_SKIP_PROMPT:-}" = "1" ] || [ "${TOOLKIT_TEST_MODE:-}" = "1" ] || [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]
}

need_tools() {
  command -v "$PYTHON" >/dev/null || die "python3 not found"
  [ -f "$LIB/script_edit.py" ] || die "$LIB/script_edit.py not found"
  [ -f "$LIB/extract_node.py" ] || die "$LIB/extract_node.py not found"
  [ -f "$LIB/file_lock.py" ] || die "$LIB/file_lock.py not found"
}

run_with_toolkit_lock() {
  "$PYTHON" "$LIB/file_lock.py" --toolkit-root "$TOOLKIT_ROOT" --timeout "${TOOLKIT_LOCK_TIMEOUT:-15}" -- "$@"
}

json_escape() {
  "$PYTHON" -c 'import json,sys; print(json.dumps(sys.argv[1], ensure_ascii=False))' "$1"
}

notify() {
  local title="$1" msg="$2"
  echo "$title"
  echo "$msg"
  if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
    return 0
  fi
  if ! command -v osascript >/dev/null; then
    return 0
  fi
  osascript -e "display dialog $(json_escape "$msg") buttons {\"OK\"} default button 1 with title $(json_escape "$title")" >/dev/null || true
}

ask_text() {
  local title="$1" prompt="$2" default="${3:-}"
  if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
    die "Non-interactive mode is missing a required value: $title"
  fi
  osascript -e "text returned of (display dialog $(json_escape "$prompt") default answer $(json_escape "$default") buttons {\"Cancel\",\"OK\"} default button 2 cancel button 1 with title $(json_escape "$title"))"
}

ask_list_safe() {
  local title="$1" prompt="$2" listfile="$3"
  if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
    die "Non-interactive mode is missing a required value: $title"
  fi
  [ -s "$listfile" ] || die "No options available: $title"
  local script out
  script="$("$PYTHON" - <<'PY' "$title" "$prompt" "$listfile"
import json, sys
from pathlib import Path
title, prompt, path = sys.argv[1], sys.argv[2], sys.argv[3]
items = [ln.rstrip("\n") for ln in Path(path).read_text(encoding="utf-8").splitlines() if ln.strip()]
if not items:
    sys.exit(2)
def q(s):
    return json.dumps(s, ensure_ascii=False)
body = ",".join(q(i) for i in items)
print(f'''set theList to {{{body}}}
set theChoice to choose from list theList with prompt {q(prompt)} with title {q(title)} multiple selections allowed false empty selection allowed false
if theChoice is false then
  error number -128
end if
return item 1 of theChoice
''')
PY
)"
  out="$(osascript -e "$script")" || die "Cancelled"
  printf '%s\n' "$out"
}

backup_script() {
  # Creates a collision-free 0700 backup directory containing Script.js and (if passed) accounts/<id>/.
  # Never copies profiles.yaml (which contains secret subscription URLs) and never pollutes Clash profiles/.
  local target_account="${1:-}"
  local base_stamp seq dest
  mkdir -p "$BACKUPS"
  chmod 700 "$BACKUPS" 2>/dev/null || true
  base_stamp="$(date +%Y%m%d-%H%M%S)-p$$"
  seq=1
  while true; do
    dest="$(printf '%s/%s-%02d' "$BACKUPS" "$base_stamp" "$seq")"
    if mkdir "$dest" 2>/dev/null; then
      chmod 700 "$dest" 2>/dev/null || true
      break
    fi
    seq=$((seq + 1))
  done

  : > "$dest/SHA256SUMS"
  chmod 600 "$dest/SHA256SUMS" 2>/dev/null || true
  if [ -f "$SCRIPT_LIVE" ]; then
    cp -p "$SCRIPT_LIVE" "$dest/Script.js"
    chmod 600 "$dest/Script.js" 2>/dev/null || true
    (cd "$dest" && shasum -a 256 "Script.js" >> "$dest/SHA256SUMS")
  fi
  if [ -n "$target_account" ] && [ -d "$ACCOUNTS/$target_account" ]; then
    cp -pR "$ACCOUNTS/$target_account" "$dest/account-$target_account"
    chmod -R go-rwx "$dest/account-$target_account" 2>/dev/null || true
  fi
  echo "$dest"
}

restore_from_backup() {
  local bak_dir="$1" target_account="${2:-}"
  [ -d "$bak_dir" ] || return 1
  if [ -f "$bak_dir/Script.js" ]; then
    "$PYTHON" -c '
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from file_lock import atomic_write_text
src, dst = Path(sys.argv[2]), Path(sys.argv[3])
atomic_write_text(dst, src.read_text(encoding="utf-8"))
' "$LIB" "$bak_dir/Script.js" "$SCRIPT_LIVE"
  fi
  if [ -n "$target_account" ]; then
    rm -rf "$ACCOUNTS/$target_account"
    if [ -d "$bak_dir/account-$target_account" ]; then
      cp -pR "$bak_dir/account-$target_account" "$ACCOUNTS/$target_account"
    fi
  fi
}

list_chrome_rows() {
  [ -f "$CHROME_LOCAL_STATE" ] || die "Chrome Local State was not found. Confirm Google Chrome is installed."
  "$PYTHON" "$LIB/list_sources.py" chrome --local-state "$CHROME_LOCAL_STATE"
}

resolve_chrome_profile() {
  local want="$1"
  local dir name email
  while IFS=$'\t' read -r dir name email; do
    [ -n "${dir:-}" ] || continue
    if [ "$want" = "$dir" ]; then
      printf '%s\t%s\t%s\n' "$dir" "$name" "$email"
      return 0
    fi
  done < <(list_chrome_rows)
  return 1
}

chrome_resolve_input() {
  local input="$1" mode="${2:-auto}"
  "$PYTHON" "$LIB/list_sources.py" chrome-resolve --local-state "$CHROME_LOCAL_STATE" --input "$input" --mode "$mode"
}

confirm_chrome_account() {
  local email="$1" name="$2" directory="$3"
  local line="A dedicated proxy listener will be installed for this Chrome profile:
${email:-(no signed-in email)} → ${name} → ${directory}"
  echo "$line" >&2
  if skip_interactive || [ "${TOOLKIT_YES:-}" = "1" ] || [ "${TOOLKIT_DRY_RUN:-}" = "1" ]; then
    echo "Confirmed." >&2
    return 0
  fi
  local ans
  if command -v osascript >/dev/null; then
    if osascript -e "display dialog $(json_escape "$line") buttons {\"Cancel\",\"Confirm\"} default button 2 cancel button 1 with title $(json_escape "Confirm Chrome profile")" >/dev/null; then
      return 0
    fi
    die "Cancelled"
  fi
  ans="$(ask_text "Confirm Chrome profile" "${line}

Type Y to confirm, or N to cancel." "Y")" || die "Cancelled"
  case "$(printf '%s' "$ans" | tr '[:upper:]' '[:lower:]')" in
    y|yes|confirm) return 0 ;;
    *) die "Cancelled" ;;
  esac
}

list_logged_in_emails() {
  local dir name email
  while IFS=$'\t' read -r dir name email; do
    [ -n "${email:-}" ] || continue
    printf '%s  （%s，%s）\n' "$email" "$name" "$dir"
  done < <(list_chrome_rows)
}

resolve_and_confirm_chrome() {
  local raw="$1" mode="${2:-auto}"
  [ -f "$CHROME_LOCAL_STATE" ] || die "Chrome Local State was not found. Confirm Google Chrome is installed."
  local out status
  set +e
  out="$(chrome_resolve_input "$raw" "$mode" 2>/dev/null)"
  local rc=$?
  set -e
  status="$(printf '%s\n' "$out" | awk -F= '/^status=/{print $2; exit}')"
  local rows
  rows="$(printf '%s\n' "$out" | awk -F '\t' 'NF>=2 && $0 !~ /^status=/ && $0 !~ /^mode=/')"
  if [ "$rc" != "0" ] || [ "$status" = "none" ] || [ -z "$rows" ]; then
    if [ "$mode" = "email" ] || { [ "$mode" = "auto" ] && [[ "$raw" == *@* ]]; }; then
      echo "No Chrome profile is signed in as \"${raw}\"." >&2
      echo "Signed-in addresses on this Mac:" >&2
      local listed
      listed="$(list_logged_in_emails)"
      if [ -n "$listed" ]; then
        printf '%s\n' "$listed" >&2
      else
        echo "(No Google-signed-in profiles. Pass --profile-dir instead, such as Default or Profile 1.)" >&2
      fi
      die "Retry with one of the addresses above, or pass --profile-dir."
    fi
    die "Profile directory \"${raw}\" was not found. Run internal/list-chrome-profiles.sh to inspect local profile directories."
  fi
  if [ "$status" = "many" ]; then
    echo "This email matches more than one Chrome profile. Choose one directory explicitly:" >&2
    printf '%s\n' "$rows" | awk -F '\t' '{printf "  %s → %s → %s\n", ($3==""?"(no signed-in email)":$3), $2, $1}' >&2
    die "Pass --profile-dir with the exact directory name (for example, Profile 1)."
  fi
  local dir name email
  IFS=$'\t' read -r dir name email < <(printf '%s\n' "$rows" | head -n1)
  [ -n "$dir" ] || die "Failed to resolve the Chrome profile."
  confirm_chrome_account "$email" "$name" "$dir"
  printf '%s\t%s\t%s\n' "$dir" "$name" "$email"
}

list_subs_rows() {
  [ -f "$PROFILES_YAML" ] || die "Clash Verge profiles.yaml was not found. Confirm Clash Verge Rev is installed and has been launched at least once."
  "$PYTHON" "$LIB/list_sources.py" subs --profiles-yaml "$PROFILES_YAML"
}

resolve_subscription() {
  local want="$1"
  local name uid file flag matches
  matches="$(mktemp)"
  while IFS=$'\t' read -r name uid file flag; do
    if [ "$want" = "$name" ] || [ "$want" = "$uid" ] || [ "$want" = "$file" ]; then
      printf '%s\t%s\t%s\t%s\n' "$uid" "$name" "$file" "$flag" >> "$matches"
    fi
  done < <(list_subs_rows)
  local n
  n="$(wc -l < "$matches" | tr -d ' ')"
  if [ "$n" = "0" ]; then
    rm -f "$matches"
    return 1
  fi
  cat "$matches"
  rm -f "$matches"
  return 0
}

resolve_live_node_name() {
  local name="$1" sub="${2:-}"
  if [ -n "$sub" ]; then
    "$PYTHON" "$LIB/refresh_nodes.py" --toolkit-root "$TOOLKIT_ROOT" --clash-dir "$CLASH_DIR" --resolve-name "$name" --subscription "$sub"
  else
    "$PYTHON" "$LIB/refresh_nodes.py" --toolkit-root "$TOOLKIT_ROOT" --clash-dir "$CLASH_DIR" --resolve-name "$name"
  fi
}

refresh_nodes_now() {
  local extra="${1:-}"
  # shellcheck disable=SC2086
  "$PYTHON" "$LIB/refresh_nodes.py" --toolkit-root "$TOOLKIT_ROOT" --clash-dir "$CLASH_DIR" $extra
}

subscription_file_path() {
  local file="$1"
  echo "$CLASH_PROFILES/$file"
}

used_script_ports() {
  local ports=""
  if [ -f "$SCRIPT_LIVE" ]; then
    ports="$("$PYTHON" "$LIB/script_edit.py" ports "$SCRIPT_LIVE" 2>/dev/null || true)"
  fi
  printf '%s' "$ports" | tr -cd '0-9,'
}

used_ports() { used_script_ports; }

port_listening() {
  local p="$1"
  case ",${TOOLKIT_FAKE_LISTEN:-}," in
    *",$p,"*) return 0 ;;
  esac
  if command -v lsof >/dev/null 2>&1; then
    if lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then
      return 0
    fi
  fi
  "$PYTHON" -c 'import socket,sys
s=socket.socket(); s.settimeout(0.4)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
    sys.exit(0)
except Exception:
    sys.exit(1)
finally:
    s.close()' "$p" 2>/dev/null
}

port_occupancy_rows() {
  local allow_id="${1:-}"
  local p label id name email meta
  IFS=',' read -r -a reserved <<< "$RESERVED_PORTS_ALWAYS"
  local pair key val
  IFS=',' read -r -a labels <<< "$RESERVED_PORT_LABELS"
  for p in "${reserved[@]}"; do
    [ -n "$p" ] || continue
    label="Clash main port"
    for pair in "${labels[@]}"; do
      key="${pair%%:*}"
      val="${pair#*:}"
      if [ "$key" = "$p" ]; then
        label="$val"
        break
      fi
    done
    printf '%s\t%s\n' "$p" "$label"
  done
  local script_ports own_port=""
  if [ -n "$allow_id" ] && [ -f "$(account_meta_path "$allow_id" 2>/dev/null || true)" ]; then
    own_port="$(load_meta_field "$allow_id" port 2>/dev/null || true)"
  fi
  script_ports="$(used_script_ports)"
  if [ -n "$script_ports" ]; then
    IFS=',' read -r -a arr <<< "$script_ports"
    for p in "${arr[@]}"; do
      [ -n "$p" ] || continue
      if [ -n "$own_port" ] && [ "$p" = "$own_port" ]; then
        continue
      fi
      printf '%s\t%s\n' "$p" "listener in Script.js"
    done
  fi
  if [ -d "$ACCOUNTS" ]; then
    for meta in "$ACCOUNTS"/*/internal/meta.json "$ACCOUNTS"/*/meta.json; do
      [ -f "$meta" ] || continue
      "$PYTHON" -c 'import json,sys
from pathlib import Path
d=json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
port=d.get("port")
if port is None or str(port).strip()=="":
    raise SystemExit(0)
print("\t".join([str(int(port)), str(d.get("id") or ""), str(d.get("chrome_profile_name") or ""), str(d.get("chrome_gmail") or "")]))
' "$meta" 2>/dev/null | while IFS=$'\t' read -r p id name email; do
        [ -n "$p" ] || continue
        if [ -n "$allow_id" ] && [ "$id" = "$allow_id" ]; then
          continue
        fi
        label="profile ${name:-$id}"
        [ -n "$email" ] && label="${label}（${email}）"
        printf '%s\t%s\n' "$p" "$label"
      done
    done
  fi
}

port_reasons() {
  local p="$1" allow_id="${2:-}"
  port_occupancy_rows "$allow_id" | awk -F '\t' -v p="$p" '$1==p {print $2}' | awk '!seen[$0]++'
}

occupied_ports_summary() {
  local allow_id="${1:-}"
  port_occupancy_rows "$allow_id" | "$PYTHON" -c '
import sys
desc = {}
for line in sys.stdin:
    parts = line.rstrip("\n").split("\t", 1)
    if len(parts) < 2 or not parts[0].isdigit():
        continue
    p = int(parts[0])
    if p < 17801 or p > 17999:
        continue
    reason = parts[1]
    cur = desc.get(p, [])
    if reason not in cur:
        cur.append(reason)
        desc[p] = cur
if not desc:
    print("none")
else:
    bits = ["%s (%s)" % (p, ", ".join(desc[p])) for p in sorted(desc)]
    print(", ".join(bits))
'
}

next_free_port() {
  local allow_id="${1:-}" p
  for p in $(seq "$ALLOC_PORT_MIN" "$PORT_MAX"); do
    if [ -z "$(port_reasons "$p" "$allow_id")" ] && ! port_listening "$p"; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

port_error() {
  local raw="$1" allow_id="${2:-}"
  local p reasons
  p="$(printf '%s' "$raw" | tr -d '[:space:]')"
  if [ -z "$p" ]; then
    return 0
  fi
  if ! [[ "$p" =~ ^[0-9]+$ ]]; then
    echo "The port must be an integer between 17801 and 17999. Do not enter a node name or an IP address."
    return 1
  fi
  if [ "$p" -lt "$ALLOC_PORT_MIN" ] || [ "$p" -gt "$PORT_MAX" ]; then
    echo "Port $p is outside the allowed dedicated range 17801–17999 (Clash main ports cannot be used)."
    return 1
  fi
  reasons="$(port_reasons "$p" "$allow_id" | paste -sd ', ' -)"
  if [ -n "$reasons" ]; then
    echo "Port $p is already in use: ${reasons}. Choose another, or leave it blank to auto-assign."
    return 1
  fi
  if port_listening "$p"; then
    echo "Port $p is already listening on this Mac and cannot be reused. Choose another, or leave it blank to auto-assign."
    return 1
  fi
  return 0
}

port_taken() {
  local p="$1" used="${2:-}"
  if [ -n "$used" ]; then
    case ",$RESERVED_PORTS_ALWAYS,$used," in
      *",$p,"*) return 0 ;;
    esac
  fi
  [ -n "$(port_reasons "$p")" ] && return 0
  port_listening "$p"
}

resolve_port() {
  local preferred="${1:-}" account_id="${2:-}"
  local suggested ans err
  suggested="$(next_free_port "$account_id")" || die "No free port is available in 17801-17999"
  preferred="$(printf '%s' "$preferred" | tr -d '[:space:]')"
  if skip_interactive || [ "${TOOLKIT_DRY_RUN:-}" = "1" ]; then
    if [ -z "$preferred" ]; then
      echo "$suggested"
      return 0
    fi
    err="$(port_error "$preferred" "$account_id" || true)"
    if [ -n "$err" ]; then
      die "${err} Recommended free port: ${suggested}."
    fi
    echo "$preferred"
    return 0
  fi
  if [ -n "$preferred" ]; then
    err="$(port_error "$preferred" "$account_id" || true)"
    if [ -z "$err" ]; then
      echo "$preferred"
      return 0
    fi
    ans="$(ask_text "Port unavailable" "${err}

Recommended free port: ${suggested}. Enter this port, or leave it blank to auto-assign.
Dedicated ports already in use: $(occupied_ports_summary "$account_id")" "$suggested")" || die "Cancelled"
    preferred="$(printf '%s' "$ans" | tr -d '[:space:]')"
  else
    ans="$(ask_text "Dedicated port (optional)" "Leave blank to auto-assign (recommended free port: ${suggested}). Range: 17801–17999.
Dedicated ports already in use: $(occupied_ports_summary "$account_id")" "")" || die "Cancelled"
    preferred="$(printf '%s' "$ans" | tr -d '[:space:]')"
  fi
  while true; do
    err="$(port_error "$preferred" "$account_id" || true)"
    if [ -z "$err" ]; then
      if [ -z "$preferred" ]; then
        echo "$suggested"
      else
        echo "$preferred"
      fi
      return 0
    fi
    suggested="$(next_free_port "$account_id")" || die "No free port is available in 17801-17999"
    ans="$(ask_text "Port unavailable" "${err}

Recommended free port: ${suggested}. Enter this port, or leave it blank to auto-assign.
Dedicated ports already in use: $(occupied_ports_summary "$account_id")" "$suggested")" || die "Cancelled"
    preferred="$(printf '%s' "$ans" | tr -d '[:space:]')"
  done
}

pick_port() {
  resolve_port "${1:-}" "${2:-}"
}

resolve_account_id() {
  # Canonical primary key is Chrome's immutable profile_dir (e.g. Default -> default, Profile 7 -> profile-7).
  # 1) If an account with matching chrome_profile_dir already exists in accounts/, return its ID (preserving legacy IDs across profile display-name changes!).
  # 2) Otherwise derive canonical ID from profile_dir and guarantee no collision with any legacy display-name ID owned by a different profile_dir.
  local profile_dir="$1" _profile_name="${2:-}"
  "$PYTHON" - <<'PY' "$ACCOUNTS" "$profile_dir"
import json, re, sys
from pathlib import Path

accounts_dir = Path(sys.argv[1])
profile_dir = (sys.argv[2] or "").strip()

existing_by_id = {}
if accounts_dir.is_dir():
    metas = list(accounts_dir.glob("*/internal/meta.json")) + list(accounts_dir.glob("*/meta.json"))
    for mp in sorted(metas):
        if not mp.is_file():
            continue
        acc_folder = mp.parent.parent.name if mp.parent.name == "internal" else mp.parent.name
        if acc_folder in existing_by_id:
            continue
        try:
            d = json.loads(mp.read_text(encoding="utf-8"))
        except Exception:
            d = {}
        aid = str(d.get("id") or acc_folder).strip()
        pdir = str(d.get("chrome_profile_dir") or "").strip()
        existing_by_id[aid] = pdir
        if profile_dir and pdir.lower() == profile_dir.lower():
            print(aid)
            raise SystemExit(0)

base = re.sub(r"[^A-Za-z0-9._-]+", "-", profile_dir.lower()).strip("-")
if not base or not re.match(r"^[a-z0-9]", base):
    base = "profile-" + (base or "default")
base = base[:56]

cand = base
suffix = 2
while cand in existing_by_id and existing_by_id[cand].lower() != profile_dir.lower():
    cand = f"{base}-{suffix}"
    suffix += 1
print(cand)
PY
}

sanitize_id() {
  resolve_account_id "$1" "${2:-}"
}

write_extension() {
  local dest="$1" ext_name="$2" port="$3" mode="${4:-proxy}" account_id="${5:-profile}" meta_override="${6:-}"
  mkdir -p "$dest"

  local profile_name="$account_id" profile_dir="Default" email="" node_name="Dedicated Line"
  local meta_file="$meta_override"
  if [ -z "$meta_file" ] && [ -f "$(account_meta_path "$account_id")" ]; then
    meta_file="$(account_meta_path "$account_id")"
  fi
  if [ -n "$meta_file" ] && [ -f "$meta_file" ]; then
    profile_name="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get("chrome_profile_name","") or "")' "$meta_file")"
    profile_dir="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get("chrome_profile_dir","") or "")' "$meta_file")"
    email="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get("chrome_gmail","") or "")' "$meta_file")"
    node_name="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get("node_name","") or "")' "$meta_file")"
  fi
  [ -n "$profile_name" ] || profile_name="$account_id"
  [ -n "$profile_dir" ] || profile_dir="Default"
  [ -n "$node_name" ] || node_name="Dedicated Line"

  "$PYTHON" - <<'PY' "$TEMPLATES" "$dest" "$ext_name" "$port" "$mode" "$account_id" "$profile_name" "$profile_dir" "$email" "$node_name"
import json, re, shutil, sys
from pathlib import Path

tpl_dir = Path(sys.argv[1])
dest = Path(sys.argv[2])
ext_name = sys.argv[3]
port = int(sys.argv[4])
mode = sys.argv[5]
account_id = sys.argv[6]
profile_name = sys.argv[7]
profile_dir = sys.argv[8]
email = sys.argv[9]
node_name = sys.argv[10]

force_off = (mode == "direct")
account_label = f"{profile_name} ({email})" if email else profile_name
badge_raw = re.sub(r"[^A-Za-z0-9]", "", profile_name)[:2].upper()
if not badge_raw:
    m = re.search(r"\d+", profile_dir)
    badge_raw = f"P{m.group(0)}"[:3] if m else "ON"

manifest_tpl = (tpl_dir / "manifest.json.tpl").read_text(encoding="utf-8")
manifest_txt = manifest_tpl.replace("__EXT_NAME_JSON__", json.dumps(ext_name, ensure_ascii=False))
(dest / "manifest.json").write_text(manifest_txt, encoding="utf-8")

config_tpl = (tpl_dir / "config.js.tpl").read_text(encoding="utf-8")
repls = {
    "__ACCOUNT_ID_JSON__": json.dumps(account_id, ensure_ascii=False),
    "__PROFILE_NAME_JSON__": json.dumps(profile_name, ensure_ascii=False),
    "__PROFILE_DIR_JSON__": json.dumps(profile_dir, ensure_ascii=False),
    "__ACCOUNT_LABEL_JSON__": json.dumps(account_label, ensure_ascii=False),
    "__DEFAULT_ENDPOINT_ID_JSON__": json.dumps("off" if force_off else "dedicated-primary"),
    "__FORCE_OFF_BOOL__": "true" if force_off else "false",
    "__NODE_LABEL_JSON__": json.dumps(f"🔒 {node_name}", ensure_ascii=False),
    "__BADGE_JSON__": json.dumps(badge_raw, ensure_ascii=False),
    "__PORT__": str(port),
}
for k, v in repls.items():
    config_tpl = config_tpl.replace(k, v)
(dest / "config.js").write_text(config_tpl, encoding="utf-8")

shutil.copyfile(tpl_dir / "background.js.tpl", dest / "background.js")
shutil.copyfile(tpl_dir / "popup.html", dest / "popup.html")
shutil.copyfile(tpl_dir / "popup.js", dest / "popup.js")
PY
}

write_account_commands() {
  local dest="$1" account_id="$2" root="$3" inner_override="${4:-}"
  local on off inner off_tpl
  inner="${inner_override:-$(account_inner_dir "$account_id")}"
  mkdir -p "$inner"
  on="$(cat "$TEMPLATES/enable.command.tpl")"
  off_tpl="$TEMPLATES/disable-restore-defaults.command.tpl"
  if [ ! -f "$off_tpl" ]; then
    off_tpl="$TEMPLATES/disable.command.tpl"
  fi
  off="$(cat "$off_tpl")"
  on="${on//__TOOLKIT_ROOT__/$root}"
  on="${on//__ACCOUNT_ID__/$account_id}"
  off="${off//__TOOLKIT_ROOT__/$root}"
  off="${off//__ACCOUNT_ID__/$account_id}"
  printf '%s\n' "$on" > "$dest/Enable.command"
  printf '%s\n' "$off" > "$dest/Disable-Restore-Defaults.command"
  cat > "$dest/Refresh-Nodes.command" <<CMD
#!/bin/bash
ROOT=$(json_escape "$root")
if [ -f "\$ROOT/Refresh-Nodes.command" ]; then
  exec /bin/bash "\$ROOT/Refresh-Nodes.command" "\$@"
fi
if [ -f "\$ROOT/internal/refresh-nodes.sh" ]; then
  exec /bin/bash "\$ROOT/internal/refresh-nodes.sh" "\$@"
fi
echo "Refresh-Nodes script not found" >&2
exit 1
CMD
  cat > "$dest/Verify-Setup.command" <<CMD
#!/bin/bash
ROOT=$(json_escape "$root")
ACCOUNT_ID=$(json_escape "$account_id")
if [ -f "\$ROOT/internal/verify-setup.sh" ]; then
  exec /bin/bash "\$ROOT/internal/verify-setup.sh" --account "\$ACCOUNT_ID" "\$@"
elif [ -f "\$ROOT/internal/verify-account.sh" ]; then
  exec /bin/bash "\$ROOT/internal/verify-account.sh" "\$ACCOUNT_ID" "\$@"
fi
echo "Verify-Setup script not found" >&2
exit 1
CMD
  chmod +x "$dest/Enable.command" "$dest/Disable-Restore-Defaults.command" "$dest/Refresh-Nodes.command" "$dest/Verify-Setup.command"
  ln -sfn "../Disable-Restore-Defaults.command" "$inner/Disable.command"
}

account_meta_path() {
  local id="$1"
  if [ -f "$ACCOUNTS/$id/internal/meta.json" ]; then
    echo "$ACCOUNTS/$id/internal/meta.json"
  elif [ -f "$ACCOUNTS/$id/meta.json" ]; then
    echo "$ACCOUNTS/$id/meta.json"
  else
    echo "$ACCOUNTS/$id/internal/meta.json"
  fi
}

account_block_path() {
  local id="$1"
  if [ -f "$ACCOUNTS/$id/internal/block.js" ]; then
    echo "$ACCOUNTS/$id/internal/block.js"
  elif [ -f "$ACCOUNTS/$id/block.js" ]; then
    echo "$ACCOUNTS/$id/block.js"
  else
    echo "$ACCOUNTS/$id/internal/block.js"
  fi
}

account_ext_dir() {
  echo "$ACCOUNTS/$1/chrome-extension"
}

account_inner_dir() {
  echo "$ACCOUNTS/$1/internal"
}

load_meta_field() {
  local id="$1" field="$2"
  "$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get(sys.argv[2],"") or "")' "$(account_meta_path "$id")" "$field"
}

apply_block() {
  local account_id="$1" target_script="${2:-$SCRIPT_LIVE}" block_override="${3:-}"
  local block="${block_override:-$(account_block_path "$account_id")}"
  [ -f "$block" ] || die "$block not found. Run the installer first."
  [ -f "$target_script" ] || die "The global extension script Script.js was not found"
  "$PYTHON" "$LIB/script_edit.py" upsert "$target_script" --id "$account_id" --block "$block"
}

remove_block() {
  local account_id="$1" target_script="${2:-$SCRIPT_LIVE}"
  [ -f "$target_script" ] || die "The global extension script Script.js was not found"
  "$PYTHON" "$LIB/script_edit.py" remove "$target_script" --id "$account_id"
}

wait_for_port() {
  local port="$1" want="$2" seconds="${3:-45}"
  local i
  for i in $(seq 1 "$seconds"); do
    if [ "$want" = up ] && port_listening "$port"; then return 0; fi
    if [ "$want" = down ] && ! port_listening "$port"; then return 0; fi
    sleep 1
  done
  if [ "$want" = up ]; then port_listening "$port"; else ! port_listening "$port"; fi
}

check_exit_ip() {
  # Strictly HTTPS-only AND strictly tunnelled through -x http://127.0.0.1:${port}.
  # Never leaks the dedicated exit IP over plaintext HTTP or direct host networking.
  local port="$1"
  EXIT_IP=""
  EXIT_GEO=""
  if [ "${TOOLKIT_NO_NETWORK_CHECK:-0}" = "1" ]; then
    EXIT_IP="(skipped)"
    EXIT_GEO="network check disabled (--no-network-check)"
    echo "Dedicated port $port is listening (external HTTPS IP check skipped)."
    return 0
  fi
  if [ -n "${TOOLKIT_FAKE_EXIT_IP:-}" ]; then
    EXIT_IP="$TOOLKIT_FAKE_EXIT_IP"
    EXIT_GEO="${TOOLKIT_FAKE_EXIT_GEO:-}"
    if [ -n "$EXIT_GEO" ]; then
      echo "Dedicated port $port exit IP: ${EXIT_IP} (${EXIT_GEO})"
    else
      echo "Dedicated port $port exit IP: ${EXIT_IP}"
    fi
    return 0
  fi

  local trace_out ip loc colo json_out
  # 1) Cloudflare HTTPS trace through the dedicated port (single request, no 3rd-party geo correlation)
  trace_out="$(curl -fsSL --max-time 10 -x "http://127.0.0.1:${port}" "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
  if [ -n "$trace_out" ]; then
    ip="$(printf '%s\n' "$trace_out" | awk -F= '/^ip=/{print $2; exit}' | tr -d '[:space:]')"
    loc="$(printf '%s\n' "$trace_out" | awk -F= '/^loc=/{print $2; exit}' | tr -d '[:space:]')"
    colo="$(printf '%s\n' "$trace_out" | awk -F= '/^colo=/{print $2; exit}' | tr -d '[:space:]')"
    if [[ "$ip" =~ ^[0-9a-fA-F:.]+$ ]]; then
      EXIT_IP="$ip"
      if [ -n "$loc" ]; then
        EXIT_GEO="${loc}${colo:+ · $colo}"
      fi
    fi
  fi

  # 2) HTTPS ipinfo.io/json through the SAME dedicated port
  if [ -z "$EXIT_IP" ]; then
    json_out="$(curl -fsSL --max-time 10 -x "http://127.0.0.1:${port}" "https://ipinfo.io/json" 2>/dev/null || true)"
    if [ -n "$json_out" ]; then
      IFS=$'\t' read -r ip loc < <(printf '%s' "$json_out" | "$PYTHON" -c '
import json, sys
try:
    d = json.load(sys.stdin)
    ip = str(d.get("ip") or "").strip()
    geo = " ".join(x for x in (d.get("country"), d.get("region"), d.get("org")) if x).strip()
    print(f"{ip}\t{geo}")
except Exception:
    print("\t")
')
      if [[ "$ip" =~ ^[0-9a-fA-F:.]+$ ]]; then
        EXIT_IP="$ip"
        EXIT_GEO="$loc"
      fi
    fi
  fi

  # 3) HTTPS api.ipify.org fallback through the SAME dedicated port
  if [ -z "$EXIT_IP" ]; then
    ip="$(curl -fsSL --max-time 10 -x "http://127.0.0.1:${port}" "https://api.ipify.org" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ "$ip" =~ ^[0-9a-fA-F:.]+$ ]]; then
      EXIT_IP="$ip"
    fi
  fi

  if [ -z "$EXIT_IP" ]; then
    echo "Port $port is listening, but an HTTPS exit IP check did not succeed (the upstream node may be unreachable)."
    return 1
  fi
  if [ -n "$EXIT_GEO" ]; then
    echo "Dedicated port $port exit IP: ${EXIT_IP} (${EXIT_GEO})"
  else
    echo "Dedicated port $port exit IP: ${EXIT_IP}"
  fi
  return 0
}

has_account_block() {
  local account_id="$1"
  [ -f "$SCRIPT_LIVE" ] || return 1
  "$PYTHON" -c '
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[2])
import script_edit as se
text=Path(sys.argv[1]).read_text(encoding="utf-8")
aid=sys.argv[3]
raise SystemExit(0 if aid in se.list_account_ids(text) else 1)
' "$SCRIPT_LIVE" "$LIB" "$account_id"
}

check_js_syntax() {
  local file="$1"
  [ -f "$file" ] || return 1
  if command -v node >/dev/null 2>&1; then
    if node --check "$file" >/dev/null 2>&1; then
      return 0
    fi
    return 1
  fi
  if command -v osascript >/dev/null 2>&1; then
    if osascript -l JavaScript -e 'ObjC.import("Foundation"); function run(argv){ var p=argv[0]; var t=$.NSString.stringWithContentsOfFileEncodingError($(p), $.NSUTF8StringEncoding, null); if(!t) throw new Error("read"); new Function(ObjC.unwrap(t)); }' -- "$file" >/dev/null 2>&1; then
      return 0
    fi
    return 2
  fi
  return 2
}

check_chrome_extension() {
  local profile_dir="$1" ext_dir="$2"
  EXT_LOADED=0
  EXT_ENABLED=0
  EXT_CONFLICT=0
  EXT_OK=0
  EXT_MSG=""
  local out rc
  if [ ! -f "$LIB/check_extension.py" ]; then
    EXT_MSG="Extension checker script not found."
    return 1
  fi
  set +e
  out="$("$PYTHON" "$LIB/check_extension.py" --profile-dir "$CHROME_USER_DATA/$profile_dir" --extension-dir "$ext_dir" 2>/dev/null)"
  rc=$?
  set -e
  EXT_MSG="$out"
  if [ "$rc" = "0" ]; then
    EXT_LOADED=1
    EXT_ENABLED=1
    EXT_OK=1
    return 0
  fi
  if [ "$rc" = "2" ]; then
    EXT_LOADED=1
    EXT_ENABLED=0
    return 1
  fi
  if [ "$rc" = "3" ]; then
    EXT_LOADED=1
    EXT_ENABLED=1
    EXT_CONFLICT=1
    return 1
  fi
  return 1
}

find_account_id() {
  local query="$1" id meta email name dir
  query="$(printf '%s' "$query" | tr -d '[:space:]')"
  [ -n "$query" ] || return 1
  if [ -f "$(account_meta_path "$query")" ]; then
    echo "$query"
    return 0
  fi
  if [ -d "$ACCOUNTS" ]; then
    for meta in "$ACCOUNTS"/*/internal/meta.json "$ACCOUNTS"/*/meta.json; do
      [ -f "$meta" ] || continue
      id="$(basename "$(dirname "$meta")")"
      if [ "$id" = "internal" ]; then id="$(basename "$(dirname "$(dirname "$meta")")")"; fi
      email="$(load_meta_field "$id" chrome_gmail)"
      name="$(load_meta_field "$id" chrome_profile_name)"
      dir="$(load_meta_field "$id" chrome_profile_dir)"
      if [ "$(printf '%s' "$email" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$query" | tr '[:upper:]' '[:lower:]')" ] \
        || [ "$name" = "$query" ] || [ "$dir" = "$query" ]; then
        echo "$id"
        return 0
      fi
    done
  fi
  return 1
}

open_extension_folder() {
  local dir="$1"
  [ -d "$dir" ] || return 0
  if skip_interactive; then
    return 0
  fi
  open "$dir" >/dev/null 2>&1 || true
}

collect_account_status() {
  local account_id="$1"
  VERIFY_ERRORS=""
  VERIFY_NOTES=""
  local dest ext_dir enable_cmd disable_cmd meta name email dir port node
  dest="$ACCOUNTS/$account_id"
  ext_dir="$(account_ext_dir "$account_id")"
  enable_cmd="$(first_existing_file "$dest/Enable.command" || true)"
  disable_cmd="$(first_existing_file "$dest/Disable-Restore-Defaults.command" || true)"
  meta="$(account_meta_path "$account_id")"
  if [ ! -f "$meta" ]; then
    VERIFY_ERRORS="${VERIFY_ERRORS}No configuration was found for account ${account_id}."$'\n'
    return 1
  fi
  name="$(load_meta_field "$account_id" chrome_profile_name)"
  email="$(load_meta_field "$account_id" chrome_gmail)"
  dir="$(load_meta_field "$account_id" chrome_profile_dir)"
  port="$(load_meta_field "$account_id" port)"
  node="$(load_meta_field "$account_id" node_name)"

  [ -d "$ext_dir" ] && [ -f "$ext_dir/manifest.json" ] && [ -f "$ext_dir/background.js" ] \
    || VERIFY_ERRORS="${VERIFY_ERRORS}Incomplete extension directory: ${ext_dir}"$'\n'
  [ -x "$enable_cmd" ] || [ -f "$enable_cmd" ] || VERIFY_ERRORS="${VERIFY_ERRORS}Missing enable script: ${enable_cmd}"$'\n'
  [ -x "$disable_cmd" ] || [ -f "$disable_cmd" ] || VERIFY_ERRORS="${VERIFY_ERRORS}Missing disable script: ${disable_cmd}"$'\n'
  if has_account_block "$account_id"; then
    VERIFY_NOTES="${VERIFY_NOTES}Script.js contains this profile's marker block."$'\n'
  else
    VERIFY_ERRORS="${VERIFY_ERRORS}Script.js does not contain this profile's marker block. Run the installer again, or use Enable.command."$'\n'
  fi
  if [ -f "$SCRIPT_LIVE" ]; then
    set +e
    check_js_syntax "$SCRIPT_LIVE"
    local js_rc=$?
    set -e
    if [ "$js_rc" = "0" ]; then
      VERIFY_NOTES="${VERIFY_NOTES}Script.js passed the syntax check."$'\n'
    elif [ "$js_rc" = "1" ]; then
      VERIFY_ERRORS="${VERIFY_ERRORS}Script.js failed the syntax check. Do not click the subscription yet; keep this copy for troubleshooting."$'\n'
    else
      VERIFY_NOTES="${VERIFY_NOTES}node is not installed on this Mac; Script.js syntax check was skipped."$'\n'
    fi
  fi
  ACCOUNT_NAME="$name"
  ACCOUNT_EMAIL="$email"
  ACCOUNT_DIR="$dir"
  ACCOUNT_PORT="$port"
  ACCOUNT_NODE="$node"
  ACCOUNT_EXT="$ext_dir"
  EXT_OK=0
  EXT_LOADED=0
  EXT_ENABLED=0
  EXT_CONFLICT=0
  EXT_MSG=""
  if [ -n "$dir" ] && [ -d "$ext_dir" ]; then
    check_chrome_extension "$dir" "$ext_dir" || true
    VERIFY_NOTES="${VERIFY_NOTES}${EXT_MSG}"$'\n'
  else
    EXT_MSG="Cannot check the extension yet: the profile directory or extension folder is missing."
  fi
}

verify_and_announce() {
  local account_id="$1" kind="${2:-status}"
  local wait_listen=0
  if [ "$kind" = "install" ] || [ "$kind" = "enable" ]; then
    wait_listen=1
  fi
  collect_account_status "$account_id"
  local summary hint
  summary="Profile: ${ACCOUNT_EMAIL:-(no signed-in email)} → ${ACCOUNT_NAME} → ${ACCOUNT_DIR}
Node: ${ACCOUNT_NODE}
Port: 127.0.0.1:${ACCOUNT_PORT}
Extension folder: ${ACCOUNT_EXT}"
  hint="You can also run ./setup.sh doctor or ./setup.sh verify at any time."

  if [ -n "$VERIFY_ERRORS" ]; then
    notify "⚠️ One more step" "Setup is not fully complete yet:
${VERIFY_ERRORS}
${summary}

What to do: make sure Clash Verge is running, run Enable.command in this profile folder, then click the current subscription on the profiles page. If the extension is not loaded yet, open chrome://extensions in this Chrome profile, turn on Developer mode, and load the extension folder above."
    open_extension_folder "$ACCOUNT_EXT"
    return 1
  fi

  if [ "$wait_listen" = "1" ] && [ "${TOOLKIT_VERIFY_RUNTIME:-}" != "1" ] && skip_interactive; then
    echo "File checks passed (test/non-interactive mode; not waiting for the port to listen)."
    echo "$summary"
    return 0
  fi

  if [ "$wait_listen" = "1" ] && ! skip_interactive; then
    notify "Click the current subscription in Clash Verge, then click OK" "The files are written. Next: on the Clash Verge profiles page, click the subscription you are currently using (do not restart Clash). Then come back here and click OK. The script will check port ${ACCOUNT_PORT}, the HTTPS exit IP, and the MV3 Guard extension.
${summary}"
    if ! wait_for_port "$ACCOUNT_PORT" up 50; then
      notify "⚠️ One more step" "The config files are written, but port ${ACCOUNT_PORT} is not listening yet. Usually this means the current subscription has not been clicked on the Clash Verge profiles page.
${summary}

Click the current subscription again, then run Verify-Setup.command.
If you still need to load the extension, open chrome://extensions in this profile and select:
${ACCOUNT_EXT}"
      open_extension_folder "$ACCOUNT_EXT"
      return 1
    fi
    echo "Port $ACCOUNT_PORT is listening."
  fi

  if ! port_listening "$ACCOUNT_PORT"; then
    notify "⚠️ One more step" "Port ${ACCOUNT_PORT} is not listening. Make sure Clash Verge is running, click the current subscription on the profiles page, then check again.
${summary}

${hint}"
    return 1
  fi

  if ! check_exit_ip "$ACCOUNT_PORT"; then
    notify "⚠️ One more step" "Port ${ACCOUNT_PORT} is listening, but an HTTPS exit IP check did not succeed. The upstream node may be unreachable, or you may need to click the subscription once more.
${summary}

Click the current subscription on the profiles page again, wait a few seconds, then run Verify-Setup.command."
    return 1
  fi

  check_chrome_extension "$ACCOUNT_DIR" "$ACCOUNT_EXT" || true
  if [ "$EXT_CONFLICT" = "1" ]; then
    notify "⚠️ Proxy extension conflict detected" "Clash listener ${ACCOUNT_PORT} passed (exit ${EXIT_IP}${EXIT_GEO:+, ${EXIT_GEO}}), BUT a competing proxy extension is also enabled in ${ACCOUNT_DIR}:
${EXT_MSG}

Open chrome://extensions in this Chrome window, disable any other proxy extensions, and confirm the Guard badge does not show a red '!'.
${summary}"
    return 1
  fi
  if [ "$EXT_OK" != "1" ]; then
    notify "⚠️ One more step" "The Clash side already passed (port ${ACCOUNT_PORT} is listening, exit ${EXIT_IP}${EXIT_GEO:+, ${EXIT_GEO}}), but the Guard extension is not active yet: ${EXT_MSG}

In this Chrome profile, open chrome://extensions, turn on Developer mode, click Load unpacked, and select:
${ACCOUNT_EXT}

That folder is open in Finder. After loading and enabling the extension, run Verify-Setup.command.
${summary}"
    open_extension_folder "$ACCOUNT_EXT"
    return 1
  fi

  notify "✅ Setup complete" "Local listener & extension checks passed.
Email: ${ACCOUNT_EMAIL:-(no signed-in email)}
Profile name: ${ACCOUNT_NAME} (${ACCOUNT_DIR})
Node: ${ACCOUNT_NODE}
Port: 127.0.0.1:${ACCOUNT_PORT}
Listener exit IP: ${EXIT_IP}${EXIT_GEO:+ (${EXIT_GEO})}
Extension: v2.0.1 Isolation Guard enabled (confirm badge shows no red '!' conflict in Chrome, and click '核验出口 IP' inside the window to confirm live browser routing)."
  return 0
}

open_chrome_profile() {
  local directory="$1"
  if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
    echo "Non-interactive mode: not opening Chrome."
    return 0
  fi
  open -na "Google Chrome" --args --profile-directory="$directory"
}

account_enable() {
  need_macos
  need_tools
  local account_id="$1"
  local port name ext_dir
  [ -f "$(account_meta_path "$account_id")" ] || die "No configuration was found for profile $account_id. Run the installer first."
  port="$(load_meta_field "$account_id" port)"
  name="$(load_meta_field "$account_id" chrome_profile_name)"
  ext_dir="$(account_ext_dir "$account_id")"
  if [ "${TOOLKIT_DRY_RUN:-}" = "1" ]; then
    echo "[DRY-RUN] Would enable dedicated listener for ${name} (id=${account_id}, port=127.0.0.1:${port}) in Script.js and set extension forceOff=false."
    return 0
  fi
  local bak work staged_script
  bak="$(backup_script "$account_id")"
  info "Backed up Script.js and account state to $bak"
  refresh_nodes_now >/dev/null || true
  port="$(load_meta_field "$account_id" port)"
  work="$(mktemp -d)"
  chmod 700 "$work"
  staged_script="$work/Script.js"
  cp -p "$SCRIPT_LIVE" "$staged_script"
  apply_block "$account_id" "$staged_script"
  set +e
  check_js_syntax "$staged_script"
  local js_rc=$?
  set -e
  if [ "$js_rc" = "1" ]; then
    rm -rf "$work"
    die "Generated Script.js failed syntax check; aborted without modifying live files."
  fi
  if ! (
    write_extension "$ext_dir" "$(load_meta_field "$account_id" extension_name)" "$port" proxy "$account_id"
    "$PYTHON" -c 'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); from file_lock import atomic_write_text; atomic_write_text(Path(sys.argv[3]), Path(sys.argv[2]).read_text(encoding="utf-8"))' "$LIB" "$staged_script" "$SCRIPT_LIVE"
  ); then
    restore_from_backup "$bak" "$account_id" || true
    rm -rf "$work"
    die "Failed while enabling ${account_id}; rolled back from $bak."
  fi
  rm -rf "$work"
  if skip_interactive; then
    echo "Wrote the enable configuration for ${name} (test/non-interactive mode; not checking the port or opening Chrome)."
    collect_account_status "$account_id"
    return 0
  fi
  verify_and_announce "$account_id" enable
}

account_disable() {
  need_macos
  need_tools
  local account_id="$1"
  local port name ext_dir
  [ -f "$(account_meta_path "$account_id")" ] || die "No configuration was found for profile $account_id."
  port="$(load_meta_field "$account_id" port)"
  name="$(load_meta_field "$account_id" chrome_profile_name)"
  ext_dir="$(account_ext_dir "$account_id")"
  if [ "${TOOLKIT_DRY_RUN:-}" = "1" ]; then
    echo "[DRY-RUN] Would remove Script.js marker block for ${name} (id=${account_id}, port=127.0.0.1:${port}) and set extension forceOff=true."
    return 0
  fi
  local bak work staged_script
  bak="$(backup_script "$account_id")"
  info "Backed up Script.js and account state to $bak"
  work="$(mktemp -d)"
  chmod 700 "$work"
  staged_script="$work/Script.js"
  cp -p "$SCRIPT_LIVE" "$staged_script"
  remove_block "$account_id" "$staged_script"
  set +e
  check_js_syntax "$staged_script"
  local js_rc=$?
  set -e
  if [ "$js_rc" = "1" ]; then
    rm -rf "$work"
    die "Updated Script.js failed syntax check; aborted without modifying live files."
  fi
  if ! (
    "$PYTHON" -c 'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); from file_lock import atomic_write_text; atomic_write_text(Path(sys.argv[3]), Path(sys.argv[2]).read_text(encoding="utf-8"))' "$LIB" "$staged_script" "$SCRIPT_LIVE"
    write_extension "$ext_dir" "$(load_meta_field "$account_id" extension_name)" "$port" direct "$account_id"
  ); then
    restore_from_backup "$bak" "$account_id" || true
    rm -rf "$work"
    die "Failed while disabling ${account_id}; rolled back from $bak."
  fi
  rm -rf "$work"
  if skip_interactive; then
    echo "Removed the marker block for ${name} (test/non-interactive mode; not checking the port)."
    return 0
  fi
  prompt_reload off "$name" "$port"
  if wait_for_port "$port" down 50; then
    echo "Port $port has stopped listening."
    notify "Restored defaults" "The dedicated port for ${name} is closed. Reload the extension (or restart this Chrome window) to return to default system routing. Other Chrome profiles were left untouched."
  else
    notify "One more step" "This profile's marker block has been removed, but port ${port} may still be listening. Click the current subscription on the Clash Verge profiles page once more."
  fi
}

prompt_reload() {
  local action="$1" name="$2" port="$3"
  local msg
  if [ "$action" = on ]; then
    msg="On the Clash Verge profiles page, click the subscription you are currently using (do not restart Clash). Then come back here and click OK; the script will check port ${port} for ${name}."
  else
    msg="On the Clash Verge profiles page, click the subscription you are currently using (do not restart Clash) so the dedicated port ${port} for ${name} is closed. Then come back here and click OK."
  fi
  notify "One more step: click the current subscription" "$msg"
}

install_account() {
  local profile_name="$1" node_name="$2" sub_name="$3" preferred_port="${4:-}"
  need_macos
  need_tools
  [ -f "$SCRIPT_LIVE" ] || die "$SCRIPT_LIVE not found. Confirm Clash Verge Rev has been launched at least once."
  [ -n "$profile_name" ] || die "A Chrome profile is required (provide the Gmail address, or --profile-dir)"
  [ -n "$node_name" ] || die "Node name is required"
  [ -n "$sub_name" ] || die "Subscription name is required"

  if [ "${TOOLKIT_DRY_RUN:-}" != "1" ]; then
    refresh_nodes_now >/dev/null || true
  fi

  local resolved dir name email
  if [[ "$profile_name" == *$'\t'* ]]; then
    resolved="$profile_name"
  else
    resolved="$(resolve_and_confirm_chrome "$profile_name" auto)" || return 1
  fi
  dir="$(printf '%s\n' "$resolved" | head -n1 | cut -f1)"
  name="$(printf '%s\n' "$resolved" | head -n1 | cut -f2)"
  email="$(printf '%s\n' "$resolved" | head -n1 | cut -f3)"
  [ -n "$dir" ] || die "Could not determine the Chrome profile directory."
  [ -d "$CHROME_USER_DATA/$dir" ] || die "Chrome profile directory does not exist: $dir"

  local matches match_n uid sname file flag chosen_file
  matches="$(mktemp)"
  resolve_subscription "$sub_name" > "$matches" || true
  match_n="$(wc -l < "$matches" | tr -d ' ')"
  [ "$match_n" != "0" ] || { rm -f "$matches"; die "No subscription named \"${sub_name}\" was found. Use the exact name shown on the Clash Verge profiles page."; }

  if [ "$match_n" != "1" ]; then
    local found=0 uid_keep="" sname_keep=""
    while IFS=$'\t' read -r uid sname file flag; do
      local fpath="$CLASH_PROFILES/$file"
      [ -f "$fpath" ] || continue
      if "$PYTHON" "$LIB/extract_node.py" --file "$fpath" --list-names 2>/dev/null | grep -Fxq "$node_name"; then
        found=$((found+1))
        chosen_file="$file"
        uid_keep="$uid"
        sname_keep="$sname"
      fi
    done < "$matches"
    if [ "${found:-0}" = "1" ]; then
      uid="$uid_keep"
      sname="$sname_keep"
      file="$chosen_file"
    elif [ "${found:-0}" = "0" ]; then
      rm -f "$matches"
      die "Several subscriptions share the name \"${sub_name}\", but none of them contain this node name."
    else
      rm -f "$matches"
      die "Several subscriptions named \"${sub_name}\" contain this node. Pass the subscription uid instead (run internal/list-subscriptions.sh)."
    fi
  else
    IFS=$'\t' read -r uid sname file flag < "$matches"
  fi
  rm -f "$matches"

  local mapped
  set +e
  mapped="$(resolve_live_node_name "$node_name" "$uid" 2>/dev/null)"
  local map_rc=$?
  set -e
  if [ "$map_rc" = "0" ] && [ -n "$mapped" ] && [ "$mapped" != "$node_name" ]; then
    info "Node renamed in subscription ${sname}: ${node_name}  →  ${mapped} (setup will use the new name)"
    node_name="$mapped"
  fi

  local fpath="$CLASH_PROFILES/$file"
  [ -f "$fpath" ] || die "Subscription file does not exist: $file"

  local account_id existing_meta=0
  account_id="$(resolve_account_id "$dir" "$name")"
  if [ -f "$(account_meta_path "$account_id")" ]; then
    existing_meta=1
  fi

  if [ "$existing_meta" = "1" ] && [ "${TOOLKIT_OVERWRITE:-}" != "1" ] && [ "${TOOLKIT_DRY_RUN:-}" != "1" ]; then
    if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
      die "Profile \"${dir}\" (id: \"${account_id}\") is already configured. To overwrite, pass --overwrite."
    fi
    local ans
    ans="$(ask_text "Existing setup" "A dedicated node is already configured for ${name} (${dir}, id: ${account_id}). Type overwrite to update it with the new node details, or cancel." "")" || die "Cancelled"
    [ "$(printf '%s' "$ans" | tr '[:upper:]' '[:lower:]')" = "overwrite" ] || die "Cancelled"
  fi

  local port
  port="$(resolve_port "$preferred_port" "$account_id")"

  local work
  work="$(mktemp -d)"
  chmod 700 "$work"
  local proxy_json="$work/proxy.json"
  if ! "$PYTHON" "$LIB/extract_node.py" --file "$fpath" --name "$node_name" --output "$proxy_json"; then
    rm -rf "$work"
    die "Could not copy node \"${node_name}\" from subscription \"${sname}\". Check the exact full name."
  fi

  local dest="$ACCOUNTS/$account_id"
  local fixed_name="${account_id}-dedicated"
  if [ "$existing_meta" = "1" ]; then
    local prev_fixed
    prev_fixed="$(load_meta_field "$account_id" fixed_proxy_name 2>/dev/null || true)"
    [ -n "$prev_fixed" ] && fixed_name="$prev_fixed"
  fi
  local listener="chrome-dedicated-${account_id}"
  local ext_name="IP Guard · ${name} (:${port})"
  local comment="profile=${name} dir=${dir} email=${email} sub=${sname} node=${node_name}  copied=$(date +%Y-%m-%d)"

  if [ "${TOOLKIT_DRY_RUN:-}" = "1" ]; then
    rm -rf "$work"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  DRY-RUN PREVIEW (no files or Script.js were modified)"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  Action:          $([ "$existing_meta" = "1" ] && echo "UPDATE existing binding" || echo "CREATE new binding")"
    echo "  Account ID:      ${account_id} (canonical from profile_dir='${dir}')"
    echo "  Chrome Profile:  ${name} (${dir}${email:+, $email})"
    echo "  Subscription:    ${sname} (uid=${uid}, file=${file})"
    echo "  Outbound Node:   ${node_name}"
    echo "  Dedicated Port:  127.0.0.1:${port}"
    echo "  Target Folder:   ${dest}"
    echo "  Script.js Block: // >>> chrome-dedicated:${account_id}"
    return 0
  fi

  # Stage entire account tree + updated Script.js inside $work first, validate syntax, then commit atomically with rollback!
  local stage_acc="$work/account"
  local stage_inner="$stage_acc/internal"
  mkdir -p "$stage_acc" "$stage_inner"
  chmod 700 "$stage_acc" "$stage_inner"

  if ! "$PYTHON" "$LIB/script_edit.py" build-block \
    --id "$account_id" \
    --fixed-name "$fixed_name" \
    --listener "$listener" \
    --port "$port" \
    --proxy-json "$proxy_json" \
    --output "$stage_inner/block.js" \
    --comment "$comment"; then
    rm -rf "$work"
    die "Failed to build Script.js marker block."
  fi
  chmod 600 "$stage_inner/block.js"

  "$PYTHON" - <<PY "$stage_inner/meta.json"
import json, sys, time
from pathlib import Path
meta = {
  "id": $(json_escape "$account_id"),
  "chrome_profile_name": $(json_escape "$name"),
  "chrome_profile_dir": $(json_escape "$dir"),
  "chrome_gmail": $(json_escape "$email"),
  "subscription_name": $(json_escape "$sname"),
  "subscription_uid": $(json_escape "$uid"),
  "subscription_file": $(json_escape "$file"),
  "node_name": $(json_escape "$node_name"),
  "fixed_proxy_name": $(json_escape "$fixed_name"),
  "listener": $(json_escape "$listener"),
  "port": int("$port"),
  "extension_name": $(json_escape "$ext_name"),
  "extension_version": "2.0.1",
  "created_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
}
p = Path(sys.argv[1])
p.write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
p.chmod(0o600)
PY

  write_extension "$stage_acc/chrome-extension" "$ext_name" "$port" proxy "$account_id" "$stage_inner/meta.json"
  write_account_commands "$stage_acc" "$account_id" "$TOOLKIT_ROOT" "$stage_inner"
  cat > "$stage_inner/Open-This-Profile-in-Chrome.command" <<CMD
#!/bin/bash
open -na "Google Chrome" --args --profile-directory=$(json_escape "$dir")
CMD
  chmod +x "$stage_inner/Open-This-Profile-in-Chrome.command"

  local stage_script="$work/Script.js"
  cp -p "$SCRIPT_LIVE" "$stage_script"
  apply_block "$account_id" "$stage_script" "$stage_inner/block.js"

  set +e
  check_js_syntax "$stage_script"
  local js_rc=$?
  set -e
  if [ "$js_rc" = "1" ]; then
    rm -rf "$work"
    die "Staged Script.js failed JavaScript syntax validation; aborted before touching live files."
  fi

  # Backup BEFORE mutating live accounts/<id> or live Script.js
  local bak
  bak="$(backup_script "$account_id")"

  mkdir -p "$ACCOUNTS"
  chmod 700 "$ACCOUNTS" 2>/dev/null || true
  local same_fs_stage="$ACCOUNTS/.stage-${account_id}-$$"
  rm -rf "$same_fs_stage"

  if ! (
    set -e
    cp -pR "$stage_acc" "$same_fs_stage"
    chmod 700 "$same_fs_stage" "$same_fs_stage/internal" 2>/dev/null || true
    rm -rf "$dest"
    mv "$same_fs_stage" "$dest"
    "$PYTHON" -c 'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); from file_lock import atomic_write_text; atomic_write_text(Path(sys.argv[3]), Path(sys.argv[2]).read_text(encoding="utf-8"))' "$LIB" "$stage_script" "$SCRIPT_LIVE"
  ); then
    rm -rf "$same_fs_stage" "$work"
    restore_from_backup "$bak" "$account_id" || true
    die "Transaction failed while committing files; rolled back cleanly from $bak."
  fi
  rm -rf "$work"

  info "Wrote v2.0.1 setup for ${name} (${dir}):"
  info "  Account ID: ${account_id}"
  info "  Profile folder: $dest"
  info "  Dedicated port: 127.0.0.1:${port} (Clash mixed SOCKS5 + HTTP)"
  info "  Fixed node name: ${fixed_name}"
  info "  Backup: $bak"
  info "  Enable: $dest/Enable.command"
  info "  Disable-Restore-Defaults: $dest/Disable-Restore-Defaults.command"
  info "  MV3 Guard v2.0.1 Extension: $dest/chrome-extension (Control-Check + Fail-Closed + WebRTC Shield)"
  info "Next: click the current subscription on the Clash Verge profiles page, then load $dest/chrome-extension at chrome://extensions in the ${name} Chrome window."

  if [ "${TOOLKIT_SKIP_PROMPT:-}" = "1" ]; then
    echo "Files written (test/non-interactive mode; not waiting for the port to listen)."
    collect_account_status "$account_id" || true
    return 0
  fi
  verify_and_announce "$account_id" install
}
