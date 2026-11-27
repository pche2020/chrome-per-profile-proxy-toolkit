#!/bin/bash
# Refresh subscription nodes: show only additions, removals, and renames; auto-update a configured account if its node was renamed.
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$ROOT/internal/refresh-nodes.sh" ]; then
  exec /bin/bash "$ROOT/internal/refresh-nodes.sh" "$@"
elif [ -f "$ROOT/内部/刷新节点.sh" ]; then
  exec /bin/bash "$ROOT/内部/刷新节点.sh" "$@"
else
  exec /bin/bash "$ROOT/refresh-nodes.sh" "$@"
fi
