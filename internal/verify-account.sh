#!/bin/bash
# Read-only recheck of one configured account: files, Script.js marker block, listening port, exit IP, and whether the extension is loaded and enabled.
# Usage: ./internal/verify-account.sh EMAIL_OR_ACCOUNT_ID
# For daily use, double-click Verify-Setup.command in the toolkit root or in the account folder.
# Does not edit Script.js, restart Clash, or call the Clash API.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -f "$HERE/../Install-New-Account.command" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../使用说明.md" ]; then
  cd "$HERE/.."
else
  cd "$HERE"
fi
export TOOLKIT_ROOT="$(pwd)"
# shellcheck source=/dev/null
if [ -f "$TOOLKIT_ROOT/internal/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"
elif [ -f "$TOOLKIT_ROOT/内部/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/内部/lib/toolkit.sh"
else
  source "$TOOLKIT_ROOT/lib/toolkit.sh"
fi
need_macos
need_tools
query="${1:-}"
[ -n "$query" ] || die "Usage: ./internal/verify-account.sh EMAIL_OR_ACCOUNT_ID"
account_id="$(find_account_id "$query" || true)"
[ -n "$account_id" ] || die "Account \"${query}\" was not found. Use a Gmail address or an account id (for example, john)."
echo "Read-only recheck for account: ${account_id}"
verify_and_announce "$account_id" status
