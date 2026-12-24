#!/bin/bash
# Port conflict and auto-assignment tests (range 17801–17999). Does not touch a real Clash / Chrome install.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/../../GUIDE.md" ] || [ -f "$HERE/../../README.md" ]; then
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
mkdir -p "$CLASH_DIR/profiles" "$TMP/accounts"

# shellcheck source=/dev/null
source "$REAL_ROOT/internal/lib/toolkit.sh"

CLASH_DIR="$TMP/clash"
CLASH_PROFILES="$CLASH_DIR/profiles"
SCRIPT_LIVE="$CLASH_PROFILES/Script.js"
PROFILES_YAML="$CLASH_DIR/profiles.yaml"
ACCOUNTS="$TMP/accounts"
mkdir -p "$ACCOUNTS"

printf '%s\n' 'function main(config, profileName) {' '  return config;' '}' > "$SCRIPT_LIVE"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }

# Empty input auto-assigns from 17801
got="$(resolve_port "" "alpha")"
[ "$got" = "17801" ] || fail "auto expected 17801, got $got"
pass "empty auto-allocates 17801"

# Invalid values and out-of-range ports
err="$(port_error "abc" "alpha" || true)"
[[ "$err" == *"integer"* ]] || fail "non-int: $err"
err="$(port_error "17800" "alpha" || true)"
[[ "$err" == *"17801"* || "$err" == *"range"* ]] || fail "17800: $err"
err="$(port_error "7890" "alpha" || true)"
[[ "$err" == *"range"* || "$err" == *"7890"* ]] || fail "7890: $err"
err="$(port_error "18000" "alpha" || true)"
[[ "$err" == *"range"* ]] || fail "18000: $err"
pass "rejects non-integer, Clash main ports, and out-of-range ports"

# A valid free port
err="$(port_error "17855" "alpha" || true)"
[ -z "$err" ] || fail "17855 should be free: $err"
got="$(resolve_port "17855" "alpha")"
[ "$got" = "17855" ] || fail "accept 17855, got $got"
pass "accepts free port 17855"

# Occupied by Script.js
cat > "$SCRIPT_LIVE" <<'JS'
const CHROME_DEDICATED_PROXIES = [
  { id: "beta", port: 17801, name: "beta-dedicated" },
  { id: "gamma", port: 17850, name: "gamma-dedicated" },
];
function main(config, profileName) { return config; }
JS
err="$(port_error "17850" "alpha" || true)"
[[ "$err" == *"17850"* && ( "$err" == *"in use"* || "$err" == *"already"* ) ]] || fail "script port: $err"
got="$(resolve_port "" "alpha")"
[ "$got" = "17802" ] || fail "auto should skip 17801, expected 17802 got $got"
got="$(resolve_port "17851" "alpha")"
[ "$got" = "17851" ] || fail "17851 should be free, got $got"
pass "Script.js listener 17801 & 17850 are skipped for other profiles"

# Occupied by another account's meta
mkdir -p "$ACCOUNTS/beta/internal"
cat > "$ACCOUNTS/beta/internal/meta.json" <<'JSON'
{
  "id": "beta",
  "chrome_profile_name": "beta",
  "chrome_gmail": "beta@example.com",
  "port": 17860
}
JSON
err="$(port_error "17860" "alpha" || true)"
[[ "$err" == *"beta"* ]] || fail "meta reason should mention beta: $err"
err="$(port_error "17860" "beta" || true)"
[ -z "$err" ] || fail "beta should reuse own 17860: $err"
got="$(resolve_port "17860" "beta")"
[ "$got" = "17860" ] || fail "reuse own port, got $got"
pass "meta conflict; same profile may reuse its port"

# Occupied by a local listener (fake data; no real socket is opened)
export TOOLKIT_FAKE_LISTEN="17870"
err="$(port_error "17870" "alpha" || true)"
[[ "$err" == *"listening"* ]] || fail "listen: $err"
unset TOOLKIT_FAKE_LISTEN
pass "listening port is rejected"

# Summary lists occupied dedicated ports
sum="$(occupied_ports_summary "alpha")"
[[ "$sum" == *"17801"* && "$sum" == *"17850"* && "$sum" == *"17860"* ]] || fail "summary missing used: $sum"
pass "summary lists occupied dedicated ports"

# A conflict in non-interactive mode must error
set +e
out="$(resolve_port "17850" "alpha" 2>&1)"
rc=$?
set -e
[ "$rc" != "0" ] || fail "noninteractive conflict should die"
[[ "$out" == *"17850"* && "$out" == *"Recommended free port"* ]] || fail "die message: $out"
pass "noninteractive conflict errors with a recommended free port"

# The same profile may reuse a port present in both meta and Script.js
mkdir -p "$ACCOUNTS/alpha/internal"
cat > "$ACCOUNTS/alpha/internal/meta.json" <<JSON
{
  "id": "alpha",
  "chrome_profile_name": "alpha",
  "chrome_gmail": "alpha@example.com",
  "port": 17850
}
JSON
err="$(port_error "17850" "alpha" || true)"
[ -z "$err" ] || fail "alpha should reuse 17850 even if it is also in Script.js: $err"
got="$(resolve_port "17850" "alpha")"
[ "$got" = "17850" ] || fail "alpha reuse got $got"
pass "same profile may reuse a port already present in Script.js"

echo "Port-validation tests passed."
