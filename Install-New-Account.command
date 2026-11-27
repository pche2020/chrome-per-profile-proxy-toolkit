#!/bin/bash
# One-click install: bind a dedicated Clash Verge node to one Chrome profile.
# You can also drop a filled-in params file onto this icon.
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$ROOT/internal/install-account.sh" ]; then
  exec /bin/bash "$ROOT/internal/install-account.sh" "$@"
elif [ -f "$ROOT/内部/一键配置.sh" ]; then
  exec /bin/bash "$ROOT/内部/一键配置.sh" "$@"
else
  exec /bin/bash "$ROOT/install-account.sh" "$@"
fi
