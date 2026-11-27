# How it works

## Why it is set up this way

Clash Verge Rev’s global merge file (`Merge.yaml`) replaces an entire list if you write `listeners` or `proxies` there, so it cannot be used to append one listener per subscription. The dedicated port has to live in the global extension script, `profiles/Script.js`. No matter which subscription is currently selected, the script appends a copy of the chosen node and a mixed listener on `127.0.0.1:<dedicated-port>`.

Chrome does not use the system proxy. Each account loads an unpacked extension in its own profile only. The PAC is:

```
PROXY 127.0.0.1:<dedicated-port>; DIRECT
```

Only the profile that has this extension uses that port. Other Chrome profiles, Safari, Terminal, and other apps are unaffected.

If the dedicated port is **not listening** (you disabled the account, or Clash has quit), PAC falls back to `DIRECT`, so the browser does not go offline.

If the port **is listening** but the upstream node is down (502, TLS errors, no exit IP), Chrome will not fall back to a direct connection, and that profile will lose internet access. Verification must not report full success in that situation.

Each account occupies its own marked block in `Script.js`. `Disable-Restore-Defaults` and the root `Restore-Selected-Account` command delete only that block. The browser returns to default networking. Script.js is not replaced as a whole, and other accounts’ blocks stay in place.

## What you need to provide

| Field | What it means | Example |
| --- | --- | --- |
| Gmail address signed in to Chrome | Open that account’s Chrome window, click the avatar, and use the address in the menu. The toolkit matches it to a profile directory and shows “email → profile name → directory” for confirmation. | `someone@gmail.com` |
| Profile directory name (fallback) | Only when the profile is not signed in to Google and cannot be matched by email. See `internal/list-chrome-profiles.sh`. | `Default` or `Profile 5` |
| Exact node name | The full name in the Clash node list, character for character. | The complete name shown in the subscription |
| Subscription name | The name of the subscription that contains the node, as shown on the Clash Verge profiles page. | `My Subscription` |
| Dedicated port (optional) | Range 17842–17999; leave blank to auto-assign a free port. Other accounts’ ports, reserved port 17841, Clash main ports, and ports already listening on this Mac are skipped. If a port is taken, the toolkit says who is using it and recommends a free one. Overwriting the same account may reuse its existing port. | `17842` |

Do not provide, and do not paste, a node’s uuid, password, or other auth fields. The toolkit copies the node definition from that subscription’s local file, writes it only to this Mac’s `Script.js` and to `accounts/<id>/internal/block.js` (mode 600), and never prints those fields.

If two subscriptions share the same name, the toolkit picks the one that contains the node. If both contain it, use the uid shown by `internal/list-subscriptions.sh` as the subscription name.

## Folder layout

```
chrome-per-profile-proxy-toolkit/
  Install-New-Account.command      Set up a new account; you can also drop a params file on it
  Restore-Selected-Account.command Choose one account and restore only that one
  Refresh-Nodes.command            Re-read every subscription, show the delta, and apply renames
  Verify-Setup.command             Read-only check that an account is actually set up
  GUIDE.md
  HOW-IT-WORKS.md
  AGENT_SETUP.md                   Instructions for an AI agent to run the setup
  CHANGELOG.md
  README.md
  examples/params-template.txt
  accounts/
    <account-id>/
      Enable.command
      Disable-Restore-Defaults.command
      Refresh-Nodes.command        Forwards to the toolkit-root entry
      Verify-Setup.command         Read-only check for this account
      chrome-extension/            Loaded only in this Chrome profile
      internal/                    meta.json, block.js, and similar; usually leave closed
  internal/                        Scripts, templates, list helpers, self-check, node snapshots
  backups/                         A copy of Script.js taken before each edit
```

If you already have a separately managed account folder from an earlier setup, this toolkit will not overwrite it by default.

## What the installer actually does

1. Backs up the current `Script.js` (and a copy of `profiles.yaml`) to `backups/<timestamp>/`.
2. Copies that one node from the chosen subscription’s local file (the subscription file itself is not edited).
3. If a legacy single-account marker block is found, it is rewritten into the coexistable format; the node and its existing port are left unchanged.
4. Appends or updates this account’s marker block in the global `Script.js`: a fixed node copy plus a listener on `127.0.0.1:<port>`.
5. Generates an unpacked extension for that Chrome profile, plus that account’s Enable and Disable-Restore-Defaults scripts.

## What it will not change

- The system proxy, TUN on or off, or Clash main ports such as mixed-port
- Other Chrome profiles, or extensions in other accounts
- Subscription bodies, or the global `Merge.yaml` (to avoid replacing an entire table)
- Clash itself: it is not restarted, and the Clash API is not called
- A separately managed account folder, unless you explicitly opt in

After a write, you must click the current subscription on the Clash Verge profiles page before the listener actually starts or stops. Install, Enable, and Verify-Setup share the same success standard: the Script.js marker block is parseable, the account files are complete, the dedicated port is listening, an exit IP and geo can be fetched through that port, and this Chrome profile has loaded and enabled the matching unpacked extension. All of that must pass before “✅ Setup complete.” If Clash is fine but the extension is not loaded or not enabled, you get “⚠️ One more step,” the extension folder is opened, and you are told to load it from `chrome://extensions` in Developer mode. The extension check reads only Preferences / Secure Preferences. It does not read Cookies, Login Data, or other credential files.

## How to give different accounts different nodes

Run the installer once per account, with a different Gmail address and node each time. The toolkit assigns different ports and writes different marker blocks. To close one account, use Restore-Selected-Account or that account’s Disable-Restore-Defaults: only its block is removed, Script.js is not replaced as a whole, and other accounts keep working.

A Chrome profile keeps only one dedicated node at a time. To change the node, run the installer again for the same account and confirm overwrite.

## What refresh actually does

When you double-click `Refresh-Nodes.command` (or run `internal/refresh-nodes.sh`):

1. It re-reads every current remote subscription in Clash Verge (the same general parser, including later subscriptions and local proxy-providers caches). A stale snapshot is never the only data source.
2. It compares against `internal/node-snapshots/subscriptions.json` and shows only the delta: added, removed, renamed. The full list is not dumped unless you pass `--all`.
3. Rename detection matches the same node by a stable fingerprint (type + server + port, plus a secret-free object hash when needed). If the same fingerprint is not unique on either side, it will not rename automatically. Wording changes on info items (traffic, expiry, and similar) are not treated as a node rename.
4. If a configured account’s selected node is judged to be the same node under a new name, the toolkit surgically updates that account’s `meta.json`, `block.js` (mode stays 600), and the node name in that account’s marker block in the live `Script.js` (if an older block has no `node=` comment, one is added). This still works without a previous snapshot, by comparing the fingerprint in the configured block to the current subscriptions. Replacing Script.js as a whole is forbidden. Only the name and the same-fingerprint copy comments are changed. An already-enabled node is not disabled or restarted. The dedicated listen port is not changed.
5. If a configured node’s fingerprint is no longer in any current subscription (not a simple rename), you are told to choose again. The toolkit will not switch you to a different server.
6. If `Script.js` was rewritten, you are asked to click the current subscription on the Clash Verge profiles page.
7. The refresh creates `internal/node-snapshots/` first, so a missing directory cannot make stderr redirection fail and get reported as “Failed to refresh nodes.” After a successful run, the snapshot is updated for the next delta. Snapshots live only under `internal/node-snapshots/` and do not contain uuid, password, or other credentials in plain text.

Install, “list nodes,” and Enable also re-read the latest subscriptions and run rename detection.

## Security notes

- `accounts/<account-id>/internal/block.js` and Clash’s `Script.js` contain node credentials. Do not send them to a chat or a cloud drive, and do not print them. Snapshots, refresh dialogs, logs, and docs must not include those fields either.
- For verification, an exit IP from `api.ipify.org` is enough. Do not send whole configuration files.
