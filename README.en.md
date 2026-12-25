# Chrome Per-Profile Proxy Toolkit · v2.0.1

<p align="center">
  <img src="assets/banner.png" alt="Chrome Per-Profile Proxy Toolkit v2.0.1 Architecture" width="100%" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-v2.0.1-2563eb?style=flat-square" alt="Version 2.0.1" />
  <img src="https://img.shields.io/badge/platform-macOS-0f172a?style=flat-square&logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/client-Clash%20Verge%20Rev-0284c7?style=flat-square" alt="Clash Verge Rev" />
  <img src="https://img.shields.io/badge/extension-Manifest%20V3-16a34a?style=flat-square&logo=googlechrome&logoColor=white" alt="Chrome MV3" />
  <img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="MIT License" />
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English Documentation</strong> · <a href="AGENTS.md">AI Agent Setup Spec</a> · <a href="HOW-IT-WORKS.md">How It Works & Boundaries</a>
</p>

---

**Chrome Per-Profile Proxy Toolkit** binds individual **Google Chrome Profiles** on macOS to dedicated local **Clash Verge (Rev)** loopback listeners (`127.0.0.1:17801–17999`) paired with a per-profile **Manifest V3 Isolation Guard extension (v2.0.1)**.

Your macOS system proxy, TUN interface, `Merge.yaml`, global Clash node selection, and unbound Chrome windows remain untouched.

---

## Technical Comparison

| Capability | Global Node Switch | Standard PAC Extension | Paid Anti-Detect Browser | This Toolkit (`v2.0.1`) |
| :--- | :--- | :--- | :--- | :--- |
| **Per-Window Dedicated Port** | ❌ Switches all windows | ⚠️ Manual port/rule wiring | ✅ Yes | ✅ **Canonical Chrome `profile_dir` 1-to-1 listener binding** |
| **Proxy Control-Loss Detection** | ❌ N/A | ⚠️ Silent hijack by other extensions | ✅ Custom binary | ✅ **Verifies `levelOfControl`; red `!` badge on conflict** |
| **Fail-Closed Kill-Switch** | ❌ Leaks host IP if client quits | ❌ Often falls back to `DIRECT` | ⚠️ Varies | ✅ **When holding proxy control: blocks fallback if port is down** |
| **WebRTC Non-Proxied UDP Block** | ❌ STUN can leak real IP | ❌ No privacy policy verification | ✅ Yes | ✅ **Applies & verifies `disable_non_proxied_udp`** |
| **Startup Default Line Re-Lock** | ❌ Manual | ❌ Temporary switches persist | ✅ Yes | ✅ **Resets to `★ Startup` route on browser launch** |
| **Scoped Subscription Sync** | ✅ Automatic | ❌ Breaks on node rename | ❌ Manual update | ✅ **Per-subscription fingerprint sync; alerts on server IP change** |
| **Footprint & Cost** | Native / Free | Native / Free | Separate Chromium engine / Monthly fee | **No separate browser engine overhead / MIT Open Source** |

---

## Quick Start

### Prerequisites
- **macOS** with **Google Chrome 120+** and **Clash Verge Rev** installed (global `Script.js` enabled and at least one active subscription).

### Option 1: Pinned Release One-Line Install (Recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/v2.0.1/install.sh | bash
```

Installs or upgrades in `~/Applications/Chrome-Per-Profile-Proxy-Toolkit` while preserving `accounts/`, `backups/`, and `state/node-snapshots/`, then launches `./setup.sh`.

### Option 2: CLI & Diagnostic Commands

```bash
./setup.sh                          # Interactive numbered setup wizard
./setup.sh --dry-run                # Preview resolved profile ID, port, and target files without writing
./setup.sh status                   # Aligned table of bound profiles, port state, and extension health
./setup.sh doctor                   # Full diagnostic: syntax, orphans, extension conflicts, <72h expiry alerts
./setup.sh verify [ID]              # Check local files, listening port, proxied HTTPS exit IP & extension record
./setup.sh refresh [--dry-run]      # Scoped subscription diff & rename sync (preserves snapshots on partial fail)
./setup.sh restore <ID> [--dry-run] # Unbind one Chrome profile and restore system routing
./setup.sh self-check               # Offline unit & regression test suite
```

---

## Privacy, Verification & Scope Boundaries

1. **Zero Credential or Cookie Access**: Reads only Chrome `Local State` and `Preferences` / `Secure Preferences` (to verify unpacked extension state and detect competing proxy extensions). Never reads `Cookies`, `Login Data`, or browsing history.
2. **100% HTTPS & Proxy-Tunnelled Exit Verification**: During `verify`, exit IP checks run **exclusively over HTTPS through `127.0.0.1:<port>`** (preferring `cloudflare.com/cdn-cgi/trace`). Plaintext HTTP endpoints and unproxied host geo lookups are never used (pass `--no-network-check` for offline checks).
3. **Exact Scope & Limitations**:
   - **Extension Control Prerequisite**: Fail-Closed blocking and WebRTC restrictions require this extension to hold proxy/privacy control (`controlled_by_this_extension`). If another proxy extension, enterprise policy, or CLI `--proxy-server` overrides Chrome settings, the badge turns red (`!`) and `./setup.sh doctor` reports `CONFLICT(!)` until the competing extension is disabled.
   - **Traffic Scope**: Applies to regular profile web requests (`incognito: not_allowed`; loopback `localhost / 127.0.0.1 / ::1` connects directly by design). Switching the popup to `OFF (System Routing)` releases the extension override back to macOS / TUN routing.
   - **Network-Layer Only**: Does not spoof Canvas, WebGL, AudioContext, or hardware device fingerprints.

---

## License

Released under the [MIT License](LICENSE).
