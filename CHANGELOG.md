# Changelog

All notable verified changes to this project are documented here. Dates use `Asia/Shanghai` (UTC+8). Zero personal accounts, exit IPs, or private configuration paths are recorded.

## 2.0.1 — 2026-12-24

### Security, Reliability & Verification Hardening
- **Canonical Chrome Profile Keying**: Key account IDs by immutable `chrome_profile_dir` (while preserving existing bindings via `meta.json` directory lookup) so duplicate profile display names never collide and renaming a profile in Chrome never creates orphaned `Script.js` listeners.
- **MV3 Guard Extension `v2.0.1` Control-Ownership State Machine**:
  - Verify `chrome.proxy.settings` and `webRTCIPHandlingPolicy` `levelOfControl === "controlled_by_this_extension"` on apply and `onChange` events; surface a red `!` badge and popup alert banner if another extension or policy hijacks proxy control.
  - Separate requested vs verified-applied route state so failed switches never persist in `chrome.storage.local`; guard `importScripts("config.js")` so malformed configs fail closed instead of crashing the service worker.
  - Detect competing enabled proxy extensions in the same Chrome profile during static `verify` and `doctor` checks (`exit code 3`).
- **Privacy-Preserving HTTPS-Only Proxied Exit Checks**: Remove all plaintext `http://` IP/Geo endpoints and unproxied host Geo lookups; route 100% of exit checks (`cloudflare.com/cdn-cgi/trace` / `ipinfo.io/json`) over HTTPS through `127.0.0.1:<port>` (plus `--no-network-check` for offline checks).
- **Scoped & Resilient Subscription Refresh**:
  - Isolate node snapshots, renames, and missing checks by `subscription_uid` to prevent cross-subscription same-name collisions.
  - Preserve previous valid snapshot slices when individual subscriptions fail to parse or temporarily drop out.
  - Classify same-name parameter/server changes under `Modified nodes` and refuse to silently switch servers when `server` changes; replace raw `str.replace` on `config.js` with safe JSON literal updates.
- **Upgrade Snapshot Preservation & Pinned Tag Installer**:
  - Store runtime snapshots under `state/node-snapshots/` (migrating legacy `internal/node-snapshots/`) so `install.sh` upgrades never wipe snapshot history.
  - Fix `install.sh` tarball URL resolution for Git tags (`refs/tags/v*`), branches, and commit SHAs, pin default release ref to `v2.0.1`, and support `--sha256` archive verification.
- **Mutex Locking, Atomic Rollback, `doctor` & `--dry-run`**:
  - Add `fcntl.flock` process locking (`file_lock.py`), unique `0700` backups (excluding `profiles.yaml` subscription URLs), pre-commit `node --check` syntax validation, automatic rollback on write errors, `--dry-run` previews, and `./setup.sh doctor` diagnostics (including `<72h` subscription expiry alerts).
  - Tighten `README.md`, `README.en.md`, and `HOW-IT-WORKS.md` to state exact control, traffic, memory, and verification boundaries.

## 2.0.0 — 2026-12-24

### Major Features
- **Manifest V3 Isolation Guard Extension (`v2.0.0`)**:
  - **Fail-Closed Kill-Switch (Default ON)**: Uses `mandatory: true` PAC enforcement without `; DIRECT` fallback so a closed Clash client or unreachable local port blocks traffic instead of leaking the host's direct IP.
  - **WebRTC Non-Proxied UDP Leak Shield (Default ON)**: Automatically enforces `chrome.privacy.network.webRTCIPHandlingPolicy = "disable_non_proxied_udp"` when profile isolation is active.
  - **Startup Default Re-Lock**: Automatically resets the active endpoint back to the profile's pinned `★ Default` line on `chrome.runtime.onStartup`, preventing cross-session leaks after temporary line switches.
  - **Interactive Dark-UI Popup Switcher**: Supports 1-click toggle between dedicated listener(s) and system routing, dynamic custom local port addition (`➕ Add Port`), and 1-click exit IP verification.
- **One-Line Installer & Interactive Terminal Wizard (`install.sh` + `setup.sh`)**:
  - Install or upgrade in one command while preserving existing `accounts/` and `backups/`.
  - Pick Chrome profiles, Clash Verge subscriptions, and outbound nodes by number with keyword filtering.
- **Root `AGENTS.md` Specification & Generalized Dedicated Port Pool (`17801–17999`)**.

## 1.0.0 — 2026-11-27

- Initial public macOS release: surgical `Script.js` marker-block listener injection, incremental `Refresh-Nodes` with secret-free node fingerprint matching, `Verify-Setup` unpacked extension checks, and per-profile `Disable-Restore-Defaults` scripts.
