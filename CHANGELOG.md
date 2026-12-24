# Changelog

All notable verified changes to this project are documented here. Dates use `Asia/Shanghai` (UTC+8). Zero personal accounts, exit IPs, or private configuration paths are recorded.

## 2.0.0 — 2026-12-24

### Major Features
- **Manifest V3 Isolation Guard Extension (`v2.0.0`)**:
  - **Fail-Closed Kill-Switch (Default ON)**: Uses `mandatory: true` PAC enforcement without `; DIRECT` fallback so a closed Clash client or unreachable local port blocks traffic instead of leaking the host's direct IP.
  - **WebRTC Non-Proxied UDP Leak Shield (Default ON)**: Automatically enforces `chrome.privacy.network.webRTCIPHandlingPolicy = "disable_non_proxied_udp"` when profile isolation is active.
  - **Startup Default Re-Lock**: Automatically resets the active endpoint back to the profile's pinned `★ Default` line on `chrome.runtime.onStartup`, preventing cross-session leaks after temporary line switches.
  - **Interactive Dark-UI Popup Switcher**: Supports 1-click toggle between dedicated listener(s) and system routing, dynamic custom local port addition (`➕ Add Port`), and 1-click exit IP verification (`ipinfo.io`).
- **One-Line Installer & Interactive Terminal Wizard (`install.sh` + `setup.sh`)**:
  - Install or upgrade in one command via `curl -fsSL .../install.sh | bash` while preserving existing `accounts/` and `backups/`.
  - Pick Chrome profiles, Clash Verge subscriptions, and outbound nodes by number with keyword filtering — no manual emoji string copy-pasting required.
  - Automatic clipboard copy of the unpacked extension path plus one-step launch of `chrome://extensions` inside the target Chrome profile.
- **Root `AGENTS.md` Specification**:
  - Standardized 3-phase runbook (`Discovery → Surgical Binding → Verification`) auto-discovered by Claude Code, Codex, Cursor, Antigravity, and OpenClaw.
- **Generalized Dedicated Port Pool (`17801–17999`) & Bilingual Engineering Docs**:
  - Clean universal port allocation (`17801–17999`), full Chinese (`README.md`) and English (`README.en.md`) technical documentation, and expanded offline unit tests in `./internal/self-check.sh`.

## 1.0.0 — 2026-11-27

- Initial public macOS release: surgical `Script.js` marker-block listener injection, incremental `Refresh-Nodes` with secret-free node fingerprint matching, `Verify-Setup` unpacked extension checks, and per-profile `Disable-Restore-Defaults` scripts.
