#!/bin/bash
# Shared helpers. Never print a node's uuid, password, or other auth fields to the terminal or a dialog.
set -euo pipefail

toolkit_root() {
  if [ -n "${TOOLKIT_ROOT:-}" ]; then
    cd "$TOOLKIT_ROOT" >/dev/null
    pwd
    return
  fi
  local here cand
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  for cand in "$here/../.." "$here/.."; do
    if [ -d "$cand/accounts" ] \
      || [ -f "$cand/GUIDE.md" ] || [ -f "$cand/Install-New-Account.command" ] \
      || [ -f "$cand/使用说明.md" ] || [ -f "$cand/一键安装-新账号.command" ] \
      || [ -f "$cand/一键配置.command" ] || [ -f "$cand/README.md" ]; then
      cd "$cand" >/dev/null
      pwd
      return
    fi
  done
  # Last resort: parent of a legacy lib/ layout
  cd "$here/.." >/dev/null
  pwd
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
LIB="$(first_existing_dir "$TOOLKIT_ROOT/internal/lib" "$TOOLKIT_ROOT/内部/lib" "$TOOLKIT_ROOT/lib")"
TEMPLATES="$(first_existing_dir "$TOOLKIT_ROOT/internal/templates" "$TOOLKIT_ROOT/内部/templates" "$TOOLKIT_ROOT/templates")"
ACCOUNTS="$TOOLKIT_ROOT/accounts"
BACKUPS="$(first_existing_dir "$TOOLKIT_ROOT/backups" "$TOOLKIT_ROOT/备份")"
HPCJOEY_DIR="${HPCJOEY_DIR:-$HOME/Documents/Chrome-hpcJoey-日本代理}"
CLASH_DIR="${CLASH_DIR:-$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev}"
CLASH_PROFILES="$CLASH_DIR/profiles"
SCRIPT_LIVE="$CLASH_PROFILES/Script.js"
PROFILES_YAML="$CLASH_DIR/profiles.yaml"
CHROME_LOCAL_STATE="${CHROME_LOCAL_STATE:-$HOME/Library/Application Support/Google/Chrome/Local State}"
CHROME_USER_DATA="${CHROME_USER_DATA:-$HOME/Library/Application Support/Google/Chrome}"
PYTHON="${TOOLKIT_PYTHON:-python3}"
RESERVED_PORTS_ALWAYS="7890,7895,7898,7899,9097"
RESERVED_PORT_LABELS="7890:Clash mixed-port,7895:Clash redir-port,7898:Clash socks-port,7899:Clash port,9097:Clash external-controller"
PORT_MIN=17841
ALLOC_PORT_MIN=17842
PORT_MAX=17999

die() { echo "Error: $1" >&2; exit 1; }
info() { echo "$1"; }

need_macos() {
  if [ "${TOOLKIT_TEST_MODE:-}" = "1" ]; then
    return 0
  fi
  if [ "$(uname -s)" != "Darwin" ]; then
    die "This toolkit runs on macOS (it needs Clash Verge and Chrome on this Mac)."
  fi
}

skip_interactive() {
  [ "${TOOLKIT_SKIP_PROMPT:-}" = "1" ] || [ "${TOOLKIT_TEST_MODE:-}" = "1" ] || [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]
}

need_tools() {
  command -v "$PYTHON" >/dev/null || die "python3 not found"
    [ -f "$LIB/script_edit.py" ] || die "$LIB/script_edit.py not found"
  [ -f "$LIB/extract_node.py" ] || die "$LIB/extract_node.py not found"
}

json_escape() {
  "$PYTHON" -c 'import json,sys; print(json.dumps(sys.stdin.read()[:-1] if False else sys.argv[1], ensure_ascii=False))' "$1"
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

ask_list() {
  local title="$1" prompt="$2"
  shift 2
  if [ "$#" -eq 0 ]; then
    die "No options available: $title"
  fi
  if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
    die "Non-interactive mode is missing a required value: $title"
  fi
  local items="" arg
  for arg in "$@"; do
    items+=" $(json_escape "$arg")"
  done
  # shellcheck disable=SC2086
  local out
  out="$(osascript -e "choose from list {$(echo $items | sed 's/^ //;s/ /,/g')} with prompt $(json_escape "$prompt") with title $(json_escape "$title") multiple selections allowed false empty selection allowed false")" || true
  if [ -z "$out" ] || [ "$out" = "false" ]; then
    die "Cancelled"
  fi
  printf '%s\n' "$out"
}

# choose from list with comma-separated reconstruction is unsafe if names contain commas.
# Use a file-based AppleScript list builder instead.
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
# AppleScript list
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
  local stamp dest
  stamp="$(date +%Y%m%d-%H%M%S)"
  dest="$BACKUPS/$stamp"
  mkdir -p "$dest"
  if [ -f "$SCRIPT_LIVE" ]; then
    cp -p "$SCRIPT_LIVE" "$SCRIPT_LIVE.toolkit-bak-$stamp"
    cp -p "$SCRIPT_LIVE" "$dest/Script.js"
    shasum -a 256 "$dest/Script.js" > "$dest/SHA256SUMS"
  fi
  if [ -f "$PROFILES_YAML" ]; then
    # profiles.yaml may contain subscription URLs; keep the backup only in the local backups folder and never print it
    cp -p "$PROFILES_YAML" "$dest/profiles.yaml"
  fi
  echo "$dest"
}

list_chrome_rows() {
  [ -f "$CHROME_LOCAL_STATE" ] || die "Chrome Local State was not found. Confirm Google Chrome is installed."
  "$PYTHON" "$LIB/list_sources.py" chrome --local-state "$CHROME_LOCAL_STATE"
}

resolve_chrome_profile() {
  # Legacy caller: exact match on the profile directory name. For email, use resolve_chrome_account.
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
  # Print a status/mode header and match rows: dir\tname\temail
  local input="$1" mode="${2:-auto}"
  "$PYTHON" "$LIB/list_sources.py" chrome-resolve --local-state "$CHROME_LOCAL_STATE" --input "$input" --mode "$mode"
}

confirm_chrome_account() {
  local email="$1" name="$2" directory="$3"
  local line="A dedicated node will be installed for this Chrome account:
${email:-(no signed-in email)} → ${name} → ${directory}"
  # Confirmation text goes to stderr so command substitution does not capture it
  echo "$line" >&2
  if skip_interactive || [ "${TOOLKIT_YES:-}" = "1" ]; then
    echo "Confirmed." >&2
    return 0
  fi
  local ans
  if command -v osascript >/dev/null; then
    if osascript -e "display dialog $(json_escape "$line") buttons {\"Cancel\",\"Confirm\"} default button 2 cancel button 1 with title $(json_escape "Confirm Chrome account")" >/dev/null; then
      return 0
    fi
    die "Cancelled"
  fi
  ans="$(ask_text "Confirm Chrome account" "${line}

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
  # Argument: user input (email or profile directory name). Output: dir\tname\temail
  local raw="$1" mode="${2:-auto}"
  [ -f "$CHROME_LOCAL_STATE" ] || die "Chrome Local State was not found. Confirm Google Chrome is installed. This only reads the profile list; it does not change Chrome."
  local out status mode_used
  set +e
  out="$(chrome_resolve_input "$raw" "$mode" 2>/dev/null)"
  local rc=$?
  set -e
  status="$(printf '%s\n' "$out" | awk -F= '/^status=/{print $2; exit}')"
  mode_used="$(printf '%s\n' "$out" | awk -F= '/^mode=/{print $2; exit}')"
  local rows
  rows="$(printf '%s\n' "$out" | awk -F '\t' 'NF>=2 && $0 !~ /^status=/ && $0 !~ /^mode=/')"
  if [ "$rc" != "0" ] || [ "$status" = "none" ] || [ -z "$rows" ]; then
    if [ "$mode" = "email" ] || { [ "$mode" = "auto" ] && [[ "$raw" == *@* ]]; }; then
      echo "No Chrome profile is signed in as "${raw}". Check that this address is signed in to Chrome." >&2
      echo "Signed-in addresses on this Mac (no guessing):" >&2
      local listed
      listed="$(list_logged_in_emails)"
      if [ -n "$listed" ]; then
        printf '%s\n' "$listed" >&2
      else
        echo "(No Google-signed-in profiles. You can use a profile directory name instead, such as Default or Profile 5.)" >&2
      fi
      die "Retry with one of the addresses above, or use a profile directory name if the profile is not signed in to Google."
    fi
    die "Profile directory "${raw}" was not found. Run internal/list-chrome-profiles.sh to see directory names. Profiles that are not signed in to Google can only be selected by directory name."
  fi
  if [ "$status" = "many" ]; then
    echo "This email matches more than one Chrome profile. Choose one directory; do not guess:" >&2
    printf '%s\n' "$rows" | awk -F '\t' '{printf "  %s → %s → %s\n", ($3==""?"(no signed-in email)":$3), $2, $1}' >&2
    die "Pass --profile-dir with the profile directory name (for example, Profile 5)."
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
  # prints: uid \t name \t file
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
  if [ "$n" = "1" ]; then
    cat "$matches"
    rm -f "$matches"
    return 0
  fi
  # Duplicate subscription names: print all matches and let the caller decide
  cat "$matches"
  rm -f "$matches"
  return 0
}

resolve_live_node_name() {
  local name="$1"
  "$PYTHON" "$LIB/refresh_nodes.py" --toolkit-root "$TOOLKIT_ROOT" --clash-dir "$CLASH_DIR" --resolve-name "$name"
}

refresh_nodes_now() {
  local extra="${1:-}"
  # shellcheck disable=SC2086
  "$PYTHON" "$LIB/refresh_nodes.py" --toolkit-root "$TOOLKIT_ROOT" --clash-dir "$CLASH_DIR" \
    ${HPCJOEY_DIR:+--hpcjoey-dir "$HPCJOEY_DIR"} $extra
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

# Legacy function name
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
  # lsof may miss a port listening with service privileges; also confirm with a local connect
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

# Output: port<TAB>reason. The same port may appear on more than one line.
port_occupancy_rows() {
  local allow_id="${1:-}"
  local p label id name email meta
  IFS=',' read -r -a reserved <<< "$RESERVED_PORTS_ALWAYS"
  local i pair key val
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
  # 17841 is always treated as reserved for a pre-existing hpcJoey setup, unless that account is the one being changed
  if [ "$allow_id" != "hpcjoey-jp" ] && [ "$allow_id" != "hpcJoey" ] && [ "$allow_id" != "hpcjoey" ]; then
    printf '%s\t%s\n' "17841" "reserved port (hpcJoey)"
  fi
  local script_ports own_port=""
  if [ -n "$allow_id" ] && [ -f "$(account_meta_path "$allow_id" 2>/dev/null || true)" ]; then
    own_port="$(load_meta_field "$allow_id" port 2>/dev/null || true)"
  fi
  script_ports="$(used_script_ports)"
  if [ -n "$script_ports" ]; then
    IFS=',' read -r -a arr <<< "$script_ports"
    for p in "${arr[@]}"; do
      [ -n "$p" ] || continue
      if [ "$p" = "17841" ]; then
        continue
      fi
      # When overwriting the same account, allow it to keep the port already written in Script.js
      if [ -n "$own_port" ] && [ "$p" = "$own_port" ]; then
        continue
      fi
      printf '%s\t%s\n' "$p" "listener in Script.js"
    done
  fi
  if [ -d "$ACCOUNTS" ]; then
    for meta in "$ACCOUNTS"/*/internal/meta.json "$ACCOUNTS"/*/内部/meta.json "$ACCOUNTS"/*/meta.json; do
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
        label="account ${name:-$id}"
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
    if p < 17841 or p > 17999:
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
  # An empty value means auto-assign later and is not an error
  local raw="$1" allow_id="${2:-}"
  local p reasons
  p="$(printf '%s' "$raw" | tr -d '[:space:]')"
  if [ -z "$p" ]; then
    return 0
  fi
  if ! [[ "$p" =~ ^[0-9]+$ ]]; then
    echo "The port must be an integer between 17842 and 17999. Do not enter a node name or an IP address."
    return 1
  fi
  if [ "$p" -lt "$ALLOC_PORT_MIN" ] || [ "$p" -gt "$PORT_MAX" ]; then
    echo "Port $p is outside the allowed range 17842–17999. 17841 is reserved, and Clash main ports cannot be used."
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
  # Legacy caller: still honors a comma-separated list in used
  if [ -n "$used" ]; then
    case ",$RESERVED_PORTS_ALWAYS,$used," in
      *",$p,"*) return 0 ;;
    esac
  fi
  [ -n "$(port_reasons "$p")" ] && return 0
  port_listening "$p"
}

resolve_port() {
  # Usage: resolve_port [preferred port] [current account id]
  # In interactive mode, an unavailable port shows who is using it and a recommended free port, then asks again.
  local preferred="${1:-}" account_id="${2:-}"
  local suggested ans err
  suggested="$(next_free_port "$account_id")" || die "No free port is available in 17842-17999"
  preferred="$(printf '%s' "$preferred" | tr -d '[:space:]')"
  if skip_interactive; then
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
    ans="$(ask_text "Dedicated port (optional)" "Leave the dedicated port blank to auto-assign (recommended free port: ${suggested}). Range: 17842–17999.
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
    suggested="$(next_free_port "$account_id")" || die "No free port is available in 17842-17999"
    ans="$(ask_text "Port unavailable" "${err}

Recommended free port: ${suggested}. Enter this port, or leave it blank to auto-assign.
Dedicated ports already in use: $(occupied_ports_summary "$account_id")" "$suggested")" || die "Cancelled"
    preferred="$(printf '%s' "$ans" | tr -d '[:space:]')"
  done
}

# Legacy function name
pick_port() {
  resolve_port "${1:-}" "${2:-}"
}

sanitize_id() {
  local profile_dir="$1" profile_name="$2"
  local raw id
  raw="$profile_name"
  if [[ "$raw" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    id="$raw"
  else
    id="$profile_dir"
  fi
  id="$(echo "$id" | tr '[:upper:]' '[:lower:]' | tr -c 'A-Za-z0-9._-' '-' | sed 's/-\+/-/g;s/^-//;s/-$//')"
  [ -n "$id" ] || id="account"
  # Avoid clashing with a migrated hpcjoey-jp id: a profile named hpcJoey keeps the id hpcjoey
  echo "$id"
}

write_extension() {
  local dest="$1" ext_name="$2" port="$3" mode="${4:-proxy}"
  mkdir -p "$dest"
  local manifest bg
  manifest="$(cat "$TEMPLATES/manifest.json.tpl")"
  manifest="${manifest//__EXT_NAME__/$ext_name}"
  manifest="${manifest//__PORT__/$port}"
  printf '%s\n' "$manifest" > "$dest/manifest.json"
  if [ "$mode" = "direct" ]; then
    cp "$TEMPLATES/background-direct.js" "$dest/background.js"
  else
    bg="$(cat "$TEMPLATES/background.js.tpl")"
    bg="${bg//__PORT__/$port}"
    printf '%s\n' "$bg" > "$dest/background.js"
  fi
}

write_account_commands() {
  local dest="$1" account_id="$2" root="$3"
  local on off inner off_tpl
  inner="$(account_inner_dir "$account_id")"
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
if [ -f "\$ROOT/刷新节点.command" ]; then
  exec /bin/bash "\$ROOT/刷新节点.command" "\$@"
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
elif [ -f "\$ROOT/内部/验证配置.sh" ]; then
  exec /bin/bash "\$ROOT/内部/验证配置.sh" --account "\$ACCOUNT_ID" "\$@"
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
  elif [ -f "$ACCOUNTS/$id/内部/meta.json" ]; then
    echo "$ACCOUNTS/$id/内部/meta.json"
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
  elif [ -f "$ACCOUNTS/$id/内部/block.js" ]; then
    echo "$ACCOUNTS/$id/内部/block.js"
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
  local id="$1"
  if [ -d "$ACCOUNTS/$id/internal" ]; then
    echo "$ACCOUNTS/$id/internal"
  elif [ -d "$ACCOUNTS/$id/内部" ]; then
    echo "$ACCOUNTS/$id/内部"
  else
    echo "$ACCOUNTS/$id/internal"
  fi
}

load_meta_field() {
  local id="$1" field="$2"
  "$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get(sys.argv[2],"") or "")' "$(account_meta_path "$id")" "$field"
}

apply_block() {
  local account_id="$1"
  local block="$(account_block_path "$account_id")"
  [ -f "$block" ] || die "$block not found. Run the one-click installer first."
  [ -f "$SCRIPT_LIVE" ] || die "The global extension script Script.js was not found"
  "$PYTHON" "$LIB/script_edit.py" upsert "$SCRIPT_LIVE" --id "$account_id" --block "$block"
}

remove_block() {
  local account_id="$1"
  [ -f "$SCRIPT_LIVE" ] || die "The global extension script Script.js was not found"
  "$PYTHON" "$LIB/script_edit.py" remove "$SCRIPT_LIVE" --id "$account_id"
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
  # Set EXIT_IP and EXIT_GEO, and print a one-line summary. Never print node credentials.
  local port="$1"
  EXIT_IP=""
  EXIT_GEO=""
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
  local url ip
  for url in "https://api.ipify.org" "http://api.ipify.org" "https://ifconfig.me/ip"; do
    ip="$(curl -sS --max-time 12 -x "http://127.0.0.1:${port}" "$url" 2>/dev/null | tr -d "[:space:]" || true)"
    if [[ "$ip" =~ ^[0-9a-fA-F:.]+$ ]]; then
      EXIT_IP="$ip"
      break
    fi
  done
  if [ -z "$EXIT_IP" ]; then
    echo "Port $port is listening, but an exit IP could not be fetched (the network or node may be temporarily unavailable)."
    return 1
  fi
  EXIT_GEO="$("$PYTHON" -c '
import json,sys,urllib.request
ip=sys.argv[1]
urls=[
  "http://ip-api.com/json/%s?fields=status,country,regionName,isp,org,query" % ip,
  "https://ipapi.co/%s/json/" % ip,
]
for url in urls:
    try:
        with urllib.request.urlopen(url, timeout=8) as resp:
            d=json.loads(resp.read().decode())
        country=d.get("country") or d.get("country_name") or ""
        region=d.get("regionName") or d.get("region") or ""
        org=d.get("isp") or d.get("org") or ""
        text=" ".join(x for x in (country, region, org) if x).strip()
        if text:
            print(text)
            break
    except Exception:
        continue
' "$EXIT_IP" 2>/dev/null || true)"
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
ids=se.list_account_ids(text)
if aid in ids:
    raise SystemExit(0)
if aid in ("hpcjoey-jp","hpcJoey","hpcjoey") and se.has_hpcjoey(text):
    raise SystemExit(0)
raise SystemExit(1)
' "$SCRIPT_LIVE" "$LIB" "$account_id"
}

check_js_syntax() {
  # 0=pass 1=fail 2=skipped (no checker available)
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

is_hpcjoey_id() {
  local q
  q="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
  case "$q" in
    hpcjoey|hpcjoey-jp|hpcjoeyjp) return 0 ;;
    *) return 1 ;;
  esac
}

hpcjoey_profile_dir() {
  printf '%s\n' "${HPCJOEY_CHROME_DIR:-Profile 9}"
}

hpcjoey_node_name() {
  # Read only the node= display name from the Script.js marker-block comment; never read credential fields
  if [ ! -f "$SCRIPT_LIVE" ]; then
    echo "hpcJoey node"
    return 0
  fi
  "$PYTHON" -c '
import re, sys
from pathlib import Path
text = Path(sys.argv[1]).read_text(encoding="utf-8")
block = ""
m = re.search(r"// >>> chrome-dedicated:hpcjoey-jp.*?\n(.*?)// <<< chrome-dedicated:hpcjoey-jp", text, re.S)
if m:
    block = m.group(1)
for ln in block.splitlines():
    if "node=" not in ln:
        continue
    low = ln.lower()
    if "uuid" in low or "password" in low:
        continue
    mm = re.search(r"node=(\S+(?:\s+\S+)*?)(?:\s{2,}|\s+copied=|\s*$)", ln)
    if mm:
        name = mm.group(1).strip()
        if name:
            print(name)
            raise SystemExit(0)
print("hpcJoey node")
' "$SCRIPT_LIVE"
}

check_chrome_extension() {
  # Set EXT_LOADED / EXT_ENABLED / EXT_OK / EXT_MSG. Reads only Preferences / Secure Preferences.
  local profile_dir="$1" ext_dir="$2"
  EXT_LOADED=0
  EXT_ENABLED=0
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
  return 1
}

find_account_id() {
  local query="$1" id meta email name
  query="$(printf '%s' "$query" | tr -d '[:space:]')"
  [ -n "$query" ] || return 1
  if is_hpcjoey_id "$query"; then
    echo "hpcJoey"
    return 0
  fi
  if [ -f "$(account_meta_path "$query")" ]; then
    echo "$query"
    return 0
  fi
  if [ -d "$ACCOUNTS" ]; then
    for meta in "$ACCOUNTS"/*/internal/meta.json "$ACCOUNTS"/*/内部/meta.json "$ACCOUNTS"/*/meta.json; do
      [ -f "$meta" ] || continue
      id="$(basename "$(dirname "$meta")")"
      if [ "$id" = "internal" ] || [ "$id" = "内部" ]; then id="$(basename "$(dirname "$(dirname "$meta")")")"; fi
      email="$(load_meta_field "$id" chrome_gmail)"
      name="$(load_meta_field "$id" chrome_profile_name)"
      if [ "$(printf '%s' "$email" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$query" | tr '[:upper:]' '[:lower:]')" ] \
        || [ "$name" = "$query" ]; then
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

# Collect verification results read-only. VERIFY_ERRORS / VERIFY_NOTES are newline-separated text.
collect_account_status() {
  local account_id="$1"
  VERIFY_ERRORS=""
  VERIFY_NOTES=""
  local dest ext_dir enable_cmd disable_cmd meta name email dir port node
  if is_hpcjoey_id "$account_id"; then
    dest="$HPCJOEY_DIR"
    ext_dir="$HPCJOEY_DIR/chrome-extension"
    enable_cmd="$(first_existing_file "$HPCJOEY_DIR/Enable.command" "$HPCJOEY_DIR/开启.command")"
    disable_cmd="$(first_existing_file "$HPCJOEY_DIR/Disable-Restore-Defaults.command" "$HPCJOEY_DIR/关闭-恢复默认.command")"
    name="hpcJoey"
    email=""
    dir="$(hpcjoey_profile_dir)"
    port="17841"
    node="$(hpcjoey_node_name)"
    account_id="hpcjoey-jp"
  else
    dest="$ACCOUNTS/$account_id"
    ext_dir="$(account_ext_dir "$account_id")"
    enable_cmd="$(first_existing_file "$dest/Enable.command" "$dest/开启.command")"
    disable_cmd="$(first_existing_file "$dest/Disable-Restore-Defaults.command" "$dest/关闭-恢复默认.command")"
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
  fi
  [ -d "$ext_dir" ] && [ -f "$ext_dir/manifest.json" ] && [ -f "$ext_dir/background.js" ] \
    || VERIFY_ERRORS="${VERIFY_ERRORS}Incomplete extension directory: ${ext_dir}"$'\n'
  [ -x "$enable_cmd" ] || [ -f "$enable_cmd" ] || VERIFY_ERRORS="${VERIFY_ERRORS}Missing enable script: ${enable_cmd}"$'\n'
  [ -x "$disable_cmd" ] || [ -f "$disable_cmd" ] || VERIFY_ERRORS="${VERIFY_ERRORS}Missing disable script: ${disable_cmd}"$'\n'
  if has_account_block "$account_id"; then
    VERIFY_NOTES="${VERIFY_NOTES}Script.js already contains this account's marker block."$'\n'
  else
    VERIFY_ERRORS="${VERIFY_ERRORS}Script.js does not contain this account's marker block. Run the installer again, or use Enable.command."$'\n'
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
  EXT_MSG=""
  if [ -n "$dir" ] && [ -d "$ext_dir" ]; then
    check_chrome_extension "$dir" "$ext_dir" || true
    VERIFY_NOTES="${VERIFY_NOTES}${EXT_MSG}"$'\n'
  else
    EXT_MSG="Cannot check the extension yet: the profile directory or extension folder is missing."
  fi
}

verify_and_announce() {
  # kind=install|enable|status
  local account_id="$1" kind="${2:-status}"
  local wait_listen=0
  if [ "$kind" = "install" ] || [ "$kind" = "enable" ]; then
    wait_listen=1
  fi
  collect_account_status "$account_id"
  local summary hint
  summary="Account: ${ACCOUNT_EMAIL:-(no signed-in email)} → ${ACCOUNT_NAME} → ${ACCOUNT_DIR}
Node: ${ACCOUNT_NODE}
Port: 127.0.0.1:${ACCOUNT_PORT}
Extension folder: ${ACCOUNT_EXT}"
  hint="You can also double-click Verify-Setup.command at any time, or run: internal/verify-account.sh ${ACCOUNT_EMAIL:-$account_id}"

  if [ -n "$VERIFY_ERRORS" ]; then
    notify "⚠️ One more step" "Setup is not fully complete yet:
${VERIFY_ERRORS}
${summary}

What to do: make sure Clash Verge is running, double-click Enable.command in this account folder, then click the current subscription on the profiles page. If the extension is not loaded yet, open chrome://extensions in this Chrome profile, turn on Developer mode, and load the extension folder above."
    open_extension_folder "$ACCOUNT_EXT"
    return 1
  fi

  # Install/enable unit tests only check files by default, so they do not wait for a real port.
  # Verify-setup (kind=status) and TOOLKIT_VERIFY_RUNTIME=1 must include the port, exit IP, and extension in the success criteria.
  if [ "$wait_listen" = "1" ] && [ "${TOOLKIT_VERIFY_RUNTIME:-}" != "1" ] && skip_interactive; then
    echo "File checks passed (test/non-interactive mode; not waiting for the port to listen)."
    echo "$summary"
    return 0
  fi

  if [ "$wait_listen" = "1" ] && ! skip_interactive; then
    notify "Click the current subscription in Clash Verge, then click OK" "The files are written, but one more step is required before they take effect: on the Clash Verge profiles page, click the subscription you are currently using (do not restart Clash). Then come back here and click OK. The script will check port ${ACCOUNT_PORT}, the exit IP, and the extension.
${summary}"
    if ! wait_for_port "$ACCOUNT_PORT" up 50; then
      notify "⚠️ One more step" "The config files are written, but port ${ACCOUNT_PORT} is not listening yet. Usually this means the current subscription has not been clicked on the Clash Verge profiles page, or you need to wait a few seconds after clicking.
${summary}

Click the current subscription again, then double-click Verify-Setup.command.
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
    notify "⚠️ One more step" "Port ${ACCOUNT_PORT} is listening, but an exit IP has not been fetched yet. The node may be temporarily unreachable, or you may need to click the subscription once more.
${summary}

Click the current subscription on the profiles page again, wait a few seconds, then double-click Verify-Setup.command."
    return 1
  fi

  # Recheck the extension after the exit IP succeeds, so a missing extension is never reported as full success
  check_chrome_extension "$ACCOUNT_DIR" "$ACCOUNT_EXT" || true
  if [ "$EXT_OK" != "1" ]; then
    notify "⚠️ One more step" "The Clash side already passed (port ${ACCOUNT_PORT} is listening, exit ${EXIT_IP}${EXIT_GEO:+, ${EXIT_GEO}}), but the extension is not ready: ${EXT_MSG}

In this Chrome profile, open chrome://extensions, turn on Developer mode, click Load unpacked, and select this folder:
${ACCOUNT_EXT}

That folder is open in Finder. After you load and enable the extension, double-click Verify-Setup.command.
${summary}"
    open_extension_folder "$ACCOUNT_EXT"
    return 1
  fi

  notify "✅ Setup complete" "Setup is complete.
Email: ${ACCOUNT_EMAIL:-(no signed-in email)}
Profile name: ${ACCOUNT_NAME}
Node: ${ACCOUNT_NODE}
Port: 127.0.0.1:${ACCOUNT_PORT}
Exit IP: ${EXIT_IP}${EXIT_GEO:+ (${EXIT_GEO})}
Extension: loaded and enabled in this Chrome profile."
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
  local port name directory ext_dir
  [ -f "$(account_meta_path "$account_id")" ] || die "No configuration was found for account $account_id. Run the one-click installer first."
  port="$(load_meta_field "$account_id" port)"
  name="$(load_meta_field "$account_id" chrome_profile_name)"
  directory="$(load_meta_field "$account_id" chrome_profile_dir)"
  ext_dir="$(account_ext_dir "$account_id")"
  local bak
  bak="$(backup_script)"
  info "Backed up Script.js to $bak"
  # Re-read subscriptions and apply renames before enabling, so a stale node name is not used
  refresh_nodes_now >/dev/null || true
  port="$(load_meta_field "$account_id" port)"
  write_extension "$ext_dir" "$(load_meta_field "$account_id" extension_name)" "$port" proxy
  apply_block "$account_id"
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
  local port name directory ext_dir
  [ -f "$(account_meta_path "$account_id")" ] || die "No configuration was found for account $account_id."
  port="$(load_meta_field "$account_id" port)"
  name="$(load_meta_field "$account_id" chrome_profile_name)"
  directory="$(load_meta_field "$account_id" chrome_profile_dir)"
  ext_dir="$(account_ext_dir "$account_id")"
  local bak
  bak="$(backup_script)"
  info "Backed up Script.js to $bak"
  remove_block "$account_id"
  # Switch the extension to the system proxy (this profile returns to default networking). Other accounts' extension files are not touched.
  # If the extension has not refreshed yet, PAC still falls back to DIRECT once the dedicated port is down, so the browser will not lose connectivity.
  write_extension "$ext_dir" "$(load_meta_field "$account_id" extension_name)" "$port" direct
  if skip_interactive; then
    echo "Removed the marker block for ${name} (test/non-interactive mode; not checking the port)."
    return 0
  fi
  prompt_reload off "$name" "$port"
  if wait_for_port "$port" down 50; then
    echo "Port $port has stopped listening."
    notify "Restored defaults" "The dedicated port for ${name} is closed. This browser is back on default networking and will not lose connectivity. Only this account was changed; dedicated setups for other Chrome accounts were left alone."
  else
    notify "One more step" "This account's marker block has been removed, but port ${port} may still be listening. Click the current subscription on the Clash Verge profiles page once more."
  fi
}

prompt_reload() {
  local action="$1" name="$2" port="$3"
  local msg
  if [ "$action" = on ]; then
    msg="On the Clash Verge profiles page, click the subscription you are currently using (do not restart Clash). Then come back here and click OK; the script will check port ${port}.
This only applies to the Chrome account ${name}.
If this is the first time, or you just disabled the setup: in this profile, open chrome://extensions, turn on Developer mode, and load the unpacked extension (or click Reload). The extension path is the chrome-extension folder in this account directory."
  else
    msg="On the Clash Verge profiles page, click the subscription you are currently using (do not restart Clash) so the dedicated port ${port} for ${name} is taken down. Then come back here and click OK.
This browser will return to default networking and will not lose connectivity. Other accounts are not affected."
  fi
  notify "One more step: click the current subscription" "$msg"
}

install_account() {
  local profile_name="$1" node_name="$2" sub_name="$3" preferred_port="${4:-}"
  need_macos
  need_tools
  [ -f "$SCRIPT_LIVE" ] || die "$SCRIPT_LIVE not found"
  [ -n "$profile_name" ] || die "A Chrome account is required (provide the Gmail address, or a profile directory name if it is not signed in)"
  [ -n "$node_name" ] || die "Node name is required"
  [ -n "$sub_name" ] || die "Subscription name is required"

  # Re-read the latest subscriptions: update renamed configured accounts, and map a typed old node name to the new name
  refresh_nodes_now >/dev/null || true
  local mapped
  set +e
  mapped="$(resolve_live_node_name "$node_name" 2>/dev/null)"
  local map_rc=$?
  set -e
  if [ "$map_rc" = "0" ] && [ -n "$mapped" ] && [ "$mapped" != "$node_name" ]; then
    info "Node renamed: ${node_name}  →  ${mapped} (setup will use the new name)"
    node_name="$mapped"
  fi

  local resolved dir name email
  # If the caller already confirmed and passed dir\tname\temail, use that; otherwise resolve again.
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

  if [ "$name" = "hpcJoey" ] || [ "$dir" = "Profile 9" ]; then
    if [ "${TOOLKIT_ALLOW_HPCJOEY:-}" != "1" ]; then
      die "hpcJoey (${dir}${email:+, }$email) already has a working setup in a separate folder. This toolkit will not change it by default. To configure a different account, use a different Gmail address. To let this toolkit take over that setup, set TOOLKIT_ALLOW_HPCJOEY=1 and run again."
    fi
  fi

  local matches match_n uid sname file flag chosen_file
  matches="$(mktemp)"
  resolve_subscription "$sub_name" > "$matches" || true
  match_n="$(wc -l < "$matches" | tr -d ' ')"
  [ "$match_n" != "0" ] || { rm -f "$matches"; die "No subscription named "${sub_name}" was found. Use the exact name shown on the Clash Verge profiles page."; }

  if [ "$match_n" != "1" ]; then
    # Duplicate subscription names: use the file that actually contains this node
    local found=0 uid_keep="" sname_keep=""
    while IFS=$'\t' read -r uid sname file flag; do
      local fpath="$CLASH_PROFILES/$file"
      [ -f "$fpath" ] || continue
      if "$PYTHON" "$LIB/extract_node.py" --file "$fpath" --list-names 2>/dev/null | grep -Fxq "$node_name"; then
        printf '%s\t%s\t%s\t%s\n' "$uid" "$sname" "$file" "$flag"
        found=$((found+1))
        chosen_file="$file"
        uid_keep="$uid"
        sname_keep="$sname"
      fi
    done < "$matches" > "${matches}.ok"
    if [ "${found:-0}" = "1" ]; then
      uid="$uid_keep"
      sname="$sname_keep"
      file="$chosen_file"
    elif [ "${found:-0}" = "0" ]; then
      rm -f "$matches" "${matches}.ok"
      die "Several subscriptions share the name "${sub_name}", but none of them contain this node name. Check the full node name."
    else
      rm -f "$matches" "${matches}.ok"
      die "Several subscriptions named "${sub_name}" contain this node. Set SUBSCRIPTION_NAME to that subscription's uid (run internal/list-subscriptions.sh to see uids)."
    fi
  else
    IFS=$'\t' read -r uid sname file flag < "$matches"
  fi
  rm -f "$matches" "${matches}.ok"

  local fpath="$CLASH_PROFILES/$file"
  [ -f "$fpath" ] || die "Subscription file does not exist: $file"

  local account_id
  account_id="$(sanitize_id "$dir" "$name")"
  if [ -f "$(account_meta_path "$account_id")" ] && [ "${TOOLKIT_OVERWRITE:-}" != "1" ]; then
    if [ "${TOOLKIT_NONINTERACTIVE:-}" = "1" ]; then
      die "Account id "${account_id}" already exists. To overwrite, pass --overwrite."
    fi
    local ans
    ans="$(ask_text "Existing setup" "A dedicated node is already configured for ${name} (id: ${account_id}). Type overwrite to update it with the new node details, or cancel." "")" || die "Cancelled"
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
    die "Could not copy node "${node_name}" from subscription "${sname}". Check the exact full name, including emoji and spaces."
  fi

  local dest="$ACCOUNTS/$account_id"
  local inner
  inner="$(account_inner_dir "$account_id")"
  mkdir -p "$dest" "$inner"
  chmod 700 "$dest" "$inner"
  local fixed_name="${name}-dedicated"
  local listener="chrome-dedicated-${account_id}"
  local ext_name="${name} dedicated proxy (127.0.0.1:${port})"
  local comment="profile=${name} dir=${dir} email=${email} sub=${sname} node=${node_name}  copied=$(date +%Y-%m-%d)"

  "$PYTHON" "$LIB/script_edit.py" build-block \
    --id "$account_id" \
    --fixed-name "$fixed_name" \
    --listener "$listener" \
    --port "$port" \
    --proxy-json "$proxy_json" \
    --output "$inner/block.js" \
    --comment "$comment"
  chmod 600 "$inner/block.js"
  rm -rf "$work"

  "$PYTHON" - <<PY
import json, time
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
  "created_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
}
Path("$inner/meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PY

  write_extension "$dest/chrome-extension" "$ext_name" "$port" proxy
  write_account_commands "$dest" "$account_id" "$TOOLKIT_ROOT"

  local bak
  bak="$(backup_script)"
  apply_block "$account_id"

  cat > "$inner/Open-This-Profile-in-Chrome.command" <<CMD
#!/bin/bash
open -na "Google Chrome" --args --profile-directory=$(json_escape "$dir")
CMD
  chmod +x "$inner/Open-This-Profile-in-Chrome.command"

  info "Wrote the setup for ${name}:"
  info "  Account folder: $dest"
  info "  Dedicated port: 127.0.0.1:${port}"
  info "  Fixed node name: ${fixed_name}"
  info "  Backup: $bak"
  info "  Enable: $dest/Enable.command"
  info "  Disable-Restore-Defaults: $dest/Disable-Restore-Defaults.command"
  info "Script.js now includes this account's marker block, but you still need to click the current subscription on the Clash Verge profiles page before it takes effect."
  info "The first time, open chrome://extensions in the ${name} Chrome profile, turn on Developer mode, and load the unpacked extension:"
  info "  $dest/chrome-extension"

  if [ "${TOOLKIT_SKIP_PROMPT:-}" = "1" ]; then
    echo "Files written (test/non-interactive mode; not waiting for the port to listen)."
    collect_account_status "$account_id" || true
    return 0
  fi
  verify_and_announce "$account_id" install
}
