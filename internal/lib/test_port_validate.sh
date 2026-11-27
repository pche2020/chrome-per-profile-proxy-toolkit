#!/bin/bash
# Port conflict and auto-assignment tests. Does not touch a real Clash / Chrome install.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../../GUIDE.md" ] || [ -f "$HERE/../../使用说明.md" ] || [ -f "$HERE/../../README.md" ]; then
  REAL_ROOT="$(cd "$HERE/../.." && pwd)"
else
  REAL_ROOT="$(cd "$HERE/.." && pwd)"
fi

TMP="$(mktemp -d /tmp/toolkit-port-test.XXXXXX)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

export TOOLKIT_ROOT="$REAL_ROOT"
export TOOLKIT_TEST_MODE=1
export TOOLKIT_SKIP_PROMPT=1
export TOOLKIT_NONINTERACTIVE=1
export TOOLKIT_YES=1
export CLASH_DIR="$TMP/clash"
export HPCJOEY_DIR="$TMP/hpcJoey-not-used"
mkdir -p "$CLASH_DIR/profiles" "$TMP/accounts"

# shellcheck source=/dev/null
if [ -f "$REAL_ROOT/internal/lib/toolkit.sh" ]; then
  source "$REAL_ROOT/internal/lib/toolkit.sh"
elif [ -f "$REAL_ROOT/内部/lib/toolkit.sh" ]; then
  source "$REAL_ROOT/内部/lib/toolkit.sh"
else
  source "$REAL_ROOT/lib/toolkit.sh"
fi
# Override paths to a test copy so real accounts / Script.js are not read
CLASH_DIR="$TMP/clash"
CLASH_PROFILES="$CLASH_DIR/profiles"
SCRIPT_LIVE="$CLASH_PROFILES/Script.js"
PROFILES_YAML="$CLASH_DIR/profiles.yaml"
ACCOUNTS="$TMP/accounts"
mkdir -p "$ACCOUNTS"

printf '%s\n' 'function main(config, profileName) {' '  return config;' '}' > "$SCRIPT_LIVE"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }

# Empty input auto-assigns from 17842
got="$(resolve_port "" "alice")"
[ "$got" = "17842" ] || fail "auto expected 17842, got $got"
pass "empty auto-allocates 17842"

# Invalid values and out-of-range ports
err="$(port_error "abc" "alice" || true)"
[[ "$err" == *"integer"* ]] || fail "non-int: $err"
err="$(port_error "17841" "alice" || true)"
[[ "$err" == *"17842"* || "$err" == *"range"* ]] || fail "17841: $err"
err="$(port_error "7890" "alice" || true)"
[[ "$err" == *"range"* || "$err" == *"7890"* ]] || fail "7890: $err"
err="$(port_error "18000" "alice" || true)"
[[ "$err" == *"range"* ]] || fail "18000: $err"
pass "rejects non-integer, 17841, Clash main ports, out of range"

# A valid free port
err="$(port_error "17855" "alice" || true)"
[ -z "$err" ] || fail "17855 should be free: $err"
got="$(resolve_port "17855" "alice")"
[ "$got" = "17855" ] || fail "accept 17855, got $got"
pass "accepts free port 17855"

# Occupied by Script.js
cat > "$SCRIPT_LIVE" <<'JS'
const HPCJOEY_JP_PORT = 17841;
const CHROME_DEDICATED_PROXIES = [
  { id: "bob", port: 17850, name: "bob-dedicated" },
];
function main(config, profileName) { return config; }
JS
err="$(port_error "17850" "alice" || true)"
[[ "$err" == *"17850"* && ( "$err" == *"in use"* || "$err" == *"already"* ) ]] || fail "script port: $err"
got="$(resolve_port "" "alice")"
[ "$got" = "17842" ] || fail "auto should skip only used, expected 17842 got $got"
got="$(resolve_port "17851" "alice")"
[ "$got" = "17851" ] || fail "17851 should be free, got $got"
pass "Script.js listener 17850 is rejected for another account"

# Occupied by another account's meta
mkdir -p "$ACCOUNTS/bob/internal"
cat > "$ACCOUNTS/bob/internal/meta.json" <<'JSON'
{
  "id": "bob",
  "chrome_profile_name": "bob",
  "chrome_gmail": "bob@gmail.com",
  "port": 17860
}
JSON
err="$(port_error "17860" "alice" || true)"
[[ "$err" == *"bob"* ]] || fail "meta reason should mention bob: $err"
err="$(port_error "17860" "bob" || true)"
[ -z "$err" ] || fail "bob should reuse own 17860: $err"
got="$(resolve_port "17860" "bob")"
[ "$got" = "17860" ] || fail "reuse own port, got $got"
pass "meta conflict; same account may reuse its port"

# Occupied by a local listener (fake data; no real socket is opened)
export TOOLKIT_FAKE_LISTEN="17870"
err="$(port_error "17870" "alice" || true)"
[[ "$err" == *"listening"* ]] || fail "listen: $err"
unset TOOLKIT_FAKE_LISTEN
pass "listening port is rejected"

# Summary includes reserved port 17841
sum="$(occupied_ports_summary "alice")"
[[ "$sum" == *"17841"* && "$sum" == *"hpcJoey"* ]] || fail "summary: $sum"
[[ "$sum" == *"17850"* && "$sum" == *"17860"* ]] || fail "summary missing used: $sum"
pass "summary lists occupied dedicated ports"

# A conflict in non-interactive mode must error
set +e
out="$(resolve_port "17850" "alice" 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "noninteractive conflict should die"
[[ "$out" == *"17850"* && "$out" == *"Recommended free port"* ]] || fail "die message: $out"
pass "noninteractive conflict errors with a recommended free port"

# The same account may reuse a port present in both meta and Script.js
mkdir -p "$ACCOUNTS/alice/internal"
cat > "$ACCOUNTS/alice/internal/meta.json" <<JSON
{
  "id": "alice",
  "chrome_profile_name": "alice",
  "chrome_gmail": "alice@gmail.com",
  "port": 17850
}
JSON
err="$(port_error "17850" "alice" || true)"
[ -z "$err" ] || fail "alice should reuse 17850 even if it is also in Script.js: $err"
got="$(resolve_port "17850" "alice")"
[ "$got" = "17850" ] || fail "alice reuse got $got"
pass "same account may reuse a port already present in Script.js"

echo "Port-validation tests passed."
