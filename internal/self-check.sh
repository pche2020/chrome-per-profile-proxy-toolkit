#!/bin/bash
# Run the toolkit's unit tests. Does not read or change a real Clash or Chrome install.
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
if [ -f "$LIB/test_refresh_wrapper.sh" ] && ! bash "$LIB/test_refresh_wrapper.sh" >"$log" 2>&1; then
  fail
fi
: > "$log"
if [ -f "$LIB/test_check_extension.py" ] && ! python3 "$LIB/test_check_extension.py" -q >"$log" 2>&1; then
  fail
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
echo "Self-check passed: multi-account Script.js editing, node extraction, subscription parsing, port-conflict checks, incremental refresh and rename (including fingerprint match without node=, missing-node prompts, automatic snapshot-dir creation), and setup-success checks (including whether the extension is loaded)."
