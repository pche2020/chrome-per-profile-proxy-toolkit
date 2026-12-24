# How It Works

## Architectural Overview

On macOS, Google Chrome shares the system network stack across windows by default, while Clash Verge (Rev) routes system traffic through a single mixed port (`7890`) or TUN interface. Switching nodes globally in Clash Verge immediately shifts the exit IP of **every** open Chrome profile.

**Chrome Per-Profile Proxy Toolkit v2.0** achieves deterministic per-window IP isolation by combining two lightweight, native primitives:

1. **Clash Verge Dedicated Loopback Listeners (`Script.js`)**
   - Clash Verge's global extension script (`Script.js`) runs whenever a subscription profile is loaded.
   - The toolkit injects a small, self-contained runtime (`chrome-dedicated-runtime`) and one isolated marker block (`// >>> chrome-dedicated:<id>`) per configured Chrome profile.
   - Each marker block registers a dedicated `mixed` (SOCKS5 + HTTP + UDP) listener bound strictly to `127.0.0.1:<port>` (allocated from `17801–17999`) pinned to a fixed copy of your chosen outbound node.
   - Pre-existing custom `main(config, profileName)` logic in `Script.js` is preserved automatically as `__user_main(config, profileName)`.

2. **Per-Profile Chrome Manifest V3 Isolation Guard (`v2.0`)**
   - Chrome extensions are scoped strictly to the Chrome Profile in which they are loaded.
   - The toolkit generates a dedicated MV3 unpacked extension in `accounts/<id>/chrome-extension/` configured for that profile's loopback port (`SOCKS5 127.0.0.1:<port>; PROXY 127.0.0.1:<port>`).
   - **Fail-Closed Enforcement**: When `failClosed` is enabled (the default), the generated PAC script omits `; DIRECT` and sets `mandatory: true` via `chrome.proxy.settings`. If Clash Verge quits or the listener stops, traffic in that Chrome profile fails closed rather than silently falling back to your host ISP IP.
   - **WebRTC Non-Proxied UDP Block**: Uses `chrome.privacy.network.webRTCIPHandlingPolicy` (`disable_non_proxied_udp`) so STUN requests cannot bypass the proxy tunnel to reveal local or public IPs.
   - **Startup Self-Lock**: On `chrome.runtime.onStartup`, the service worker resets `activeId` to your pinned `defaultId`, eliminating cross-session leaks after temporary troubleshooting switches.

---

## Inputs & Port Allocation Policy

| Parameter | Policy | Example |
| :--- | :--- | :--- |
| **Target Chrome Profile** | Matched via `--profile-dir` (e.g. `Default`, `Profile 1`) or signed-in Google `--email` from Chrome's `Local State`. | `Profile 1` or `work@example.com` |
| **Clash Subscription** | Matched by exact subscription name or UID in Clash Verge `profiles.yaml`. Subscription download URLs are stripped and never logged. | `Primary-Subscription` |
| **Outbound Node** | Copied from the local cached Clash YAML (supports block YAML, flow YAML, multiline maps, and `proxy-providers` caches). Traffic/expiry info entries are filtered out in interactive wizards. | `Node-A \| Dedicated \| 01` |
| **Dedicated Local Port** | Auto-assigned from `17801–17999`. Skips Clash core ports (`7890`, `7895`, `7898`, `7899`, `9097`), ports already present in `Script.js`, ports assigned in `accounts/*/internal/meta.json`, and ports currently listening on `127.0.0.1`. Overwriting an existing profile reuses its own port by default. | `17801` |

---

## Secret-Free Node Fingerprinting (`Refresh-Nodes`)

Subscription providers frequently rename nodes (e.g., changing multiplier tags or labels) while keeping the underlying server unchanged.

- `internal/lib/refresh_nodes.py` computes a **secret-free structural fingerprint**:
  `type | server | port # sha256(non-secret transport fields)[:16]`
- Secret fields (`uuid`, `password`, `psk`, `token`, `private-key`, `public-key`, `short-id`, etc.) are recursively stripped before hashing or writing `internal/node-snapshots/subscriptions.json`, enforced by `assert_no_secrets()`.
- If a configured node's fingerprint uniquely matches a renamed node, its `meta.json`, `block.js` (`0600`), `config.js`, and `Script.js` marker block are updated in place without changing its local listener port.
- If the fingerprint disappears completely, the toolkit refuses to silently pick another server and prompts the user to select a new node.

---

## Security & Scope Boundaries

- **Files Read**:
  - Clash Verge: `profiles.yaml` (URLs stripped in memory), `profiles/<sub_file>.yaml`, `profiles/Script.js`.
  - Google Chrome: `Local State` (profile list) and `<Profile>/Preferences` + `<Profile>/Secure Preferences` (read-only unpacked extension check).
  - **Never Read**: `Cookies`, `Login Data`, `Web Data`, `History`, Keychain, or Clash external-controller REST API secrets.
- **Files Written**:
  - `accounts/<id>/` (`0700`), `accounts/<id>/internal/block.js` (`0600`), `backups/<timestamp>/` (local SHA-256 rollback copies), and surgical marker blocks inside Clash Verge `profiles/Script.js`.
- **Threat Model**:
  - Protects against **network-layer IP cross-contamination**, **proxy-crash direct IP leaks**, and **WebRTC STUN UDP leaks** across multiple Chrome profiles on a single Mac.
  - Does **not** alter browser Canvas, WebGL, User-Agent, or hardware device fingerprints.
