# AGENTS.md — AI Agent Automated Setup Specification (v2.0)

This file is the authoritative runbook for AI coding agents (**Claude Code, Codex, Cursor, Antigravity, OpenClaw**, and compatible assistants). Follow the phases strictly in order. Do not improvise around the safety rules.

---

## Goal & Definition of Done

**Goal:** Bind one Google Chrome profile on macOS to one outbound node from a local Clash Verge (Rev) subscription via a dedicated loopback listener (`127.0.0.1:17801–17999`) and a generated Manifest V3 Isolation Guard extension (`v2.0`), leaving system proxy, TUN, `Merge.yaml`, and all other Chrome profiles untouched.

**Definition of Done (ALL 5 checks must pass before reporting completion):**
1. Clash Verge `Script.js` contains a valid marker block `// >>> chrome-dedicated:<id>` and passes JS syntax validation.
2. `accounts/<id>/` contains `Enable.command`, `Disable-Restore-Defaults.command`, and `chrome-extension/` (`manifest.json`, `config.js`, `background.js`, `popup.html`, `popup.js`).
3. `127.0.0.1:<port>` is actively listening on the Mac.
4. Fetching an exit IP through `http://127.0.0.1:<port>` succeeds.
5. `internal/verify-setup.sh` confirms the unpacked MV3 extension is loaded and enabled in that target Chrome profile.

---

## Phase A — Read-Only Environment Discovery (Run First, Ask User Once)

Unless the user already gave you the exact Chrome profile, subscription name, and exact node name, run these read-only discovery commands from the toolkit root first:

```bash
./internal/list-chrome-profiles.sh
./internal/list-subscriptions.sh
```

Then list the available proxy nodes in the active (or user-indicated) subscription:

```bash
./internal/list-nodes.sh '<Active Subscription Name>'
```

Present a concise, numbered summary to the user and ask them to pick:
1. **Which Chrome Profile** to isolate (by email or `Profile Dir`, e.g., `Default`, `Profile 1`);
2. **Which Outbound Node** to bind (from the real node list — ignore traffic/expiry info rows);
3. *(Optional)* Preferred port in `17801–17999` (default: auto-assign next free port).

**Stop and wait for the user's selection before running Phase B.** Never guess or invent a node name.

---

## Phase B — Non-Interactive Binding & v2.0 Extension Generation

Once the user confirms the target profile and node, run from the toolkit root:

```bash
# If matching by Chrome profile directory (works with or without Google sign-in):
./internal/install-account.sh \
  --profile-dir '<Profile Dir>' \
  --subscription '<Exact Subscription Name or UID>' \
  --node '<Exact Node Name>' \
  --noninteractive \
  --skip-prompt \
  --yes \
  --overwrite
```

*(Alternatively, pass `--email 'user@example.com'` instead of `--profile-dir` when a unique signed-in Gmail address is used. Add `--port 17801` only if a specific port was requested.)*

---

## Phase C — Guided Two-Click Activation & End-to-End Verification

After Phase B writes the files, open the target Chrome window to `chrome://extensions` and reveal the generated extension folder in Finder to save the user time (only when running on the user's local desktop session):

```bash
open -R "accounts/<account_id>/chrome-extension/manifest.json"
open -na "Google Chrome" --args --profile-directory="<Profile Dir>" "chrome://extensions"
```

Then instruct the user clearly to perform **two quick UI actions**:
1. **In Clash Verge → Profiles (订阅):** Click the currently active subscription card **once** (do NOT restart Clash). This reloads `Script.js` and brings up `127.0.0.1:<port>`.
2. **In the newly opened Chrome window (`chrome://extensions`):** Turn on **Developer mode** (top-right), click **Load unpacked** (or drag the highlighted `chrome-extension` folder from Finder into the page), and ensure the extension toggle is **ON**.

Wait for the user to say they clicked both, then run the read-only end-to-end verifier:

```bash
./internal/verify-setup.sh --account '<account_id>' --noninteractive
```

- **If output shows `✅ Setup complete`:** Report the bound profile, dedicated local port, verified exit IP/region, and note that **Fail-Closed Kill-Switch** and **WebRTC Leak Shield** are active by default.
- **If output shows `⚠️ One more step`:** Report the exact missing item verbatim:
  - *Port not listening* → User hasn't clicked the active subscription card in Clash Verge yet.
  - *Port listening, no exit IP* → The upstream subscription node itself is unreachable/down; ask the user to pick another working node and rerun Phase B with `--overwrite`.
  - *Extension not loaded or disabled* → Remind the user to load `accounts/<account_id>/chrome-extension` inside **that specific Chrome profile window**.

---

## Day-2 Maintenance Commands

```bash
# List all configured profiles and dedicated ports (no secrets)
./setup.sh status

# Sync subscription changes & auto-update renamed nodes (never switches servers silently)
./internal/refresh-nodes.sh --noninteractive

# Unbind a single Chrome profile and restore it to system routing
./internal/restore-selected-account.sh --account '<account_id>' --noninteractive

# Run offline unit tests (safe; never touches live Chrome or Clash files)
./internal/self-check.sh
```

---

## Hard Safety & Privacy Rules (Mandatory)

1. **Zero Credential Leaks:** Never read, print, log, or paste `uuid`, `password`, `short-id`, `public-key`, subscription URLs, `accounts/*/internal/block.js`, live `Script.js`, or `profiles.yaml`.
2. **Zero Browser Data Intrusion:** Never read Chrome `Cookies`, `Login Data`, `History`, or `Web Data`. Only `Local State`, `Preferences`, and `Secure Preferences` are inspected by the toolkit's helper scripts.
3. **Surgical Edits Only:** Never overwrite `Script.js` as a whole, never edit `Merge.yaml`, and never alter macOS system proxy settings, TUN mode, SIP, or browser sandboxing.
4. **No Silent Server Substitution:** If `./internal/refresh-nodes.sh` reports that a node's server fingerprint is gone from all subscriptions, do NOT pick a replacement server on your own — ask the user to choose a new node.
5. **Clean Git Tree:** Never commit or upload `accounts/`, `backups/`, `internal/node-snapshots/`, `internal/node-lists/`, or `*.bak` files.
