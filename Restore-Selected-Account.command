#!/bin/bash
# One-click restore: pick one configured Chrome account and return only that account to default networking.
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$ROOT/internal/restore-selected-account.sh" ]; then
  exec /bin/bash "$ROOT/internal/restore-selected-account.sh" "$@"
elif [ -f "$ROOT/内部/一键恢复-选择账号.sh" ]; then
  exec /bin/bash "$ROOT/内部/一键恢复-选择账号.sh" "$@"
else
  exec /bin/bash "$ROOT/restore-selected-account.sh" "$@"
fi
