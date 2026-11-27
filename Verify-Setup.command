#!/bin/bash
# Read-only check that a configured account actually works: port, exit IP, and whether the extension is loaded and enabled.
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$ROOT/internal/verify-setup.sh" ]; then
  exec /bin/bash "$ROOT/internal/verify-setup.sh" "$@"
elif [ -f "$ROOT/内部/验证配置.sh" ]; then
  exec /bin/bash "$ROOT/内部/验证配置.sh" "$@"
else
  exec /bin/bash "$ROOT/verify-setup.sh" "$@"
fi
