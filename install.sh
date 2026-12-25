#!/bin/bash
# Chrome Per-Profile Proxy Toolkit v2.0.1 — One-Line macOS Installer & Upgrader
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/v2.0.1/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/v2.0.1/install.sh | bash -s -- --download-only
set -euo pipefail

TOOLKIT_VERSION="2.0.1"
DEFAULT_RELEASE_REF="v2.0.1"
REPO_OWNER="${CHROME_PROXY_REPO_OWNER:-pche2020}"
REPO_NAME="${CHROME_PROXY_REPO_NAME:-chrome-per-profile-proxy-toolkit}"
REPO_REF="${CHROME_PROXY_REPO_REF:-$DEFAULT_RELEASE_REF}"
EXPECTED_SHA256="${CHROME_PROXY_EXPECTED_SHA256:-}"
TARBALL_FILE="${CHROME_PROXY_TARBALL_FILE:-}"
INSTALL_DIR="${CHROME_PROXY_TOOLKIT_DIR:-$HOME/Applications/Chrome-Per-Profile-Proxy-Toolkit}"
DOWNLOAD_ONLY=0
FORCE_UPGRADE=0

PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --download-only) DOWNLOAD_ONLY=1; shift ;;
    --upgrade) FORCE_UPGRADE=1; shift ;;
    --ref) REPO_REF="${2:-}"; shift 2 ;;
    --sha256) EXPECTED_SHA256="${2:-}"; shift 2 ;;
    --tarball) TARBALL_FILE="${2:-}"; shift 2 ;;
    *) PASS_ARGS+=("$1"); shift ;;
  esac
done

if [ "${CHROME_PROXY_TEST_MODE:-0}" != "1" ] && [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: Chrome Per-Profile Proxy Toolkit requires macOS (Google Chrome + Clash Verge Rev)." >&2
  exit 1
fi

for cmd in python3 curl tar shasum; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: Required tool '$cmd' was not found on this Mac." >&2
    exit 1
  fi
done

build_tarball_url() {
  local owner="$1" repo="$2" ref="$3"
  if [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?$ ]]; then
    printf 'https://codeload.github.com/%s/%s/tar.gz/refs/tags/%s\n' "$owner" "$repo" "$ref"
  elif [[ "$ref" =~ ^[0-9a-fA-F]{7,40}$ ]]; then
    printf 'https://codeload.github.com/%s/%s/tar.gz/%s\n' "$owner" "$repo" "$ref"
  else
    printf 'https://codeload.github.com/%s/%s/tar.gz/refs/heads/%s\n' "$owner" "$repo" "$ref"
  fi
}

# If executed directly from inside a local clone (and not explicitly upgrading/testing tarball), launch setup.sh
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

if [ "$FORCE_UPGRADE" != "1" ] && [ -z "$TARBALL_FILE" ] && [ -n "$SCRIPT_DIR" ] \
  && [ -f "$SCRIPT_DIR/setup.sh" ] && [ -f "$SCRIPT_DIR/internal/lib/toolkit.sh" ]; then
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
echo "  Chrome Per-Profile Proxy Toolkit v${TOOLKIT_VERSION} — Installer"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "→ Target directory: $INSTALL_DIR"

TMP_DIR="$(mktemp -d /tmp/chrome-proxy-toolkit-install.XXXXXX)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

ARCHIVE_PATH="$TMP_DIR/toolkit.tar.gz"
if [ -n "$TARBALL_FILE" ]; then
  [ -f "$TARBALL_FILE" ] || { echo "Error: Local tarball not found: $TARBALL_FILE" >&2; exit 1; }
  cp "$TARBALL_FILE" "$ARCHIVE_PATH"
else
  [ -n "$REPO_REF" ] || { echo "Error: --ref cannot be empty." >&2; exit 1; }
  TARBALL_URL="$(build_tarball_url "$REPO_OWNER" "$REPO_NAME" "$REPO_REF")"
  echo "→ Downloading toolkit (${REPO_OWNER}/${REPO_NAME}@${REPO_REF})..."
  curl -fsSL "$TARBALL_URL" -o "$ARCHIVE_PATH"
fi

if [ -n "$EXPECTED_SHA256" ]; then
  ACTUAL_SHA256="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print tolower($1)}')"
  WANT_SHA256="$(printf '%s' "$EXPECTED_SHA256" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
  if [ "$ACTUAL_SHA256" != "$WANT_SHA256" ]; then
    echo "Error: Archive SHA-256 verification failed!" >&2
    echo "  Expected: $WANT_SHA256" >&2
    echo "  Actual:   $ACTUAL_SHA256" >&2
    exit 1
  fi
  echo "✓ Verified archive SHA-256: $ACTUAL_SHA256"
fi

mkdir -p "$TMP_DIR/extract"
tar -xzf "$ARCHIVE_PATH" -C "$TMP_DIR/extract"

EXTRACTED_DIR="$(find "$TMP_DIR/extract" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
if [ -z "$EXTRACTED_DIR" ] || [ ! -f "$EXTRACTED_DIR/internal/lib/toolkit.sh" ]; then
  echo "Error: Downloaded archive layout was unexpected." >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR" "$INSTALL_DIR/accounts" "$INSTALL_DIR/backups" "$INSTALL_DIR/state/node-snapshots" "$INSTALL_DIR/state/node-lists"
chmod 700 "$INSTALL_DIR/accounts" "$INSTALL_DIR/backups" "$INSTALL_DIR/state" "$INSTALL_DIR/state/node-snapshots" "$INSTALL_DIR/state/node-lists" 2>/dev/null || true

# Migrate any legacy v1/v2.0.0 snapshots and node-lists out of internal/ BEFORE replacing internal/
if [ -d "$INSTALL_DIR/internal/node-snapshots" ]; then
  for snap_item in "$INSTALL_DIR/internal/node-snapshots"/*; do
    [ -e "$snap_item" ] || continue
    bname="$(basename "$snap_item")"
    [ "$bname" = ".gitkeep" ] && continue
    if [ ! -e "$INSTALL_DIR/state/node-snapshots/$bname" ] || [ "$snap_item" -nt "$INSTALL_DIR/state/node-snapshots/$bname" ]; then
      cp -p "$snap_item" "$INSTALL_DIR/state/node-snapshots/$bname"
    fi
  done
fi
if [ -d "$INSTALL_DIR/internal/node-lists" ]; then
  for list_item in "$INSTALL_DIR/internal/node-lists"/*; do
    [ -e "$list_item" ] || continue
    bname="$(basename "$list_item")"
    [ "$bname" = ".gitkeep" ] && continue
    cp -p "$list_item" "$INSTALL_DIR/state/node-lists/$bname" 2>/dev/null || true
  done
fi

# Stage into a sibling temp directory on the same filesystem, preserving accounts/, backups/, and state/
STAGE_DIR="$(mktemp -d "${INSTALL_DIR}.stage.XXXXXX")"
cleanup() { rm -rf "$TMP_DIR" "$STAGE_DIR" 2>/dev/null || true; }

cp -R "$EXTRACTED_DIR"/. "$STAGE_DIR"/
for keep_dir in accounts backups state; do
  rm -rf "$STAGE_DIR/$keep_dir"
  mkdir -p "$STAGE_DIR/$keep_dir"
  chmod 700 "$STAGE_DIR/$keep_dir" 2>/dev/null || true
  if [ -d "$INSTALL_DIR/$keep_dir" ]; then
    cp -pR "$INSTALL_DIR/$keep_dir"/. "$STAGE_DIR/$keep_dir"/ 2>/dev/null || true
  fi
done

# Sync staged code into INSTALL_DIR while keeping runtime directories intact
for item in "$STAGE_DIR"/* "$STAGE_DIR"/.gitignore; do
  [ -e "$item" ] || continue
  base="$(basename "$item")"
  case "$base" in
    accounts|backups|state)
      ;;
    *)
      rm -rf "$INSTALL_DIR/$base"
      cp -pR "$item" "$INSTALL_DIR/$base"
      ;;
  esac
done
rm -rf "$STAGE_DIR"

mkdir -p "$INSTALL_DIR/accounts" "$INSTALL_DIR/backups" "$INSTALL_DIR/state/node-snapshots" "$INSTALL_DIR/state/node-lists" \
  "$INSTALL_DIR/internal/node-snapshots" "$INSTALL_DIR/internal/node-lists"
chmod 700 "$INSTALL_DIR/accounts" "$INSTALL_DIR/backups" "$INSTALL_DIR/state" "$INSTALL_DIR/state/node-snapshots" "$INSTALL_DIR/state/node-lists" 2>/dev/null || true
chmod +x "$INSTALL_DIR/install.sh" "$INSTALL_DIR/setup.sh" "$INSTALL_DIR"/*.command "$INSTALL_DIR"/internal/*.sh 2>/dev/null || true

echo "✓ Installed v${TOOLKIT_VERSION} to: $INSTALL_DIR"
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
