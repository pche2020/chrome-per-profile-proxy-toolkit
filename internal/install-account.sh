#!/bin/bash
# Generate a global Script.js marker block, a Chrome-profile-only extension, and Enable / Disable-Restore-Defaults scripts from a few key details.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# This file usually lives in internal/. Prefer the parent as the toolkit root so "internal/" is not treated as the root.
if [ -f "$HERE/../GUIDE.md" ] || [ -f "$HERE/../Install-New-Account.command" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../使用说明.md" ] || [ -f "$HERE/../一键安装-新账号.command" ]; then
  TOOLKIT_ROOT="$(cd "$HERE/.." && pwd)"
elif [ -f "$HERE/internal/lib/toolkit.sh" ] || [ -f "$HERE/GUIDE.md" ] || [ -f "$HERE/Install-New-Account.command" ]; then
  TOOLKIT_ROOT="$HERE"
elif [ -f "$HERE/lib/toolkit.sh" ]; then
  TOOLKIT_ROOT="$HERE"
else
  TOOLKIT_ROOT="$HERE"
fi
export TOOLKIT_ROOT
# shellcheck source=/dev/null
if [ -f "$TOOLKIT_ROOT/internal/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"
elif [ -f "$TOOLKIT_ROOT/内部/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/内部/lib/toolkit.sh"
else
  source "$TOOLKIT_ROOT/lib/toolkit.sh"
fi

usage() {
  cat <<'EOF'
Usage:
  ./install-account.sh
  Double-click Install-New-Account.command, or:
  ./internal/install-account.sh --params ./examples/my-account.params
  ./internal/install-account.sh --email 'name@gmail.com' --node 'Exact Node Name' --subscription 'Subscription Name' [--port 17842] [--overwrite]

Required:
  1. The Gmail address signed in to this Chrome profile (from the avatar menu in the upper-right corner)
  2. The exact node name in Clash Verge
  3. The name of the subscription that contains that node
  4. Optional dedicated port (leave blank to auto-assign; reserved ports such as 17841 are skipped)

For a profile that is not signed in to Google, use --profile-dir instead (for example, Profile 5 or Default).

This will not change the system proxy, other Chrome accounts, or the global Merge.yaml.
If a separately managed account folder already exists, it is left alone by default.
EOF
}

EMAIL=""
PROFILE_DIR=""
LEGACY_PROFILE=""
NODE=""
SUB=""
PORT=""
PARAMS=""
OVERWRITE=0

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --params) PARAMS="${2:-}"; shift 2 ;;
    --email|--gmail) EMAIL="${2:-}"; shift 2 ;;
    --profile-dir) PROFILE_DIR="${2:-}"; shift 2 ;;
    --profile) LEGACY_PROFILE="${2:-}"; shift 2 ;;  # legacy: treat as email if it contains @, otherwise as a profile directory name
    --yes) TOOLKIT_YES=1; export TOOLKIT_YES; shift ;;
    --node) NODE="${2:-}"; shift 2 ;;
    --subscription|--sub) SUB="${2:-}"; shift 2 ;;
    --port) PORT="${2:-}"; shift 2 ;;
    --overwrite) OVERWRITE=1; shift ;;
    --noninteractive) TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_NONINTERACTIVE; shift ;;
    --skip-prompt) TOOLKIT_SKIP_PROMPT=1; export TOOLKIT_SKIP_PROMPT; shift ;;
    --test-mode) TOOLKIT_TEST_MODE=1; TOOLKIT_SKIP_PROMPT=1; TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_TEST_MODE TOOLKIT_SKIP_PROMPT TOOLKIT_NONINTERACTIVE; shift ;;
    --allow-hpcjoey) TOOLKIT_ALLOW_HPCJOEY=1; export TOOLKIT_ALLOW_HPCJOEY; shift ;;
    --*) die "Unknown argument: $1" ;;
    *)
      if [ -z "$PARAMS" ] && [ -f "$1" ]; then
        PARAMS="$1"
        shift
      else
        die "Unrecognized argument: $1"
      fi
      ;;
  esac
done

load_params() {
  local file="$1"
  [ -f "$file" ] || die "Params file not found: $file"
  local line key val
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      ""|\#*) continue ;;
    esac
    [[ "$line" == *"="* ]] || die "Params file lines must be KEY=VALUE: $line"
    key="${line%%=*}"
    val="${line#*=}"
    case "$key" in
      CHROME_GMAIL|CHROME_EMAIL|GMAIL) EMAIL="${EMAIL:-$val}" ;;
      CHROME_PROFILE_DIR) PROFILE_DIR="${PROFILE_DIR:-$val}" ;;
      CHROME_PROFILE_NAME) LEGACY_PROFILE="${LEGACY_PROFILE:-$val}" ;;
      NODE_NAME) NODE="${NODE:-$val}" ;;
      SUBSCRIPTION_NAME) SUB="${SUB:-$val}" ;;
      PORT) PORT="${PORT:-$val}" ;;
      *) echo "Ignoring unknown key: $key" ;;
    esac
  done < "$file"
}

if [ -n "$PARAMS" ]; then
  load_params "$PARAMS"
fi

need_macos
need_tools

if [ "$OVERWRITE" = "1" ]; then
  TOOLKIT_OVERWRITE=1
  export TOOLKIT_OVERWRITE
fi

# Legacy --profile / CHROME_PROFILE_NAME
if [ -z "$EMAIL" ] && [ -z "$PROFILE_DIR" ] && [ -n "$LEGACY_PROFILE" ]; then
  if [[ "$LEGACY_PROFILE" == *@* ]]; then
    EMAIL="$LEGACY_PROFILE"
  else
    PROFILE_DIR="$LEGACY_PROFILE"
    echo "Treated the legacy field/argument as a profile directory name: ${PROFILE_DIR}. Prefer a Gmail address from now on."
  fi
fi

# Interactive fill-in: confirm the account by Gmail by default
if [ -z "$EMAIL" ] && [ -z "$PROFILE_DIR" ]; then
  if skip_interactive; then
    die "In non-interactive mode, pass --email, or --profile-dir for a profile that is not signed in."
  fi
  tmp="$(mktemp)"
  list_logged_in_emails > "$tmp" || true
  echo "—— Type an email address ——" >> "$tmp"
  echo "—— Use a profile directory name (not signed in to Google) ——" >> "$tmp"
  chosen="$(ask_list_safe "Choose the Gmail for this Chrome account" "Select the Gmail address signed in to this Chrome account. The dedicated node will be installed only for this account; other accounts are not affected. You can find the address in Chrome's avatar menu." "$tmp")"
  rm -f "$tmp"
  if [ "$chosen" = "—— Type an email address ——" ]; then
    EMAIL="$(ask_text "Gmail address" "Enter the Gmail address signed in to this Chrome account:" "")"
  elif [ "$chosen" = "—— Use a profile directory name (not signed in to Google) ——" ]; then
    tmp="$(mktemp)"
    while IFS=$'\t' read -r dir name email; do
      if [ -n "${email:-}" ]; then
        echo "${dir}  (${name}, signed in as ${email})" >> "$tmp"
      else
        echo "${dir}  (${name}, not signed in to Google)" >> "$tmp"
      fi
    done < <(list_chrome_rows)
    chosen="$(ask_list_safe "Choose a profile directory" "A profile that is not signed in to Google cannot be matched by email. Choose the profile directory name." "$tmp")"
    rm -f "$tmp"
    PROFILE_DIR="${chosen%%  *}"
  else
    EMAIL="${chosen%%  *}"
  fi
fi

if [ -n "$EMAIL" ] && [ -n "$PROFILE_DIR" ]; then
  die "Provide either a Gmail address or a profile directory name, not both."
fi

if [ -n "$EMAIL" ]; then
  RESOLVED="$(resolve_and_confirm_chrome "$EMAIL" email)" || exit 1
else
  RESOLVED="$(resolve_and_confirm_chrome "$PROFILE_DIR" directory)" || exit 1
fi

if [ -z "$SUB" ]; then
  tmp="$(mktemp)"
  while IFS=$'\t' read -r name uid file flag; do
    if [ "$flag" = "current" ]; then
      echo "$name (current)" >> "$tmp"
    else
      echo "$name" >> "$tmp"
    fi
  done < <(list_subs_rows)
  tmp2="$(mktemp)"
  awk '!(seen[$0]++)' "$tmp" > "$tmp2"
  if [ -s "$tmp2" ] && [ "${TOOLKIT_NONINTERACTIVE:-}" != "1" ]; then
    SUB="$(ask_list_safe "Choose a subscription" "Choose the subscription that contains the node. The toolkit will copy only that one node; it will not edit the subscription itself." "$tmp2")"
    SUB="${SUB% (current)}"
  else
    SUB="$(ask_text "Subscription name" "Enter the subscription name as shown on the Clash Verge profiles page:" "")"
  fi
  rm -f "$tmp" "$tmp2"
fi

if [ -z "$NODE" ]; then
  # Write a node list for reference, then ask for the exact full name (the list may be too long for a dropdown)
  local_matches="$(mktemp)"
  resolve_subscription "$SUB" > "$local_matches" || true
  mkdir -p "$TOOLKIT_ROOT/internal/node-lists"
  safe_sub="$(echo "$SUB" | tr -c 'A-Za-z0-9._-' '_' 2>/dev/null || echo "$SUB" | tr '/ ' '__')"
  names_file="$TOOLKIT_ROOT/internal/node-lists/${safe_sub}-nodes.txt"
  : > "$names_file"
  list_err="$(mktemp)"
  node_count=0
  if [ -s "$local_matches" ]; then
    while IFS=$'\t' read -r uid sname file flag; do
      fpath="$CLASH_PROFILES/$file"
      [ -f "$fpath" ] || continue
      echo "# Subscription: ${sname}  uid=${uid}  file=${file}" >> "$names_file"
      set +e
      "$PYTHON" "$LIB/extract_node.py" --file "$fpath" --list-names >> "$names_file" 2>>"$list_err"
      rc=$?
      set -e
      if [ "$rc" != "0" ]; then
        echo "Failed to read nodes from subscription \"${sname}\" (file=${file})." >> "$list_err"
      fi
      echo >> "$names_file"
    done < "$local_matches"
  fi
  rm -f "$local_matches"
  node_count="$(awk 'BEGIN{c=0} NF && $0 !~ /^#/ {c++} END{print c+0}' "$names_file")"
  if [ "$node_count" = "0" ]; then
    if [ -s "$list_err" ]; then
      cat "$list_err" >&2
    fi
    rm -f "$list_err"
    die "This subscription has no readable nodes, so the list is empty. Try another subscription, or wait until it updates. Do not guess a node name or enter an IP here."
  fi
  rm -f "$list_err"
  if [ "${TOOLKIT_NONINTERACTIVE:-}" != "1" ]; then
    open -e "$names_file" || open "$names_file" || true
    NODE="$(ask_text "Exact node name" "Enter the exact full name of the target node (it must match the list character for character, including emoji, spaces, and pipes). A node list has been opened so you can copy from it. Info items (traffic / expiry / website) are at the end of the list and usually should not be selected." "")"
  else
    die "Non-interactive mode is missing --node"
  fi
fi

# Validate the port at install time: leave blank to auto-assign; if it is taken, say who is using it and recommend a free port.
# --port and PORT from a params file go through the same checks. Overwriting the same account may reuse its existing port.
install_account "$RESOLVED" "$NODE" "$SUB" "$PORT"
