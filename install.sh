#!/bin/bash
# Chrome Per-Profile Proxy Toolkit v2.0 — One-Line macOS Installer
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/main/install.sh | bash -s -- --download-only
set -euo pipefail

REPO_OWNER="${CHROME_PROXY_REPO_OWNER:-pche2020}"
REPO_NAME="${CHROME_PROXY_REPO_NAME:-chrome-per-profile-proxy-toolkit}"
REPO_REF="${CHROME_PROXY_REPO_REF:-main}"
INSTALL_DIR="${CHROME_PROXY_TOOLKIT_DIR:-$HOME/Applications/Chrome-Per-Profile-Proxy-Toolkit}"
DOWNLOAD_ONLY=0

PASS_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --download-only) DOWNLOAD_ONLY=1 ;;
    *) PASS_ARGS+=("$arg") ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: Chrome Per-Profile Proxy Toolkit requires macOS (Google Chrome + Clash Verge Rev)." >&2
  exit 1
fi

for cmd in python3 curl tar; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: Required tool '$cmd' was not found on this Mac." >&2
    exit 1
  fi
done

# If executed directly from inside a local clone, launch setup.sh immediately
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/setup.sh" ] && [ -f "$SCRIPT_DIR/internal/lib/toolkit.sh" ]; then
  chmod +x "$SCRIPT_DIR/setup.sh" "$SCRIPT_DIR"/*.command "$SCRIPT_DIR"/internal/*.sh 2>/dev/null || true
  if [ "$DOWNLOAD_ONLY" = "1" ]; then
    echo "Toolkit already available at: $SCRIPT_DIR"
    exit 0
  fi
  if [ "${#PASS_ARGS[@]}" -gt 0 ]; then
    exec "$SCRIPT_DIR/setup.sh" "${PASS_ARGS[@]}"
  else
    exec "$SCRIPT_DIR/setup.sh"
  fi
fi

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Chrome Per-Profile Proxy Toolkit v2.0 — One-Click Installer"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "→ Target directory: $INSTALL_DIR"

TMP_DIR="$(mktemp -d /tmp/chrome-proxy-toolkit-install.XXXXXX)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

TARBALL_URL="https://codeload.github.com/${REPO_OWNER}/${REPO_NAME}/tar.gz/refs/heads/${REPO_REF}"
echo "→ Downloading latest toolkit (${REPO_OWNER}/${REPO_NAME}@${REPO_REF})..."
curl -fsSL "$TARBALL_URL" -o "$TMP_DIR/toolkit.tar.gz"
tar -xzf "$TMP_DIR/toolkit.tar.gz" -C "$TMP_DIR"

EXTRACTED_DIR="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
if [ -z "$EXTRACTED_DIR" ] || [ ! -f "$EXTRACTED_DIR/internal/lib/toolkit.sh" ]; then
  echo "Error: Downloaded archive layout was unexpected." >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR"

# Sync code and templates while preserving user's local accounts/, backups/, and snapshots
for item in "$EXTRACTED_DIR"/* "$EXTRACTED_DIR"/.gitignore; do
  [ -e "$item" ] || continue
  base="$(basename "$item")"
  case "$base" in
    accounts|backups)
      mkdir -p "$INSTALL_DIR/$base"
      ;;
    *)
      rm -rf "$INSTALL_DIR/$base"
      cp -R "$item" "$INSTALL_DIR/$base"
      ;;
  esac
done

mkdir -p "$INSTALL_DIR/accounts" "$INSTALL_DIR/backups" "$INSTALL_DIR/internal/node-snapshots" "$INSTALL_DIR/internal/node-lists"
chmod +x "$INSTALL_DIR/install.sh" "$INSTALL_DIR/setup.sh" "$INSTALL_DIR"/*.command "$INSTALL_DIR"/internal/*.sh 2>/dev/null || true

echo "✓ Installed to: $INSTALL_DIR"
echo ""

if [ "$DOWNLOAD_ONLY" = "1" ]; then
  echo "Next step:"
  echo "  cd \"$INSTALL_DIR\" && ./setup.sh"
  exit 0
fi

if [ -r /dev/tty ] && [ -t 1 ]; then
  if [ "${#PASS_ARGS[@]}" -gt 0 ]; then
    exec "$INSTALL_DIR/setup.sh" "${PASS_ARGS[@]}" </dev/tty
  else
    exec "$INSTALL_DIR/setup.sh" </dev/tty
  fi
else
  echo "Non-interactive shell detected. Run the interactive wizard anytime with:"
  echo "  \"$INSTALL_DIR/setup.sh\""
fi
