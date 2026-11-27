# Guide

Day to day you only need four actions: **install**, **restore**, **refresh nodes** when a subscription changes, and **verify setup** whenever you want a read-only check.

- Install: double-click `Install-New-Account.command` in this folder.
- Restore: double-click `Restore-Selected-Account.command` and choose the account. You can also double-click `Disable-Restore-Defaults.command` in that account’s own folder.
- Refresh: double-click `Refresh-Nodes.command`. The dialog lists only nodes that were added, removed, or renamed. If a configured account’s selected node was renamed, the configuration is updated automatically. This is a local one-click operation; no assistant is involved.
- Verify: double-click `Verify-Setup.command` and choose the account, or use the same entry in that account’s folder. The check covers files, the marker block, the port, the exit IP, and whether this Chrome profile has loaded and enabled the unpacked extension.

Each of these actions targets only the account you select. They do not replace the Clash configuration as a whole, and they do not change other accounts.

An emergency whole-file rollback (if you have one from an earlier custom setup) is not everyday restore. See section 7.

You need to provide three things, plus an optional fourth:

1. The Gmail address signed in to Chrome. Open that account’s Chrome window, click the avatar in the upper-right corner, and use the address shown in the menu. Do not type the profile display name, which is easy to get wrong.
2. The exact node name in Clash Verge (it must match character for character, including emoji, spaces, and pipes).
3. The name of the subscription that contains that node, as shown on the Clash Verge profiles page.
4. Optional: a dedicated port in the range 17842–17999. Leave it blank to auto-assign. The dialog lists dedicated ports already in use. If a port is taken, it says who is using it and recommends a free one. Overwriting the same account may reuse its existing port.

The toolkit matches the address against Chrome profiles on this Mac (case-insensitive, trimmed). It then shows “email → profile name → directory” for you to confirm (Y to continue, N to cancel). If there is no match, it lists the signed-in addresses on this Mac and does not guess. If the same address is used by more than one profile, you choose the profile directory name.

If this Chrome profile is not signed in to Google, it cannot be matched by email. Use the profile directory name instead (for example `Default` or `Profile 5`). You can see the list in `internal/list-chrome-profiles.sh`; unsigned-in profiles are marked `(not signed in)`.

To look up an address, a subscription, or a node name first, run `internal/list-chrome-profiles.sh`, `internal/list-subscriptions.sh`, or `internal/list-nodes.sh SUBSCRIPTION_NAME`. You can also copy `examples/params-template.txt`, fill in the Gmail address, and drop the file onto `Install-New-Account.command`.

## 1. Install for a new account

1. Open Clash Verge, leave it running, and confirm the node you want is still in its subscription.
2. Double-click `Install-New-Account.command`. Enter or choose the account’s Gmail address, confirm “email → profile name → directory,” then fill in the node and subscription. Leave the port blank to auto-assign.
3. After the files are written, a dialog asks you to click **the subscription you are currently using** on the Clash Verge profiles page (do not restart Clash). Click OK when you have done that. The script then checks the port and the exit IP.
4. It also checks the marker block, the account files, and whether this Chrome profile has loaded and enabled the matching extension. Only if all of that passes does it show “✅ Setup complete,” including the email, profile name, node, port, exit IP, and geo.
5. If the extension is not loaded yet, you get “⚠️ One more step,” and Finder opens that account’s `chrome-extension` folder. In **the Chrome profile you just configured**, go to `chrome://extensions`, turn on Developer mode, click Load unpacked, and select that folder. Then double-click `Verify-Setup.command` to confirm. If the extension is already loaded, you can skip this.

If Chrome is already running, do not expect the extension to install itself. Load it manually as in step 5.

## 2. Refresh nodes (when a subscription adds or renames nodes)

1. Open Clash Verge. If you just updated a subscription, click the current subscription on the profiles page first so the local files are up to date.
2. Double-click `Refresh-Nodes.command` in this folder (configured account folders have the same entry; it does the same thing).
3. The dialog shows only the delta since last time: added nodes, removed nodes, and renamed nodes. It will not dump the full list every time. To see everything, run `internal/refresh-nodes.sh --all` in Terminal.
4. If a configured account is still on the same node and only the display name changed, the toolkit matches it by a stable fingerprint (type + server + port, plus a secret-free object hash when needed) and updates that account’s `meta.json`, `block.js`, and the marker block in the live `Script.js`. This still works if the previous snapshot is missing, or if an older block has no `node=` comment. It does not replace Script.js as a whole, and it does not disable or restart a node that is already on. The dedicated listen port is not changed.
5. If `Script.js` was changed, click the current subscription on the Clash Verge profiles page so the new name is loaded.
6. If a configured node is no longer in any subscription (this is not a simple rename: the server or port also changed), the dialog tells you to choose again. It will not automatically switch you to a different server.

Install, “list nodes,” and Enable also re-read the latest subscriptions and run the same rename detection. They do not depend on a stale cache.

## 3. Enable later

1. Make sure Clash Verge is running.
2. Double-click `Enable.command` in that account’s folder.
3. Click the current subscription on the Clash Verge profiles page.
4. Enable uses the same success checks: the port, exit IP, and extension must all pass before you see “✅ Setup complete.” If Clash is fine but the extension is not loaded, you get “⚠️ One more step.”

## 4. Verify that setup actually worked

1. Double-click `Verify-Setup.command` in this folder and choose the account, or use the copy in that account’s folder.
2. The script is read-only. It does not enable or disable the node, and it does not change any files.
3. Success requires all of the following: the account’s marker block is present and parseable in Script.js, the account folder files are complete, the dedicated port is listening, an exit IP (and geo, when available) can be fetched through that port, and this Chrome profile has loaded and enabled the matching unpacked extension.
4. If all of that passes, you see “✅ Setup complete.” If any item fails, you see “⚠️ One more step” and the missing step. If the extension is not loaded, the extension folder is opened, and you are told to load it from `chrome://extensions` in Developer mode.

A listening port with no exit IP is not full success. The upstream node may be down, and this Chrome profile will not fall back to a direct connection while the port is still up.

## 5. Restore one account

1. Double-click `Restore-Selected-Account.command` in this folder.
2. Choose the account to restore. You can also double-click `Disable-Restore-Defaults.command` in that account’s folder.
3. Click the current subscription on the Clash Verge profiles page.
4. That account’s dedicated port stops, and the browser returns to default networking without going offline. Other Chrome accounts and the system proxy are not changed.

## 6. Fully remove one account

1. Restore it as in section 5, and click the current subscription.
2. In that account’s `chrome://extensions` page, remove the matching extension.
3. You may then delete the `accounts/<account-id>/` folder. If you only want to pause an account, disable it; do not delete the folder unless you are done with it.

This removes only that account’s dedicated setup. It does not factory-reset Clash, and it does not change other accounts.

## 7. Emergency whole-file rollback

This is **not** everyday “restore” or “Disable-Restore-Defaults.” This toolkit does not generate an emergency rollback script.

If you already have a separate emergency-rollback folder from an earlier custom setup, use it only when Disable-Restore-Defaults cannot fix the problem, or when the Clash extension files have been corrupted and you need to go back to a known backup. Those scripts typically restore whole copies of `Script.js`, `Merge.yaml`, and a subscription’s extension config. They should back up the current files first, and they must require you to type `YES` before anything is changed. Afterward, click the current subscription on the Clash Verge profiles page.

If you later configured dedicated nodes for other Chrome accounts, a whole-file rollback will wipe those as well. For a temporary pause, use section 5 only.

## Requirements and Windows

- macOS
- Clash Verge Rev installed and running
- Google Chrome, with the target Gmail address signed in to the profile you want to configure (or a profile directory name if it is not signed in)

This toolkit does not include a Windows one-click installer. The `.command` wrappers, `osascript` dialogs, `open`, and `~/Library/Application Support/...` paths are macOS-specific and have not been verified on Windows. The Python libraries that parse subscriptions and edit Script.js are mostly OS-agnostic, but that is not the same as a supported Windows workflow.

## Common questions

- **The node list is empty, or it only has a subscription header.** The subscription did not yield any nodes. Click Cancel. Do not enter an IP or guess a name. Try another subscription, or wait until it updates. The toolkit reads common Clash node formats (including single-line flow YAML), including later subscriptions in the same formats. If the list is still empty, note the subscription name and inspect it in Clash Verge.
- **The port is already in use.** Use the recommended port in the dialog, or leave it blank to auto-assign. Do not use reserved port 17841, or Clash main ports such as 7890.
- **The dialog says “one more step.”** Read which step failed. If the port is not up, click the current subscription again and wait a few seconds. If the extension is not loaded, open `chrome://extensions` in that profile, turn on Developer mode, and load the `chrome-extension` folder. Then double-click `Verify-Setup.command`.
- **You clicked Enable, but the exit is not the target node.** Confirm you clicked the current subscription and the port is listening, then reload the extension at `chrome://extensions`. Using the wrong Chrome profile window will also do nothing.
- **Clash is quit, or the dedicated port is down.** The extension falls back to a direct connection, so this browser does not go offline.
- **The port is up, but the page fails with 502 or a TLS error.** The upstream node is not reachable. Chrome will not fall back to a direct connection in this case, and this profile will lose internet access. Refresh the subscription, or run the installer again on the same Gmail address and choose a node that still works. Do not treat this as a successful setup.
- **The subscription added nodes, or a node was renamed.** Double-click `Refresh-Nodes.command`. The dialog lists only the delta. If a configured account is still on the same node under a new name, the name in the configuration is updated (this does not depend on a `node=` comment already being present). If the node was deleted or replaced by a different one, you will be asked to choose again, and you can rerun the installer.
- **The node no longer connects after a subscription update.** If only the display name changed, refresh nodes first. If the subscription rotated credentials or the exit is dead (it is no longer the same node), run the installer again for the same Gmail address and confirm overwrite.
- **Refresh nodes reports a failure, or cannot find the snapshot folder.** Try once more. The toolkit now creates `internal/node-snapshots/` automatically, so a missing folder is not reported as a failed refresh.
- **You only want to change the node or the port.** Run the installer again, enter the same Gmail address, and confirm overwrite.
- **Will this affect other work?** It will not change the system proxy, other Chrome profiles, subscription bodies, or the global Merge.yaml, and it will not restart Clash.
- **The first Finder double-click of a `.command` file is blocked.** Right-click the file and choose Open, or allow it in System Settings → Privacy & Security.

Keep this folder wherever it is convenient. Configured accounts are stored under `accounts/` inside it. Do not share `block.js`, live `Script.js`, or the backups folder.
