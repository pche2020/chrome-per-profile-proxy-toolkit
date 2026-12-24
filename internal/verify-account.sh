#!/bin/bash
# Read-only recheck of one configured profile: files, Script.js marker block, listening port, exit IP, and MV3 extension status.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -f "$HERE/../Install-New-Account.command" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../setup.sh" ]; then
  cd "$HERE/.."
else
  cd "$HERE"
fi
export TOOLKIT_ROOT="$(pwd)"
# shellcheck source=/dev/null
if [ -f "$TOOLKIT_ROOT/internal/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"
else
  source "$TOOLKIT_ROOT/lib/toolkit.sh"
fi
need_macos
need_tools
query="${1:-}"
[ -n "$query" ] || die "Usage: ./internal/verify-account.sh EMAIL_OR_ACCOUNT_ID"
account_id="$(find_account_id "$query" || true)"
[ -n "$account_id" ] || die "Profile \"${query}\" was not found. Pass a signed-in email, profile directory, or account id (for example, work-profile)."
echo "Read-only recheck for profile: ${account_id}"
verify_and_announce "$account_id" status
