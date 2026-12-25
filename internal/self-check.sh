#!/bin/bash
# Run the toolkit's offline unit & regression test suite. Never reads or changes a real Clash or Chrome install.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../GUIDE.md" ] || [ -d "$HERE/../accounts" ] || [ -f "$HERE/../使用说明.md" ]; then
  ROOT="$(cd "$HERE/.." && pwd)"
else
  ROOT="$HERE"
fi
cd "$ROOT"
LIB="$ROOT/internal/lib"
[ -d "$LIB" ] || LIB="$ROOT/内部/lib"
[ -d "$LIB" ] || LIB="$ROOT/lib"
log="$(mktemp)"
fail() {
  echo "Self-check failed. Output:" >&2
  cat "$log" >&2
  rm -f "$log"
  exit 1
}
if ! python3 "$LIB/test_script_edit.py" -q >"$log" 2>&1; then
  fail
fi
: > "$log"
if [ -f "$LIB/test_refresh_nodes.py" ] && ! python3 "$LIB/test_refresh_nodes.py" -q >"$log" 2>&1; then
  fail
fi
: > "$log"
if [ -f "$LIB/test_v201_hardening.py" ] && ! python3 "$LIB/test_v201_hardening.py" -q >"$log" 2>&1; then
  fail
fi
: > "$log"
if [ -f "$LIB/test_refresh_wrapper.sh" ] && ! bash "$LIB/test_refresh_wrapper.sh" >"$log" 2>&1; then
  fail
fi
: > "$log"
if [ -f "$LIB/test_check_extension.py" ] && ! python3 "$LIB/test_check_extension.py" -q >"$log" 2>&1; then
  fail
fi
: > "$log"
if command -v node >/dev/null 2>&1 && [ -f "$LIB/test_extension_v2.cjs" ]; then
  if ! node --test "$LIB/test_extension_v2.cjs" >"$log" 2>&1; then
    fail
  fi
fi
rm -f "$log"
if ! bash "$LIB/test_port_validate.sh"; then
  echo "Self-check failed: port-validation tests did not pass." >&2
  exit 1
fi
if [ -f "$LIB/test_verify_config.sh" ] && ! bash "$LIB/test_verify_config.sh"; then
  echo "Self-check failed: verify-setup tests did not pass." >&2
  exit 1
fi
echo "Self-check passed: Script.js editing, YAML & IPv6 parsing, port validation, canonical profile IDs, scoped refresh/rename/modified/partial-failure snapshot resilience, upgrade snapshot preservation, flock mutex, MV3 v2.0.1 control-ownership state machine, and competing extension conflict checks."
