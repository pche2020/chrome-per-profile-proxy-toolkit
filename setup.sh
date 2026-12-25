#!/bin/bash
# Chrome Per-Profile Proxy Toolkit v2.0.1 — Interactive Terminal CLI & Wizard
# Pick Chrome profile, Clash Verge subscription, and outbound node by number (with keyword filtering).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
export TOOLKIT_ROOT="$ROOT"
# shellcheck source=/dev/null
source "$ROOT/internal/lib/toolkit.sh"

BOLD="$(printf '\033[1m')"
DIM="$(printf '\033[2m')"
GREEN="$(printf '\033[32m')"
CYAN="$(printf '\033[36m')"
YELLOW="$(printf '\033[33m')"
RESET="$(printf '\033[0m')"

banner() {
  echo ""
  echo "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
  echo "${BOLD}  Chrome Per-Profile Proxy Toolkit v2.0.1${RESET} ${DIM}(macOS · Clash Verge Rev)${RESET}"
  echo "  ${DIM}Dedicated Local Port · Control-Loss Guard · Fail-Closed · WebRTC Shield${RESET}"
  echo "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
}

usage() {
  cat <<'EOF'
Usage:
  ./setup.sh [--dry-run]            # Interactive setup wizard (pick profile & node by number)
  ./setup.sh status                 # Aligned status table of configured profiles, ports & extensions
  ./setup.sh doctor                 # Full read-only diagnostic (conflicts, expiry, orphan blocks, syntax)
  ./setup.sh verify [ID]            # Verify listening port, HTTPS exit IP, and MV3 extension status
  ./setup.sh refresh [--dry-run]    # Re-read subscriptions & sync renamed nodes within each subscription
  ./setup.sh restore [ID] [--dry-run] # Unbind one Chrome profile and restore system routing
  ./setup.sh self-check             # Run offline unit & regression tests (never touches live files)
EOF
}

DRY_RUN_FLAG=0
if [ "${1:-}" = "--dry-run" ]; then
  DRY_RUN_FLAG=1
  shift
fi

cmd="${1:-wizard}"
case "$cmd" in
  -h|--help|help)
    usage
    exit 0
    ;;
  status|list)
    exec "$ROOT/internal/list-accounts.sh"
    ;;
  doctor|check)
    shift || true
    exec "$ROOT/internal/doctor.sh" "$@"
    ;;
  verify)
    shift || true
    exec "$ROOT/internal/verify-setup.sh" --noninteractive "$@"
    ;;
  refresh)
    shift || true
    if [ "$DRY_RUN_FLAG" = "1" ]; then
      exec "$ROOT/internal/refresh-nodes.sh" --noninteractive --dry-run "$@"
    fi
    exec "$ROOT/internal/refresh-nodes.sh" --noninteractive "$@"
    ;;
  restore)
    shift || true
    extra_args=()
    for a in "$@"; do
      if [ "$a" = "--dry-run" ]; then
        DRY_RUN_FLAG=1
      else
        extra_args+=("$a")
      fi
    done
    dr_arg=()
    [ "$DRY_RUN_FLAG" = "1" ] && dr_arg=(--dry-run)
    if [ "${#extra_args[@]}" -gt 0 ]; then
      exec "$ROOT/internal/restore-selected-account.sh" --account "${extra_args[0]}" --noninteractive "${dr_arg[@]}"
    else
      exec "$ROOT/internal/restore-selected-account.sh" "${dr_arg[@]}"
    fi
    ;;
  self-check|test)
    exec "$ROOT/internal/self-check.sh"
    ;;
  release-check)
    shift || true
    exec "$ROOT/internal/release-check.sh" "$@"
    ;;
  wizard|install)
    shift || true
    for a in "$@"; do
      [ "$a" = "--dry-run" ] && DRY_RUN_FLAG=1
    done
    ;;
  *)
    die "Unknown subcommand: $cmd (run ./setup.sh --help)"
    ;;
esac

need_macos
need_tools
banner

# 1. Select Chrome Profile
echo ""
echo "${CYAN}${BOLD}[Step 1/4] Select Target Chrome Window (Profile)${RESET}"
PROF_FILE="$(mktemp)"
list_chrome_rows > "$PROF_FILE"
if [ ! -s "$PROF_FILE" ]; then
  rm -f "$PROF_FILE"
  die "No Chrome profiles found. Launch Google Chrome at least once first."
fi

idx=0
while IFS=$'\t' read -r dir name email; do
  idx=$((idx + 1))
  if [ -n "${email:-}" ]; then
    printf "  ${BOLD}[%d]${RESET} %-18s ${DIM}(%s · %s)${RESET}\n" "$idx" "$name" "$dir" "$email"
  else
    printf "  ${BOLD}[%d]${RESET} %-18s ${DIM}(%s · not signed in)${RESET}\n" "$idx" "$name" "$dir"
  fi
done < "$PROF_FILE"

echo ""
read -r -p "Enter profile number [1-${idx}]: " p_choice
if ! [[ "$p_choice" =~ ^[0-9]+$ ]] || [ "$p_choice" -lt 1 ] || [ "$p_choice" -gt "$idx" ]; then
  rm -f "$PROF_FILE"
  die "Invalid selection: $p_choice"
fi
SELECTED_PROF="$(sed -n "${p_choice}p" "$PROF_FILE")"
rm -f "$PROF_FILE"
P_DIR="$(printf '%s' "$SELECTED_PROF" | cut -f1)"
P_NAME="$(printf '%s' "$SELECTED_PROF" | cut -f2)"
P_EMAIL="$(printf '%s' "$SELECTED_PROF" | cut -f3)"
echo "${GREEN}✓ Target profile:${RESET} ${P_NAME} (${P_DIR}${P_EMAIL:+, $P_EMAIL})"

ACCOUNT_ID="$(resolve_account_id "$P_DIR" "$P_NAME")"
ALLOW_OVERWRITE=0
if [ -f "$(account_meta_path "$ACCOUNT_ID")" ]; then
  PREV_NODE="$(load_meta_field "$ACCOUNT_ID" node_name)"
  PREV_PORT="$(load_meta_field "$ACCOUNT_ID" port)"
  PREV_SUB="$(load_meta_field "$ACCOUNT_ID" subscription_name)"
  echo "${YELLOW}ℹ Existing binding found for ${P_DIR} (id=${ACCOUNT_ID}):${RESET} port 127.0.0.1:${PREV_PORT} → ${PREV_NODE} (${PREV_SUB})"
  if [ "$DRY_RUN_FLAG" != "1" ]; then
    read -r -p "Update/overwrite this profile's dedicated binding? [y/N]: " ow_ans
    case "$(printf '%s' "${ow_ans:-N}" | tr '[:upper:]' '[:lower:]')" in
      y|yes) ALLOW_OVERWRITE=1 ;;
      *) die "Cancelled without modifying existing binding for ${P_DIR}." ;;
    esac
  fi
fi

# 2. Select Clash Verge Subscription
echo ""
echo "${CYAN}${BOLD}[Step 2/4] Select Clash Verge Subscription${RESET}"
SUB_FILE="$(mktemp)"
list_subs_rows > "$SUB_FILE"
if [ ! -s "$SUB_FILE" ]; then
  rm -f "$SUB_FILE"
  die "No subscriptions found in Clash Verge profiles.yaml."
fi

s_idx=0
default_sub=1
while IFS=$'\t' read -r sname suid sfile sflag; do
  s_idx=$((s_idx + 1))
  if [ "$sflag" = "current" ]; then
    default_sub="$s_idx"
    printf "  ${BOLD}[%d]${RESET} %s ${GREEN}(active)${RESET}\n" "$s_idx" "$sname"
  else
    printf "  ${BOLD}[%d]${RESET} %s\n" "$s_idx" "$sname"
  fi
done < "$SUB_FILE"

echo ""
read -r -p "Enter subscription number [default ${default_sub}]: " s_choice
s_choice="${s_choice:-$default_sub}"
if ! [[ "$s_choice" =~ ^[0-9]+$ ]] || [ "$s_choice" -lt 1 ] || [ "$s_choice" -gt "$s_idx" ]; then
  rm -f "$SUB_FILE"
  die "Invalid subscription number: $s_choice"
fi
SELECTED_SUB_ROW="$(sed -n "${s_choice}p" "$SUB_FILE")"
rm -f "$SUB_FILE"
S_NAME="$(printf '%s' "$SELECTED_SUB_ROW" | cut -f1)"
S_UID="$(printf '%s' "$SELECTED_SUB_ROW" | cut -f2)"
S_FILE="$(printf '%s' "$SELECTED_SUB_ROW" | cut -f3)"
echo "${GREEN}✓ Subscription:${RESET} ${S_NAME}"

# 3. Select Outbound Node (with optional keyword filter)
echo ""
echo "${CYAN}${BOLD}[Step 3/4] Select Dedicated Outbound Node${RESET}"
ALL_NODES="$(mktemp)"
"$PYTHON" "$LIB/extract_node.py" --file "$CLASH_PROFILES/$S_FILE" --list-names 2>/dev/null | awk '
  /^# Info items/ { exit }
  NF && $0 !~ /^#/ { print }
' > "$ALL_NODES" || true

total_nodes="$(wc -l < "$ALL_NODES" | tr -d ' ')"
if [ "$total_nodes" = "0" ]; then
  rm -f "$ALL_NODES"
  die "Subscription '${S_NAME}' contains no readable proxy nodes."
fi

FILTERED_NODES="$(mktemp)"
while true; do
  read -r -p "Filter nodes by keyword (or press Enter to list all ${total_nodes} nodes): " kw
  if [ -n "$kw" ]; then
    grep -i -F "$kw" "$ALL_NODES" > "$FILTERED_NODES" || true
  else
    cp "$ALL_NODES" "$FILTERED_NODES"
  fi
  f_count="$(wc -l < "$FILTERED_NODES" | tr -d ' ')"
  if [ "$f_count" = "0" ]; then
    echo "${YELLOW}No nodes matched '${kw}'. Try another keyword or press Enter.${RESET}"
    continue
  fi
  echo ""
  n_idx=0
  while IFS= read -r nline; do
    n_idx=$((n_idx + 1))
    printf "  ${BOLD}[%d]${RESET} %s\n" "$n_idx" "$nline"
  done < "$FILTERED_NODES"
  echo ""
  read -r -p "Enter node number [1-${f_count}] (or type 'f' to filter again): " n_choice
  if [ "$n_choice" = "f" ] || [ "$n_choice" = "F" ]; then
    continue
  fi
  if ! [[ "$n_choice" =~ ^[0-9]+$ ]] || [ "$n_choice" -lt 1 ] || [ "$n_choice" -gt "$f_count" ]; then
    rm -f "$ALL_NODES" "$FILTERED_NODES"
    die "Invalid node selection: $n_choice"
  fi
  NODE_NAME="$(sed -n "${n_choice}p" "$FILTERED_NODES")"
  break
done
rm -f "$ALL_NODES" "$FILTERED_NODES"
echo "${GREEN}✓ Outbound node:${RESET} ${NODE_NAME}"

# 4. Dedicated Local Port & Install
SUGGESTED_PORT="$(next_free_port "$ACCOUNT_ID")"
if [ -f "$(account_meta_path "$ACCOUNT_ID")" ]; then
  EXISTING_PORT="$(load_meta_field "$ACCOUNT_ID" port)"
  [ -n "$EXISTING_PORT" ] && SUGGESTED_PORT="$EXISTING_PORT"
fi

echo ""
echo "${CYAN}${BOLD}[Step 4/4] Assign Dedicated Local Port & Generate v2.0.1 Isolation Guard${RESET}"
read -r -p "Dedicated local port in 17801–17999 [Enter for ${SUGGESTED_PORT}]: " custom_port
FINAL_PORT="${custom_port:-$SUGGESTED_PORT}"

echo ""
INSTALL_FLAGS=(
  --profile-dir "$P_DIR"
  --subscription "$S_UID"
  --node "$NODE_NAME"
  --port "$FINAL_PORT"
  --noninteractive
  --skip-prompt
  --yes
)
[ "$ALLOW_OVERWRITE" = "1" ] && INSTALL_FLAGS+=(--overwrite)
[ "$DRY_RUN_FLAG" = "1" ] && INSTALL_FLAGS+=(--dry-run)

TOOLKIT_NONINTERACTIVE=1 TOOLKIT_SKIP_PROMPT=1 TOOLKIT_YES=1 \
  "$ROOT/internal/install-account.sh" "${INSTALL_FLAGS[@]}"

if [ "$DRY_RUN_FLAG" = "1" ]; then
  exit 0
fi

EXT_PATH="$ACCOUNTS/$ACCOUNT_ID/chrome-extension"
if command -v pbcopy >/dev/null 2>&1; then
  printf '%s' "$EXT_PATH" | pbcopy || true
fi

echo ""
echo "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo "${GREEN}${BOLD}✓ Local listener & MV3 Guard v2.0.1 files generated!${RESET}"
echo "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo "Complete these 2 quick UI clicks to activate:"
echo "  ${BOLD}1.${RESET} In ${BOLD}Clash Verge → Profiles (订阅)${RESET}, click your current active subscription card once"
echo "     ${DIM}(reloads Script.js without restarting Clash so 127.0.0.1:${FINAL_PORT} starts listening).${RESET}"
echo "  ${BOLD}2.${RESET} In the ${BOLD}${P_NAME}${RESET} Chrome window, open ${CYAN}chrome://extensions${RESET} → enable ${BOLD}Developer mode${RESET}"
echo "     → click ${BOLD}Load unpacked${RESET} → select (path already copied to clipboard):"
echo "     ${BOLD}${EXT_PATH}${RESET}"
echo ""
read -r -p "Open Chrome (${P_NAME}) + reveal extension folder in Finder now? [Y/n]: " open_ans
open_ans="${open_ans:-Y}"
case "$(printf '%s' "$open_ans" | tr '[:upper:]' '[:lower:]')" in
  y|yes)
    open -R "$EXT_PATH/manifest.json" >/dev/null 2>&1 || open "$EXT_PATH" >/dev/null 2>&1 || true
    open -na "Google Chrome" --args --profile-directory="$P_DIR" "chrome://extensions" >/dev/null 2>&1 || true
    ;;
esac

echo ""
read -r -p "Press Enter AFTER clicking your Clash Verge subscription & loading the extension to verify exit IP..." _
echo ""
TOOLKIT_NONINTERACTIVE=1 "$ROOT/internal/verify-setup.sh" --account "$ACCOUNT_ID" --noninteractive
