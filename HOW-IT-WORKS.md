# How It Works & Exact Security Boundaries

## Architectural Overview

On macOS, Google Chrome shares the host network stack across windows by default, while Clash Verge (Rev) routes system traffic through a shared mixed port (`7890`) or TUN interface. Switching nodes globally shifts the exit IP of every open Chrome profile that relies on system routing.

**Chrome Per-Profile Proxy Toolkit v2.0.1** isolates designated Chrome profiles at the local proxy layer using two native primitives:

1. **Clash Verge Dedicated Loopback Listeners (`Script.js`)**
   - Clash Verge's global extension script (`Script.js`) runs whenever the active subscription profile is loaded/clicked.
   - The toolkit maintains an isolated runtime (`chrome-dedicated-runtime`, preserving any user `main()` as `__user_main()`) plus one surgical marker block (`// >>> chrome-dedicated:<id>`) per bound Chrome profile.
   - **Canonical Profile Keying (`v2.0.1`)**: New bindings key `<id>` off Chrome's immutable profile directory name (e.g., `Default` → `default`, `Profile 7` → `profile-7`) while resolving existing bindings by `chrome_profile_dir` in `meta.json`. Renaming a profile's display nickname in Chrome or creating two profiles with identical display names never causes ID collisions or orphaned ports.
   - **Transactional Commits & Mutex Locking (`v2.0.1`)**: Mutating operations acquire an OS `fcntl.flock` mutex (`state/.toolkit.lock`), back up `Script.js` and the target `accounts/<id>/` into a unique `0700` directory under `backups/` (without copying `profiles.yaml` subscription URLs), validate staged `Script.js` syntax with `node --check`, and commit atomically via `os.replace` with automatic rollback on error.

2. **Per-Profile Chrome Manifest V3 Isolation Guard (`v2.0.1`)**
   - Each bound profile loads its own unpacked MV3 extension from `accounts/<id>/chrome-extension/`.
   - **Active Ownership Verification**: On startup, install, popup switch, and `chrome.proxy.settings.onChange` / `webRTCIPHandlingPolicy.onChange`, the service worker calls `.get({})` to verify `levelOfControl === "controlled_by_this_extension"` and exact PAC match. If another proxy extension or policy hijacks control, the badge turns red (`!`), `appliedId` drops to `null`, and failed route switches refuse to persist as active.
   - **Fail-Closed PAC Enforcement**: When `failClosed` is enabled and the extension holds proxy control, the PAC script omits `; DIRECT` for external hosts (allowing `DIRECT` only for `localhost`, `127.0.0.1`, and `::1`) with `mandatory: true`.
   - **WebRTC Non-Proxied UDP Restriction**: Enforces and verifies `disable_non_proxied_udp` when active, and cleanly calls `.clear({ scope: "regular" })` on both proxy and privacy settings when switched to `OFF`.

---

## Per-Subscription Snapshot Isolation & Failure Resilience (`Refresh-Nodes`)

- **Persistent State Across Upgrades**: Snapshots live in `state/node-snapshots/subscriptions.json` (`0600` inside `0700` `state/`), which `install.sh` preserves across upgrades (automatically migrating legacy `internal/node-snapshots/`).
- **Subscription-Scoped Diffing**: All node fingerprints (`type|server|port#sha256(public_fields)[:16]`), renames, and missing-node checks are isolated by `subscription_uid`. A renamed or identical-named node in Subscription B can never overwrite a profile bound to Subscription A.
- **Partial Read Failure Protection**: If a subscription file is temporarily missing, corrupted, or drops to 0 nodes, `refresh_nodes.py` preserves that subscription's previous valid snapshot entries instead of wiping baseline history or falsely reporting nodes offline.
- **Modified Endpoint Classification**: Nodes that keep the same name within a subscription while changing fingerprint are classified under `Modified nodes`. If the underlying `server` address changed, the toolkit alerts the user and refuses to silently switch servers.

---

## Verification Scope & Honest Limitations

- **`./setup.sh verify` vs Live Browser Traffic**: `verify` confirms local file integrity, `Script.js` syntax, local port listening, proxied HTTPS reachability (`cloudflare.com/cdn-cgi/trace` / `ipinfo.io/json` strictly over `-x http://127.0.0.1:<port>`), and Chrome `Preferences` / `Secure Preferences` unpacked extension enablement + absence of competing enabled proxy extensions. Because offline file inspection cannot execute inside a live Chromium renderer, full end-to-end confirmation requires checking that the live Chrome toolbar badge shows no red `!` and opening the IP check tab inside that Chrome window.
- **Out-of-Scope Threats**:
  - Browser fingerprinting (Canvas, WebGL, AudioContext, fonts, User-Agent, screen metrics);
  - OS-level / non-Chrome process traffic or Chrome internal background updater traffic outside regular profile proxy scope;
  - Upstream proxy server misconfiguration (e.g., upstream DNS/IPv6 leaks on the remote exit server itself).
