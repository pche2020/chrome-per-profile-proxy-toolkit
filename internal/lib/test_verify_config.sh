#!/bin/bash
# Verify-setup: success, port down, extension not loaded. Does not touch a real Clash / Chrome install.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../../GUIDE.md" ] || [ -f "$HERE/../../使用说明.md" ] || [ -f "$HERE/../../README.md" ]; then
  REAL_ROOT="$(cd "$HERE/../.." && pwd)"
else
  REAL_ROOT="$(cd "$HERE/.." && pwd)"
fi

TMP="$(mktemp -d /tmp/toolkit-verify-test.XXXXXX)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

export TOOLKIT_ROOT="$REAL_ROOT"
export TOOLKIT_TEST_MODE=1
export TOOLKIT_SKIP_PROMPT=1
export TOOLKIT_NONINTERACTIVE=1
export TOOLKIT_YES=1
export TOOLKIT_VERIFY_RUNTIME=1
export CLASH_DIR="$TMP/clash"
export HPCJOEY_DIR="$TMP/hpcJoey-not-used"
export CHROME_USER_DATA="$TMP/chrome"
mkdir -p "$CLASH_DIR/profiles"

# shellcheck source=/dev/null
if [ -f "$REAL_ROOT/internal/lib/toolkit.sh" ]; then
  source "$REAL_ROOT/internal/lib/toolkit.sh"
elif [ -f "$REAL_ROOT/内部/lib/toolkit.sh" ]; then
  source "$REAL_ROOT/内部/lib/toolkit.sh"
else
  source "$REAL_ROOT/lib/toolkit.sh"
fi
CLASH_DIR="$TMP/clash"
CLASH_PROFILES="$CLASH_DIR/profiles"
SCRIPT_LIVE="$CLASH_PROFILES/Script.js"
PROFILES_YAML="$CLASH_DIR/profiles.yaml"
ACCOUNTS="$TMP/accounts"
CHROME_USER_DATA="$TMP/chrome"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }

setup_account() {
  local ext_loaded="${1:-yes}"
  rm -rf "$ACCOUNTS" "$CHROME_USER_DATA" "$CLASH_DIR/profiles"
  mkdir -p "$CLASH_DIR/profiles" "$ACCOUNTS/demo/internal" "$ACCOUNTS/demo/chrome-extension" "$CHROME_USER_DATA/ProfileTest"
  cat > "$SCRIPT_LIVE" <<'JS'
const CHROME_DEDICATED_PROXIES = [];
// >>> chrome-dedicated:demo
CHROME_DEDICATED_PROXIES.push({ id: "demo", port: 17991, name: "demo-dedicated" });
// <<< chrome-dedicated:demo
function main(config, profileName) { return config; }
JS
  cat > "$ACCOUNTS/demo/internal/meta.json" <<'JSON'
{"id":"demo","chrome_gmail":"demo@gmail.com","chrome_profile_name":"demo","chrome_profile_dir":"ProfileTest","port":17991,"node_name":"Test Node"}
JSON
  printf '%s\n' '{"name":"demo dedicated proxy"}' > "$ACCOUNTS/demo/chrome-extension/manifest.json"
  echo "console.log('ok');" > "$ACCOUNTS/demo/chrome-extension/background.js"
  printf '%s\n' '#!/bin/bash' 'echo on' > "$ACCOUNTS/demo/Enable.command"
  printf '%s\n' '#!/bin/bash' 'echo off' > "$ACCOUNTS/demo/Disable-Restore-Defaults.command"
  chmod +x "$ACCOUNTS/demo/Enable.command" "$ACCOUNTS/demo/Disable-Restore-Defaults.command"
  if [ "$ext_loaded" = "yes" ]; then
    python3 - <<PY
import json
from pathlib import Path
ext = Path("$ACCOUNTS/demo/chrome-extension").resolve()
prefs = {
  "extensions": {
    "settings": {
      "demoextid0000000": {
        "path": str(ext),
        "location": 4,
        "disable_reasons": [],
        "from_webstore": False,
      }
    }
  }
}
Path("$CHROME_USER_DATA/ProfileTest/Secure Preferences").write_text(json.dumps(prefs), encoding="utf-8")
PY
  else
    printf '%s\n' '{"extensions":{"settings":{}}}' > "$CHROME_USER_DATA/ProfileTest/Secure Preferences"
  fi
}

# 1) Success: files, marker block, port, exit IP, and extension all pass
setup_account yes
export TOOLKIT_FAKE_LISTEN=17991
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
export TOOLKIT_FAKE_EXIT_GEO="Japan Tokyo Test-ISP"
out="$(verify_and_announce demo status 2>&1)" || fail "success case should pass: $out"
printf '%s\n' "$out" | grep -q "Setup is complete" || fail "success text missing: $out"
printf '%s\n' "$out" | grep -q "203.0.113.10" || fail "exit ip missing: $out"
printf '%s\n' "$out" | grep -qi "uuid\|password" && fail "secrets leaked in success output"
pass "success: files, port, exit IP, extension loaded"

# 2) Port is not listening
setup_account yes
unset TOOLKIT_FAKE_LISTEN
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
export TOOLKIT_FAKE_EXIT_GEO="Japan Tokyo Test-ISP"
set +e
out="$(verify_and_announce demo status 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "port-down should fail: $out"
printf '%s\n' "$out" | grep -q "One more step" || fail "port-down should say One more step: $out"
printf '%s\n' "$out" | grep -q "not listening\|is not listening\|not listening yet" || fail "port-down reason missing: $out"
printf '%s\n' "$out" | grep -q "Setup is complete" && fail "port-down must not be full success"
pass "port not listening is One more step"

# 3) Port and exit IP pass, but the extension is not loaded
setup_account no
export TOOLKIT_FAKE_LISTEN=17991
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
export TOOLKIT_FAKE_EXIT_GEO="Japan Tokyo Test-ISP"
set +e
out="$(verify_and_announce demo status 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "missing extension should fail: $out"
printf '%s\n' "$out" | grep -q "One more step" || fail "missing extension should say One more step: $out"
printf '%s\n' "$out" | grep -q "extension\|Extension" || fail "should mention extension: $out"
printf '%s\n' "$out" | grep -q "chrome://extensions" || fail "should tell user to load unpacked extension: $out"
printf '%s\n' "$out" | grep -q "Setup is complete" && fail "missing extension must not be full success"
printf '%s\n' "$out" | grep -q "203.0.113.10" || fail "should still report Clash-side IP: $out"
pass "extension not loaded is One more step even when port and exit IP pass"

echo "Verify-setup tests passed."
