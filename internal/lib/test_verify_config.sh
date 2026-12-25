#!/bin/bash
# Verify-setup & v2.0.1 MV3 Guard Extension generation tests (including competing proxy extension conflict detection).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../../GUIDE.md" ] || [ -f "$HERE/../../README.md" ]; then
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
export CHROME_USER_DATA="$TMP/chrome"
mkdir -p "$CLASH_DIR/profiles"

# shellcheck source=/dev/null
source "$REAL_ROOT/internal/lib/toolkit.sh"

CLASH_DIR="$TMP/clash"
CLASH_PROFILES="$CLASH_DIR/profiles"
SCRIPT_LIVE="$CLASH_PROFILES/Script.js"
PROFILES_YAML="$CLASH_DIR/profiles.yaml"
ACCOUNTS="$TMP/accounts"
CHROME_USER_DATA="$TMP/chrome"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }

setup_account() {
  local ext_mode="${1:-yes}"
  rm -rf "$ACCOUNTS" "$CHROME_USER_DATA" "$CLASH_DIR/profiles"
  mkdir -p "$CLASH_DIR/profiles" "$ACCOUNTS/demo/internal" "$CHROME_USER_DATA/ProfileTest"
  cat > "$SCRIPT_LIVE" <<'JS'
const CHROME_DEDICATED_PROXIES = [];
// >>> chrome-dedicated:demo
CHROME_DEDICATED_PROXIES.push({ id: "demo", port: 17801, name: "demo-dedicated" });
// <<< chrome-dedicated:demo
function main(config, profileName) { return config; }
JS
  cat > "$ACCOUNTS/demo/internal/meta.json" <<'JSON'
{"id":"demo","chrome_gmail":"work@example.com","chrome_profile_name":"Work","chrome_profile_dir":"ProfileTest","port":17801,"node_name":"Dedicated Node 01"}
JSON
  write_extension "$ACCOUNTS/demo/chrome-extension" "IP Guard · Work (:17801)" "17801" "proxy" "demo"
  printf '%s\n' '#!/bin/bash' 'echo on' > "$ACCOUNTS/demo/Enable.command"
  printf '%s\n' '#!/bin/bash' 'echo off' > "$ACCOUNTS/demo/Disable-Restore-Defaults.command"
  chmod +x "$ACCOUNTS/demo/Enable.command" "$ACCOUNTS/demo/Disable-Restore-Defaults.command"
  if [ "$ext_mode" = "yes" ]; then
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
  elif [ "$ext_mode" = "conflict" ]; then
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
      },
      "otherproxyext111": {
        "location": 1,
        "disable_reasons": [],
        "active_permissions": {"api": ["proxy", "storage"]},
        "manifest": {"name": "Competing Proxy Manager", "permissions": ["proxy"]},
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

# 0) Verify v2.0.1 MV3 Extension files & security defaults
setup_account yes
for f in manifest.json config.js background.js popup.html popup.js; do
  [ -f "$ACCOUNTS/demo/chrome-extension/$f" ] || fail "missing v2.0.1 extension file: $f"
done
grep -q '"version": "2.0.1"' "$ACCOUNTS/demo/chrome-extension/manifest.json" || fail "manifest version not 2.0.1"
grep -q '"privacy"' "$ACCOUNTS/demo/chrome-extension/manifest.json" || fail "manifest missing privacy permission"
grep -q 'failClosedDefault: true' "$ACCOUNTS/demo/chrome-extension/config.js" || fail "config.js missing failClosedDefault"
grep -q 'forceOff: false' "$ACCOUNTS/demo/chrome-extension/config.js" || fail "config.js forceOff should be false in proxy mode"
grep -q 'disable_non_proxied_udp' "$ACCOUNTS/demo/chrome-extension/background.js" || fail "background.js missing WebRTC guard"
grep -q 'controlled_by_this_extension' "$ACCOUNTS/demo/chrome-extension/background.js" || fail "background.js missing levelOfControl verification"
write_extension "$ACCOUNTS/demo/chrome-extension" "IP Guard · Work (:17801)" "17801" "direct" "demo"
grep -q 'forceOff: true' "$ACCOUNTS/demo/chrome-extension/config.js" || fail "config.js forceOff should be true in direct mode"
pass "v2.0.1 MV3 Guard extension generation (Control-Check + Fail-Closed + WebRTC Shield + direct restore)"

# 1) Success: files, marker block, port, exit IP, and uncontested extension all pass
setup_account yes
export TOOLKIT_FAKE_LISTEN=17801
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
export TOOLKIT_FAKE_EXIT_GEO="Example Region Test-ISP"
out="$(verify_and_announce demo status 2>&1)" || fail "success case should pass: $out"
printf '%s\n' "$out" | grep -q "Setup complete" || fail "success text missing: $out"
printf '%s\n' "$out" | grep -q "203.0.113.10" || fail "exit ip missing: $out"
printf '%s\n' "$out" | grep -qi "uuid\|password" && fail "secrets leaked in success output"
pass "success: files, port, exit IP, v2.0.1 extension loaded without conflict"

# 2) Competing proxy extension enabled -> MUST fail verification and report conflict!
setup_account conflict
export TOOLKIT_FAKE_LISTEN=17801
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
set +e
out="$(verify_and_announce demo status 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "competing proxy extension should fail verification: $out"
printf '%s\n' "$out" | grep -q "Competing Proxy Manager" || fail "conflict extension name missing: $out"
printf '%s\n' "$out" | grep -q "Setup complete" && fail "conflict must never claim Setup complete"
pass "competing proxy extension in same profile fails verification with clear conflict alert"

# 3) Port is not listening
setup_account yes
unset TOOLKIT_FAKE_LISTEN
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
set +e
out="$(verify_and_announce demo status 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "port-down should fail: $out"
printf '%s\n' "$out" | grep -q "One more step" || fail "port-down should say One more step: $out"
printf '%s\n' "$out" | grep -q "not listening" || fail "port-down reason missing: $out"
printf '%s\n' "$out" | grep -q "Setup complete" && fail "port-down must not be full success"
pass "port not listening is One more step"

# 4) Port and exit IP pass, but the extension is not loaded
setup_account no
export TOOLKIT_FAKE_LISTEN=17801
export TOOLKIT_FAKE_EXIT_IP=203.0.113.10
set +e
out="$(verify_and_announce demo status 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "missing extension should fail: $out"
printf '%s\n' "$out" | grep -q "One more step" || fail "missing extension should say One more step: $out"
printf '%s\n' "$out" | grep -q "chrome://extensions" || fail "should tell user to load unpacked extension: $out"
printf '%s\n' "$out" | grep -q "Setup complete" && fail "missing extension must not be full success"
pass "extension not loaded is One more step even when port and exit IP pass"

echo "Verify-setup & v2.0.1 extension tests passed."
