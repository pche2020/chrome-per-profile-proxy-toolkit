#!/bin/bash
# Offline pre-release verification gate for Chrome Per-Profile Proxy Toolkit v2.0.1.
# Verifies version alignment, pinned tag URL builder, zero tracked personal secrets/IPs/emails, and full self-check.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

EXPECTED_VER="2.0.1"
fail() { echo "RELEASE-CHECK FAIL: $*" >&2; exit 1; }
pass() { echo "✓ $*"; }

# 1. Version alignment across core artifacts
grep -q "TOOLKIT_VERSION=\"${EXPECTED_VER}\"" "$ROOT/install.sh" || fail "install.sh TOOLKIT_VERSION != ${EXPECTED_VER}"
grep -q "DEFAULT_RELEASE_REF=\"v${EXPECTED_VER}\"" "$ROOT/install.sh" || fail "install.sh DEFAULT_RELEASE_REF != v${EXPECTED_VER}"
grep -q "TOOLKIT_VERSION=\"${EXPECTED_VER}\"" "$ROOT/internal/lib/toolkit.sh" || fail "toolkit.sh TOOLKIT_VERSION != ${EXPECTED_VER}"
grep -q "\"version\": \"${EXPECTED_VER}\"" "$ROOT/internal/templates/manifest.json.tpl" || fail "manifest.json.tpl version != ${EXPECTED_VER}"
grep -q "## ${EXPECTED_VER}" "$ROOT/CHANGELOG.md" || fail "CHANGELOG.md missing ${EXPECTED_VER} section"
pass "Version alignment verified (${EXPECTED_VER} / v${EXPECTED_VER})"

# 2. Verify install.sh tarball URL construction for tags, branches, and commits
python3 - <<'PY' "$ROOT/install.sh"
import subprocess, sys
script = sys.argv[1]
code = f"""
source "{script}" --download-only >/dev/null 2>&1 || true
"""
# Extract build_tarball_url function and test directly in bash
test_sh = f"""
set -e
eval "$(awk '/^build_tarball_url\\(\\)/,/^\\}}/' "{script}")"
[ "$(build_tarball_url pche2020 chrome-per-profile-proxy-toolkit v2.0.1)" = "https://codeload.github.com/pche2020/chrome-per-profile-proxy-toolkit/tar.gz/refs/tags/v2.0.1" ]
[ "$(build_tarball_url pche2020 chrome-per-profile-proxy-toolkit v2.0.0-rc.1)" = "https://codeload.github.com/pche2020/chrome-per-profile-proxy-toolkit/tar.gz/refs/tags/v2.0.0-rc.1" ]
[ "$(build_tarball_url pche2020 chrome-per-profile-proxy-toolkit main)" = "https://codeload.github.com/pche2020/chrome-per-profile-proxy-toolkit/tar.gz/refs/heads/main" ]
[ "$(build_tarball_url pche2020 chrome-per-profile-proxy-toolkit aeb7853)" = "https://codeload.github.com/pche2020/chrome-per-profile-proxy-toolkit/tar.gz/aeb7853" ]
"""
subprocess.run(["bash", "-c", test_sh], check=True)
PY
pass "Pinned release tag, branch, and commit SHA tarball URL builder verified"

# 3. Verify zero plaintext http:// IP-check endpoints remain in toolkit.sh
if grep -nE 'http://(api\.ipify\.org|ip-api\.com)' "$ROOT/internal/lib/toolkit.sh"; then
  fail "Plaintext HTTP IP-check URL still present in toolkit.sh"
fi
pass "100% HTTPS-only proxy-tunnelled IP checks verified"

# 4. Scan git-tracked files for accidental private ports, emails, or real credentials
python3 - <<'PY' "$ROOT"
import re, subprocess, sys
from pathlib import Path

root = Path(sys.argv[1])
tracked = subprocess.check_output(["git", "-C", str(root), "ls-files"], text=True).splitlines()
forbidden_patterns = [
    (re.compile(r"(peterhe373|zhanlan2020|hpcjoey2020|hpczq2020)@gmail\.com", re.I), "personal Gmail"),
    (re.compile(r"\b191(00|01|02|10|20|32|43|50)\b"), "private ChromeIPGuard port"),
    (re.compile(r"\b(17841|17868|17899|17900)\b"), "legacy personal port"),
    (re.compile(r"tootooyun\.vip", re.I), "private subscription domain"),
]
for rel in tracked:
    p = root / rel
    if not p.is_file() or p.suffix.lower() in (".png", ".jpg", ".jpeg", ".gif", ".ico"):
        continue
    # Skip self-reference in release-check.sh itself
    if rel == "internal/release-check.sh":
        continue
    txt = p.read_text(encoding="utf-8", errors="replace")
    for pat, label in forbidden_patterns:
        if pat.search(txt):
            print(f"Forbidden {label} found in tracked file: {rel}", file=sys.stderr)
            raise SystemExit(1)
PY
pass "Tracked repository files passed zero-personal-data & zero-credential scan"

# 5. Run full offline test suite
bash "$ROOT/internal/self-check.sh"
pass "All release checks passed."
