# Chrome Per-Profile Proxy Toolkit

**[V3.0.0-rc.1 · Offline quick start / 中文快速指引](v3/README.md)**

Build a separate Chrome extension for each profile using local HTTP proxy ports you already manage. Try two fictional profiles offline. V3 leaves Chrome and Clash untouched during the build. Loading an extension in Chrome is a separate, manual step.

## Legacy v1 macOS workflow

The instructions below apply to v1. Its installer edits the Clash Verge script and its extension can fall back to a direct connection. Use the [V3 instructions](v3/README.md) for the offline workflow.

Give one Chrome profile its own Clash Verge node and a dedicated local port. Other Chrome profiles, the system proxy, and your other subscription settings are left alone.

**Platform:** macOS is the supported target. The one-click `.command` scripts, dialogs, and path discovery are written for a Mac that already has Clash Verge Rev and Google Chrome installed. There is no equivalent Windows one-click installer, and Windows has not been verified.

## Download

The legacy macOS package is **v1.0.0**.

- [Download the macOS package (zip)](https://github.com/pche2020/chrome-per-profile-proxy-toolkit/releases/latest/download/chrome-per-profile-proxy-toolkit-macos.zip)
- [All releases](https://github.com/pche2020/chrome-per-profile-proxy-toolkit/releases)

Unzip the archive, then double-click `Install-New-Account.command`. You need Clash Verge Rev already running, and a Chrome profile already signed in to the target Gmail account.

## Set up with an AI agent

If an AI agent (Cursor, Codex, Claude Code, or similar) will install this for you, point it at [AGENT_SETUP.md](AGENT_SETUP.md) and give it these three values first:

1. The Gmail address signed in to that Chrome profile
2. The exact Clash Verge subscription name
3. The exact node name (not an IP)

The agent can then run this from the toolkit root:

```bash
./internal/install-account.sh \
  --email 'name@gmail.com' \
  --node 'Exact Node Name' \
  --subscription 'Subscription Name' \
  --noninteractive
```

After the files are written, click the current subscription on the Clash Verge profiles page so the dedicated port comes up. The full agent brief, including verification and hard rules, is in [AGENT_SETUP.md](AGENT_SETUP.md).

Daily use is four files in this folder:

1. `Install-New-Account.command` — set up a new account. Enter the Gmail address signed in to that Chrome profile, confirm “email → profile name → directory,” then choose the node and subscription.
2. `Restore-Selected-Account.command` — pick one account and return only that account to default networking.
3. `Refresh-Nodes.command` — re-read every current subscription and show only additions, removals, and renames. If a configured account’s node was merely renamed, the toolkit updates that account automatically. If the node is gone from the subscription (not the same server under a new name), you are asked to choose again; the toolkit will not silently switch servers.
4. `Verify-Setup.command` — a read-only check that the setup actually works (files, marker block, port, exit IP, and whether the unpacked extension is loaded and enabled in that Chrome profile).

After an account is installed, you can also double-click `Enable.command` and `Disable-Restore-Defaults.command` inside that account’s folder.

**After any write to `Script.js`, click the current subscription on the Clash Verge profiles page.** The files are updated immediately, but Clash Verge only reloads the extension script when you do that. You do not need to restart Clash.

If the dedicated port is listening but the upstream node is unreachable (for example a 502 or TLS failure), Chrome will not fall back to a direct connection, and that profile will lose internet access. `Verify-Setup.command` treats a listening port with no exit IP as “one more step,” not as full success. If Clash is quit or the dedicated port is down, the extension’s PAC falls back to `DIRECT`, so the browser does not go offline.

Step-by-step instructions are in [GUIDE.md](GUIDE.md). How it works, and what you need to provide, are in [HOW-IT-WORKS.md](HOW-IT-WORKS.md). If an AI agent will do the setup for you, point it at [AGENT_SETUP.md](AGENT_SETUP.md). Changes are recorded in [CHANGELOG.md](CHANGELOG.md).

## Contributing

Pull requests are welcome. Please keep the change focused. Do not commit `accounts/`, `backups/`, snapshots, `block.js`, live `Script.js`, or subscription URLs, and do not lower sandboxing or change the system proxy. Open an issue first if you want to propose a larger change.


This project is released under the MIT License. See [`LICENSE`](LICENSE).

Do not commit, upload, or paste `accounts/*/internal/block.js`, live `Script.js`, subscription URLs, or anything under `backups/` or `internal/node-snapshots/`. Those files can contain credentials or subscription tokens.
