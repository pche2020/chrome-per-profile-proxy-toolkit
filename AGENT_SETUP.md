# Agent one-click setup

This file is an operations brief for an AI agent (Cursor, Codex, Claude Code, or similar). Follow it in order. Do not improvise around the constraints.

## Goal and success criteria

**Goal:** Bind one Chrome profile on this Mac to one node from a Clash Verge Rev subscription, using a dedicated local port, without changing the system proxy or any other account.

**Success (all must be true):**

- `Script.js` contains a parseable marker block for this account.
- The account folder exists and includes `Enable.command`, `Disable-Restore-Defaults.command`, and a complete `chrome-extension/` (manifest + background script).
- The dedicated port is listening on `127.0.0.1`.
- An exit IP can be fetched through that port (and geo, when available).
- The matching unpacked extension is loaded and enabled in that Chrome profile.

If the port is listening but the exit IP cannot be fetched (502, TLS failure, timeout), **do not report full success**. The profile will not fall back to a direct connection while the port is up, and it will lose internet access.

If a configured node’s fingerprint (type + server + port, plus a secret-free hash when needed) is no longer in any current subscription, **do not pick a different server**. Tell the user to choose the node again.

After any write to `Script.js`, tell the user to click the current subscription on the Clash Verge profiles page. The toolkit does not restart Clash and does not call the Clash API; the click is what reloads the script.

## Prerequisites

- macOS. This toolkit’s one-click scripts are not a verified Windows workflow.
- Clash Verge Rev is installed and running.
- Google Chrome is installed. The target profile should already be signed in to the target Gmail address. If it is not signed in, the user must supply the profile directory name (`Default`, `Profile 5`, …).
- The working directory is this toolkit root (the folder that contains `Install-New-Account.command` and `GUIDE.md`).
- Do not read Chrome `Cookies`, `Login Data`, or other credential files. The toolkit only reads Chrome Local State and, for extension verification, Preferences / Secure Preferences.
- Do not print, log, or paste uuid, password, tokens, `block.js`, live `Script.js`, or `profiles.yaml`.

## Minimum input the user must provide in advance

Collect these before you run anything:

1. **Target Gmail** — the address signed in to that Chrome profile, not the profile display name.
2. **Subscription name** — the exact name on the Clash Verge profiles page, not an IP and not a guess.
3. **Exact node name** — the full name in Clash, character for character (emoji, spaces, and pipes included). Not an IP.
4. **Port policy** — reuse the account’s existing dedicated port if this is an overwrite; otherwise omit `--port` and let the toolkit auto-assign in 17842–17999.

Optional only when the profile is not signed in to Google: `--profile-dir 'Profile 5'`. Do not pass both `--email` and `--profile-dir`.

If any of the first three is missing, stop and ask. Do not invent a node name.

## One-click steps (in order)

Run from the toolkit root. Quote values that contain spaces or emoji.

Non-interactive install (preferred for agents):

```bash
./internal/install-account.sh \
  --email 'name@gmail.com' \
  --node 'Exact Node Name' \
  --subscription 'Subscription Name' \
  --noninteractive \
  --overwrite
```

- Omit `--overwrite` on a first-time install. Include it when updating the same account (same Gmail / same account id), including when you intend to keep the existing port.
- To keep or set a specific port: add `--port 17842`. The same account may reuse its existing port; a port already used by another account or a Clash main port will be rejected, with a recommended free port.
- Params file alternative:

```bash
# Copy examples/params-template.txt, fill it, then:
./internal/install-account.sh --params ./examples/my-account.params --noninteractive --overwrite
```

- Interactive equivalent (dialogs on the Mac): double-click `Install-New-Account.command`, or run `./internal/install-account.sh` with no flags.

If you only need lookups first (read-only):

```bash
./internal/list-chrome-profiles.sh
./internal/list-subscriptions.sh
./internal/list-nodes.sh 'Subscription Name'
```

After the installer writes files, **tell the user this, before you call the setup a success:**

> Click the subscription you are currently using on the Clash Verge profiles page. Do not restart Clash. The dedicated port will not come up until you do that.

Then wait for the user to click, or, if you are in a session where the user is at the machine, ask them to click and confirm before you verify.

Related commands:

```bash
# Enable an already-installed account (still requires the subscription click)
# Prefer the generated Enable.command in accounts/<id>/, or restore/disable as below.

# Restore only this account to default networking
./internal/restore-selected-account.sh --account ACCOUNT_ID --noninteractive

# Refresh subscriptions; apply same-node renames; never switch to a different server
./internal/refresh-nodes.sh

# Full node list (not just the delta)
./internal/refresh-nodes.sh --all
```

Unit tests only (safe; does not touch a real Clash or Chrome install):

```bash
./internal/self-check.sh
```

## Verify, and how to judge success or failure

```bash
./internal/verify-setup.sh --account 'name@gmail.com' --noninteractive
```

You may also pass the account id. The command is read-only.

**Pass:** the output includes `Setup is complete` / `✅ Setup complete`, a listening port, and an exit IP. The extension is reported as loaded and enabled in that profile.

**Fail / one more step:** the output includes `One more step` or `⚠️ One more step`. Report the missing item verbatim.

- Port not listening: the user has not clicked the current subscription, or Clash is not running. Ask them to click, wait a few seconds, and verify again. Do not call this a success.
- Port listening, no exit IP: upstream failure. Do not call this a success. The profile will not fail open to a direct connection.
- Extension not loaded or disabled: tell the user to open `chrome://extensions` in **that** Chrome profile, turn on Developer mode, click Load unpacked, and select `accounts/<id>/chrome-extension/`. Then verify again.
- Node missing from every current subscription: tell the user to choose a node again and rerun the installer with `--overwrite`. Do not substitute a different server.

## Hard rules

- Do not read Cookies, Login Data, passwords, uuid, tokens, or key files.
- Do not lower sandboxing, disable SIP, or change macOS security settings.
- Do not change the globally selected Clash node, the system proxy, or TUN.
- Do not replace `Script.js` as a whole. Only the toolkit’s surgical marker-block edits are allowed.
- Do not overwrite another account’s dedicated port or marker block.
- Do not print secrets in the chat, in logs, or in screenshots. If a command might print a credential, stop.
- Do not ship, commit, or upload `accounts/`, `backups/`, `internal/node-snapshots/`, or `block.js`.
- Emergency whole-file rollback, if a leftover script from an earlier setup exists, requires the user to type `YES`. Do not run it as part of a normal setup.

## Outage troubleshooting

1. Confirm Clash Verge is running.
2. Confirm the user clicked the current subscription after the last `Script.js` write.
3. Run `./internal/verify-setup.sh --account ... --noninteractive`.
4. If the port is down: click the subscription again; do not report success.
5. If the port is up but there is no exit IP, or the browser shows 502 / TLS errors: the upstream node is down. Do not report success. Refresh nodes or rerun the installer for the same Gmail address with a node that still works.
6. If refresh reports that the fingerprint is gone: the user must reselect a node. Do not auto-pick a replacement server.
7. If only the display name changed: `./internal/refresh-nodes.sh` should update the configured name. Then the user must click the current subscription again.
