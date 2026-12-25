#!/bin/bash
# Double-click Disable-Restore-Defaults: remove only this account's dedicated port and marker block, and return this browser to default networking.
# Does not replace Script.js as a whole, does not touch other accounts, does not change the system proxy, and does not edit the global Merge.yaml.
set -euo pipefail
cd "$(dirname "$0")"
TOOLKIT_ROOT="__TOOLKIT_ROOT__"
export TOOLKIT_ROOT
# shellcheck source=/dev/null
if [ -f "$TOOLKIT_ROOT/internal/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/internal/lib/toolkit.sh"
elif [ -f "$TOOLKIT_ROOT/内部/lib/toolkit.sh" ]; then
  source "$TOOLKIT_ROOT/内部/lib/toolkit.sh"
else
  source "$TOOLKIT_ROOT/lib/toolkit.sh"
fi
if [ "${TOOLKIT_LOCK_WRAPPED:-}" != "1" ] && [ "${TOOLKIT_LOCK_HELD_ROOT:-}" != "$TOOLKIT_ROOT" ]; then
  exec "$PYTHON" "$LIB/file_lock.py" --toolkit-root "$TOOLKIT_ROOT" -- "$0" "$@"
fi
account_disable "__ACCOUNT_ID__"
