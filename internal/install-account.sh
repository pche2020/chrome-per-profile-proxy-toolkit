#!/bin/bash
# Generate a global Script.js marker block, a Chrome-profile-only MV3 v2.0.1 Isolation Guard extension, and Enable / Disable-Restore-Defaults scripts.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
if [ -f "$HERE/../GUIDE.md" ] || [ -f "$HERE/../Install-New-Account.command" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../setup.sh" ]; then
  TOOLKIT_ROOT="$(cd "$HERE/.." && pwd -P)"
elif [ -f "$HERE/internal/lib/toolkit.sh" ] || [ -f "$HERE/GUIDE.md" ] || [ -f "$HERE/Install-New-Account.command" ]; then
  TOOLKIT_ROOT="$HERE"
else
  TOOLKIT_ROOT="$HERE"
fi
export TOOLKIT_ROOT
# shellcheck source=/dev/null
if [ -f "$TOOLKIT_ROOT/internal/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"
else
  source "$TOOLKIT_ROOT/lib/toolkit.sh"
fi

usage() {
  cat <<'EOF'
Usage:
  ./setup.sh                                      # Recommended interactive terminal wizard
  Double-click Install-New-Account.command        # macOS native GUI dialogs
  ./internal/install-account.sh --params ./examples/my-account.params [--dry-run]
  ./internal/install-account.sh --email 'work@example.com' --node 'Exact Node Name' --subscription 'Subscription Name' [--port 17801] [--overwrite] [--dry-run]
  ./internal/install-account.sh --profile-dir 'Profile 1' --node 'Exact Node Name' --subscription 'Subscription Name' [--port 17801] [--overwrite] [--dry-run]

Options:
  --dry-run             Preview resolved profile ID, port, subscription, and target files without modifying disk
  --overwrite           Allow updating an existing binding for the same Chrome profile
  --no-network-check    Skip external HTTPS exit-IP lookup during verification

Leaves system proxy, TUN, global Merge.yaml, and all other Chrome profiles untouched.
EOF
}

ORIG_ARGS=("$@")
EMAIL=""
PROFILE_DIR=""
LEGACY_PROFILE=""
NODE=""
SUB=""
PORT=""
PARAMS=""
OVERWRITE=0
DRY_RUN=0

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --params) PARAMS="${2:-}"; shift 2 ;;
    --email|--gmail) EMAIL="${2:-}"; shift 2 ;;
    --profile-dir) PROFILE_DIR="${2:-}"; shift 2 ;;
    --profile) LEGACY_PROFILE="${2:-}"; shift 2 ;;
    --yes) TOOLKIT_YES=1; export TOOLKIT_YES; shift ;;
    --node) NODE="${2:-}"; shift 2 ;;
    --subscription|--sub) SUB="${2:-}"; shift 2 ;;
    --port) PORT="${2:-}"; shift 2 ;;
    --overwrite) OVERWRITE=1; shift ;;
    --dry-run) DRY_RUN=1; TOOLKIT_DRY_RUN=1; export TOOLKIT_DRY_RUN; shift ;;
    --no-network-check) TOOLKIT_NO_NETWORK_CHECK=1; export TOOLKIT_NO_NETWORK_CHECK; shift ;;
    --noninteractive) TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_NONINTERACTIVE; shift ;;
    --skip-prompt) TOOLKIT_SKIP_PROMPT=1; export TOOLKIT_SKIP_PROMPT; shift ;;
    --test-mode) TOOLKIT_TEST_MODE=1; TOOLKIT_SKIP_PROMPT=1; TOOLKIT_NONINTERACTIVE=1; export TOOLKIT_TEST_MODE TOOLKIT_SKIP_PROMPT TOOLKIT_NONINTERACTIVE; shift ;;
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

need_macos
need_tools

# Acquire exclusive process mutex if not already held by parent wrapper (and not pure dry-run)
if [ "$DRY_RUN" != "1" ] && [ "${TOOLKIT_LOCK_WRAPPED:-}" != "1" ] && [ "${TOOLKIT_LOCK_HELD_ROOT:-}" != "$TOOLKIT_ROOT" ]; then
  exec "$PYTHON" "$LIB/file_lock.py" --toolkit-root "$TOOLKIT_ROOT" -- "$0" "${ORIG_ARGS[@]}"
fi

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

if [ "$OVERWRITE" = "1" ]; then
  TOOLKIT_OVERWRITE=1
  export TOOLKIT_OVERWRITE
fi

if [ -z "$EMAIL" ] && [ -z "$PROFILE_DIR" ] && [ -n "$LEGACY_PROFILE" ]; then
  if [[ "$LEGACY_PROFILE" == *@* ]]; then
    EMAIL="$LEGACY_PROFILE"
  else
    PROFILE_DIR="$LEGACY_PROFILE"
  fi
fi

if [ -z "$EMAIL" ] && [ -z "$PROFILE_DIR" ]; then
  if skip_interactive; then
    die "In non-interactive mode, pass --email or --profile-dir."
  fi
  tmp="$(mktemp)"
  list_logged_in_emails > "$tmp" || true
  echo "—— Type an email address ——" >> "$tmp"
  echo "—— Choose a profile directory (works even without Google sign-in) ——" >> "$tmp"
  chosen="$(ask_list_safe "Choose target Chrome profile" "Select the Chrome profile to isolate. Only this profile window will bind to the dedicated port; all other Chrome windows stay untouched." "$tmp")"
  rm -f "$tmp"
  if [ "$chosen" = "—— Type an email address ——" ]; then
    EMAIL="$(ask_text "Gmail address" "Enter the Gmail address signed in to that Chrome profile:" "")"
  elif [ "$chosen" = "—— Choose a profile directory (works even without Google sign-in) ——" ]; then
    tmp="$(mktemp)"
    while IFS=$'\t' read -r dir name email; do
      if [ -n "${email:-}" ]; then
        echo "${dir}  (${name}, signed in as ${email})" >> "$tmp"
      else
        echo "${dir}  (${name}, not signed in)" >> "$tmp"
      fi
    done < <(list_chrome_rows)
    chosen="$(ask_list_safe "Choose Chrome profile directory" "Choose the Chrome profile directory to bind:" "$tmp")"
    rm -f "$tmp"
    PROFILE_DIR="${chosen%%  *}"
  else
    EMAIL="${chosen%%  *}"
  fi
fi

if [ -n "$EMAIL" ] && [ -n "$PROFILE_DIR" ]; then
  die "Provide either --email or --profile-dir, not both."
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
    SUB="$(ask_list_safe "Choose a Clash Verge subscription" "Choose the subscription that contains the target node. Only that single node definition is copied into a dedicated local listener." "$tmp2")"
    SUB="${SUB% (current)}"
  else
    SUB="$(ask_text "Subscription name" "Enter the subscription name shown on the Clash Verge profiles page:" "")"
  fi
  rm -f "$tmp" "$tmp2"
fi

if [ -z "$NODE" ]; then
  local_matches="$(mktemp)"
  resolve_subscription "$SUB" > "$local_matches" || true
  mkdir -p "$TOOLKIT_ROOT/state/node-lists"
  chmod 700 "$TOOLKIT_ROOT/state" "$TOOLKIT_ROOT/state/node-lists" 2>/dev/null || true
  safe_sub="$(echo "$SUB" | tr -c 'A-Za-z0-9._-' '_' 2>/dev/null || echo "$SUB" | tr '/ ' '__')"
  names_file="$TOOLKIT_ROOT/state/node-lists/${safe_sub}-nodes.txt"
  : > "$names_file"
  list_err="$(mktemp)"
  node_count=0
  if [ -s "$local_matches" ]; then
    while IFS=$'\t' read -r uid sname file flag; do
      fpath="$CLASH_PROFILES/$file"
      [ -f "$fpath" ] || continue
      if [ "${TOOLKIT_NONINTERACTIVE:-}" != "1" ]; then
        "$PYTHON" "$LIB/extract_node.py" --file "$fpath" --list-names 2>>"$list_err" | awk '
          /^# Info items/ { exit }
          NF && $0 !~ /^#/ { print }
        ' >> "$names_file" || true
      fi
    done < "$local_matches"
  fi
  rm -f "$local_matches"
  node_count="$(awk 'BEGIN{c=0} NF {c++} END{print c+0}' "$names_file")"
  if [ "$node_count" = "0" ]; then
    if [ -s "$list_err" ]; then
      cat "$list_err" >&2
    fi
    rm -f "$list_err"
    die "This subscription has no readable proxy nodes. Try another subscription or update it in Clash Verge first."
  fi
  rm -f "$list_err"
  if [ "${TOOLKIT_NONINTERACTIVE:-}" != "1" ]; then
    NODE="$(ask_list_safe "Choose target outbound node" "Pick the exact outbound node to bind to this Chrome profile (${node_count} nodes available):" "$names_file")"
  else
    die "Non-interactive mode is missing --node"
  fi
fi

install_account "$RESOLVED" "$NODE" "$SUB" "$PORT"
