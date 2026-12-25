#!/bin/bash
# Double-click to enable: only this Chrome profile uses the dedicated node. Other accounts and the system proxy are not changed.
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
account_enable "__ACCOUNT_ID__"
