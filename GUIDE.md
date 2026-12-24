# Step-by-Step Guide (macOS)

This guide covers interactive setup, verification, node refresh, and single-profile restoration on macOS.

## Before You Start

Make sure you have:
1. **macOS**
2. **Clash Verge Rev** installed and running, with at least one working node subscription
3. **Google Chrome** installed (with one or more Chrome profiles created)

---

## Path A: Interactive Terminal Wizard (Fastest)

Open Terminal and run:

```bash
curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/main/install.sh | bash
```

Or from an existing local folder:

```bash
./setup.sh
```

1. Enter the number of the **Chrome Profile** you want to isolate (`[1]`, `[2]`, ...).
2. Press Enter to confirm your active **Clash Verge subscription** (or enter another number).
3. Optional: type a keyword to filter nodes, then enter the **node number** (`[1]`, `[2]`, ...).
4. Press Enter to accept the auto-assigned local port (`17801–17999`).
5. Click your active subscription card **once** on the Clash Verge **Profiles (订阅)** page.
6. In the target Chrome window (`chrome://extensions`), turn on **Developer mode** and load the generated `chrome-extension` folder.
7. Press Enter in Terminal to verify the listening port, exit IP, and MV3 Guard extension status.

---

## Path B: Finder Double-Click Workflow

1. Double-click **`Install-New-Account.command`**.
2. Select a signed-in Gmail address (or choose **Choose a profile directory** for profiles without Google sign-in), then click **Confirm**.
3. Choose the Clash Verge subscription and select the target outbound node from the list.
4. Leave the dedicated port blank to auto-assign from `17801–17999` (or enter a specific free port).
5. When prompted, switch to **Clash Verge → Profiles** and click your currently active subscription card once (do not restart Clash), then click **OK**.
6. In that Chrome profile window, open `chrome://extensions`, enable **Developer mode**, click **Load unpacked**, and select `accounts/<id>/chrome-extension/`.
7. Double-click **`Verify-Setup.command`** to confirm `✅ Setup complete`.

---

## Using the MV3 Isolation Guard Popup (v2.0)

Click the **IP Guard** icon in that Chrome window's toolbar anytime to:
- View the active dedicated listener (`127.0.0.1:<port>`) and isolation status (`ISOLATED` / `SYSTEM DEFAULT`);
- Temporarily switch between your dedicated port, custom secondary local ports (`➕ 新增端口`), and `System Routing`;
- Pin a `★ 默认 (Default)` line — restarting Chrome automatically resets the window back to its pinned default line;
- Toggle **🛡️ Fail-Closed Kill-Switch** (blocks traffic instead of leaking direct host IP when Clash is closed);
- Toggle **🔒 WebRTC UDP Leak Protection** (`disable_non_proxied_udp`);
- Click **🔍 检测出口 IP** to verify your live outbound IP on `ipinfo.io`.

---

## Keeping Subscriptions in Sync

When a subscription updates and renames nodes:
- Double-click **`Refresh-Nodes.command`** (or run `./setup.sh refresh`).
- If your bound node was merely renamed on the same server, the toolkit matches its secret-free fingerprint, updates `Script.js` and `meta.json` automatically, and reminds you to click your active Clash Verge subscription card once.
- If the server itself was removed from the subscription, the toolkit warns you and never silently substitutes a different server.

---

## Restoring a Profile to Default Networking

To unbind one Chrome window without affecting any other isolated windows:
1. Double-click **`Restore-Selected-Account.command`** (or run `./setup.sh restore <account_id>`).
2. Choose the profile to restore.
3. Click your active subscription card once in Clash Verge so the dedicated port closes, then reload or remove the unpacked extension in that Chrome window.

---

## Troubleshooting

| Symptom | Cause | Fix |
| :--- | :--- | :--- |
| Port `1780x` is not listening | Active subscription was not clicked after `Script.js` update | Open Clash Verge → Profiles and click the currently active subscription card once |
| Browser shows `ERR_PROXY_CONNECTION_FAILED` | **Fail-Closed** is protecting you because Clash Verge is quit or the dedicated port is down | Launch Clash Verge and ensure the dedicated port is listening (do not disable Fail-Closed if anti-correlation matters) |
| Port is listening, but exit IP check fails / 502 | The selected upstream node in your subscription is offline | Pick a working node and rerun `./setup.sh` (or `Install-New-Account.command`) to overwrite |
| `Verify-Setup` says extension not loaded | Unpacked extension was loaded into a different Chrome profile or left disabled | Open `chrome://extensions` inside **that exact Chrome window** and load `accounts/<id>/chrome-extension` |
