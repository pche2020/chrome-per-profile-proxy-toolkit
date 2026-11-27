#!/bin/bash
# List local Chrome profile directories, names, and signed-in Gmail addresses.
# Reads Local State only; does not change Chrome.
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
printf '%s\t%s\t%s\n' "Profile dir" "Name" "Gmail"
list_chrome_rows | awk -F '\t' '{email=$3; if(email=="") email="(not signed in)"; printf "%s\t%s\t%s\n", $1, $2, email}'
