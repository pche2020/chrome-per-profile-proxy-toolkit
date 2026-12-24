# Chrome Per-Profile Proxy Toolkit · v2.0

<p align="center">
  <img src="assets/banner.png" alt="Chrome Per-Profile Proxy Toolkit v2.0 Architecture" width="100%" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-v2.0.0-2563eb?style=flat-square" alt="Version 2.0.0" />
  <img src="https://img.shields.io/badge/platform-macOS-0f172a?style=flat-square&logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/client-Clash%20Verge%20Rev-0284c7?style=flat-square" alt="Clash Verge Rev" />
  <img src="https://img.shields.io/badge/extension-Manifest%20V3-16a34a?style=flat-square&logo=googlechrome&logoColor=white" alt="Chrome MV3" />
  <img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="MIT License" />
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English Documentation</strong> · <a href="AGENTS.md">AI Agent Setup Spec</a> · <a href="HOW-IT-WORKS.md">How It Works</a>
</p>

---

**Chrome Per-Profile Proxy Toolkit** binds individual **Google Chrome Profiles** on macOS to dedicated local **Clash Verge (Rev)** loopback listeners (`127.0.0.1:17801–17999`) paired with a per-profile **Manifest V3 Isolation Guard extension (v2.0)**.

Your macOS system proxy, TUN interface, `Merge.yaml`, global Clash node selection, and all other Chrome windows remain completely untouched.

---

## Technical Comparison

| Capability | Global Node Switch | Standard PAC Extension | Paid Anti-Detect Browser | This Toolkit (`v2.0`) |
| :--- | :--- | :--- | :--- | :--- |
| **Per-Window Dedicated Exit IP** | ❌ Switches all windows | ⚠️ Manual port/rule wiring | ✅ Yes | ✅ **1-to-1 local listener binding** |
| **Fail-Closed Kill-Switch** | ❌ Leaks host IP if client quits | ❌ Often falls back to `DIRECT` | ⚠️ Varies | ✅ **On by default: blocks traffic if listener is down** |
| **WebRTC UDP Leak Protection** | ❌ STUN can leak real IP | ❌ No privacy API guard | ✅ Yes | ✅ **Enforces `disable_non_proxied_udp`** |
| **Startup Default Line Re-Lock** | ❌ Manual | ❌ Temporary switches persist | ✅ Yes | ✅ **Auto-resets to `★ Default` on browser startup** |
| **Subscription Rename Resilience** | ✅ Automatic | ❌ Breaks on node rename | ❌ Manual update | ✅ **Secret-free server fingerprint matching** |
| **Footprint & Cost** | Native / Free | Native / Free | Heavy custom binary / Monthly fee | **Zero extra engine overhead / MIT Open Source** |

---

## Quick Start (3 Ways to Install)

### Prerequisites
- **macOS** with **Google Chrome** and **Clash Verge Rev** installed (with at least one active subscription in Clash Verge).

### Option 1: One-Line Terminal Install (Recommended)

Run in macOS Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/main/install.sh | bash
```

This installs/updates the toolkit in `~/Applications/Chrome-Per-Profile-Proxy-Toolkit` (preserving existing `accounts/` and `backups/`) and launches the interactive wizard (`./setup.sh`):
1. Pick your target **Chrome Profile** by number;
2. Pick your **Clash Verge Subscription** by number;
3. Filter by keyword and pick your **Outbound Node** by number (no manual emoji copy-pasting);
4. Click your active subscription card once in Clash Verge to reload `Script.js`, drag the generated `chrome-extension/` folder into `chrome://extensions` in that Chrome window, and press Enter to verify the live exit IP.

---

### Option 2: Automated Setup via AI Agent (Claude Code / Codex / Cursor / Antigravity)

Point your AI coding agent at this repository with the following prompt (it automatically follows [`AGENTS.md`](AGENTS.md)):

> Read `AGENTS.md` in this repository and set up a dedicated proxy port for my Chrome profile step by step. Run Phase A (read-only discovery) first and show me a numbered table of my local Chrome profiles and Clash Verge subscriptions/nodes so I can pick. After I confirm, generate the v2.0 extension, guide me through the two UI clicks, and run end-to-end exit IP verification.

---

### Option 3: macOS Finder Double-Click Scripts

Download the latest [macOS Release archive (`chrome-per-profile-proxy-toolkit-macos.zip`)](https://github.com/pche2020/chrome-per-profile-proxy-toolkit/releases/latest/download/chrome-per-profile-proxy-toolkit-macos.zip), unzip it, and double-click in Finder:
- `Install-New-Account.command` — Native macOS dialog installer
- `Verify-Setup.command` — Read-only verification (port + exit IP + MV3 extension state)
- `Refresh-Nodes.command` — Incremental subscription diff & automatic rename sync
- `Restore-Selected-Account.command` — Unbind a single Chrome profile back to default routing

---

## v2.0 Security Architecture

1. **Surgical `Script.js` Marker-Block Injection**: Never overwrites `Script.js` as a whole or touches `Merge.yaml`. Each profile lives inside `// >>> chrome-dedicated:<id>` markers, and any pre-existing custom `main()` function is preserved via `__user_main()`. Timestamped SHA-256 backups are written to `backups/` before every edit.
2. **Fail-Closed Mandatory PAC Kill-Switch**: `v2.0` removes `; DIRECT` fallback when Fail-Closed is enabled and sets `pacScript.mandatory = true`. If Clash Verge is closed or the dedicated port is down, that Chrome profile will refuse to leak traffic over your direct domestic/host IP.
3. **WebRTC Non-Proxied UDP Shield**: Automatically applies `chrome.privacy.network.webRTCIPHandlingPolicy = "disable_non_proxied_udp"` while isolation is active.
4. **Startup Default Re-Lock & Dynamic Popup Switcher**: Temporarily switch to System Routing or add secondary local ports directly inside the extension popup; restarting Chrome automatically restores the profile's pinned `★ Default` endpoint.

---

## CLI Reference

```bash
./setup.sh                  # Interactive numbered setup wizard
./setup.sh status           # Table of configured profiles, ports, and Script.js status
./setup.sh verify [ID]      # Read-only check: listener port, exit IP, and MV3 extension state
./setup.sh refresh          # Sync renamed subscription nodes by secret-free server fingerprint
./setup.sh restore <ID>     # Remove one profile's listener and restore system routing
./setup.sh self-check       # Run offline unit tests (never touches live Chrome or Clash files)
```

Non-interactive CLI invocation:

```bash
./internal/install-account.sh \
  --profile-dir 'Profile 1' \
  --subscription 'Primary-Subscription' \
  --node 'Exact Outbound Node Name' \
  --port 17801 \
  --noninteractive \
  --overwrite
```

---

## Privacy & Security Boundaries

- **No Credential or Cookie Access**: Reads only Chrome `Local State` (profile directory mapping) and `Preferences` / `Secure Preferences` (unpacked extension status). Never reads `Cookies`, `Login Data`, or browsing history.
- **Zero Telemetry**: 100% local execution. Network requests occur only during `verify` through your own dedicated proxy port (`api.ipify.org` / `ip-api.com`) to confirm the exit IP.
- **Network-Layer Scope**: Enforces transport-layer IP isolation, Fail-Closed cutoffs, and WebRTC UDP leak prevention. It does not spoof browser Canvas/WebGL hardware fingerprints.

---

## License

Released under the [MIT License](LICENSE).
